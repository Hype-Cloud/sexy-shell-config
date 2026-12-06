# Research for issue #67 only: which optional command-line tools have an
# exact WinGet package with a native installer for x64 and ARM64. Read-only:
# winget show asks the source and installs nothing.
$ErrorActionPreference = 'Continue'
if (-not (Get-Command winget -ErrorAction Ignore)) {
    # As get.ps1 offers it: Microsoft's own registration of App Installer.
    Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe
    $env:Path += ";$env:LOCALAPPDATA\Microsoft\WindowsApps"
}
"OS architecture: $([System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture)"
"winget $(winget --version)"
$packages = 'jqlang.jq', 'BurntSushi.ripgrep.MSVC', 'sharkdp.fd', 'sharkdp.bat', 'JesseDuffield.lazygit',
    'Python.Python.3.13', 'Python.Python.3.14', 'Python.PythonInstallManager', 'Microsoft.WindowsTerminal'
foreach ($id in $packages) {
    foreach ($architecture in 'x64', 'arm64') {
        "=== $id ($architecture)"
        $text = winget show --id $id --exact --source winget --architecture $architecture `
            --accept-source-agreements --disable-interactivity 2>&1 | Out-String
        $lines = $text -split "`r?`n" | Where-Object {
            $_ -match '^(Found|Version|Publisher|License:|  Installer Type|  Architecture|  Scope|  Installer Url)|No applicable|No package'
        }
        if ($lines) { $lines } else { $text.Trim() }
    }
}
# What a Store placeholder looks like: python.exe in WindowsApps.
"=== python.exe on PATH"
Get-Command python.exe, python3.exe -All -ErrorAction Ignore | ForEach-Object { "$($_.Source)" }
