# Test-only: runs a rendered get.ps1 in its own console for the Windows
# integration workflow, the way irm | iex runs it (a script block, no
# execution policy option), and writes its exit code to -ExitFile.
#
# The test release (v0.0.0, or an internal build such as v1.2.0-beta.3,
# #108) is not published, so its files are served from -Artifacts, the CI
# build: only the URLs of the version that -Artifacts' get.ps1 names, and
# only the files that SHA256SUMS lists, on Windows by an
# Invoke-WebRequest function (found before the cmdlet), inside WSL by a curl
# function loaded through BASH_ENV, which WSL passes in via WSLENV. Every
# other URL goes to the network, and get.ps1 and get.sh still check the
# SHA-256 of what they receive. get.ps1 itself is not changed.
#
# Paths may be relative and may hold spaces, apostrophes or non-ASCII
# letters (#108): each is made absolute against PowerShell's current
# location first. .NET and WSL resolve a relative path against the process
# directory instead, which PowerShell does not change with Set-Location; a
# relative shim path then pointed WSL nowhere, so curl went to the network
# and got 404 for the unpublished release. The environment variables are put
# back when get.ps1 ends, and the Invoke-WebRequest function ends with this script.
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$GetPs1,
    [Parameter(Mandatory)] [string]$Artifacts,
    [Parameter(Mandatory)] [string]$ExitFile,
    [string]$Distribution,
    [switch]$PowerShell,
    [switch]$Restore,
    [switch]$WithTools
)
$ErrorActionPreference = 'Stop'
# On CI, a wide console so that ConsoleDriver.psm1 reads each line whole and
# every line stays in the buffer. Not by hand in Windows Terminal: a buffer
# wider than the window wraps lines differently from the window, and typed
# answers then appear on other lines.
if ($env:GITHUB_ACTIONS -eq 'true') {
    try { $Host.UI.RawUI.BufferSize = New-Object Management.Automation.Host.Size 220, 32000 } catch { }
}

# A path made absolute against PowerShell's location; wildcards ([ ]) are
# not expanded, and the file need not exist yet.
function Resolve-TestPath([string]$Path) {
    return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
}
$GetPs1 = Resolve-TestPath $GetPs1
$Artifacts = (Resolve-TestPath $Artifacts).TrimEnd('\', '/')
$ExitFile = Resolve-TestPath $ExitFile
if (-not (Test-Path -LiteralPath $Artifacts -PathType Container)) { throw "-Artifacts: no folder $Artifacts" }
if (-not (Test-Path -LiteralPath $GetPs1 -PathType Leaf)) { throw "-GetPs1: no file $GetPs1" }
foreach ($file in 'get.ps1', 'get.sh', 'SHA256SUMS') {
    if (-not (Test-Path -LiteralPath (Join-Path $Artifacts $file) -PathType Leaf)) { throw "-Artifacts: $file is not in $Artifacts" }
}
# The build's version, from its rendered get.ps1, and its archive.
$pinned = [regex]::Match([IO.File]::ReadAllText((Join-Path $Artifacts 'get.ps1')), "(?m)^    \`$version = '(v[0-9]+\.[0-9]+\.[0-9]+(-(beta|rc)\.[0-9]+)?)'\r?$")
if (-not $pinned.Success) { throw "-Artifacts: get.ps1 names no SSC version" }
$version = $pinned.Groups[1].Value
$listed = @(Get-Content -LiteralPath (Join-Path $Artifacts 'SHA256SUMS') | ForEach-Object { ($_ -split '\s+', 2)[1] } | Where-Object { $_ -in "ssc-$version.tar.gz", 'get.sh', 'get.ps1' })
if ($listed.Count -ne 3 -or -not (Test-Path -LiteralPath (Join-Path $Artifacts "ssc-$version.tar.gz") -PathType Leaf)) {
    throw "-Artifacts: ssc-$version.tar.gz, get.sh and get.ps1 must be in $Artifacts and in its SHA256SUMS"
}
# Bash expands $ and ` in BASH_ENV's value, so such a folder cannot hold the shim.
if ($Artifacts -match '[$`]') { throw "-Artifacts: move the files to a folder without `$ or `` in its path ($Artifacts)." }
if ($Artifacts.StartsWith('\\')) {
    Write-Host 'SSC test: WSL cannot translate a network path; for a WSL target, copy the files to a local folder.' -ForegroundColor Yellow
}
Write-Host "SSC test: $version files from $Artifacts" -ForegroundColor DarkGray

# In this script's scope: get.ps1 runs in a child scope and finds it before
# the cmdlet, and it ends with this script, so the session keeps no override
# (and a function of that name a person has keeps working afterwards).
function Invoke-WebRequest {
    param([string]$Uri, [string]$OutFile, [switch]$UseBasicParsing, [int]$TimeoutSec)
    # The version comes from the environment: get.ps1 has its own $version.
    $served = [regex]::Escape($env:SSC_TEST_VERSION)
    if ($Uri -match "/releases/download/$served/(ssc-$served\.tar\.gz|get\.sh|get\.ps1)$") {
        Write-Host "SSC test: serving $($Matches[1]) from the CI build" -ForegroundColor DarkGray
        Copy-Item -LiteralPath (Join-Path $env:SSC_TEST_ARTIFACTS $Matches[1]) -Destination $OutFile
        return
    }
    Microsoft.PowerShell.Utility\Invoke-WebRequest @PSBoundParameters
}

$shim = Join-Path $Artifacts 'ssc-test-env.sh'
[IO.File]::WriteAllText($shim, (@(
    'curl() {'
    '  local url=${!#} out= prev= arg'
    '  for arg; do case $prev in -o|--output) out=$arg ;; esac; prev=$arg; done'
    '  case $url in'
    "    https://github.com/Hype-Cloud/sexy-shell-config/releases/download/$version/ssc-$version.tar.gz|https://github.com/Hype-Cloud/sexy-shell-config/releases/download/$version/get.sh|https://github.com/Hype-Cloud/sexy-shell-config/releases/download/$version/get.ps1)"
    '      if [ ! -f "$SSC_TEST_ARTIFACTS/${url##*/}" ]; then'
    '        echo "SSC test: ${url##*/} is not in $SSC_TEST_ARTIFACTS" >&2; return 22'
    '      fi'
    '      echo "SSC test: serving ${url##*/} from the CI build" >&2'
    '      cp -- "$SSC_TEST_ARTIFACTS/${url##*/}" "$out" ;;'
    '    *) command curl "$@" ;;'
    '  esac'
    '}'
) -join "`n") + "`n")
$saved = @{}
foreach ($name in 'SSC_TEST_ARTIFACTS', 'SSC_TEST_VERSION', 'BASH_ENV', 'WSLENV') { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }
$env:SSC_TEST_ARTIFACTS = $Artifacts
$env:SSC_TEST_VERSION = $version
$env:BASH_ENV = $shim
# Added to what WSLENV already passes, which stays.
$env:WSLENV = if ($saved.WSLENV) { "$($saved.WSLENV):SSC_TEST_ARTIFACTS/p:BASH_ENV/p" } else { 'SSC_TEST_ARTIFACTS/p:BASH_ENV/p' }

$code = 99
try {
    $block = [scriptblock]::Create((Get-Content -Raw -LiteralPath $GetPs1))
    $global:LASTEXITCODE = 0
    $options = @{}
    if ($Distribution) { $options.Distribution = $Distribution }
    if ($Restore) { $options.Restore = $true }
    if ($PowerShell) { $options.PowerShell = $true }
    if ($WithTools) { $options.WithTools = $true }
    & $block @options
    $code = $LASTEXITCODE
} catch {
    Write-Host "get.ps1 threw: $_" -ForegroundColor Red
    $code = 98
} finally {
    foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    Set-Content -LiteralPath $ExitFile -Value $code -Encoding ascii
}
