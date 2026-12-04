# Issue #7 proof of concept: what the one-command entry point would detect in
# Windows PowerShell 5.1 and PowerShell 7 (on Windows, macOS or Linux). It
# only prints and reads; it downloads, installs and changes nothing.
# Works when run as a file and when piped to Invoke-Expression: no exit, and
# everything inside a script block, so no variable is left in the session.
& {
    $repository = 'Hype-Cloud/sexy-shell-config'
    $base = "https://github.com/$repository/releases/latest/download"
    $shell = "PowerShell $($PSVersionTable.PSVersion) ($($PSVersionTable.PSEdition))"
    $onWindows = $PSVersionTable.PSEdition -eq 'Desktop' -or $IsWindows

    if (-not $onWindows) {
        $installer = "$base/get.sh"
        $os = if ($IsMacOS) { 'macOS' } else { 'Linux' }
        $native = (uname -m)
        $status = 'use the Bash command: SSC configures Zsh, not PowerShell'
    } else {
        $installer = "$base/get.ps1"
        $os = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).Caption
        if (-not $os) { $os = "Windows $([Environment]::OSVersion.Version)" }
        # The machine's own architecture, also when this PowerShell runs as a
        # 32-bit process (PROCESSOR_ARCHITEW6432) or under x64 emulation on
        # ARM64, where the process environment says AMD64 but the registry
        # keeps the native value.
        $key = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
        $native = (Get-ItemProperty -Path $key -Name PROCESSOR_ARCHITECTURE -ErrorAction SilentlyContinue).PROCESSOR_ARCHITECTURE
        if (-not $native) { $native = $env:PROCESSOR_ARCHITEW6432 }
        if (-not $native) { $native = $env:PROCESSOR_ARCHITECTURE }
        $status = switch ($native) {
            'AMD64' { 'supported (through WSL2)' }
            'ARM64' { 'not yet supported: Windows on ARM (issue #6 follow-up)' }
            default { "unsupported architecture: $native" }
        }
    }
    $process = if ([Environment]::Is64BitProcess) { '64-bit' } else { '32-bit' }

    Write-Host "Shell:         $shell, $process process"
    Write-Host "System:        $os"
    Write-Host "Architecture:  $env:PROCESSOR_ARCHITECTURE (native $native)"
    Write-Host "Installer:     $installer"
    Write-Host "Support:       $status"
    Write-Host 'Nothing was installed or changed.'
}
