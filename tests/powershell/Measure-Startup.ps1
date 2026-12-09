# How long SSC's PowerShell 7 profile takes to load, to pick and format a
# startup tip, to show the whole startup screen (overview, tip, update
# notice) and to draw the first prompt, and the whole new pwsh until then
# (#72, #94): the median and the slowest of several runs, each in a new pwsh
# with a scratch HOME. The first run is the cold one (a new process, as all
# are, right after the files were copied). With -Baseline, an older
# profile.ps1 is measured the same way, for comparison. It prints the times
# fails on invalid/timed-out samples. These are noninteractive component
# measurements, not Windows Terminal launch latency or actual input readiness; on macOS and Linux,
# tests/measure_startup.py times a real terminal session too.
#
#   pwsh -NoProfile -File tests/powershell/Measure-Startup.ps1 [-Baseline old-profile.ps1]
param([string]$Baseline, [ValidateRange(1, 1000)][int]$Runs = 10)
$ErrorActionPreference = 'Stop'
$pwsh = (Get-Process -Id $PID).Path
$source = Join-Path $PSScriptRoot '../../config/powershell'

function Get-StartupStatistics([double[]]$Values) {
    if (-not $Values.Count) { throw 'No completed startup samples.' }
    $sorted = @($Values | Sort-Object)
    $middle = [int][Math]::Floor($sorted.Count / 2)
    $median = if ($sorted.Count % 2) { $sorted[$middle] } else { ($sorted[$middle - 1] + $sorted[$middle]) / 2 }
    [pscustomobject]@{ Median = $median; P95 = $sorted[[int][Math]::Ceiling(.95 * $sorted.Count) - 1]; Slowest = $sorted[-1]; Cold = $Values[0] }
}

function Measure-Profile([string]$File) {
    $base = Join-Path ([IO.Path]::GetTempPath()) ('ssc-time-' + [guid]::NewGuid())
    $folder = Join-Path $base 'profile'
    New-Item -ItemType Directory -Force -Path $folder, (Join-Path $base 'home') | Out-Null
    Copy-Item -LiteralPath $File -Destination (Join-Path $folder 'profile.ps1')
    Copy-Item -LiteralPath (Join-Path $source 'ssc.omp.json') -Destination $folder
    $script = @'
$watch = [Diagnostics.Stopwatch]::StartNew()
. $env:SSC_TIME_PROFILE
$load = $watch.Elapsed.TotalMilliseconds
$watch.Restart()
if (Get-Command -Name Show-SscStartupTip -ErrorAction Ignore) { $null = @(Show-SscStartupTip) }
$tip = $watch.Elapsed.TotalMilliseconds
$watch.Restart()
if (Get-Command -Name Show-SscStartup -ErrorAction Ignore) { $null = @(Show-SscStartup *>&1) }
$screen = $watch.Elapsed.TotalMilliseconds
$watch.Restart()
$null = prompt
[string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0:F1} {1:F1} {2:F1} {3:F1}', $load, $tip, $screen, $watch.Elapsed.TotalMilliseconds)
'@
    $saved = @{}
    $variables = @{
        HOME = Join-Path $base 'home'; XDG_DATA_HOME = Join-Path $base 'data'; LOCALAPPDATA = Join-Path $base 'local'
        SSC_TIME_PROFILE = Join-Path $folder 'profile.ps1'
    }
    foreach ($name in $variables.Keys) {
        $saved[$name] = [Environment]::GetEnvironmentVariable($name)
        [Environment]::SetEnvironmentVariable($name, $variables[$name])
    }
    try {
        $samples = @(foreach ($i in 1..$Runs) {
            $whole = [Diagnostics.Stopwatch]::StartNew()
            $start = [Diagnostics.ProcessStartInfo]::new($pwsh)
            $start.UseShellExecute = $false
            $start.RedirectStandardOutput = $true
            $start.RedirectStandardError = $true
            foreach ($argument in @('-NoProfile', '-NonInteractive', '-Command', $script)) { $start.ArgumentList.Add($argument) }
            $process = [Diagnostics.Process]::new()
            $process.StartInfo = $start
            try {
                [void]$process.Start()
                $output = $process.StandardOutput.ReadToEndAsync()
                $errors = $process.StandardError.ReadToEndAsync()
                if (-not $process.WaitForExit(30000)) {
                    $process.Kill($true)
                    $process.WaitForExit()
                    throw "Startup sample $i timed out after 30 seconds."
                }
                $line = $output.GetAwaiter().GetResult().Trim()
                $errorText = $errors.GetAwaiter().GetResult()
                if ($process.ExitCode -ne 0 -or $errorText -or $line -notmatch '^([0-9]+(?:[.][0-9]+)?[ ]){3}[0-9]+(?:[.][0-9]+)?$') {
                    throw "Startup sample $i failed or returned invalid measurements."
                }
            } finally { $process.Dispose() }
            "$line $($whole.Elapsed.TotalMilliseconds.ToString('F1', [Globalization.CultureInfo]::InvariantCulture))"
        })
    } finally {
        foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
        Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction Ignore
    }
    $result = [ordered]@{}
    foreach ($column in 0..4) {
        $values = @($samples | ForEach-Object { [double]::Parse((($_ -split ' ')[$column]), [Globalization.CultureInfo]::InvariantCulture) })
        $result["$column"] = Get-StartupStatistics $values
    }
    $result
}

function Show-Times([string]$Name, $Times) {
    $labels = 'load', 'startup tip', 'startup screen', 'prompt function', 'new pwsh through components'
    foreach ($column in 0..4) {
        '{0,-13} {1,-26} median {2,6:F0} ms  slowest {3,6:F0} ms  cold {4,6:F0} ms (n={5}) p95 {6,6:F0} ms' -f $Name, $labels[$column], $Times["$column"].Median, $Times["$column"].Slowest, $Times["$column"].Cold, $Runs, $Times["$column"].P95
        $Name = ''
    }
}

Show-Times 'This profile:' (Measure-Profile (Join-Path $source 'profile.ps1'))
if ($Baseline -and (Test-Path -LiteralPath $Baseline)) {
    Show-Times 'Baseline:' (Measure-Profile $Baseline)
}
