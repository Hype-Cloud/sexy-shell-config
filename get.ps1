# Sexy Shell Config (SSC) installer bootstrap for Windows (draft, issue #6).
#
#   irm https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.ps1 | iex
#
# SSC configures Zsh, so on Windows it installs into a WSL2 Linux distribution
# (Ubuntu or Debian) with the same get.sh as on Linux. This script only reads
# Windows: it changes no Windows setting, needs no administrator rights and
# does not install WSL. It finds your WSL2 distributions, asks which one to
# use and runs the release's get.sh inside it as your Linux user. The release
# workflow pins the version and the SHA-256 of that get.sh below; the
# distribution downloads it and runs it only when the checksum matches.
#
# Review before running (the same file, nothing runs until the last line):
#   irm https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.ps1 -OutFile ssc-get.ps1
#   notepad ssc-get.ps1
#   & ([scriptblock]::Create((Get-Content -Raw ssc-get.ps1))) -DryRun
#
# -DryRun shows what would run in which distribution and runs nothing there.
# Written for Windows PowerShell 5.1 and PowerShell 7, ASCII only. It never
# calls exit (that would close the window with irm | iex) and keeps its
# variables in a script block.
param(
    [switch]$DryRun,
    [string]$Distribution
)

& {
    $ErrorActionPreference = 'Stop'
    $version = '@SSC_VERSION@'
    $getSha256 = '@SSC_GET_SHA256@'
    $repository = 'Hype-Cloud/sexy-shell-config'
    $getUrl = "https://github.com/$repository/releases/download/$version/get.sh"
    $supportedIds = @('ubuntu', 'debian')

    function Say([string]$Text, [string]$Color) {
        if ($Color -and -not $env:NO_COLOR) { Write-Host $Text -ForegroundColor $Color } else { Write-Host $Text }
    }
    function Stop-Ssc([string]$Text) {
        Say "Error: $Text" Red
        $global:LASTEXITCODE = 1
    }

    # Native architecture: the registry keeps it also when this PowerShell runs
    # as a 32-bit process or under x64 emulation on Windows on ARM.
    function Get-NativeArchitecture {
        $key = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
        $value = (Get-ItemProperty -Path $key -Name PROCESSOR_ARCHITECTURE -ErrorAction SilentlyContinue).PROCESSOR_ARCHITECTURE
        if (-not $value) { $value = $env:PROCESSOR_ARCHITEW6432 }
        if (-not $value) { $value = $env:PROCESSOR_ARCHITECTURE }
        return $value
    }

    # wsl.exe from a 32-bit PowerShell is only reachable through Sysnative.
    function Get-WslPath {
        foreach ($folder in @('Sysnative', 'System32')) {
            $path = Join-Path $env:SystemRoot "$folder\wsl.exe"
            if (Test-Path -LiteralPath $path) { return $path }
        }
        return $null
    }

    # wsl.exe prints UTF-16 unless WSL_UTF8 is set (newer WSL); NULs are
    # removed for older versions. Returns the output lines and the exit code.
    # Windows PowerShell 5.1 turns a native program's stderr into errors, which
    # 'Stop' would throw, so this function continues on them.
    function Invoke-WslText([string]$Wsl, [string[]]$Arguments) {
        $ErrorActionPreference = 'Continue'
        $saved = $env:WSL_UTF8
        $env:WSL_UTF8 = '1'
        try {
            $output = & $Wsl @Arguments 2>&1 | ForEach-Object { "$_" -replace "`0", '' }
            return @{ Lines = @($output | Where-Object { $_.Trim() }); Code = $LASTEXITCODE }
        } finally {
            $env:WSL_UTF8 = $saved
        }
    }

    # wsl --list --verbose: '* NAME STATE VERSION'; the header is localized,
    # so rows are matched by shape. Distribution names cannot contain spaces.
    function Get-WslDistributions([string]$Wsl) {
        $result = Invoke-WslText $Wsl @('--list', '--verbose')
        if ($result.Code -ne 0) { return @() }
        foreach ($line in $result.Lines | Select-Object -Skip 1) {
            if ($line -match '^\s*(\*?)\s*(\S+)\s+(.+?)\s+(\d)\s*$') {
                [pscustomobject]@{ Name = $Matches[2]; Default = ($Matches[1] -eq '*'); Version = [int]$Matches[4] }
            }
        }
    }

    # One read-only look inside a WSL2 distribution: its ID, the default
    # user's ID and whether curl is there. No double quotes in the command:
    # Windows PowerShell 5.1 does not escape them for native programs.
    function Get-WslDetails([string]$Wsl, [string]$Name) {
        $probe = '. /etc/os-release 2>/dev/null; echo id=${ID:-unknown}; echo uid=$(id -u); command -v curl >/dev/null && echo curl=yes || echo curl=no'
        $result = Invoke-WslText $Wsl @('--distribution', $Name, '--exec', 'sh', '-c', $probe)
        $details = @{ id = 'unknown'; uid = ''; curl = 'no' }
        foreach ($line in $result.Lines) {
            if ($line -match '^(id|uid|curl)=(.*)$') { $details[$Matches[1]] = $Matches[2].Trim() }
        }
        return $details
    }

    Say 'Sexy Shell Config for Windows' Magenta

    if (-not ($PSVersionTable.PSEdition -eq 'Desktop' -or $IsWindows)) {
        return Stop-Ssc ('This is the Windows installer. On macOS and Linux, run in Bash or Zsh: ' +
            "bash -c `"`$(curl -fsSL https://github.com/$repository/releases/latest/download/get.sh)`"")
    }
    if ($version -like '@*@' -or $getSha256 -like '@*@') {
        return Stop-Ssc 'Use the get.ps1 attached to a release; this copy has no pinned version.'
    }

    $native = Get-NativeArchitecture
    if ($native -eq 'ARM64') {
        return Stop-Ssc 'Windows on ARM is not supported yet (planned in issue #6). Nothing was changed.'
    }
    if ($native -ne 'AMD64') {
        return Stop-Ssc "SSC supports 64-bit x86 Windows; this computer reports $native. Nothing was changed."
    }

    $wsl = Get-WslPath
    $distributions = @()
    if ($wsl) { $distributions = @(Get-WslDistributions $wsl) }
    if (-not $wsl -or $distributions.Count -eq 0) {
        Say 'SSC runs inside WSL2, and this computer has no WSL distribution yet.'
        Say 'Install WSL2 with Ubuntu in an administrator PowerShell, restart if asked, open Ubuntu once to create your Linux user, then run this command again:'
        Say '  wsl --install' Cyan
        Say 'Nothing was changed. (Automatic WSL setup is planned in issue #6.)' DarkGray
        $global:LASTEXITCODE = 1
        return
    }

    # Read each WSL2 distribution once; WSL1 and other systems are listed and left alone.
    $candidates = @()
    foreach ($item in $distributions) {
        if ($Distribution -and $item.Name -ne $Distribution) { continue }
        if ($item.Version -ne 2) {
            Say "  $($item.Name): WSL1, skipped (SSC needs WSL2: wsl --set-version $($item.Name) 2)" DarkGray
            continue
        }
        $details = Get-WslDetails $wsl $item.Name
        $problem = $null
        if ($supportedIds -notcontains $details.id) { $problem = "$($details.id) is not supported (Ubuntu or Debian)" }
        elseif ($details.uid -eq '0') { $problem = "its default user is root; open $($item.Name) once and create your Linux user" }
        elseif ($details.curl -ne 'yes') { $problem = "curl is missing; run: wsl -d $($item.Name) -- sudo apt install curl" }
        if ($problem) {
            Say "  $($item.Name): $problem" DarkGray
        } else {
            $candidates += [pscustomobject]@{ Name = $item.Name; Default = $item.Default; Id = $details.id }
        }
    }
    if ($Distribution -and -not ($distributions | Where-Object { $_.Name -eq $Distribution })) {
        return Stop-Ssc "There is no WSL distribution named $Distribution."
    }
    if ($candidates.Count -eq 0) {
        return Stop-Ssc 'No WSL2 distribution is ready for SSC (see above). Nothing was changed.'
    }

    # Choose: the only candidate, -Distribution, or a numbered list with the
    # WSL default first.
    $candidates = @($candidates | Sort-Object { -not $_.Default })
    $chosen = $candidates[0]
    if ($candidates.Count -gt 1 -and -not $Distribution) {
        Say 'Install SSC into which WSL distribution?'
        for ($i = 0; $i -lt $candidates.Count; $i++) {
            $note = if ($candidates[$i].Default) { ' (WSL default)' } else { '' }
            Say "  $($i + 1)) $($candidates[$i].Name)$note"
        }
        $answer = Read-Host "Number [1]"
        if ($answer) {
            $number = 0
            if (-not [int]::TryParse($answer, [ref]$number) -or $number -lt 1 -or $number -gt $candidates.Count) {
                return Stop-Ssc 'No such number. Nothing was changed.'
            }
            $chosen = $candidates[$number - 1]
        }
    }

    # Inside the distribution: download the pinned get.sh, check its SHA-256,
    # run it from the file (so its questions read the terminal) and remove it.
    # No quotes at all: Windows PowerShell 5.1 does not escape double quotes
    # for native programs (see Get-WslDetails), and without single quotes the
    # -DryRun line can be pasted as it is. get.sh's exit code comes back.
    $linux = "f=`$(mktemp) || exit 1; " +
        "curl -fsSL --proto =https --tlsv1.2 -o `$f $getUrl && " +
        "{ [ `$(sha256sum < `$f | cut -c1-64) = $getSha256 ] || { echo SSC: get.sh does not match its checksum, not run. >&2; false; }; } && " +
        "bash `$f; s=`$?; rm -f -- `$f; exit `$s"

    Say "SSC $version will be installed in $($chosen.Name) with the release's get.sh (SHA-256 $getSha256)."
    if ($DryRun) {
        Say 'Dry run: this is what would run, nothing ran:' Yellow
        Say "  wsl --distribution $($chosen.Name) --exec bash -c '$linux'" Cyan
        $global:LASTEXITCODE = 0
        return
    }
    & $wsl --distribution $chosen.Name --exec bash -c $linux
    $code = $LASTEXITCODE
    if ($code -eq 0) {
        Say "Done. Open $($chosen.Name) from the Start menu or Windows Terminal to use SSC." Green
        Say 'Set the font of that terminal profile to MesloLGS NF so the prompt icons show.' DarkGray
    } else {
        Say "The installer in $($chosen.Name) ended with code $code." Yellow
    }
    $global:LASTEXITCODE = $code
}
