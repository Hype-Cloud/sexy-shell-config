# Test-only (#110): what a multiline paste does in an interactive PowerShell 7
# with PSReadLine, in a real Windows console. The console driver writes the
# whole pasted text into the console input at once, as Windows Terminal does
# through ConPTY, then Enter. Each variant prints its screen and whether the
# second line ran on its own (a new prompt before it) or stayed in the same
# input buffer (PSReadLine's continuation prompt '>> ').
#
#   pwsh -File tests/windows/Test-Paste.ps1
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'This test runs only on GitHub-hosted CI runners.' }
Import-Module (Join-Path $PSScriptRoot 'ConsoleDriver.psm1') -Force
$pwsh = (Get-Command pwsh -CommandType Application | Select-Object -First 1).Source
$failures = [Collections.Generic.List[string]]::new()

# The pasted text: two complete statements, a blank line between them, and a
# here-string. The concatenation keeps the echoed input from matching the
# output lines it looks for.
$paste = "Write-Output ('P' + '1')`r`rWrite-Output ('P' + '2')`r`$h = @'`rinside`r'@`rWrite-Output (`$h + '3')"

function Invoke-PasteVariant([string]$Name, [string]$Setup) {
    Write-Host "`n=== $Name" -ForegroundColor Magenta
    $command = "function prompt { 'READY> ' }; Set-PSReadLineOption -PredictionSource None; $Setup"
    $result = Invoke-ConsoleSession -FilePath $pwsh -ArgumentList @('-NoLogo', '-NoProfile', '-NoExit', '-Command', "`"$command`"") -Steps @(
        @{ Expect = '(?m)^READY>$'; Send = $paste }
        @{ Expect = '(?m)^inside3\s*$'; Send = 'exit' }
    ) -TimeoutMinutes 5 -StepTimeoutMinutes 2 -IdleMinutes 2
    $lines = @($result.Text -split "`n" | Where-Object { $_.Trim() })
    $lines | ForEach-Object { Write-Host "  | $_" }
    $prompts = @($lines | Where-Object { $_ -match '^READY> ' }).Count
    $continued = @($lines | Where-Object { $_ -match '^>> ' }).Count
    Write-Host "prompts: $prompts, continuation lines: $continued, PSReadLine $((Get-Module PSReadLine -ListAvailable | Select-Object -First 1).Version)"
    return [pscustomobject]@{ Prompts = $prompts; Continued = $continued; Text = $result.Text }
}

$stock = Invoke-PasteVariant 'stock pwsh + PSReadLine, no SSC' ''
# Candidate (#110): Enter adds a line instead of running while more input
# is already waiting, so a pasted block stays one editable input.
$handler = 'Set-PSReadLineKeyHandler -Key Enter -ScriptBlock { if ([Console]::KeyAvailable) { [Microsoft.PowerShell.PSConsoleReadLine]::AddLine() } else { [Microsoft.PowerShell.PSConsoleReadLine]::AcceptLine() } }'
$candidate = Invoke-PasteVariant 'Enter adds a line while input is waiting' $handler

Write-Host "`nstock: each line ran on its own: $($stock.Prompts -gt 2); candidate: one input buffer: $($candidate.Prompts -le 2 -and $candidate.Continued -ge 4)"
if ($candidate.Text -notmatch '(?m)^P1\s*$' -or $candidate.Text -notmatch '(?m)^P2\s*$') { $failures.Add('candidate: the pasted block did not run after Enter') }
if ($failures.Count) { $failures | ForEach-Object { Write-Host "FAIL $_" -ForegroundColor Red }; exit 1 }
