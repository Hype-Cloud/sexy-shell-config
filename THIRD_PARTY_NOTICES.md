# Third-party notices

Sexy Shell Config is MIT licensed (see [LICENSE](LICENSE)). This file lists
material from other projects that is part of this repository and of its
release archives, beyond the licenses already shipped next to it
([LICENSE-powerlevel10k](LICENSE-powerlevel10k), [fonts/meslo](fonts/meslo)).

## helpshell

- Project: helpshell, https://github.com/HelgeSverre/helpshell
- Author: Helge Sverre
- License: MIT (text below)
- Source: `crates/helpshell-core/src/parser.rs`, commit
  `a3e1ee0c9bbca5f713d6b6177728b21ac26458a4`
- Adapted: the shell inputs of its `fn_body_with_*` parser tests (braces in
  quotes, command substitutions, comments and escapes inside a function body),
  rewritten as Python test cases in
  `tests/test_alias_import.py`
  (`test_braces_in_quotes_comments_expansions_and_escapes_do_not_end_a_function`).
  No program code was taken.

```
MIT License

Copyright (c) 2026 Helge Sverre

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
