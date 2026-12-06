# Proof of concept for issue #7 on Windows: the universal command, exactly as
# a user would paste it, in Windows PowerShell 5.1, PowerShell 7 and cmd.exe.
# run.py --serve serves this folder on 127.0.0.1, so nothing leaves the
# machine, and only detect.* and ask.* run; they install nothing.
#
# PowerShell reads the lines on standard input with -Command -, one command
# per line as if typed, and Read-Host takes the answer from the next line.
# Not covered here (needs a real console): PSReadLine pasting and Ctrl+C.
#
#   pwsh -File run-windows.ps1     (needs python on PATH for the server)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$base = 'http://127.0.0.1:8765'
$template = @'
${1+'}; irm BASE/NAME.ps1 | iex #'}; bash -c "$(curl -fsSL BASE/NAME.sh)"
'@
$unexpected = New-Object Collections.Generic.List[string]

function Get-Line([string]$Name) { return $template.Trim().Replace('BASE', $base).Replace('NAME', $Name) }

function Invoke-Shell([string]$File, [string]$Arguments, [string]$StdIn) {
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $File
    $info.Arguments = $Arguments
    $info.UseShellExecute = $false
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $process = [Diagnostics.Process]::Start($info)
    $out = $process.StandardOutput.ReadToEndAsync()
    $err = $process.StandardError.ReadToEndAsync()
    $process.StandardInput.Write($StdIn)
    $process.StandardInput.Close()
    if (-not $process.WaitForExit(90000)) { $process.Kill(); return 'TIMEOUT' }
    return ($out.Result + $err.Result)
}

function Check([string]$Label, [bool]$Ok) {
    if (-not $Ok) { $unexpected.Add($Label) }
}

$server = Start-Process -FilePath python -ArgumentList @("`"$here\run.py`"", '--serve') -PassThru -WindowStyle Hidden
try {
    foreach ($try in 1..30) {
        try { Invoke-WebRequest "$base/detect.ps1" -UseBasicParsing -TimeoutSec 2 | Out-Null; break }
        catch { Start-Sleep -Milliseconds 500 }
    }
    Write-Host "Command under test:`n`n    $($template.Trim())`n"
    $bash = Get-Command bash -CommandType Application -ErrorAction Ignore | Select-Object -First 1
    Write-Host "bash on PATH: $(if ($bash) { $bash.Source } else { 'none' })"
    Write-Host "Windows: $([Environment]::OSVersion.VersionString), $env:PROCESSOR_ARCHITECTURE`n"

    $shells = [ordered]@{
        'powershell 5.1' = @('powershell.exe', '')
        'powershell 5.1 strict' = @('powershell.exe', 'Set-StrictMode -Version Latest')
        'pwsh 7' = @('pwsh.exe', '')
    }
    $cases = [ordered]@{
        'detect' = @('detect', $null)
        'ask-yes' = @('ask', 'y')
        'ask-no' = @('ask', 'n')
        'ask-eof' = @('ask', '')
        'missing' = @('missing', $null)
        'cut' = @('cut/ask', $null)
    }
    foreach ($shell in $shells.Keys) {
        $file, $before = $shells[$shell]
        foreach ($case in $cases.Keys) {
            $name, $answer = $cases[$case]
            $lines = @()
            if ($before) { $lines += $before }
            $lines += Get-Line $name
            if ($case -eq 'ask-eof') {
                $stdin = ($lines -join "`n") + "`n"  # the stream ends at the question
            } else {
                if ($null -ne $answer) { $lines += $answer }
                $lines += '"status=$?"', '"ALIVE-" + (6*7)'
                $stdin = ($lines -join "`n") + "`n"
            }
            $text = Invoke-Shell $file '-NoLogo -NoProfile -Command -' $stdin
            $status = if ($text -match 'status=(\w+)') { $Matches[1] } else { '?' }
            $alive = $text -match 'ALIVE-42'
            Write-Host "## $shell / $case`: status=$status shell-alive=$alive"
            ($text -split "`r?`n") | Where-Object { $_.Trim() } | ForEach-Object { Write-Host "    $_" }
            Write-Host ''
            Check "$shell / $case`: the Bash half never runs" ($text -notmatch 'get\.sh' -and $text -notmatch 'curl: \(')
            if ($case -ne 'ask-eof') { Check "$shell / $case`: the window stays open" $alive }
            switch ($case) {
                'detect' { Check "$shell / detect: get.ps1 is chosen" ($text -match 'installer:\s+\S+get\.ps1') }
                'ask-yes' { Check "$shell / ask-yes: answered yes, True" ($text -match 'answered yes' -and $status -eq 'True') }
                'ask-no' { Check "$shell / ask-no: False" ($status -eq 'False') }
                'missing' { Check "$shell / missing: False" ($status -eq 'False') }
                'cut' { Check "$shell / cut: nothing ran" ($text -notmatch 'Continue\?' -and $status -eq 'False') }
            }
        }
    }

    # cmd.exe: the same line in a batch file, which cmd parses like a typed line.
    $batch = Join-Path ([IO.Path]::GetTempPath()) "ssc-universal-$PID.cmd"
    Set-Content -LiteralPath $batch -Encoding Ascii -Value @('@echo off', (Get-Line 'detect'), 'echo status=%errorlevel%')
    $text = Invoke-Shell 'cmd.exe' "/d /c `"$batch`"" ''
    Remove-Item -LiteralPath $batch -ErrorAction Ignore
    Write-Host '## cmd.exe / detect'
    ($text -split "`r?`n") | Where-Object { $_.Trim() } | ForEach-Object { Write-Host "    $_" }
    Check 'cmd.exe: nothing runs' ($text -notmatch 'SSC universal command PoC' -and $text -notmatch 'installer:')
} finally {
    Stop-Process -Id $server.Id -ErrorAction Ignore
}

if ($unexpected.Count) {
    Write-Host "`nUnexpected:" -ForegroundColor Red
    $unexpected | ForEach-Object { Write-Host "  - $_" }
    throw "$($unexpected.Count) unexpected result(s)."
}
Write-Host "`nAll expected results." -ForegroundColor Green
