"""Finding importable aliases in a configuration without running it (issue #10)."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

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


if __name__ == "__main__":
    unittest.main()
