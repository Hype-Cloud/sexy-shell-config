# Sexy Shell Config (SSC) installer bootstrap for Windows (draft, issue #6).
#
#   irm https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.ps1 | iex
#
# SSC configures Zsh, so on Windows it runs in a WSL2 Linux distribution
# (Ubuntu or Debian), set up by the same get.sh as on Linux: this script only
# prepares Windows and hands over to it. Each step that changes Windows asks
# first and can be declined:
#   - WSL itself, if missing (wsl.exe asks Windows for administrator rights;
#     this script never runs elevated), a restart, and, if you agree, one
#     automatic start of this script after you sign in again;
#   - a new Ubuntu or Debian distribution, if you want one;
#   - after SSC is installed: the MesloLGS NF fonts for your account and a
#     Windows Terminal profile for the distribution (a separate file; your
#     Terminal settings file is not changed).
# The release workflow pins the version and the SHA-256 of get.sh and of the
# release archive below; nothing downloaded runs or is installed unless it
# matches. Undo the Windows changes (not WSL or Linux) with -Restore.
#
# Review before running (the same file, nothing runs until the last line):
#   irm https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.ps1 -OutFile ssc-get.ps1
#   notepad ssc-get.ps1
#   & ([scriptblock]::Create((Get-Content -Raw ssc-get.ps1))) -DryRun
#
# Options: -DryRun shows what would happen and changes nothing.
# -Distribution NAME skips the choice. -Restore removes SSC's Windows changes.
# Written for Windows PowerShell 5.1 and PowerShell 7, ASCII only. It never
# calls exit (that would close the window with irm | iex), changes no
# execution policy and keeps its variables in a script block.
#
# Several functions are adapted from Microsoft's WSL Comfort setup
# (https://github.com/microsoft/WindowsDeveloperConfig, src/wsl-comfort,
# commit e4921dde0704380e8a61eef367cf0347b192bbdb), Copyright (c) Microsoft
# Corporation, MIT License; the notice is at the end of this file. Each
# adapted function says so and how it differs.
param(
    [switch]$DryRun,
    [string]$Distribution,
    [switch]$Restore,
    [switch]$Resume
)

& {
    $ErrorActionPreference = 'Stop'
    # PowerShell 7.4+ may throw on a native program's exit code; it is checked by hand.
    $PSNativeCommandUseErrorActionPreference = $false
    $version = '@SSC_VERSION@'
    $getSha256 = '@SSC_GET_SHA256@'
    $archiveSha256 = '@SSC_SHA256@'
    $repository = 'Hype-Cloud/sexy-shell-config'
    $releaseUrl = "https://github.com/$repository/releases/download/$version"
    $supportedIds = @('ubuntu', 'debian')
    # Distributions SSC can install, as named by wsl --list --online.
    $newDistributions = @('Ubuntu', 'Debian')
    $fonts = @('MesloLGS NF Regular', 'MesloLGS NF Bold', 'MesloLGS NF Italic', 'MesloLGS NF Bold Italic')
    $resumeName = 'SexyShellConfigResume'
    $runOnce = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce'
    $fontRegistry = 'HKCU:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts'

    function Say([string]$Text, [string]$Color) {
        if ($Color -and -not $env:NO_COLOR) { Write-Host $Text -ForegroundColor $Color } else { Write-Host $Text }
    }
    function Stop-Ssc([string]$Text) {
        Say "Error: $Text" Red
        $global:LASTEXITCODE = 1
    }

    # Adapted from Microsoft's Reset-TerminalInputMode (unchanged): after
    # wsl.exe, Windows Terminal may leave its Win32 input mode and focus
    # reporting on, which would garble the next question.
    function Reset-TerminalInputMode {
        $esc = [char]27
        [Console]::Out.Write("$esc[?9001l$esc[?1004l")
        [Console]::Out.Flush()
        try { $Host.UI.RawUI.FlushInputBuffer() } catch { }
        try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } catch { }
    }

    # Adapted from Microsoft's Read-YesNo: no -NonInteractive mode, because
    # every change to Windows needs an answer from the person at the keyboard.
    function Read-YesNo([string]$Prompt, [bool]$Default) {
        $hint = if ($Default) { '[Y/n]' } else { '[y/N]' }
        Reset-TerminalInputMode
        while ($true) {
            $answer = "$(Read-Host "$Prompt $hint")".Trim()
            if (-not $answer) { return $Default }
            if ($answer -match '^(y|yes)$') { return $true }
            if ($answer -match '^(n|no)$') { return $false }
            Say '  Please answer y or n.' Yellow
        }
    }

    # From Microsoft's Invoke-NativeConsole: quotes one argument the way
    # CommandLineToArgvW reads it, so Windows PowerShell 5.1 passes it as is.
    function ConvertTo-NativeArgument([string]$Value) {
        if ($Value -notmatch '[\s"]' -and $Value) { return $Value }
        return '"' + ($Value -replace '\\+(?=")', '$0$0' -replace '\\+$', '$0$0' -replace '"', '\"') + '"'
    }

    # Adapted from Microsoft's Invoke-NativeConsole: runs a program in this
    # console (so /dev/tty works inside WSL and get.sh can ask its questions)
    # and returns its exit code. Also doubles trailing backslashes.
    function Invoke-NativeConsole([string]$FilePath, [string[]]$ArgumentList) {
        $start = @{ FilePath = $FilePath; NoNewWindow = $true; Wait = $true; PassThru = $true }
        if ($ArgumentList) { $start.ArgumentList = (@($ArgumentList | ForEach-Object { ConvertTo-NativeArgument $_ }) -join ' ') }
        $process = Start-Process @start
        Reset-TerminalInputMode
        return $process.ExitCode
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

    # Captured output of wsl.exe: UTF-8 with WSL_UTF8 (newer WSL), NULs of
    # UTF-16 removed for older versions. Windows PowerShell 5.1 turns stderr
    # into errors, which 'Stop' would throw, so this continues on them.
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

    # Adapted from Microsoft's Test-WslReady: wsl --status fails until WSL
    # itself is installed (Windows ships only a stub that offers to install it).
    function Test-WslReady([string]$Wsl) {
        if (-not $Wsl) { return $false }
        try { return (Invoke-WslText $Wsl @('--status')).Code -eq 0 } catch { return $false }
    }

    # wsl --list --verbose rows: '* NAME STATE VERSION'. The header is
    # localized, so rows are matched by shape; names cannot contain spaces.
    function ConvertFrom-WslList([string[]]$Lines) {
        foreach ($line in @($Lines) | Select-Object -Skip 1) {
            if ($line -match '^\s*(\*?)\s*(\S+)\s+(.+?)\s+(\d)\s*$') {
                [pscustomobject]@{ Name = $Matches[2]; Default = ($Matches[1] -eq '*'); Version = [int]$Matches[4] }
            }
        }
    }

    function Get-WslDistributions([string]$Wsl) {
        $result = Invoke-WslText $Wsl @('--list', '--verbose')
        if ($result.Code -ne 0) { return @() }
        return @(ConvertFrom-WslList $result.Lines)
    }

    # Adapted from Microsoft's Get-WslDefaultUser: the default user's ID from
    # the registry, without starting the distribution (which would begin its
    # first-run setup). -1 when WSL does not list it; 0 is root, as in a
    # distribution that was installed but never opened.
    function Get-WslDefaultUid([string]$Name) {
        $root = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss'
        foreach ($entry in @(Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue)) {
            $properties = Get-ItemProperty -LiteralPath $entry.PSPath -ErrorAction SilentlyContinue
            if ($properties -and $properties.DistributionName -eq $Name) {
                if ($null -ne $properties.PSObject.Properties['DefaultUid']) { return [int]$properties.DefaultUid }
                return 0
            }
        }
        return -1
    }

    # One read-only look inside a set-up WSL2 distribution: its ID and
    # whether curl is there. No quotes: Windows PowerShell 5.1 does not escape
    # double quotes for native programs.
    function Get-WslDetails([string]$Wsl, [string]$Name) {
        $probe = '. /etc/os-release 2>/dev/null; echo id=${ID:-unknown}; command -v curl >/dev/null && echo curl=yes || echo curl=no'
        $result = Invoke-WslText $Wsl @('--distribution', $Name, '--exec', 'sh', '-c', $probe)
        $details = @{ id = 'unknown'; curl = 'no' }
        foreach ($line in $result.Lines) {
            if ($line -match '^(id|curl)=(.*)$') { $details[$Matches[1]] = $Matches[2].Trim() }
        }
        return $details
    }

    # Hardware virtualization, which WSL2 needs. A running hypervisor proves
    # it is on; otherwise the firmware flag is read. Only advice: SSC never
    # changes firmware settings, and the check can be wrong.
    function Test-Virtualization {
        try {
            if ((Get-CimInstance Win32_ComputerSystem).HypervisorPresent) { return $true }
            $cpu = @(Get-CimInstance Win32_Processor)[0]
            return $cpu.VirtualizationFirmwareEnabled -ne $false
        } catch { return $true }
    }

    # The command Windows runs once at the next sign-in (RunOnce: at most 260
    # characters). Readable on purpose: no encoded command and no execution
    # policy option. It downloads the same pinned release get.ps1 again, like
    # the command the user ran, and continues with -Resume.
    function Get-ResumeCommand([string]$Url, [string]$Name) {
        $start = 'powershell.exe -NoExit -NoProfile -Command "[Net.ServicePointManager]::SecurityProtocol=3072; ' +
            "& ([scriptblock]::Create((irm $Url -UseBasicParsing))) -Resume"
        # Without a name that does not fit, get.ps1 asks for the distribution again.
        if ($Name -and ("$start -Distribution $Name`"").Length -le 260) { return "$start -Distribution $Name`"" }
        return "$start`""
    }

    # Adapted from Microsoft's Set-ResumeAfterReboot and Clear-ResumeAfterReboot:
    # the same per-user RunOnce value (no administrator rights; Windows removes
    # it when it runs it), but only with consent, without Windows Terminal as a
    # requirement, and without -ExecutionPolicy Bypass or -EncodedCommand.
    function Set-ResumeAfterReboot([string]$Command) {
        if (-not (Test-Path -LiteralPath $runOnce)) { New-Item -Path $runOnce -Force | Out-Null }
        Set-ItemProperty -Path $runOnce -Name $resumeName -Value $Command -Force
    }
    function Clear-ResumeAfterReboot {
        Remove-ItemProperty -Path $runOnce -Name $resumeName -ErrorAction SilentlyContinue
    }

    # Adapted from Microsoft's Install-WslPlatform: asks first, installs only
    # the platform (wsl.exe asks Windows for administrator rights itself),
    # offers the automatic continuation, and restarts only after a yes,
    # without forcing open apps to close.
    function Install-WslPlatform([string]$Wsl, [string]$Name) {
        Say 'SSC runs inside WSL2, which is not installed on this computer yet.'
        if (-not (Test-Virtualization)) {
            Say 'Hardware virtualization looks off. WSL2 needs Intel VT-x or AMD-V (SVM), turned on in the' Yellow
            Say "computer's UEFI/BIOS settings (often under CPU or Advanced). SSC does not change firmware settings." Yellow
        }
        if ($DryRun) {
            Say 'Dry run: SSC would ask to run wsl --install --no-distribution, then to restart.' Yellow
            $global:LASTEXITCODE = 0
            return
        }
        if (-not (Read-YesNo 'Install WSL now? Windows asks for administrator permission.' $true)) {
            Say 'Nothing was changed. To install WSL yourself: wsl --install --no-distribution, then run SSC again.'
            $global:LASTEXITCODE = 1
            return
        }
        $code = Invoke-NativeConsole $Wsl @('--install', '--no-distribution')
        if ($code -ne 0) {
            return Stop-Ssc "WSL could not be installed (exit code $code). Read the messages above, then run SSC again."
        }
        Say 'WSL is installed. Windows needs a restart to finish.' Green
        if (Read-YesNo 'Continue the SSC setup automatically after the restart, when you sign in?' $true) {
            Set-ResumeAfterReboot (Get-ResumeCommand "$releaseUrl/get.ps1" $Name)
            Say 'SSC starts again once after you sign in. To cancel that, run this command with -Restore.' DarkGray
        } else {
            Say 'After the restart, run the same SSC command again.'
        }
        $global:LASTEXITCODE = 0
        if (Read-YesNo 'Restart now? Save your work first.' $false) {
            Restart-Computer
        } else {
            Say 'Restart when you are ready.'
        }
    }

    # Adapted from Microsoft's Install-NewDistro: installs without opening it
    # and checks that WSL lists it; Ubuntu and Debian instead of Ubuntu only.
    function Install-NewDistro([string]$Wsl, [string]$Name) {
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            Say "Installing $Name from Microsoft's WSL catalog..." Cyan
            $code = Invoke-NativeConsole $Wsl @('--install', '--distribution', $Name, '--no-launch')
            if (@(Get-WslDistributions $Wsl | Where-Object { $_.Name -eq $Name }).Count) { return $true }
            if ($attempt -lt 3) {
                Say "  The installation did not finish (exit code $code). Trying again in $(5 * $attempt) seconds..." Yellow
                Start-Sleep -Seconds (5 * $attempt)
            }
        }
        Say "$Name could not be installed. Check the internet connection (a VPN, proxy or firewall can block it) and run SSC again." Red
        return $false
    }

    # A distribution that was never opened runs its first-run setup, where you
    # choose your Linux user name and password. SSC opens it here for that and
    # continues when you leave it.
    function Initialize-Distro([string]$Wsl, [string]$Name) {
        Say "$Name opens now to create your Linux user. Choose a user name and a password;" Cyan
        Say 'when you see its prompt, type exit to come back here.' Cyan
        [void](Invoke-NativeConsole $Wsl @('--distribution', $Name))
        return (Get-WslDefaultUid $Name) -gt 0
    }

    # Adapted from Microsoft's Install-TerminalProfile: one fragment file per
    # distribution, so Windows Terminal's own settings.json is never edited
    # (only its date is touched so the Terminal reloads), with a GUID derived
    # from the name (SHA-256, not MD5, which FIPS mode refuses). SSC keeps the
    # Terminal's colors and sets only the font; it does not make the profile
    # the default.
    function Get-TerminalFragment([string]$Name) {
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $hash = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("sexy-shell-config:$Name")) } finally { $sha.Dispose() }
        $guid = '{' + ([guid]::new([byte[]]$hash[0..15])).ToString() + '}'
        $fragment = @{ profiles = @(@{
            guid = $guid
            name = "Sexy Shell Config - $Name"
            commandline = "wsl.exe --distribution $Name --cd ~"
            font = @{ face = 'MesloLGS NF' }
        }) }
        return ConvertTo-Json -InputObject $fragment -Depth 5
    }
    function Get-TerminalFolder { return Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\Fragments\Sexy Shell Config' }
    function Test-WindowsTerminal {
        return [bool](Get-Command wt.exe -ErrorAction SilentlyContinue) -or
            (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal'))
    }
    # Writes SSC's fragment for NAME and returns its path. A file already
    # there is replaced only when the record lists it and it still has what
    # SSC wrote; any other file is left as it is and $null is returned, also
    # one with SSC's content that was there before SSC. The record entry is
    # saved before the file is written.
    function Install-TerminalProfile([string]$Name, $Record) {
        $folder = Get-TerminalFolder
        $path = Join-Path $folder "$($Name.ToLowerInvariant()).json"
        $bytes = (New-Object Text.UTF8Encoding $false).GetBytes((Get-TerminalFragment $Name))
        $sha = Get-Sha256Bytes $bytes
        $entry = @($Record.profiles | Where-Object { $_.file -eq $path })[0]
        if (Test-Path -LiteralPath $path) {
            # Only a file the record lists is SSC's: one that was there
            # before SSC stays the user's, even with the same content.
            if (-not $entry) { return $null }
            $current = Get-Sha256 $path
            if ($current -ne $sha -and $current -ne $entry.sha256) { return $null }
        }
        if ($entry) { $entry.sha256 = $sha } else { $Record.profiles += @{ file = $path; sha256 = $sha } }
        Save-SscRecord $Record
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        Write-SscFile $path $bytes
        foreach ($settings in @(
                'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json',
                'Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json',
                'Microsoft\Windows Terminal\settings.json')) {
            $file = Join-Path $env:LOCALAPPDATA $settings
            if (Test-Path -LiteralPath $file) { try { (Get-Item -LiteralPath $file).LastWriteTime = Get-Date } catch { } }
        }
        return $path
    }

    # What SSC changed in Windows, for -Restore: each font file and its
    # registry value, and each Terminal fragment, with the SHA-256 of what
    # SSC wrote. Only what was not there before is recorded, and each entry
    # is saved before its change is made, so an interrupted run can still be
    # undone; -Restore removes a file or value only while it is still SSC's.
    # A record that cannot be read throws: nothing is changed then.
    function Read-SscRecord {
        if (-not (Test-Path -LiteralPath $recordPath)) { return @{ fonts = @(); profiles = @() } }
        $text = [IO.File]::ReadAllText($recordPath)
        $saved = ConvertFrom-Json -InputObject $text -ErrorAction Stop
        if ($null -eq $saved) { throw 'it is empty' }
        return @{ fonts = @($saved.fonts | Where-Object { $_ }); profiles = @($saved.profiles | Where-Object { $_ }) }
    }
    # Written to a new file, then renamed over the old one, so a failed write
    # leaves the previous record.
    function Save-SscRecord($Record) {
        New-Item -ItemType Directory -Path $stateFolder -Force | Out-Null
        $temp = "$recordPath.new"
        [IO.File]::WriteAllText($temp, (ConvertTo-Json -InputObject $Record -Depth 4), (New-Object Text.UTF8Encoding $false))
        if (Test-Path -LiteralPath $recordPath) { [IO.File]::Replace($temp, $recordPath, [NullString]::Value) } else { [IO.File]::Move($temp, $recordPath) }
    }
    # Writes BYTES to PATH through a new file next to it that then takes
    # PATH's place, so an interrupted write leaves the previous file (or
    # none), never a partial one.
    function Write-SscFile([string]$Path, [byte[]]$Bytes) {
        $temp = "$Path.ssc-new"
        [IO.File]::WriteAllBytes($temp, $Bytes)
        try {
            if (Test-Path -LiteralPath $Path) { [IO.File]::Replace($temp, $Path, [NullString]::Value) } else { [IO.File]::Move($temp, $Path) }
        } catch {
            Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
            throw
        }
    }
    # True when PATH is a file directly in FOLDER with the extension EXTENSION.
    function Test-InFolder([string]$Path, [string]$Folder, [string]$Extension) {
        if (-not $Path) { return $false }
        try { $full = [IO.Path]::GetFullPath($Path) } catch { return $false }
        return [IO.Path]::GetDirectoryName($full) -eq [IO.Path]::GetFullPath($Folder).TrimEnd('\') -and
            [IO.Path]::GetExtension($full) -eq $Extension
    }

    # .NET directly: Get-FileHash comes from a script module that Windows
    # PowerShell 5.1 cannot load when started from PowerShell 7 (inherited PSModulePath).
    function Get-Sha256([string]$Path) {
        $sha = [Security.Cryptography.SHA256]::Create()
        $stream = [IO.File]::OpenRead($Path)
        try { return (($sha.ComputeHash($stream) | ForEach-Object { $_.ToString('x2') }) -join '') } finally { $stream.Dispose(); $sha.Dispose() }
    }
    function Get-Sha256Bytes([byte[]]$Bytes) {
        $sha = [Security.Cryptography.SHA256]::Create()
        try { return (($sha.ComputeHash($Bytes) | ForEach-Object { $_.ToString('x2') }) -join '') } finally { $sha.Dispose() }
    }
    function Get-FontFolder { return Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts' }
    function Test-FontsPresent {
        foreach ($font in $fonts) {
            $user = Join-Path (Get-FontFolder) "$font.ttf"
            $system = Join-Path $env:SystemRoot "Fonts\$font.ttf"
            if (-not (Test-Path -LiteralPath $user) -and -not (Test-Path -LiteralPath $system)) { return $false }
        }
        return $true
    }

    # Adapted from Microsoft's Install-NerdFont: per-user fonts (no
    # administrator rights) registered under HKCU. The fonts are SSC's own
    # MesloLGS NF from the release archive, whose SHA-256 is pinned above, and
    # their names are fixed, so System.Drawing is not needed.
    function Install-SscFonts($Record) {
        $temp = Join-Path ([IO.Path]::GetTempPath()) ("ssc-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp -Force | Out-Null
        try {
            $archive = Join-Path $temp 'ssc.tar.gz'
            $ProgressPreference = 'SilentlyContinue'
            Invoke-WebRequest -Uri "$releaseUrl/ssc-$version.tar.gz" -OutFile $archive -UseBasicParsing -TimeoutSec 120
            if ((Get-Sha256 $archive) -ne $archiveSha256.ToLowerInvariant()) {
                throw 'The SSC archive does not match its checksum; no font was installed.'
            }
            $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
            & $tar -xzf $archive -C $temp "ssc-$version/fonts/meslo"
            if ($LASTEXITCODE -ne 0) { throw "tar.exe could not unpack the fonts (exit code $LASTEXITCODE)." }
            $folder = Get-FontFolder
            New-Item -ItemType Directory -Path $folder -Force | Out-Null
            if (-not (Test-Path -LiteralPath $fontRegistry)) { New-Item -Path $fontRegistry -Force | Out-Null }
            foreach ($font in $fonts) {
                $target = Join-Path $folder "$font.ttf"
                $name = "$font (TrueType)"
                # A font file or a registration already there is left as it is.
                if ((Test-Path -LiteralPath $target) -or
                        $null -ne (Get-ItemProperty -LiteralPath $fontRegistry -Name $name -ErrorAction SilentlyContinue)) { continue }
                $source = Join-Path $temp "ssc-$version\fonts\meslo\$font.ttf"
                $Record.fonts += @{ file = $target; name = $name; sha256 = (Get-Sha256 $source) }
                Save-SscRecord $Record
                Copy-Item -LiteralPath $source -Destination $target
                New-ItemProperty -LiteralPath $fontRegistry -Name $name -Value $target -PropertyType String | Out-Null
            }
        } finally {
            Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    # -Restore: removes only what SSC recorded (its fonts and Terminal
    # profiles) and a pending automatic continuation. WSL, its distributions
    # and everything inside Linux stay; inside Linux, ssc restore undoes SSC.
    # A file or registry value is removed only while it is still what SSC
    # wrote; one changed since is left and named. What could not be removed
    # stays in the record for the next -Restore.
    function Restore-WindowsSetup {
        $pending = (Get-ItemProperty -Path $runOnce -ErrorAction SilentlyContinue).$resumeName
        if ($pending -and $DryRun) { Say 'Would cancel the automatic continuation after the next sign-in' }
        elseif ($pending) { Clear-ResumeAfterReboot }
        try { $record = Read-SscRecord } catch {
            Say "SSC cannot read its record $recordPath ($($_.Exception.Message)), so it removes no font or Terminal profile." Yellow
            $global:LASTEXITCODE = 1
            return
        }
        $left = @{ fonts = @(); profiles = @() }
        $kept = @()
        foreach ($entry in $record.profiles) {
            $path = "$($entry.file)"
            if (-not (Test-InFolder $path (Get-TerminalFolder) '.json')) { Say "Skipped a record entry outside SSC's Terminal folder: $path" Yellow; continue }
            if (-not (Test-Path -LiteralPath $path)) { continue }
            if ((Get-Sha256 $path) -ne "$($entry.sha256)") { $kept += $path; continue }
            if ($DryRun) { Say "Would remove $path"; continue }
            try { Remove-Item -LiteralPath $path -Force -ErrorAction Stop } catch { $left.profiles += $entry }
        }
        foreach ($entry in $record.fonts) {
            $file = "$($entry.file)"
            $font = [IO.Path]::GetFileNameWithoutExtension($file)
            if (-not (Test-InFolder $file (Get-FontFolder) '.ttf') -or $fonts -notcontains $font -or "$($entry.name)" -ne "$font (TrueType)") {
                Say "Skipped a record entry that is not one of SSC's fonts: $file" Yellow
                continue
            }
            $value = (Get-ItemProperty -LiteralPath $fontRegistry -Name $entry.name -ErrorAction SilentlyContinue).($entry.name)
            $removeValue = $value -eq $file
            if ($null -ne $value -and -not $removeValue) { $kept += "the registry value '$($entry.name)' (now $value)" }
            $removeFile = $false
            if (Test-Path -LiteralPath $file) {
                $removeFile = (Get-Sha256 $file) -eq "$($entry.sha256)"
                if (-not $removeFile) { $kept += $file }
            }
            if ($DryRun) {
                if ($removeValue) { Say "Would remove the registry value '$($entry.name)'" }
                if ($removeFile) { Say "Would remove $file" }
                continue
            }
            $failed = $false
            if ($removeValue) { try { Remove-ItemProperty -LiteralPath $fontRegistry -Name $entry.name -ErrorAction Stop } catch { $failed = $true } }
            if ($removeFile) { try { Remove-Item -LiteralPath $file -Force -ErrorAction Stop } catch { $failed = $true } }
            if ($failed) { $left.fonts += $entry }
        }
        foreach ($item in $kept) { Say "Left: $item changed after SSC added it, so it is yours now." Yellow }
        if ($DryRun) { $global:LASTEXITCODE = 0; return }
        if ($left.fonts.Count -or $left.profiles.Count) {
            try { Save-SscRecord $left } catch { Say "SSC could not update $recordPath ($($_.Exception.Message))." Yellow }
            Say 'Some files or registry values could not be removed (a font in use, say). Close Windows Terminal (or sign out), then run -Restore again.' Yellow
            $global:LASTEXITCODE = 1
        } else {
            $global:LASTEXITCODE = 0
            Remove-Item -LiteralPath $recordPath -Force -ErrorAction SilentlyContinue
            Say "SSC's Windows changes are removed. WSL and your Linux distributions are unchanged." Green
        }
    }

    # The command run inside the distribution: download the pinned get.sh,
    # check its SHA-256, run it from the file (so its questions read the
    # terminal) and remove it. It has no quotes, so the -DryRun line can be
    # pasted as it is; set -f and an empty IFS keep each path one word, with
    # spaces in TMPDIR too. get.sh writes how it ended to SSC_RESULT; the
    # exit code is get.sh's when it failed, else 0 for an installation or
    # update, 80 for a restore, 81 for a cancel and 82 when it said nothing.
    function Get-LinuxCommand([string]$Url, [string]$Sha256) {
        return 'set -f; IFS=; trap rm\ -f\ --\ \$f\ \$r EXIT; f=$(mktemp) && r=$(mktemp) || exit 1; ' +
            "curl -fsSL --proto =https --tlsv1.2 -o `$f $Url && " +
            "{ [ `$(sha256sum < `$f | cut -c1-64) = $Sha256 ] || { echo SSC: get.sh does not match its checksum, not run. >&2; false; }; } && " +
            'SSC_RESULT=$r bash $f; s=$?; [ $s -eq 0 ] || exit $s; ' +
            'case $(cat $r) in install|update) exit 0 ;; restore) exit 80 ;; canceled) exit 81 ;; esac; exit 82'
    }

    Say 'Sexy Shell Config for Windows' Magenta

    if (-not ($PSVersionTable.PSEdition -eq 'Desktop' -or $IsWindows)) {
        return Stop-Ssc ('This is the Windows installer. On macOS and Linux, run in Bash or Zsh: ' +
            "bash -c `"`$(curl -fsSL https://github.com/$repository/releases/latest/download/get.sh)`"")
    }
    if ($version -like '@*@' -or $getSha256 -like '@*@' -or $archiveSha256 -like '@*@') {
        return Stop-Ssc 'Use the get.ps1 attached to a release; this copy has no pinned version.'
    }
    if ($Distribution -and $Distribution -notmatch '^[A-Za-z0-9._-]+$') {
        return Stop-Ssc "$Distribution is not a WSL distribution name."
    }
    $stateFolder = Join-Path $env:LOCALAPPDATA 'Sexy Shell Config'
    $recordPath = Join-Path $stateFolder 'windows.json'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    if ($Restore) { return Restore-WindowsSetup }
    # A continuation after the restart, or one left from before: never twice.
    if (-not $DryRun) { Clear-ResumeAfterReboot }
    if ($Resume) { Say 'Continuing the SSC setup after the restart.' DarkGray }

    $native = Get-NativeArchitecture
    if ($native -eq 'ARM64') {
        return Stop-Ssc 'Windows on ARM is not supported yet (planned in issue #6). Nothing was changed.'
    }
    if ($native -ne 'AMD64') {
        return Stop-Ssc "SSC supports 64-bit x86 Windows; this computer reports $native. Nothing was changed."
    }

    $wsl = Get-WslPath
    if (-not (Test-WslReady $wsl)) {
        if (-not $wsl) { return Stop-Ssc 'This Windows has no wsl.exe. SSC needs Windows 10 version 2004 or later.' }
        return Install-WslPlatform $wsl $Distribution
    }

    # The choice: WSL2 Ubuntu or Debian distributions, set up or never opened,
    # and new ones SSC can install. WSL1 and other systems are listed and left alone.
    $installed = @(Get-WslDistributions $wsl)
    $choices = @()
    foreach ($item in $installed) {
        if ($Distribution -and $item.Name -ne $Distribution) { continue }
        if ($item.Version -ne 2) {
            Say "  $($item.Name): WSL1, skipped (SSC needs WSL2: wsl --set-version $($item.Name) 2)" DarkGray
            continue
        }
        $uid = Get-WslDefaultUid $item.Name
        if ($uid -eq 0 -and $newDistributions -contains $item.Name) {
            $choices += [pscustomobject]@{ Name = $item.Name; Default = $item.Default; Action = 'open'; Note = 'not set up yet' }
            continue
        }
        $details = Get-WslDetails $wsl $item.Name
        if ($supportedIds -notcontains $details.id) {
            Say "  $($item.Name): $($details.id) is not supported (Ubuntu or Debian)" DarkGray
        } elseif ($uid -eq 0) {
            Say "  $($item.Name): its default user is root; open it once and create your Linux user" DarkGray
        } else {
            $action = if ($details.curl -eq 'yes') { 'ready' } else { 'curl' }
            $choices += [pscustomobject]@{ Name = $item.Name; Default = $item.Default; Action = $action; Note = '' }
        }
    }
    foreach ($name in $newDistributions) {
        if ($Distribution -and $name -ne $Distribution) { continue }
        if (-not ($installed | Where-Object { $_.Name -eq $name })) {
            $choices += [pscustomobject]@{ Name = $name; Default = $false; Action = 'install'; Note = 'install it' }
        }
    }
    if ($choices.Count -eq 0) {
        if ($Distribution) { return Stop-Ssc "SSC cannot use or install $Distribution (Ubuntu or Debian on WSL2). Nothing was changed." }
        return Stop-Ssc 'No WSL2 distribution is ready for SSC (see above). Nothing was changed.'
    }
    # Set-up distributions first (the WSL default before others), then the rest.
    # Windows PowerShell 5.1 does not keep the order of equal items, so the list position is the last key.
    for ($i = 0; $i -lt $choices.Count; $i++) { $choices[$i] | Add-Member -NotePropertyName Order -NotePropertyValue $i }
    $choices = @($choices | Sort-Object @{ Expression = { $_.Action -eq 'install' } }, @{ Expression = { -not $_.Default } }, Order)
    $chosen = $choices[0]
    if ($choices.Count -gt 1) {
        Say 'Install SSC into which WSL distribution?'
        for ($i = 0; $i -lt $choices.Count; $i++) {
            $note = @()
            if ($choices[$i].Default) { $note += 'WSL default' }
            if ($choices[$i].Note) { $note += $choices[$i].Note }
            $suffix = if ($note) { " ($($note -join ', '))" } else { '' }
            Say "  $($i + 1)) $($choices[$i].Name)$suffix"
        }
        if (-not $DryRun) {
            Reset-TerminalInputMode
            $answer = "$(Read-Host 'Number [1]')".Trim()
            if ($answer) {
                $number = 0
                if (-not [int]::TryParse($answer, [ref]$number) -or $number -lt 1 -or $number -gt $choices.Count) {
                    return Stop-Ssc 'No such number. Nothing was changed.'
                }
                $chosen = $choices[$number - 1]
            }
        }
    }
    $name = $chosen.Name

    $linux = Get-LinuxCommand "$releaseUrl/get.sh" $getSha256

    if ($DryRun) {
        Say 'Dry run: nothing is changed. SSC would:' Yellow
        switch ($chosen.Action) {
            'install' { Say "  ask to install $name (wsl --install --distribution $name --no-launch), then open it to create your Linux user" }
            'open' { Say "  open $name once to create your Linux user" }
            'curl' { Say "  ask to install curl in $name with apt" }
        }
        Say "  run SSC $version in $name, with the release's get.sh (SHA-256 $getSha256):"
        Say "    wsl --distribution $name --exec bash -c '$linux'" Cyan
        if (-not (Test-FontsPresent)) { Say '  ask to install the MesloLGS NF fonts for your Windows account' }
        if (Test-WindowsTerminal) { Say "  ask to add the Windows Terminal profile 'Sexy Shell Config - $name'" }
        $global:LASTEXITCODE = 0
        return
    }

    # What this run changed before the Linux installer, for the message if it fails.
    $done = @()
    function Join-Done([string[]]$Items) {
        if ($Items.Count -le 1) { return "$Items" }
        return ($Items[0..($Items.Count - 2)] -join ', ') + ' and ' + $Items[-1]
    }
    if ($chosen.Action -eq 'install') {
        if (-not (Read-YesNo "Install $name in WSL now?" $true)) { return Stop-Ssc 'Nothing was changed.' }
        if (-not (Install-NewDistro $wsl $name)) { $global:LASTEXITCODE = 1; return }
        $done += "installed $name in WSL"
        $chosen.Action = 'open'
    }
    if ($chosen.Action -eq 'open') {
        if (-not (Initialize-Distro $wsl $name)) {
            return Stop-Ssc "$name has no Linux user yet. Open it from the Start menu, create your user, then run SSC again."
        }
        $done += "created your Linux user in $name"
        if ((Get-WslDetails $wsl $name).curl -ne 'yes') { $chosen.Action = 'curl' }
    }
    if ($chosen.Action -eq 'curl') {
        Say "$name has no curl, which SSC's installer needs."
        if (-not (Read-YesNo "Install curl in $name with apt (as root inside $name)?" $true)) {
            $before = if ($done) { "This run $(Join-Done $done)." } else { 'Nothing was changed.' }
            return Stop-Ssc "$before Install curl yourself (wsl -d $name -- sudo apt install curl), then run SSC again."
        }
        $code = Invoke-NativeConsole $wsl @('--distribution', $name, '--user', 'root', '--exec', 'sh', '-c',
            'apt-get update && apt-get install -y curl ca-certificates')
        if ($code -ne 0) { return Stop-Ssc "curl could not be installed in $name (exit code $code)." }
        $done += "installed curl in $name"
    }

    Say "Installing SSC $version in $name. The Linux installer asks its own questions now." Cyan
    $code = Invoke-NativeConsole $wsl @('--distribution', $name, '--exec', 'bash', '-c', $linux)
    # How get.sh ended (Get-LinuxCommand): only an installation or update
    # goes on to the Windows parts.
    $before = if ($done) { " Before it, this run $(Join-Done $done)." } else { '' }
    switch ($code) {
        80 { Say "SSC's configuration in $name is restored, so no Windows fonts or Terminal profile are offered. To undo them, run this command with -Restore.$before" DarkGray; $global:LASTEXITCODE = 0; return }
        81 { Say "Canceled in $name. Nothing was changed in Windows.$before"; $global:LASTEXITCODE = 0; return }
        82 { Say "The installer in $name did not say how it ended, so SSC offers no Windows changes. Run SSC again.$before" Yellow; $global:LASTEXITCODE = 1; return }
    }
    if ($code -ne 0) {
        Say "The installer in $name ended with code $code; its messages above say what it changed." Yellow
        if ($done) { Say "Before it, this run $(Join-Done $done). These stay; run SSC again to continue." Yellow }
        Say 'SSC added no fonts or Terminal profile to Windows.' Yellow
        $global:LASTEXITCODE = $code
        return
    }

    # And SSC's state must be there now.
    $state = Invoke-WslText $wsl @('--distribution', $name, '--exec', 'sh', '-c',
        'test -f ${XDG_DATA_HOME:-$HOME/.local/share}/ssc/state.json')
    if ($state.Code -ne 0) {
        Say "SSC is not installed in $name now, so no Windows fonts or Terminal profile are offered. To undo them, run this command with -Restore." DarkGray
        $global:LASTEXITCODE = 0
        return
    }

    # Optional Windows parts, each with its own question. A failure here
    # leaves SSC installed in Linux.
    try { $record = Read-SscRecord } catch {
        Say "SSC cannot read its record $recordPath ($($_.Exception.Message)), so it adds no fonts or Terminal profile. SSC is installed in $name." Yellow
        $global:LASTEXITCODE = 0
        return
    }
    try {
        if (-not (Test-FontsPresent) -and
                (Read-YesNo 'Install the MesloLGS NF fonts for your Windows account (for the prompt icons)?' $true)) {
            Install-SscFonts $record
            Say 'Fonts installed. Restart Windows Terminal to use them.' Green
        }
        if ((Test-WindowsTerminal) -and
                (Read-YesNo "Add a Windows Terminal profile 'Sexy Shell Config - $name' with that font?" $true)) {
            if (Install-TerminalProfile $name $record) {
                Say "Profile added. Open Windows Terminal and choose 'Sexy Shell Config - $name'." Green
            } else {
                Say "A different file is already at $(Join-Path (Get-TerminalFolder) "$($name.ToLowerInvariant()).json"); SSC leaves it and adds no profile." Yellow
            }
        }
    } catch {
        Say "A Windows step did not finish: $($_.Exception.Message) SSC is installed in $name." Yellow
    }
    Say "Done. Open $name (or its Terminal profile) to use SSC. To undo the Windows changes, run this command with -Restore." Green
    $global:LASTEXITCODE = 0
}

# Notice for the functions adapted from microsoft/WindowsDeveloperConfig:
#
# MIT License
#
# Copyright (c) Microsoft Corporation.
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.
