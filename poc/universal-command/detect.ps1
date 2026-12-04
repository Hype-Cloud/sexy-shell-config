# SSC proof of concept for issue #7: the PowerShell half of the universal command.
# It only prints what it detects and which installer it would use.
# It installs, downloads and changes nothing. Works in Windows PowerShell 5.1.
# Run through `irm | iex`, so it must never call `exit`: that would close the
# user's window. A failure throws instead, which PowerShell shows in red.

& {
    $edition = $PSVersionTable.PSEdition
    $shell = "PowerShell $($PSVersionTable.PSVersion) ($edition)"
    $onWindows = ($edition -eq 'Desktop') -or $IsWindows
    $url = 'https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.ps1'

    # OSArchitecture reports the host even when PowerShell runs emulated.
    $arch = $null
    try { $arch = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString() } catch { }
    if (-not $arch) {
        $arch = $env:PROCESSOR_ARCHITEW6432
        if (-not $arch) { $arch = $env:PROCESSOR_ARCHITECTURE }
    }

    $problem = $null
    if ($onWindows) {
        $os = "Windows $([Environment]::OSVersion.Version)"
        if ($arch -eq 'Arm64') { $problem = 'SSC does not support Windows on ARM64 yet (#6)' }
        elseif ($arch -ne 'X64' -and $arch -ne 'AMD64') { $problem = "SSC does not support $arch Windows" }
    } else {
        $os = [System.Runtime.InteropServices.RuntimeInformation]::OSDescription
        $problem = 'this is PowerShell on macOS or Linux: run the same command in Bash or Zsh'
    }

    Write-Host 'SSC universal command PoC (nothing is installed)'
    Write-Host "  shell:        $shell"
    Write-Host "  system:       $os"
    Write-Host "  architecture: $arch"
    if ($problem) { throw "SSC installer: none: $problem" }
    Write-Host "  installer:    $url"
}
