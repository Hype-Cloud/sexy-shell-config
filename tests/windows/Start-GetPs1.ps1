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

function global:Invoke-WebRequest {
    param([string]$Uri, [string]$OutFile, [switch]$UseBasicParsing, [int]$TimeoutSec)
    if ($Uri -match '/releases/download/v0\.0\.0/([^/]+)$') {
        Write-Host "SSC test: serving $($Matches[1]) from the CI build" -ForegroundColor DarkGray
        Copy-Item -LiteralPath (Join-Path $Artifacts $Matches[1]) -Destination $OutFile
        return
    }
    Microsoft.PowerShell.Utility\Invoke-WebRequest @PSBoundParameters
}

$shim = Join-Path $Artifacts 'ssc-test-env.sh'
[IO.File]::WriteAllText($shim, (@(
    'curl() {'
    '  local url=${!#} out='''' prev='''' arg'
    '  for arg; do case $prev in -o|--output) out=$arg ;; esac; prev=$arg; done'
    '  case $url in'
    '    https://github.com/Hype-Cloud/sexy-shell-config/releases/download/v0.0.0/*)'
    '      echo "SSC test: serving ${url##*/} from the CI build" >&2'
    '      cp -- "$SSC_TEST_ARTIFACTS/${url##*/}" "$out" ;;'
    '    *) command curl "$@" ;;'
    '  esac'
    '}'
) -join "`n") + "`n")
$env:SSC_TEST_ARTIFACTS = $Artifacts
$env:BASH_ENV = $shim
$env:WSLENV = 'SSC_TEST_ARTIFACTS/p:BASH_ENV/p'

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
    Set-Content -LiteralPath $ExitFile -Value $code -Encoding ascii
}
