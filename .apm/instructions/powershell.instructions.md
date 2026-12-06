---
description: Rules for SSC's PowerShell scripts
applyTo: "**/*.ps1"
---

- Support Windows PowerShell 5.1 and PowerShell 7, and test both.
- A script run as `irm URL | iex` runs in the user's own session: never call
  `exit`; return, and set `$global:LASTEXITCODE` where a caller needs a code.
- Keep the files ASCII only. Windows PowerShell 5.1 decodes downloaded and
  BOM-less files with a legacy code page.
- Never bypass or change the execution policy, and never use
  `-EncodedCommand`.
- Compute hashes with .NET `SHA256`: `Get-FileHash` cannot load in Windows
  PowerShell 5.1 started from PowerShell 7.
