# How long SSC's PowerShell 7 profile takes to load, and to pick and format a
# startup tip, as the median of several runs, each in a new pwsh with a
# scratch HOME (#94). With -Baseline, an older profile.ps1 is measured the
# same way, for comparison. It prints the times and fails on nothing.
#
#   pwsh -NoProfile -File tests/powershell/Measure-Startup.ps1 [-Baseline old-profile.ps1]
param([string]$Baseline, [int]$Runs = 9)
$ErrorActionPreference = 'Stop'
$pwsh = (Get-Process -Id $PID).Path
$source = Join-Path $PSScriptRoot '../../config/powershell'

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
[string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0:F1} {1:F1}', $load, $watch.Elapsed.TotalMilliseconds)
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
        $samples = @(foreach ($i in 1..$Runs) { "$(& $pwsh -NoProfile -NonInteractive -Command $script)".Trim() })
    } finally {
        foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
        Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction Ignore
    }
    $median = { param([double[]]$Values) $sorted = @($Values | Sort-Object); $sorted[[int][Math]::Floor($sorted.Count / 2)] }
    [pscustomobject]@{
        Load = & $median @($samples | ForEach-Object { [double]($_ -split ' ')[0] })
        Tip = & $median @($samples | ForEach-Object { [double]($_ -split ' ')[1] })
    }
}

$now = Measure-Profile (Join-Path $source 'profile.ps1')
'This profile: load {0:F0} ms, startup tip {1:F0} ms (median of {2})' -f $now.Load, $now.Tip, $Runs
if ($Baseline -and (Test-Path -LiteralPath $Baseline)) {
    $before = Measure-Profile $Baseline
    'Baseline:     load {0:F0} ms, startup tip {1:F0} ms (median of {2})' -f $before.Load, $before.Tip, $Runs
}
