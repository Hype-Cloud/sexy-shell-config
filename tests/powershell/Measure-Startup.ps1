# How long SSC's PowerShell 7 profile takes to load, to pick and format a
# startup tip, to show the whole startup screen (overview, tip, update
# notice) and to draw the first prompt, and the whole new pwsh until then
# (#72, #94): the median and the slowest of several runs, each in a new pwsh
# with a scratch HOME. The first sample uses the new scratch configuration;
# every sample starts a new process. This does not reset OS/runtime caches. With -Baseline, an older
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

function Add-ProfilePhaseTiming([string]$Text) {
    # Instrument a scratch copy only. Top-level statements stay in their
    # original scope; canonical profile and user configuration are unchanged.
    $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseInput($Text, [ref]$null, [ref]$errors)
    if ($errors) { throw 'Cannot attribute an invalid profile.' }
    $parts = [Collections.Generic.List[string]]::new()
    $parts.Add('$global:SscProfilePhaseTicks = @{}')
    foreach ($statement in $ast.EndBlock.Statements) {
        $code = $statement.Extent.Text
        $label = if ($statement -is [Management.Automation.Language.FunctionDefinitionAst]) { 'function definitions' }
            elseif ($code -match "Get-SscTool 'oh-my-posh'") { 'Oh My Posh initialization' }
            elseif ($code -match "Get-SscTool 'zoxide'") { 'zoxide initialization' }
            elseif ($code -match 'Import-Module PSFzf') { 'PSFzf integration' }
            elseif ($code -match 'Terminal-Icons|global:SscEza') { 'file listing integration' }
            elseif ($code -match 'SscLocal|profile[.]local[.]ps1') { 'local override handling' }
            elseif ($code -match '^foreach.*Ssc(Name|Owned)' -or $code -match 'SscTaken|SscSavedPreference') { 'shortcut registration' }
            elseif ($code -match '^if.*Get-Module -Name PSReadLine') { 'PSReadLine configuration' }
            elseif ($code -match 'Show-SscStartup') { 'startup display gate' }
            else {
                # Each remaining statement separately, so the largest one is
                # visible: its line and the start of its text, quote-free.
                $head = (($code -split "`n")[0] -replace '[^A-Za-z0-9 $._:=+-]', '').Trim()
                'other L{0}: {1}' -f $statement.Extent.StartLineNumber, $head.Substring(0, [Math]::Min(36, $head.Length))
            }
        $parts.Add('$sscPhaseWatch = [Diagnostics.Stopwatch]::StartNew()')
        $parts.Add($code)
        $parts.Add("`$global:SscProfilePhaseTicks['$label'] += `$sscPhaseWatch.Elapsed.TotalMilliseconds")
    }
    return $parts -join "`n"
}

function Measure-Profile([string]$File, [switch]$Bare, [switch]$Phases) {
    $base = Join-Path ([IO.Path]::GetTempPath()) ('ssc-time-' + [guid]::NewGuid())
    $folder = Join-Path $base 'profile'
    New-Item -ItemType Directory -Force -Path $folder, (Join-Path $base 'home') | Out-Null
    if (-not $Bare) {
        if ($Phases) { [IO.File]::WriteAllText((Join-Path $folder 'profile.ps1'), (Add-ProfilePhaseTiming ([IO.File]::ReadAllText($File)))) }
        else { Copy-Item -LiteralPath $File -Destination (Join-Path $folder 'profile.ps1') }
    }
    $phaseSamples = [Collections.Generic.List[object]]::new()
    Copy-Item -LiteralPath (Join-Path $source 'ssc.omp.json') -Destination $folder
    $script = @'
$watch = [Diagnostics.Stopwatch]::StartNew()
. $env:SSC_TIME_PROFILE
$load = $watch.Elapsed.TotalMilliseconds
if ($env:SSC_TIME_PHASES) { [IO.File]::WriteAllText($env:SSC_TIME_PHASES, ($global:SscProfilePhaseTicks | ConvertTo-Json -Compress)) }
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
    if ($Bare) { $script = 'Write-Output "0 0 0 0"' }
    $saved = @{}
    $variables = @{
        HOME = Join-Path $base 'home'; XDG_DATA_HOME = Join-Path $base 'data'; LOCALAPPDATA = Join-Path $base 'local'
        SSC_TIME_PROFILE = Join-Path $folder 'profile.ps1'; SSC_TIME_PHASES = $(if ($Phases) { Join-Path $base 'phases.json' } else { $null })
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
                    [void]$process.WaitForExit(1500)
                    throw "Startup sample $i timed out after 30 seconds."
                }
                if (-not [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($output, $errors), 1000)) { throw "Startup sample $i output pipes did not close." }
                $line = $output.GetAwaiter().GetResult().Trim()
                $errorText = $errors.GetAwaiter().GetResult()
                if ($process.ExitCode -ne 0 -or $errorText -or $line -notmatch '^([0-9]+(?:[.][0-9]+)?[ ]){3}[0-9]+(?:[.][0-9]+)?$') {
                    throw "Startup sample $i failed or returned invalid measurements."
                }
            } finally { $process.Dispose() }
            if ($Phases) { $phaseSamples.Add((ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($variables.SSC_TIME_PHASES)))) }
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
    if ($Phases) { $result['Phases'] = $phaseSamples.ToArray() }
    $result
}

function Show-Times([string]$Name, $Times) {
    $labels = 'load', 'startup tip', 'startup screen', 'prompt function', 'new pwsh through components'
    foreach ($column in 0..4) {
        '{0,-13} {1,-26} median {2,6:F0} ms  slowest {3,6:F0} ms  first {4,6:F0} ms (n={5}) p95 {6,6:F0} ms' -f $Name, $labels[$column], $Times["$column"].Median, $Times["$column"].Slowest, $Times["$column"].Cold, $Runs, $Times["$column"].P95
        $Name = ''
    }
}

$engine = (Measure-Profile -Bare)['4']
'No-profile process: median {0:F0} ms, p95 {1:F0} ms, slowest {2:F0} ms, first {3:F0} ms (n={4}); noninteractive, not Terminal launch.' -f $engine.Median, $engine.P95, $engine.Slowest, $engine.Cold, $Runs
Show-Times 'This profile:' (Measure-Profile (Join-Path $source 'profile.ps1'))
if ($Baseline -and (Test-Path -LiteralPath $Baseline)) {
    Show-Times 'Baseline:' (Measure-Profile $Baseline)
}

# Attribution is a second diagnostic pass, separate from the unmodified
# timings above. Small statement-timer overhead is included; no speed claim.
$attribution = (Measure-Profile (Join-Path $source 'profile.ps1') -Phases)['Phases']
'Instrumented noninteractive profile attribution (separate pass; includes timer overhead):'
$labels = @($attribution | ForEach-Object { $_.PSObject.Properties.Name } | Sort-Object -Unique)
foreach ($label in $labels) {
    $values = @($attribution | ForEach-Object { if ($_.PSObject.Properties[$label]) { [double]$_.$label } else { 0.0 } })
    $stats = Get-StartupStatistics $values
    '  {0,-48} median {1,6:F0} ms, p95 {2,6:F0} ms, slowest {3,6:F0} ms (n={4})' -f $label, $stats.Median, $stats.P95, $stats.Slowest, $Runs
}

# Why SSC's shortcut check costs what it does (#72): for each shortcut name,
# a command lookup with module auto-loading (as the profile does), the same
# lookup without it, and the PATH scan of Test-SscOnPath, each timed in a
# new pwsh with this account's own module cache and PATH. Diagnostic only.
$names = @('ssc', 'tips', 'reload', 'status', 'logo', 'll', 'la', 'l', 'docs', 'o', 'sexy-shell-config', 'ec', 'gp', 'myip', 'admin')
$check = @'
$names = $env:SSC_TIME_NAMES -split ','
$watch = [Diagnostics.Stopwatch]::StartNew()
foreach ($name in $names) { $null = $ExecutionContext.InvokeCommand.GetCommand($name, 'Alias, Function, Filter, Cmdlet') }
$auto = $watch.Elapsed.TotalMilliseconds
$watch.Restart()
$PSModuleAutoLoadingPreference = 'None'
foreach ($name in $names) { $null = $ExecutionContext.InvokeCommand.GetCommand($name, 'Alias, Function, Filter, Cmdlet') }
$PSModuleAutoLoadingPreference = 'All'
$loaded = $watch.Elapsed.TotalMilliseconds
$watch.Restart()
$extensions = @('', '.ps1')
if ($IsWindows) { $extensions += @($env:PATHEXT -split ';' | Where-Object { $_ }) }
foreach ($name in $names) {
    foreach ($folder in ($env:PATH -split [IO.Path]::PathSeparator)) {
        if (-not $folder) { continue }
        foreach ($extension in $extensions) { $null = [IO.File]::Exists([IO.Path]::Combine($folder, $name + $extension)) }
    }
}
[string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0:F1} {1:F1} {2:F1}', $auto, $loaded, $watch.Elapsed.TotalMilliseconds)
'@
$env:SSC_TIME_NAMES = $names -join ','
$nameSamples = @(foreach ($i in 1..$Runs) { & $pwsh -NoProfile -NonInteractive -Command $check })
Remove-Item Env:SSC_TIME_NAMES
'Shortcut name checks, {0} names, new pwsh each (diagnostic):' -f $names.Count
foreach ($pair in @(@(0, 'lookup with module auto-loading'), @(1, 'lookup of loaded commands only'), @(2, 'PATH and PATHEXT scan'))) {
    $values = @($nameSamples | ForEach-Object { [double]::Parse((("$_".Trim() -split ' ')[$pair[0]]), [Globalization.CultureInfo]::InvariantCulture) })
    $stats = Get-StartupStatistics $values
    '  {0,-34} median {1,6:F0} ms, p95 {2,6:F0} ms (n={3})' -f $pair[1], $stats.Median, $stats.P95, $Runs
}
