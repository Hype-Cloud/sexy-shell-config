"""Finding importable aliases in a configuration without running it (issue #10)."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401  What tests may change: see tests/sandbox.py.

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import alias_import  # noqa: E402

SAMPLE = r'''# my config
alias ll='ls -la'
alias gs="git status"   # a comment
alias -- k=kubectl
alias 'q=exit'
alias x=y z="w v"
alias quote='it'\''s'
alias esc=foo\ bar
alias pipe='a | b'
alias gca!='git commit --amend'
alias semi="echo a; echo b"
'''


def zsh_aliases(text):
    """The aliases zsh itself defines from text (only plain alias lines are passed in)."""
    with tempfile.NamedTemporaryFile("w", suffix=".zsh") as file:
        file.write(text)
        file.flush()
        output = subprocess.run(["zsh", "-f", "-c", f"unalias -m '*'; source {file.name}; alias -L"],
                                capture_output=True, text=True, check=True).stdout
    return sorted(output.splitlines())


class AliasImportTests(unittest.TestCase):
    def parse(self, text):
        found, skipped = alias_import.parse(text)
        return {name: value for name, (value, _) in found.items()}, skipped

    def test_imported_aliases_mean_exactly_what_they_meant(self):
        found, skipped = self.parse(SAMPLE)
        self.assertEqual(skipped, [])
        self.assertEqual(found, {"ll": "ls -la", "gs": "git status", "k": "kubectl", "q": "exit", "x": "y",
                                 "z": "w v", "quote": "it's", "esc": "foo bar", "pipe": "a | b",
                                 "gca!": "git commit --amend", "semi": "echo a; echo b"})
        # zsh agrees: the original lines and the import file define the same aliases.
        imported = "\n".join(alias_import.definition(name, value) for name, value in found.items()) + "\n"
        self.assertEqual(zsh_aliases(imported), zsh_aliases(SAMPLE))

    def test_anything_conditional_dynamic_or_unclear_is_skipped_with_a_reason(self):
        text = r'''if [[ -n $SSH ]]; then
  alias cond=1
fi
alias dyn="$HOME/bin"
alias sub=$(whoami)
alias tick=`whoami`
alias glob=ls*
alias tilde=~/bin
alias brace=a{b,c}
alias -g G='| grep'
alias -s txt=cat
alias two=1; alias three=2
[[ -n $X ]] && alias andand=1
alias out=1 >/dev/null
foo() {
  alias infn=1
}
function bar {
  alias infn2=1
}
function baz() { alias infn3=1; }
alias multi='a
b'
alias cont=a \
  more=b
alias later=1
unalias later
alias redo=1
if x; then alias redo=2; fi
case $x in
  a) alias incase=1 ;;
esac
for i in 1; do alias inloop=1; done
( alias insub=1 )
alias _ssc_mine=1
alias 'bad name'=1
alias tab='a	b'
alias kept=yes
'''
        found, skipped = self.parse(text)
        self.assertEqual(found, {"kept": "yes"})
        reasons = {}
        for _, name, reason in skipped:
            reasons.setdefault(name, set()).add(reason)
        expected = {
            "cond": {"block"}, "dyn": {"dynamic"}, "sub": {"dynamic"}, "tick": {"dynamic"}, "glob": {"dynamic"},
            "tilde": {"dynamic"}, "brace": {"dynamic"}, "G": {"option"}, "txt": {"option"}, "two": {"compound"},
            "three": {"compound"}, "andand": {"compound"}, "out": {"compound"}, "infn": {"block"},
            "infn2": {"block"}, "infn3": {"block"}, "multi": {"multiline"}, "cont": {"multiline"},
            "more": {"multiline"}, "later": {"later"}, "redo": {"later", "block"}, "incase": {"block"},
            "inloop": {"block"}, "insub": {"block"}, "_ssc_mine": {"reserved"}, None: {"name"},
            "tab": {"control"},
        }
        self.assertEqual(reasons, expected)

    def test_an_alias_continuing_a_list_from_the_line_before_stays_conditional(self):
        text = """false &&
    alias and1=one
false ||
  # a comment and an empty line in between

  alias or1=two
print -n |
  alias pipe1=three
print -n |&
  alias pipe2=four
true &&
  print -n
alias plain=five
false;
alias plain2=six
"""
        found, skipped = self.parse(text)
        self.assertEqual(found, {"plain": "five", "plain2": "six"})
        self.assertEqual({name: reason for _, name, reason in skipped},
                         {"and1": "compound", "or1": "compound", "pipe1": "compound", "pipe2": "compound"})
        # In zsh none of the four is defined by the lines alone, or their meaning depends on the line before.
        self.assertNotIn("and1=one", " ".join(zsh_aliases(text)))

    def test_the_import_file_defines_its_aliases_whatever_alias_or_builtin_mean_when_it_loads(self):
        text = alias_import.definition("ll", "ls -la") + "\n"
        with tempfile.NamedTemporaryFile("w", suffix=".zsh") as file:
            file.write(text)
            file.flush()
            for setup in ("alias alias='print -r hijacked'", "alias() { print -r hijacked; }",
                          "alias builtin='print -r hijacked'",
                          "alias -g -- --='print -r hijacked'"):
                with self.subTest(setup=setup):
                    output = subprocess.run(["zsh", "-f", "-c", f"{setup}; source {file.name}; "
                                             "print -r -- \"[${aliases[ll]-none}]\""],
                                            capture_output=True, text=True, check=True).stdout
                    self.assertEqual(output, "[ls -la]\n")

    def test_heredocs_strings_and_arrays_are_not_mistaken_for_commands(self):
        text = '''cat <<EOF
alias in_heredoc=1
EOF
cat <<-'END'
\talias in_tabbed=1
\tEND
print "alias in_string=1"
words=( if do done fi { )
echo "$(cd /; if true; then echo; fi)"
alias after=ok
'''
        found, skipped = self.parse(text)
        self.assertEqual((found, skipped), ({"after": "ok"}, []))

    def test_a_part_it_cannot_follow_stops_importing_after_it(self):
        text = "alias before=1\nfi\nalias after=1\nesac\n"
        found, skipped = self.parse(text)
        self.assertEqual(found, {"before": "1"})
        self.assertEqual(skipped, [(3, "after", "structure")])

    def test_unbalanced_quotes_binary_and_odd_line_endings(self):
        self.assertEqual(self.parse("alias a='open\nalias b=1\n")[0], {})
        found, _ = self.parse(b"alias crlf='x'\r\nalias bin='\xff'\nalias nul='a\x00b'\nalias ok=1\n")
        self.assertEqual(found, {"crlf": "x", "ok": "1"})
        self.assertEqual(self.parse("alias long='" + "x" * 100000 + "'\n")[0], {"long": "x" * 100000})
        self.assertEqual(self.parse(""), ({}, []))

    def test_malicious_values_are_inert_text(self):
        text = "alias evil='$(touch pwned)`touch pwned2`; touch pwned3'\nalias q2='\\'\n"
        found, _ = self.parse(text)
        self.assertEqual(found, {"evil": "$(touch pwned)`touch pwned2`; touch pwned3", "q2": "\\"})
        with tempfile.TemporaryDirectory() as folder:
            imported = "\n".join(alias_import.definition(n, v) for n, v in found.items()) + "\n"
            (Path(folder) / "imported.zsh").write_text(imported)
            subprocess.run(["zsh", "-f", "-c", "source imported.zsh; alias -L >/dev/null"], cwd=folder, check=True)
            self.assertEqual(sorted(p.name for p in Path(folder).iterdir()), ["imported.zsh"])
        self.assertEqual(zsh_aliases(imported), zsh_aliases(text))

    def test_oh_my_zsh_style_files_do_not_confuse_the_reader(self):
        text = r'''function gbds() {
  local default_branch
  default_branch=$(git_main_branch) \
    || default_branch=$(git_develop_branch)
  git for-each-ref refs/heads/ "--format=%(refname:short)" | \
    while read branch; do
      if [[ $(git cherry $default_branch $(git rev-parse $branch\^{tree})) = -* ]]; then
        git branch -D $branch
      fi
    done
}
(( $+commands[git] )) && alias g1=git
alias gst='git status'
'''
        self.assertEqual(self.parse(text)[0], {"gst": "git status"})


    def test_removing_aliases_by_option_pattern_or_computed_name_is_respected(self):
        cases = {
            "unalias -a": "alias ll='ls -la'\nunalias -a\nalias kept=1\n",
            "unalias -m": "alias gst='git status'\nalias ll=1\nunalias -m 'g*'\nalias kept=1\n",
            "computed unalias": "alias ll=1\nn=ll\nunalias $n\nalias kept=1\n",
            "unhash -a": "alias ll=1\nunhash -a ll\nalias kept=1\n",
            "disable -a": "alias ll=1\ndisable -a ll\nalias kept=1\n",
            "computed alias": "alias ll=1\nalias $n=other\nalias kept=1\n",
            "eval": "alias ll=1\neval 'alias ll=2'\nalias kept=1\n",
            "builtin unalias": "alias ll=1\nbuiltin unalias -a\nalias kept=1\n",
        }
        # A command that may change any alias is named with its line; a removal of known names is "later".
        wholesale = {"unalias -a": (2, "unalias"), "computed unalias": (3, "unalias"),
                     "computed alias": (2, "alias with a computed name"), "eval": (2, "eval"),
                     "builtin unalias": (2, "unalias")}
        for label, text in cases.items():
            with self.subTest(label):
                found, skipped = self.parse(text)
                expected = {"kept": "1"} if label != "unalias -m" else {"ll": "1", "kept": "1"}
                self.assertEqual(found, expected)
                reason = ("any", *wholesale[label]) if label in wholesale else "later"
                self.assertIn(reason, {reason for _, name, reason in skipped if name in ("ll", "gst")}, skipped)

    def test_the_reason_names_the_line_that_may_change_any_alias(self):
        # A common zoxide setup: the aliases before it cannot be checked, and the
        # reason says which line is in the way instead of only "changed later".
        found, skipped = self.parse('alias gp="git push"\neval "$(zoxide init zsh)"\nalias cd="z"\n')
        self.assertEqual(found, {"cd": "z"})
        self.assertEqual(skipped, [(1, "gp", ("any", 2, "eval"))])
        self.assertEqual(alias_import.describe(skipped[0][2]),
                         "line 2 (eval) may change any alias, so SSC cannot check it")
        self.assertEqual(alias_import.describe("later"), "changed or removed later in the file")

    def test_zsh_options_that_change_quoting_or_globbing_make_a_value_unclear(self):
        # With rc_quotes, '' inside single quotes is a quote; with extendedglob, ^ and # glob.
        found, skipped = self.parse("alias q='it''s'\nalias x=a^b\nalias y=a#b\nalias z='a#b^c'\n")
        self.assertEqual(found, {"z": "a#b^c"})
        self.assertEqual({name for _, name, _ in skipped}, {"q", "x", "y"})


    def test_braces_in_quotes_comments_expansions_and_escapes_do_not_end_a_function(self):
        # Adapted from helpshell's parser tests (MIT, see THIRD_PARTY_NOTICES.md): each case
        # once misplaced the end of a function in a brace-counting reader.
        for text in (
            "f() {\n    echo '}'\n}\nalias z=w\n",
            'f() {\n    echo "}"\n}\nalias z=w\n',
            'f() {\n    x=$(echo "{,a,b}")\n    echo $x\n}\nalias z=w\n',
            "f() {\n    echo hi # closes } here\n    echo done\n}\nalias z=w\n",
            "f() {\n    echo \\}\n    echo done\n}\nalias z=w\n",
        ):
            with self.subTest(text=text):
                self.assertEqual(self.parse(text)[0], {"z": "w"})
                # And the alias inside such a function stays conditional.
                inner = text.replace("echo done", "alias inner=1").replace("    echo $x", "    alias inner=1")
                self.assertNotIn("inner", self.parse(inner)[0])

    def test_whatever_it_imports_zsh_defines_with_the_same_value(self):
        # Every construct here is harmless to run: zsh itself is the reference.
        text = r"""alias a1='one' a2="two words" a3=three\ four
if false; then
  alias a1=changed
fi
f() { alias a2=inside; }
eval 'alias a3=evald'
alias b1='x' b2=y b3=z
unalias -m 'b[12]'
alias c1=keep
disable -a c1
alias d1=1; alias d2=2
setopt rc_quotes
alias e1='it''s'
unsetopt rc_quotes
: <<'EOF'
alias e2=in_heredoc
EOF
alias e3='after heredoc'
alias g1="it's" g2='$HOME' g3='a\b' g4=\~
alias h1='uses ; and | and &'
case x in
  x) alias h2=incase ;;
esac
alias h3=last
"""
        found, _ = self.parse(text)
        with tempfile.NamedTemporaryFile("w", suffix=".zsh") as file:
            file.write(text)
            file.flush()
            output = subprocess.run(["zsh", "-f", "-c", f"unalias -m '*'; source {file.name}; "
                                     "for n v in ${(kv)aliases}; do print -rn -- $n$'\\0'$v$'\\0'; done"],
                                    capture_output=True, text=True, check=True).stdout
        fields = output.split("\0")[:-1]
        actual = dict(zip(fields[::2], fields[1::2]))
        for name, value in found.items():
            self.assertEqual(actual.get(name), value, name)
        # Removed, disabled or changed later: not imported.
        for name in ("b1", "b2", "c1", "a1", "a2", "a3"):
            self.assertNotIn(name, found)
        self.assertGreaterEqual(set(found), {"b3", "e3", "g1", "g2", "g3", "h1", "h3"})


if __name__ == "__main__":
    unittest.main()
