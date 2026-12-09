# Test-only: runs a rendered get.ps1 in its own console for the Windows
# integration workflow, the way irm | iex runs it (a script block, no
# execution policy option), and writes its exit code to -ExitFile.
#
# The test release (v0.0.0) is not published, so its three files are served
# from -Artifacts, the CI build of this commit: on Windows by a global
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
# and got 404 for the unpublished release. The environment variables and the
# Invoke-WebRequest function are put back when get.ps1 ends.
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
# Bash expands $ and ` in BASH_ENV's value, so such a folder cannot hold the shim.
if ($Artifacts -match '[$`]') { throw "-Artifacts: move the files to a folder without `$ or `` in its path ($Artifacts)." }
if ($Artifacts.StartsWith('\\')) {
    Write-Host 'SSC test: WSL cannot translate a network path; for a WSL target, copy the files to a local folder.' -ForegroundColor Yellow
}
Write-Host "SSC test: files from $Artifacts" -ForegroundColor DarkGray

# A function of that name from before (a person's own) comes back afterwards.
$savedFunction = Get-Command -Name Invoke-WebRequest -CommandType Function -ErrorAction SilentlyContinue
function global:Invoke-WebRequest {
    param([string]$Uri, [string]$OutFile, [switch]$UseBasicParsing, [int]$TimeoutSec)
    if ($Uri -match '/releases/download/v0\.0\.0/([^/]+)$') {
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
    '    https://github.com/Hype-Cloud/sexy-shell-config/releases/download/v0.0.0/*)'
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
foreach ($name in 'SSC_TEST_ARTIFACTS', 'BASH_ENV', 'WSLENV') { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }
$env:SSC_TEST_ARTIFACTS = $Artifacts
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
    if ($savedFunction) { Set-Item -Path 'Function:global:Invoke-WebRequest' -Value $savedFunction.ScriptBlock }
    else { Remove-Item -Path 'Function:global:Invoke-WebRequest' -ErrorAction SilentlyContinue }
    Set-Content -LiteralPath $ExitFile -Value $code -Encoding ascii
}
