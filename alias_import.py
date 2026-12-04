"""Find the aliases in a shell configuration that SSC can import, without running it.

The configuration is only read as text. An alias is imported when it is a plain,
top-level `alias NAME=VALUE` command on a line of its own, its value is literal
(quotes are resolved, nothing is expanded), and nothing later in the file
redefines or removes it in a way that cannot be checked. Everything else is
reported as skipped, with its line number and a reason, never guessed: aliases
inside conditions, functions or other blocks, on the same line as other
commands, across several lines, with expansions ($, backticks, globs, ~), with
options (global and suffix aliases) and names SSC reserves.
"""

from fnmatch import fnmatchcase
import re

NAME = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_.:@+!-]*\Z")
OPENERS = {"if": "fi", "case": "esac", "for": "done", "while": "done", "until": "done",
           "select": "done", "repeat": "done", "{": "}"}
CLOSERS = {"fi", "esac", "done", "}"}
# Reserved words after which the next word is in command position again.
PREFIXES = {"then", "do", "else", "elif", "!", "time", "noglob", "nocorrect", "builtin", "command",
            "exec", "-"}
# Operators after which a command list continues on the next line.
CONTINUED = {"&&", "||", "|", "|&"}
SEPARATORS = {"\n", ";", ";;", ";&", ";|", "&", "&&", "|", "||", "|&", "&!", "&|"}
CONTROL = re.compile(r"[\x00-\x1f\x7f]")

REASONS = {
    "block": "inside a condition, function or other block",
    "compound": "on a line with other commands",
    "multiline": "spans several lines",
    "dynamic": "its value is computed when the shell starts",
    "option": "a global, suffix or other special alias",
    "name": "a name SSC cannot import",
    "reserved": "a name SSC reserves",
    "control": "contains control characters",
    "later": "changed or removed later in the file",
    # (key, line, command): an eval, unalias -a and the like, which may change
    # any alias. It names that line, so the user sees why (#10).
    "any": "line {line} ({command}) may change any alias, so SSC cannot check it",
    "structure": "after a part of the file SSC cannot read safely",
}


class Word:
    def __init__(self, line):
        self.line = line
        self.raw = []
        self.text = []
        self.dynamic = False
        self.quoted = False
        self.multiline = False

    def add(self, raw, text=None):
        self.raw.append(raw)
        self.text.append(raw if text is None else text)


def _skip_expansion(source, i):
    """From a $ at i, return the index after the expansion (with nesting)."""
    if i + 1 >= len(source):
        return i + 1
    opener = source[i + 1]
    if opener not in "({":
        j = i + 1
        while j < len(source) and (source[j].isalnum() or source[j] in "_#?!@*-$"):
            j += 1
            if source[j - 1] in "#?!@*-$" and j == i + 2:
                break
        return j
    closer = ")" if opener == "(" else "}"
    depth, j = 0, i + 1
    while j < len(source):
        char = source[j]
        if char == "\\":
            j += 2
            continue
        if char == "'" and opener == "(":
            end = source.find("'", j + 1)
            j = len(source) if end < 0 else end + 1
            continue
        if char == opener:
            depth += 1
        elif char == closer:
            depth -= 1
            if depth == 0:
                return j + 1
        j += 1
    return j


def _tokens(source):
    """Words and operators of a shell file, with line numbers. Heredoc bodies
    and comments are dropped; unbalanced quotes run to the end of the file."""
    i, line, word, heredocs, continued = 0, 1, None, [], False
    tokens = []

    def finish():
        nonlocal word
        if word is not None:
            tokens.append(("word", word))
            word = None

    def start():
        nonlocal word, continued
        if word is None:
            word = Word(line)
            word.multiline, continued = continued, False
        return word

    while i < len(source):
        char = source[i]
        if char == "\n":
            finish()
            tokens.append(("op", "\n", line))
            line += 1
            i += 1
            while heredocs:  # Skip heredoc bodies up to their delimiters.
                delimiter, strip_tabs = heredocs.pop(0)
                while i < len(source):
                    end = source.find("\n", i)
                    end = len(source) if end < 0 else end
                    body = source[i:end]
                    i = end + 1
                    line += 1
                    if (body.lstrip("\t") if strip_tabs else body) == delimiter:
                        break
            continue
        if char in " \t\r":
            finish()
            i += 1
            continue
        if char == "#" and word is None:
            end = source.find("\n", i)
            i = len(source) if end < 0 else end
            continue
        if char == "\\":
            if source[i + 1:i + 2] == "\n":  # A line continuation.
                if word is None:
                    continued = True
                else:
                    word.multiline = True
                line += 1
                i += 2
                continue
            start().add(source[i:i + 2], source[i + 1:i + 2])
            word.quoted = True
            i += 2
            continue
        if char == "'":
            end = source.find("'", i + 1)
            end = len(source) if end < 0 else end
            text = source[i + 1:end]
            current = start()
            current.add(source[i:end + 1], text)
            current.quoted = True
            if source[end + 1:end + 2] == "'":
                current.dynamic = True  # 'a''b': with rc_quotes, a quote inside.
            if "\n" in text or end == len(source):
                current.multiline = True
            line += text.count("\n")
            i = end + 1
            continue
        if char == '"':
            current, j, text = start(), i + 1, []
            current.quoted = True
            while j < len(source) and source[j] != '"':
                if source[j] == "\\" and j + 1 < len(source):
                    if source[j + 1] in '$`"\\':
                        text.append(source[j + 1])
                    elif source[j + 1] == "\n":
                        current.multiline = True
                    else:
                        text.append(source[j:j + 2])
                    j += 2
                    continue
                if source[j] == "$":
                    current.dynamic = True
                    j = _skip_expansion(source, j)
                    continue
                if source[j] == "`":
                    current.dynamic = True
                    end = source.find("`", j + 1)
                    j = len(source) if end < 0 else end + 1
                    continue
                text.append(source[j])
                j += 1
            raw = source[i:j + 1]
            if "\n" in raw or j >= len(source):
                current.multiline = True
            current.add(raw, "".join(text))
            line += raw.count("\n")
            i = j + 1
            continue
        if char == "$":
            current, end = start(), _skip_expansion(source, i)
            current.dynamic = True
            current.add(source[i:end])
            line += source[i:end].count("\n")
            i = end
            continue
        if char == "`":
            current, end = start(), source.find("`", i + 1)
            end = len(source) if end < 0 else end
            current.dynamic = True
            current.add(source[i:end + 1])
            line += source[i:end + 1].count("\n")
            i = end + 1
            continue
        if char == "(" and word is not None and "".join(word.text).endswith("="):
            # An array assignment, name=( ... ): one word, never an alias.
            depth, j = 0, i
            while j < len(source):
                if source[j] == "\\":
                    j += 2
                    continue
                if source[j] in "'\"":
                    end = source.find(source[j], j + 1)
                    j = len(source) if end < 0 else end + 1
                    continue
                depth += {"(": 1, ")": -1}.get(source[j], 0)
                j += 1
                if depth == 0:
                    break
            word.dynamic = True
            word.add(source[i:j])
            line += source[i:j].count("\n")
            i = j
            continue
        if char in ";&|()<>":
            finish()
            operator = char
            for candidate in (";;", ";&", ";|", "&&", "||", "|&", "&!", "&|", "<<-", "<<<", "<<", ">>",
                              "<>", ">|", "<&", ">&", "&>"):
                if source.startswith(candidate, i):
                    operator = candidate
                    break
            i += len(operator)
            tokens.append(("op", operator, line))
            if operator in ("<<", "<<-"):
                while i < len(source) and source[i] in " \t":
                    i += 1
                j = i
                while j < len(source) and source[j] not in " \t\n;&|()<>":
                    j += 1
                delimiter = re.sub(r"['\"\\]", "", source[i:j])
                heredocs.append((delimiter, operator == "<<-"))
            continue
        current = start()
        if char in "*?[]{}~^#" and not (char in "{}" and len(current.raw) == 0 and
                                       (i + 1 >= len(source) or source[i + 1] in " \t\n;")):
            current.dynamic = True
        current.add(char)
        i += 1
    finish()
    return tokens


def describe(reason):
    """The text for a reason in parse()'s skipped list: a key, or (key, line, command)."""
    if isinstance(reason, tuple):
        key, line, command = reason
        return REASONS[key].format(line=line, command=command)
    return REASONS[reason]


def _commands(tokens):
    """Group the tokens into simple commands: (words, operators before, operators after)."""
    commands, words, before = [], [], "\n"
    for token in tokens:
        if token[0] == "word":
            words.append(token[1])
            continue
        operator = token[1]
        if operator == "\n" and not words and before in CONTINUED:
            continue  # The list goes on on the next line: keep the operator before it.
        if operator in SEPARATORS or operator in "()":
            commands.append([words, before, operator])
            words, before = [], operator
        else:  # A redirection: keep it on the command.
            words.append(operator)
    commands.append([words, before, "\n"])
    return commands


def parse(source):
    """Return (aliases, skipped): aliases as {name: (value, line)} in file order,
    skipped as [(line, name or None, reason)], where reason is a key of REASONS
    or, for "any", (key, line, command); describe() gives its text."""
    if isinstance(source, bytes):
        source = source.decode("utf-8", errors="surrogateescape")
    stack, broken = [], False
    mentions = {}  # name -> list of (kind, line, value)
    skipped = []
    for words, before, after in _commands(_tokens(source)):
        # Subshells and (( arithmetic )) open with (; function definitions use ().
        if before == "(":
            stack.append(")")
        position = 0
        while position < len(words):  # Reserved words before the command itself.
            word = words[position]
            text = "".join(word.text) if isinstance(word, Word) else None
            plain = isinstance(word, Word) and not word.quoted and not word.dynamic
            if plain and text in OPENERS:
                stack.append(OPENERS[text])
            elif plain and text in CLOSERS:
                if stack and stack[-1] == text:
                    stack.pop()
                else:
                    broken = True
            elif plain and text == "function":
                # function NAME { ... }; with NAME() or on the next line, { comes later.
                if any(isinstance(w, Word) and "".join(w.text) == "{" for w in words[position + 1:]):
                    stack.append("}")
                position = len(words)
                break
            elif not (plain and text in PREFIXES):
                break
            position += 1
        command = words[position:]
        if command and isinstance(command[0], Word) and not command[0].quoted:
            name = "".join(command[0].text)
            if name in ("unalias", "unhash", "disable", "enable", "eval"):
                _removal(name, command, mentions)
            elif name == "alias":
                if any(isinstance(w, Word) and w.dynamic and not NAME.match("".join(w.text).split("=", 1)[0])
                       for w in command[1:]):
                    _forget_all(mentions, command[0].line, "alias with a computed name")
                _mention(name, command, before, after, position, stack, broken, mentions, skipped)
            elif any(isinstance(w, Word) and not w.quoted and "".join(w.text) == "{" for w in command[1:]):
                broken = True  # A { that does not start a command: not followed.
        if after == ")" and stack and stack[-1] == ")":
            stack.pop()
    aliases = {}
    for name, entries in mentions.items():
        kind, line, value = entries[-1]
        if kind == "import":
            aliases[name] = (value, line)
        elif kind == "skip" and len(entries) > 1 and entries[-2][0] == "import":
            skipped.append((entries[-2][1], name, "later"))
        elif kind == "unalias" and any(entry[0] == "import" for entry in entries):
            # value names the command when it may change any alias (_forget_all).
            reason = ("any", line, value) if value else "later"
            skipped.append((max(entry[1] for entry in entries if entry[0] == "import"), name, reason))
    aliases = dict(sorted(aliases.items(), key=lambda item: item[1][1]))
    return aliases, sorted(skipped, key=lambda item: (item[0], item[1] or ""))


def _forget_all(mentions, line, command):
    """A command that may change any alias: none defined before it is imported.
    The entry keeps the command's name, so the reason can name it."""
    for entries in mentions.values():
        entries.append(("unalias", line, command))


def _removal(kind, command, mentions):
    """unalias, unhash -a, disable -a, enable -a and eval: the aliases they may
    remove or change. When that cannot be known, it is every alias so far."""
    line = command[0].line
    words = command[1:]
    if kind == "eval" or any(not isinstance(w, Word) or w.dynamic for w in words):
        _forget_all(mentions, line, kind)
        return
    texts = ["".join(w.text) for w in words]
    options, names = set(), []
    for index, text in enumerate(texts):
        if text == "--":
            names = texts[index + 1:]
            break
        if text.startswith(("-", "+")) and len(text) > 1:
            options.update(text[1:])
            continue
        names = texts[index:]
        break
    if kind != "unalias":
        if "a" not in options:
            return  # Functions, commands or builtins, not aliases.
        options.discard("a")
    if options == {"s"}:
        return  # Suffix aliases only, which are never imported.
    if kind == "unalias" and "a" in options or options - {"m"}:
        _forget_all(mentions, line, kind)
        return
    if "m" in options:
        if not all(re.fullmatch(r"[A-Za-z0-9_.:@+!*?\[\]-]*", name) for name in names):
            _forget_all(mentions, line, kind)  # A zsh pattern beyond *, ? and [...].
            return
        names = [known for known in mentions if any(fnmatchcase(known, name) for name in names)]
    for name in names:
        mentions.setdefault(name, []).append(("unalias", line, None))


def _mention(kind, command, before, after, position, stack, broken, mentions, skipped):
    line = command[0].line
    arguments = command[1:]
    names = []
    for argument in arguments:
        if not isinstance(argument, Word):
            continue
        name = "".join(argument.text).split("=", 1)[0]
        if NAME.match(name):
            names.append(name)
    reason = None
    if broken:
        reason = "structure"
    elif stack:
        reason = "block"
    elif position or before != "\n" or after != "\n" or any(not isinstance(a, Word) for a in arguments):
        reason = "compound"
    elif any(a.multiline for a in arguments):
        reason = "multiline"
    definitions = []
    for argument in arguments:
        text = "".join(argument.text) if isinstance(argument, Word) else argument
        if reason is None and text == "--" and not argument.quoted and not definitions:
            continue
        if "=" not in text:
            if reason is None:
                reason = "option" if text.startswith("-") else None
            if reason is None:
                return  # alias NAME prints a definition; it defines nothing.
            continue
        name, value = text.split("=", 1)
        definitions.append((name, value, argument))
    if not definitions and reason is None:
        return
    for name, value, argument in definitions:
        problem = reason
        if problem is None:
            if not NAME.match(name):
                problem = "name"
            elif name.startswith("_ssc"):
                problem = "reserved"
            elif argument.dynamic:
                problem = "dynamic"
            elif CONTROL.search(value) or any("\udc80" <= c <= "\udcff" for c in value):
                problem = "control"
        if problem is None:
            mentions.setdefault(name, []).append(("import", line, value))
        else:
            if NAME.match(name):
                mentions.setdefault(name, []).append(("skip", line, None))
            skipped.append((line, name if NAME.match(name) else None, problem))
    if not definitions and reason is not None:
        skipped.append((line, None, reason))


def quote(value):
    """Single-quote a value for zsh: nothing inside is expanded."""
    return "'" + value.replace("'", "'\\''") + "'"


def definition(name, value):
    # \builtin: no alias named alias or builtin, and no function named alias, changes it.
    # (A function named builtin would break zsh itself; that is not guarded against.)
    return f"\\builtin alias -- {name}={quote(value)}"
