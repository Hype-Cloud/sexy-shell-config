# Test-only (#110): what a multiline paste does in an interactive PowerShell 7
# with PSReadLine, in a real Windows console. The console driver writes the
# whole pasted text into the console input at once, as Windows Terminal does
# through ConPTY, then Enter. Each variant prints its screen and whether the
# lines ran one by one (a new prompt before each) or stayed one input
# (PSReadLine's continuation prompt '>> ').
#
#   1. stock pwsh + PSReadLine, without SSC: for the record (upstream
#      behavior, PowerShell/PSReadLine#1471);
#   2. SSC's Enter (Invoke-SscEnter from config/powershell/profile.ps1, as
#      the profile binds it): the block must stay one input and run once.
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

function Invoke-PasteVariant([string]$Name, [string]$Setup, [string]$Ready = '(?m)^READY>$') {
    Write-Host "`n=== $Name" -ForegroundColor Magenta
    $command = "function prompt { 'READY> ' }; Set-PSReadLineOption -PredictionSource None; $Setup"
    $result = Invoke-ConsoleSession -FilePath $pwsh -ArgumentList @('-NoLogo', '-NoProfile', '-NoExit', '-Command', "`"$command`"") -Steps @(
        @{ Expect = $Ready; Send = $paste }
        @{ Expect = '(?m)^inside3\s*$'; Send = 'exit' }
    ) -TimeoutMinutes 5 -StepTimeoutMinutes 2 -IdleMinutes 2
    $lines = @($result.Text -split "`n" | Where-Object { $_.Trim() })
    $lines | ForEach-Object { Write-Host "  | $_" }
    $prompts = @($lines | Where-Object { $_ -match '^READY> ' }).Count
    $continued = @($lines | Where-Object { $_ -match '^>>' }).Count
    Write-Host "prompts: $prompts, continuation lines: $continued, PSReadLine $((Get-Module PSReadLine -ListAvailable | Select-Object -First 1).Version)"
    return [pscustomobject]@{ Prompts = $prompts; Continued = $continued; Text = $result.Text }
}

$stock = Invoke-PasteVariant 'stock pwsh + PSReadLine, no SSC' ''
Write-Host "stock: each line ran on its own: $($stock.Prompts -gt 2)"

# SSC's own functions, unchanged, in a file the console session loads.
$profilePath = Join-Path $PSScriptRoot '../../config/powershell/profile.ps1'
$ast = [Management.Automation.Language.Parser]::ParseFile($profilePath, [ref]$null, [ref]$null)
$wanted = 'global:Test-SscKeysWaiting', 'global:Invoke-SscEnter', 'global:Set-SscPasteEnter'
$functions = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $wanted -contains $node.Name }, $true))
if ($functions.Count -ne 3) { throw "Expected SSC's three paste functions in profile.ps1, found $($functions.Count)." }
$file = Join-Path $env:RUNNER_TEMP 'ssc-paste.ps1'
Set-Content -LiteralPath $file -Encoding utf8 -Value (@($functions | ForEach-Object { $_.Extent.Text }) + @(
    # As the profile does at the first idle moment; how long it takes (#72).
    '$SscData = $env:TEMP; $t = [Diagnostics.Stopwatch]::StartNew(); $null = Set-SscPasteEnter; Write-Host (''bind-ms '' + $t.Elapsed.TotalMilliseconds.ToString(''0.0''))'))
$ssc = Invoke-PasteVariant "SSC's Enter" ". '$($file.Replace("'", "''"))'"

# As the profile binds it: in its one-shot PowerShell.OnIdle action, after
# the prompt is shown. The action writes BOUND, and only then is the text pasted.
$idle = ". '$($file.Replace("'", "''"))'; Set-PSReadLineKeyHandler -Chord Enter -Function AcceptLine; " +
    '$null = Register-EngineEvent -SourceIdentifier PowerShell.OnIdle -MaxTriggerCount 1 -Action { $null = Set-SscPasteEnter; [Console]::Write(''BOUND'') }'
$atIdle = Invoke-PasteVariant "SSC's Enter, bound at the first idle moment" $idle '(?m)^READY> BOUND$'

foreach ($variant in @(@('SSC', $ssc), @('SSC at idle', $atIdle))) {
    $name, $run = $variant
    if ($run.Prompts -gt 2 -or $run.Continued -lt 4) { $failures.Add("${name}: the pasted block did not stay one input") }
    foreach ($line in 'P1', 'P2', 'inside3') {
        if ($run.Text -notmatch "(?m)^$line\s*$") { $failures.Add("${name}: the pasted block did not print $line after Enter") }
    }
}
if ($failures.Count) { $failures | ForEach-Object { Write-Host "FAIL $_" -ForegroundColor Red }; throw "$($failures.Count) paste check(s) failed" }
Write-Host 'PASS SSC keeps a pasted block as one input and runs it once' -ForegroundColor Green
