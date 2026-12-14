# Sexy Shell Config (SSC) installer bootstrap for Windows (issues #6 and #38).
#
#   irm https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.ps1 | iex
#
# It configures, as you choose from a numbered list:
#   - PowerShell 7 on Windows (issue #38): the missing native tools with
#     WinGet (PowerShell 7, Oh My Posh, Git, Fastfetch, zoxide, fzf, eza where
#     there is a native build), SSC's profile in its own folder, and one marked
#     block in PowerShell 7's profile that loads it. No WSL needed.
#   - Zsh in a WSL2 Linux distribution (Ubuntu or Debian), set up by the same
#     get.sh as on Linux: this script prepares Windows and hands over to it.
# Windows on x86-64 and on ARM64; packages are native builds for the CPU.
# Each step that changes Windows asks first and can be declined:
#   - WSL itself, if missing (wsl.exe asks Windows for administrator rights;
#     this script never runs elevated), a restart, and, if you agree, one
#     automatic start of this script after you sign in again;
#   - with virtualization off, a restart into the UEFI settings (two
#     questions; shutdown.exe /r /fw, no forced close) and one continuation;
#   - a new Ubuntu or Debian distribution, if you want one;
#   - the missing packages for PowerShell 7, after one list of them;
#   - after SSC is installed: the MesloLGS NF fonts for your account and a
#     Windows Terminal profile for each environment (a separate file; your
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
# -PowerShell and -Distribution NAME choose without the list (one or both).
# -WithTools adds optional command-line tools to PowerShell 7 on Windows (jq,
# ripgrep, fd, bat, lazygit), like --with-tools on macOS and Linux.
# -Restore removes SSC's Windows changes; the programs SSC installed with
# WinGet stay (INSTALLATION.md says how to check and remove one yourself).
# -Restore -PowerShell removes only the PowerShell 7 part and keeps what Zsh
# in WSL uses. After a full -Restore in an interactive window, SSC offers
# (No by default, then DELETE NAME typed exactly) to remove a distribution
# that it installed itself; restoring never needs that. Each run keeps a local copy of this release's get.ps1, so
# -Restore, ssc restore and ssc default-shell also work without the network.
# -DefaultShell show|pwsh|zsh|restore|original shows or sets which of SSC's
# profiles new Windows Terminal tabs open (ssc default-shell runs it); with
# zsh, -Distribution NAME picks the distribution. restore undoes SSC's most
# recent change of the default, original goes back to the one from before SSC.
# -Explorer show|on|off|noexit-on|noexit-off (ssc explorer) shows or changes
# Explorer's Run with PowerShell 7 for .ps1 files, which the PowerShell 7
# setup adds for your account unless you turned it off.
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
    [switch]$PowerShell,
    [switch]$Restore,
    [switch]$Resume,
    [switch]$WithTools,
    [string]$DefaultShell,
    [string]$Explorer,
    [string]$VsCode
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
    # Explorer's Run with PowerShell 7 for .ps1 files (#94), under HKCU.
    $explorerKey = 'Software\Classes\SystemFileAssociations\.ps1\shell\SscRunPwsh'
    $lxssRoot = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss'

    function Say([string]$Text, [string]$Color) {
        if ($Color -and -not $env:NO_COLOR) { Write-Host $Text -ForegroundColor $Color } else { Write-Host $Text }
    }
    # One line from parts, each @(text, color) with '' for none: a command
    # in its own color inside a sentence (#108). NO_COLOR: plain text.
    function Say-Parts([object[]]$Parts) {
        foreach ($part in $Parts) {
            if ($part[1] -and -not $env:NO_COLOR) { Write-Host $part[0] -NoNewline -ForegroundColor $part[1] } else { Write-Host $part[0] -NoNewline }
        }
        Write-Host ''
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
    # Enter takes the default (the capital letter); the end of input is no
    # answer, so it is No (#115), never the default.
    function Read-YesNo([string]$Prompt, [bool]$Default) {
        $hint = if ($Default) { '[Y/n]' } else { '[y/N]' }
        Reset-TerminalInputMode
        while ($true) {
            $raw = Read-Host "$Prompt $hint"
            if ($null -eq $raw) { Say '  No answer (end of input): No.' DarkGray; return $false }
            $answer = "$raw".Trim()
            if (-not $answer) { return $Default }
            if ($answer -match '^(y|yes)$') { return $true }
            if ($answer -match '^(n|no)$') { return $false }
            Say '  Please answer y or n.' Yellow
        }
    }

    # Recommended or Custom setup (#115). Recommended answers SSC's routine
    # questions with their default and says so in one line (APPLIED);
    # Custom, or no mode chosen, asks. Only for questions classified as
    # routine in docs/INSTALLATION.md: consent, scope and safety questions
    # always use Read-YesNo.
    function Test-SscRecommended { return "$(Get-Variable -Name setupMode -ValueOnly -ErrorAction SilentlyContinue)" -eq 'recommended' }
    function Read-SscRoutine([string]$Prompt, [bool]$Default, [string]$Applied) {
        if (Test-SscRecommended) {
            if ($Applied) { Say "  $Applied" DarkGray }
            return $Default
        }
        return Read-YesNo $Prompt $Default
    }
    # Returns recommended or custom; '' to cancel (X, or the end of input).
    function Read-SscSetupMode {
        Say ''
        Say 'How would you like to configure SSC?'
        Say '  1) Recommended setup (default)'
        Say '     Apply recommended settings. Only ask when your input is needed.' DarkGray
        Say '  2) Custom setup'
        Say '     Review individual settings and optional configuration.' DarkGray
        Say '  X) Cancel'
        while ($true) {
            Reset-TerminalInputMode
            $answer = Read-Host 'Setup [1/2/X, Enter for 1]'
            if ($null -eq $answer) { return '' }
            switch -Regex ("$answer".Trim()) {
                '^1?$' { return 'recommended' }
                '^2$' { return 'custom' }
                '^[Xx]$' { return '' }
            }
            Say '  Enter 1 or 2 (Enter for 1), or X to cancel.' Yellow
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
    # and returns its exit code. Also doubles trailing backslashes. INPUTFILE,
    # if given, becomes its standard input (a script for sh -s, say).
    # OUTPUTFILE takes standard output (a script's markers for SSC, #108):
    # errors still show.
    function Invoke-NativeConsole([string]$FilePath, [string[]]$ArgumentList, [string]$InputFile, [string]$OutputFile) {
        # Every WinGet, WSL and App Installer change goes through here. The
        # Pester tests set SSC_TEST_SANDBOX and mock what they test: a call
        # that reaches this point in a test stops instead of changing Windows.
        if ($env:SSC_TEST_SANDBOX) { throw "SSC_TEST_SANDBOX is set: tests never run $FilePath." }
        $start = @{ FilePath = $FilePath; NoNewWindow = $true; Wait = $true; PassThru = $true }
        if ($ArgumentList) { $start.ArgumentList = (@($ArgumentList | ForEach-Object { ConvertTo-NativeArgument $_ }) -join ' ') }
        if ($InputFile) { $start.RedirectStandardInput = $InputFile }
        if ($OutputFile) { $start.RedirectStandardOutput = $OutputFile }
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
                [pscustomobject]@{ Name = $Matches[2]; Default = ($Matches[1] -eq '*'); State = $Matches[3].Trim(); Version = [int]$Matches[4] }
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
        $properties = Get-WslRegistration $Name
        if (-not $properties) { return -1 }
        if ($null -ne $properties.PSObject.Properties['DefaultUid']) { return [int]$properties.DefaultUid }
        return 0
    }

    # True while a distribution's own first-run setup (its OOBE, where the
    # Linux account is created) is still to come: WSL sets RunOOBE for a
    # modern (.wsl) distribution when it registers it and clears it once that
    # setup succeeded. Legacy Store distributions have no such value.
    function Test-WslFirstRunPending([string]$Name) {
        $properties = Get-WslRegistration $Name
        if (-not $properties) { return $false }
        $value = $properties.PSObject.Properties['RunOOBE']
        return [bool]($value -and [int]$value.Value -eq 1)
    }

    # A distribution's entry in WSL's registry, read without starting it.
    function Get-WslRegistration([string]$Name) {
        foreach ($entry in @(Get-ChildItem -LiteralPath $lxssRoot -ErrorAction SilentlyContinue)) {
            $properties = Get-ItemProperty -LiteralPath $entry.PSPath -ErrorAction SilentlyContinue
            if ($properties -and $properties.DistributionName -eq $Name) { return $properties }
        }
        return $null
    }

    # Every distribution WSL has registered for this account: its
    # registration GUID (the name of its key) and its exact name.
    function Get-WslRegistrationIds {
        foreach ($entry in @(Get-ChildItem -LiteralPath $lxssRoot -ErrorAction SilentlyContinue)) {
            $properties = Get-ItemProperty -LiteralPath $entry.PSPath -ErrorAction SilentlyContinue
            if ($properties -and $properties.DistributionName) {
                [pscustomobject]@{ Guid = "$($entry.PSChildName)"; Name = "$($properties.DistributionName)" }
            }
        }
    }

    # The distributions SSC itself installed with wsl --install (#107): the
    # exact name and registration GUID of each, noted right after WSL
    # registered it, and only when that GUID is new and the name was free
    # before. Kept in a file of its own, so that a restore of SSC's
    # configuration keeps the evidence; only it makes a distribution one that
    # SSC may offer to remove. A file that cannot be read throws.
    function Read-SscCreated {
        if (-not (Test-Path -LiteralPath $createdPath)) { return @() }
        $saved = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($createdPath)) -ErrorAction Stop
        return @(@($saved.distributions) | Where-Object { $_ -and $_.name -and $_.guid } |
            ForEach-Object { [pscustomobject]@{ name = "$($_.name)"; guid = "$($_.guid)" } })
    }
    function Save-SscCreated([object[]]$Entries) {
        New-Item -ItemType Directory -Path $stateFolder -Force | Out-Null
        if (-not $Entries.Count) { Remove-Item -LiteralPath $createdPath -Force -ErrorAction SilentlyContinue; return }
        $temp = "$createdPath.new"
        [IO.File]::WriteAllText($temp, (ConvertTo-Json -InputObject @{ distributions = @($Entries) } -Depth 3), (New-Object Text.UTF8Encoding $false))
        if (Test-Path -LiteralPath $createdPath) { [IO.File]::Replace($temp, $createdPath, [NullString]::Value) } else { [IO.File]::Move($temp, $createdPath) }
    }
    function Add-SscCreated([string]$Name, [string[]]$Before) {
        $now = @(Get-WslRegistrationIds | Where-Object { $_.Name -ceq $Name })
        if ($now.Count -ne 1 -or $Before -contains $now[0].Guid) {
            Say "SSC could not tell which WSL registration is the new $Name, so it does not note it as installed by SSC; SSC will not offer to remove it." Yellow
            return
        }
        try {
            $entries = @(Read-SscCreated | Where-Object { $_.name -cne $Name })
            Save-SscCreated (@($entries) + [pscustomobject]@{ name = $Name; guid = $now[0].Guid })
        } catch {
            Say "SSC could not note $Name as installed by SSC ($($_.Exception.Message)); SSC will not offer to remove it." Yellow
        }
    }
    # The entry for NAME while WSL's registration still matches it exactly:
    # one distribution of exactly that name, with the noted GUID. Anything
    # else (renamed, replaced, imported again, absent or ambiguous) is $null.
    function Get-SscCreatedMatch([string]$Name) {
        try { $entry = @(Read-SscCreated | Where-Object { $_.name -ceq $Name }) } catch { return $null }
        $now = @(Get-WslRegistrationIds | Where-Object { $_.Name -ceq $Name })
        if ($entry.Count -ne 1 -or $now.Count -ne 1) { return $null }
        if ($now[0].Guid -ne $entry[0].guid) { return $null }
        return $entry[0]
    }

    # Optional, after a full -Restore (#107): removes a distribution that SSC
    # itself installed, with WSL's own commands, only after a question that
    # defaults to No, an optional wsl --export first, and DELETE NAME typed
    # exactly. Returns kept, removed or failed. Never run without a person.
    function Remove-SscDistribution([string]$Wsl, [string]$Name) {
        $listed = @(Get-WslDistributions $Wsl | Where-Object { $_.Name -ceq $Name })
        Say ''
        Say "Remove the Linux distribution $Name too? (optional)" Magenta
        Say "SSC installed $Name in WSL. Restoring SSC never needs it removed: SSC's Windows changes are already undone." DarkGray
        Say "Removing it (wsl --unregister) permanently deletes the whole $Name installation: every file, account, program and setting in it, not only SSC. It cannot be undone." Yellow
        if ($listed.Count -and $listed[0].Default) { Say "$Name is WSL's default distribution; WSL then uses another one as its default, or none." Yellow }
        if ($listed.Count -and $listed[0].State -eq 'Running') { Say "$Name is running: removing it stops everything that runs in it." Yellow }
        if (-not (Read-YesNo "Delete $Name and all of its data?" $false)) { Say "$Name stays as it is." ; return 'kept' }
        if (Read-YesNo "Export $Name to a file first (wsl --export)?" $true) {
            $suggested = Join-Path ([Environment]::GetFolderPath('UserProfile')) ("$Name-backup-$(Get-Date -Format 'yyyy-MM-dd').tar")
            $path = "$(Read-Host "Save the export as (Enter for $suggested)")".Trim().Trim('"')
            if (-not $path) { $path = $suggested }
            $path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($path)
            $parent = Split-Path -Parent $path
            if (Test-Path -LiteralPath $path) { Say "$path exists already; SSC does not overwrite it. $Name was not removed." Yellow; return 'failed' }
            if (-not $parent -or -not (Test-Path -LiteralPath $parent -PathType Container)) { Say "There is no folder $parent. $Name was not removed." Yellow; return 'failed' }
            Say "Exporting $Name to $path (this can take a while)..." Cyan
            $code = Invoke-NativeConsole $Wsl @('--export', $Name, $path)
            $file = Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
            if ($code -ne 0 -or -not $file -or $file.Length -le 0) {
                Say "Error: the export did not finish (exit code $code), so $Name was not removed." Red
                return 'failed'
            }
            Say "Exported $Name to $path ($([math]::Round($file.Length / 1MB)) MB)." Green
            Say "An export is not a tested backup: wsl --import can bring it back as a new distribution; try that before you rely on it." DarkGray
        }
        Say "To delete $Name for good, type DELETE $Name exactly. Anything else keeps it." Yellow
        Reset-TerminalInputMode
        $typed = "$(Read-Host 'Confirm')"
        if ($typed -cne "DELETE $Name") { Say "$Name stays as it is." ; return 'kept' }
        # Once more, just before: still the very registration SSC installed.
        # WSL removes by name, so a change in the moment between this check
        # and wsl --unregister cannot be ruled out.
        if (-not (Get-SscCreatedMatch $Name)) {
            Say "$Name is no longer the distribution SSC installed (renamed, replaced or gone), so SSC does not remove it." Yellow
            return 'failed'
        }
        Say "Removing $Name (wsl --unregister)..." Cyan
        $code = Invoke-NativeConsole $Wsl @('--unregister', $Name)
        $still = @(Get-WslRegistrationIds | Where-Object { $_.Name -ceq $Name }).Count -or
            @(Get-WslDistributions $Wsl | Where-Object { $_.Name -ceq $Name }).Count
        if ($code -eq 0 -and -not $still) {
            try { Save-SscCreated @(Read-SscCreated | Where-Object { $_.name -cne $Name }) } catch { }
            Say "$Name is removed from WSL." Green
            return 'removed'
        }
        if ($still) { Say "Error: $Name is still registered (wsl --unregister exit code $code). SSC does not try again; wsl --list --verbose shows what WSL has." Red }
        else { Say "WSL no longer lists $Name, but wsl --unregister ended with exit code $code. Check with wsl --list --verbose." Yellow }
        return 'failed'
    }

    # Which system a distribution is, as far as the registry tells without
    # starting it: a Flavor value where WSL records one, else the Store
    # package (Canonical's Ubuntu, Debian's Debian). '' when it does not say,
    # as for an imported distribution: that one is checked once chosen.
    function Get-WslFlavor([string]$Name) {
        $properties = Get-WslRegistration $Name
        if (-not $properties) { return '' }
        $flavor = $properties.PSObject.Properties['Flavor']
        if ($flavor -and $flavor.Value) { return ([string]$flavor.Value).ToLowerInvariant() }
        $package = $properties.PSObject.Properties['PackageFamilyName']
        if ($package -and ([string]$package.Value) -like 'CanonicalGroupLimited.*') { return 'ubuntu' }
        if ($package -and ([string]$package.Value) -like 'TheDebianProject.*') { return 'debian' }
        return ''
    }

    # One read-only look inside a set-up WSL2 distribution: its ID and
    # whether curl is there. It starts the distribution, so it runs only for
    # one the user chose. No quotes: Windows PowerShell 5.1 does not escape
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

    # Whether SSC's Zsh is set up in distribution NAME (#94), also without a
    # Terminal profile: the same read-only check as ssc shell zsh in the
    # profile (Test-SscWslZsh). Only an initialized WSL2 registration with a
    # user account is started (never its first-run setup); the check runs as
    # that ordinary user, reads configuration only, and gets 15 seconds. The
    # script goes through standard input, so Windows PowerShell 5.1 passes
    # no quoted argument.
    function Test-WslSscZsh([string]$Name) {
        if ($Name -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') { return $false }
        $properties = Get-WslRegistration $Name
        if (-not $properties -or (Get-WslDefaultUid $Name) -le 0 -or (Test-WslFirstRunPending $Name)) { return $false }
        $version = $properties.PSObject.Properties['Version']
        if (-not $version -or [int]$version.Value -ne 2) { return $false }
        $wsl = Get-WslPath
        if (-not $wsl) { return $false }
        $check = @'
test -x /usr/bin/zsh && test "$(id -u)" -ne 0 && test -r "$HOME/.zshrc" && test -r "$HOME/.ssc-brew.zsh" || exit 1
. /etc/os-release
case "$ID" in ubuntu|debian) ;; *) exit 1 ;; esac
python3 -c 'import json, os, pathlib, re; h=pathlib.Path.home(); d=pathlib.Path(os.environ.get("XDG_DATA_HOME") or h/".local/share"); s=json.loads((d/"ssc/state.json").read_text()); assert d.is_absolute() and isinstance(s, dict) and isinstance(s.get(".zshrc"), dict) and re.fullmatch("[0-9a-f]{64}", s[".zshrc"].get("sha256", "")); assert "_ssc_data=" in (h/".zshrc").read_text()'
'@
        return Invoke-BoundedProbe $wsl "--distribution $Name --exec /bin/sh -s" ($check -replace "`r", '')
    }
    # Runs FILE with ARGUMENTS (one command line, no user text in it) and
    # INPUT on standard input; true only for exit code 0 within the time.
    # Output is read and discarded; a timeout stops the process.
    function Invoke-BoundedProbe([string]$File, [string]$Arguments, [string]$InputText, [int]$Milliseconds = 15000) {
        $process = $null
        try {
            $start = New-Object Diagnostics.ProcessStartInfo $File, $Arguments
            $start.UseShellExecute = $false
            $start.CreateNoWindow = $true
            $start.RedirectStandardInput = $true
            $start.RedirectStandardOutput = $true
            $start.RedirectStandardError = $true
            $process = [Diagnostics.Process]::Start($start)
            $out = $process.StandardOutput.ReadToEndAsync()
            $err = $process.StandardError.ReadToEndAsync()
            $process.StandardInput.Write($InputText)
            $process.StandardInput.Close()
            if (-not $process.WaitForExit($Milliseconds)) { try { $process.Kill() } catch { }; return $false }
            [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($out, $err), 1000)
            return $process.ExitCode -eq 0
        } catch { return $false }
        finally { if ($process) { $process.Dispose() } }
    }

    # Hardware virtualization, which WSL2 needs (#90): 'enabled', 'disabled'
    # or 'unknown'. A running hypervisor proves it is on; otherwise the
    # firmware flag of every processor is read, and a missing or mixed
    # answer is 'unknown'. Only advice: SSC never changes firmware settings.
    function Get-VirtualizationState {
        try {
            if ((Get-CimInstance Win32_ComputerSystem).HypervisorPresent) { return 'enabled' }
            $flags = @(Get-CimInstance Win32_Processor | ForEach-Object { $_.VirtualizationFirmwareEnabled })
            if (-not $flags.Count) { return 'unknown' }
            if (-not @($flags | Where-Object { $_ -ne $true }).Count) { return 'enabled' }
            if (-not @($flags | Where-Object { $_ -ne $false }).Count) { return 'disabled' }
            return 'unknown'
        } catch { return 'unknown' }
    }

    # One value from the BIOS registry key, or '' for an empty value or one
    # of the placeholders firmware vendors leave in SMBIOS.
    function ConvertTo-FirmwareValue($Value) {
        $text = ("$Value".Trim() -replace '\s+', ' ')
        $placeholder = '^(to be filled by o\.?e\.?m\.?|default string|default|system (product name|manufacturer|version|name|serial number)|' +
            'base ?board (product|manufacturer|product name|name)|not applicable|not specified|n/?a|none|unknown|invalid|undefined|' +
            'o\.?e\.?m\.?|type1productconfigid|sku|x+(\.x+)*|0+|1234567890|0123456789|[.\-_ ]+)$'
        if ($text -match $placeholder) { return '' }
        return $text
    }
    # The short name of a manufacturer with an entry-key hint, or the
    # cleaned value itself.
    function ConvertTo-FirmwareVendor([string]$Text) {
        switch -Regex ($Text) {
            '^dell\b' { return 'Dell' }
            '^(hp\b|hewlett)' { return 'HP' }
            '^lenovo\b' { return 'Lenovo' }
            '^asus' { return 'ASUS' }
            '^(msi\b|micro-star)' { return 'MSI' }
        }
        return $Text
    }

    # What this PC is, from HKLM:\HARDWARE\DESCRIPTION\System\BIOS (#89;
    # readable without administrator rights): the system identity for a PC
    # from a manufacturer, the motherboard's when the system fields are
    # missing or placeholders (a custom build). No serial number or UUID is
    # read. Missing data gives empty fields, never an error.
    function Get-FirmwareIdentity {
        $identity = [pscustomobject]@{ Scope = ''; Vendor = ''; Model = ''; Bios = ''; Family = ''; Virtual = $false }
        try { $bios = Get-ItemProperty -Path 'HKLM:\HARDWARE\DESCRIPTION\System\BIOS' -ErrorAction Stop } catch { return $identity }
        $systemVendor = ConvertTo-FirmwareVendor (ConvertTo-FirmwareValue $bios.SystemManufacturer)
        $systemModel = ConvertTo-FirmwareValue $bios.SystemProductName
        $boardVendor = ConvertTo-FirmwareVendor (ConvertTo-FirmwareValue $bios.BaseBoardManufacturer)
        $boardModel = ConvertTo-FirmwareValue $bios.BaseBoardProduct
        if ("$systemVendor $systemModel" -match 'virtual machine|vmware|virtualbox|\bkvm\b|qemu|parallels|\bxen\b|bochs') {
            $identity.Virtual = $true
        }
        if ($systemVendor -and $systemModel) { $identity.Scope = 'system'; $identity.Vendor = $systemVendor; $identity.Model = $systemModel }
        elseif ($boardVendor -and $boardModel) { $identity.Scope = 'board'; $identity.Vendor = $boardVendor; $identity.Model = $boardModel }
        elseif ($systemVendor) { $identity.Scope = 'system'; $identity.Vendor = $systemVendor }
        elseif ($boardVendor) { $identity.Scope = 'board'; $identity.Vendor = $boardVendor }
        # A BIOS version names a model only when it is a code (letters and
        # digits, like N2IET98W); 1.15.0 or 2803 says little.
        $version = @((ConvertTo-FirmwareValue $bios.BIOSVersion) -split ' ')[0]
        if ($version.Length -ge 6 -and $version -match '[A-Za-z]' -and $version -match '\d') { $identity.Bios = $version }
        $identity.Family = (@((ConvertTo-FirmwareValue $bios.SystemFamily), (ConvertTo-FirmwareValue $bios.SystemVersion)) -join ' ').Trim()
        return $identity
    }

    # The manufacturer and model, without the manufacturer twice.
    function Get-FirmwareName($Identity) {
        if (-not $Identity.Model) { return $Identity.Vendor }
        if (-not $Identity.Vendor -or $Identity.Model -like "$($Identity.Vendor)*") { return $Identity.Model }
        return "$($Identity.Vendor) $($Identity.Model)"
    }

    # How to enter UEFI at startup, for the manufacturers in #89's table
    # (verified there with their own support pages: Dell 000126121, HP
    # ish_6292992-6293757-16, Lenovo fs10011, ASUS 1046347 and 1045141, MSI
    # MB_BIOS_Entry). What to turn on there is said separately.
    function Get-UefiEntryHint($Identity) {
        switch ($Identity.Vendor) {
            'Dell' { return 'Dell: usually F2 when the Dell logo appears.' }
            'HP' { return 'HP: Esc right after switching on, then F10 in the startup menu (on many HP PCs F10 works at once).' }
            'Lenovo' {
                if ($Identity.Family -match 'ThinkPad') { return 'Lenovo ThinkPad: often F1 (or Fn+F1) when the Lenovo logo appears.' }
                if ($Identity.Family -match 'IdeaPad|Yoga|Legion') { return 'Lenovo: often F2 (or Fn+F2) when the Lenovo logo appears.' }
                return 'Lenovo: often F1 or Fn+F1 on a ThinkPad; some models use F2 or Fn+F2.'
            }
            'ASUS' {
                if ($Identity.Scope -eq 'board') { return 'ASUS motherboards: often Delete (F2 on some) right after switching on.' }
                return 'ASUS: often F2 on laptops, Delete on desktop motherboards, right after switching on.'
            }
            'MSI' { return 'MSI: usually Delete right after switching on.' }
        }
        return ''
    }

    # A Google search for this model's way into UEFI (#89). Only shown: no
    # request is made unless the user opens it. Manufacturer and model, or a
    # BIOS version code when there is no model; nothing else.
    function Get-UefiSearchUrl($Identity) {
        $what = if ($Identity.Model) { Get-FirmwareName $Identity } elseif ($Identity.Bios) { "$($Identity.Vendor) $($Identity.Bios)".Trim() } else { '' }
        if (-not $what) { return '' }
        return 'https://www.google.com/search?q=' + [Uri]::EscapeDataString("$what how to get to UEFI")
    }

    # Windows' own way into UEFI, which works on any PC that boots with UEFI.
    function Get-UefiWindowsRoute {
        $settings = if ([Environment]::OSVersion.Version.Build -ge 22000) { 'Settings > System > Recovery' } else { 'Settings > Update & Security > Recovery' }
        return "$settings > Advanced startup: Restart now, then Troubleshoot > Advanced options > UEFI Firmware Settings > Restart."
    }

    # The manual instructions for the disabled-virtualization case (#89).
    function Show-FirmwareGuidance($Identity) {
        $name = Get-FirmwareName $Identity
        if ($name -and $Identity.Model) {
            $what = if ($Identity.Scope -eq 'board') { 'motherboard' } else { 'PC' }
            Say "  This $what looks like: $name."
        }
        Say '  Manual instructions:'
        Say "    In Windows: $(Get-UefiWindowsRoute)"
        $hint = Get-UefiEntryHint $Identity
        if ($hint) { Say "    Or at startup, $hint" }
        Say '    In UEFI, enable Intel Virtualization Technology (VT-x) or, on AMD, SVM Mode; save and exit.'
        $url = Get-UefiSearchUrl $Identity
        if ($url) { Say "    Search for your model: $url" }
    }

    # The restart into UEFI is offered only to someone at the keyboard, in
    # a session that answers questions, on a PC that booted with UEFI
    # (GetFirmwareType). Whether the firmware accepts the request still
    # shows only when shutdown.exe runs.
    function Test-InteractiveSession {
        try {
            if (-not [Environment]::UserInteractive -or [Console]::IsInputRedirected) { return $false }
            return -not @([Environment]::GetCommandLineArgs() | Where-Object { $_ -match '^[-/]noni' }).Count
        } catch { return $false }
    }
    function Test-UefiBoot {
        try {
            if (-not ('SscNative.Firmware' -as [type])) {
                Add-Type -Namespace SscNative -Name Firmware -MemberDefinition '[DllImport("kernel32.dll")] public static extern bool GetFirmwareType(out int type);'
            }
            $type = 0
            return [SscNative.Firmware]::GetFirmwareType([ref]$type) -and $type -eq 2
        } catch { return $false }
    }

    # After the restart into UEFI (#90): $true to go on with the WSL setup.
    # Still off: the way by hand and the command to run again, no second
    # restart. Unknown: SSC goes on, and WSL reports it if it is still off.
    function Test-VirtualizationAfterFirmware {
        switch (Get-VirtualizationState) {
            'enabled' { Say 'Hardware virtualization is on now. Continuing the WSL setup.' Green; return $true }
            'disabled' {
                Say 'Hardware virtualization is still off, so SSC stops here; nothing was changed.' Yellow
                Show-FirmwareGuidance (Get-FirmwareIdentity)
                Say "  Then run the same SSC command again: irm $releaseUrl/get.ps1 | iex"
                return $false
            }
        }
        Say 'SSC cannot tell whether hardware virtualization is on now; it continues, and WSL says so if it is still off.' Yellow
        return $true
    }

    # Starts a program with administrator rights (one UAC prompt) and
    # returns its exit code; a declined prompt is 1223.
    function Invoke-ElevatedProgram([string]$FilePath, [string]$Arguments) {
        if ($env:SSC_TEST_SANDBOX) { throw "SSC_TEST_SANDBOX is set: tests never run $FilePath." }
        try {
            $process = Start-Process -FilePath $FilePath -ArgumentList $Arguments -Verb RunAs -WindowStyle Hidden -Wait -PassThru
            return $process.ExitCode
        } catch {
            $inner = $_.Exception
            while ($inner -and -not ($inner -is [ComponentModel.Win32Exception])) { $inner = $inner.InnerException }
            if ($inner) { return $inner.NativeErrorCode }
            return -1
        }
    }

    # The command that runs this release's get.ps1 with OPTIONS, to show:
    # "this command with -Restore" is nothing a person can type after irm | iex.
    # With SSC's local copy of it (#107), that copy: it works without the
    # network and for a release that is not published (a test build).
    function Get-SscCommand([string]$Options) {
        if ($installerCopy.Name) {
            # Hash the bytes that will actually run, not a second file read.
            # The digest is pinned in the printed command, not read from a
            # mutable sidecar. .NET SHA256 works in Windows PowerShell 5.1.
            return "& { `$b = [IO.File]::ReadAllBytes((Join-Path `$env:LOCALAPPDATA 'Sexy Shell Config\installer\$($installerCopy.Name)')); `$h = [Security.Cryptography.SHA256]::Create(); try { `$s = ([BitConverter]::ToString(`$h.ComputeHash(`$b))).Replace('-', '').ToLowerInvariant() } finally { `$h.Dispose() }; if (`$s -cne '$($installerCopy.Sha256)') { throw 'SSC recovery installer checksum mismatch; nothing was run.' }; & ([scriptblock]::Create([Text.Encoding]::UTF8.GetString(`$b))) $Options }"
        }
        return "& { `$b = (New-Object Net.WebClient).DownloadData('$releaseUrl/get.ps1'); `$sums = irm '$releaseUrl/SHA256SUMS'; `$h = [Security.Cryptography.SHA256]::Create(); try { `$s = ([BitConverter]::ToString(`$h.ComputeHash(`$b))).Replace('-', '').ToLowerInvariant() } finally { `$h.Dispose() }; if (`$sums -notmatch '(?m)^([0-9a-f]{64}) [ *]get\.ps1\r?$' -or `$Matches[1] -cne `$s) { throw 'SSC recovery installer checksum mismatch; nothing was run.' }; & ([scriptblock]::Create([Text.Encoding]::UTF8.GetString(`$b))) $Options }"
    }

    # The command Windows runs once at the next sign-in (RunOnce: at most 260
    # characters, so the chosen distribution waits in a file instead; see
    # Set-ResumeAfterReboot). Readable on purpose: no encoded command and no
    # execution policy option. It downloads the same pinned release get.ps1
    # again, like the command the user ran, and continues with -Resume.
    function Get-ResumeCommand([string]$Url) {
        $copy = Get-Variable -Name installerCopy -ValueOnly -ErrorAction SilentlyContinue
        if ($copy -and $copy.Name) {
            if ($copy.Name -notmatch '^get-v[0-9A-Za-z.-]+\.ps1$' -or $copy.Sha256 -notmatch '^[0-9a-f]{64}$') { throw 'Invalid local continuation identity.' }
            $path = Join-Path $stateFolder ("resume-$($copy.Sha256.Substring(0, 12)).ps1")
            # The window says what it is before anything slow (#90).
            $bytes = [Text.Encoding]::ASCII.GetBytes("Write-Host 'Sexy Shell Config: continuing the setup after the restart...'`r`n" + (Get-SscCommand '-Resume'))
            if (Test-Path -LiteralPath $path) {
                if ((Get-Sha256 $path) -cne (Get-Sha256Bytes $bytes)) { throw 'SSC left an edited continuation file unchanged.' }
            } else { Write-SscFile $path $bytes }
            # Native file execution respects the user's execution policy. If
            # it blocks the one-shot trigger, pending work remains available
            # through the separately printed checksum-pinned manual command.
            return 'powershell.exe -NoExit -NoProfile -File "' + $path + '"'
        }
        return 'powershell.exe -NoExit -NoProfile -Command "[Net.ServicePointManager]::SecurityProtocol=3072; ' +
            "& ([scriptblock]::Create((irm $Url -UseBasicParsing))) -Resume`""
    }

    # Adapted from Microsoft's Set-ResumeAfterReboot and Clear-ResumeAfterReboot:
    # the same per-user RunOnce value (no administrator rights; Windows removes
    # it when it runs it), but only with consent, without Windows Terminal as a
    # requirement, and without -ExecutionPolicy Bypass or -EncodedCommand.
    # The distribution chosen before the restart is kept in SSC's folder
    # (resume-distribution) and read back by -Resume.
    function Get-SscAccountSid { return [Security.Principal.WindowsIdentity]::GetCurrent().User.Value }
    function Get-SscPendingPath { return Join-Path $stateFolder 'pending-install.json' }
    function Read-SscPending {
        if (-not (Get-Variable -Name stateFolder -ValueOnly -ErrorAction SilentlyContinue)) { return $null }
        $path = Get-SscPendingPath
        if (-not (Test-Path -LiteralPath $path)) { return $null }
        $saved = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path)) -ErrorAction Stop
        foreach ($field in 'schema', 'account', 'version', 'archive', 'get', 'installer', 'remaining', 'completed', 'stage', 'tools') {
            if (-not $saved.PSObject.Properties[$field]) { throw 'Incomplete pending installation record.' }
        }
        if ($saved.stage -notin 'install', 'firmware', 'wsl-restart' -or $saved.tools -isnot [bool]) { throw 'Invalid pending options.' }
        foreach ($done in @($saved.completed | Where-Object { $null -ne $_ })) { if ($done -notmatch '^(powershell|wsl: [A-Za-z0-9._-]+)$') { throw 'Invalid completed target.' } }
        if ($saved.schema -ne 1 -or $saved.account -cne (Get-SscAccountSid) -or
                $saved.version -notmatch '^v[0-9]+\.[0-9]+\.[0-9]+(?:-(?:beta|rc)\.[1-9][0-9]*)?$' -or
                $saved.archive -notmatch '^[0-9a-f]{64}$' -or $saved.get -notmatch '^[0-9a-f]{64}$' -or
                $saved.installer.file -notmatch '^get-v[0-9A-Za-z.-]+\.ps1$' -or
                $saved.installer.sha256 -notmatch '^[0-9a-f]{64}$') { throw 'Invalid pending installation identity; nothing was resumed.' }
        $bytes = [IO.File]::ReadAllBytes((Join-Path (Get-InstallerFolder) $saved.installer.file))
        if ((Get-Sha256Bytes $bytes) -cne $saved.installer.sha256) { throw 'Pending recovery installer checksum mismatch; nothing was resumed.' }
        $text = [Text.Encoding]::UTF8.GetString($bytes)
        foreach ($line in @("    `$version = '$($saved.version)'", "    `$getSha256 = '$($saved.get)'", "    `$archiveSha256 = '$($saved.archive)'")) {
            if (-not ($text -split "`r?`n" -ccontains $line)) { throw 'Pending installer release identity mismatch.' }
        }
        foreach ($target in @($saved.remaining)) {
            if ($target.kind -notin 'powershell', 'wsl', 'wsl-platform') { throw 'Unknown pending target.' }
            if (($target.kind -eq 'wsl' -or ($target.kind -eq 'wsl-platform' -and $target.name)) -and $target.name -notmatch '^[A-Za-z0-9._-]+$') { throw 'Invalid pending distribution.' }
            if ($target.PSObject.Properties['catalog'] -and $newDistributions -cnotcontains $target.catalog) { throw 'Invalid pending catalog distribution.' }
            if ($target.kind -eq 'wsl' -and -not $target.guid) {
                $now = @(Get-WslRegistrationIds | Where-Object { $_.Name -ceq $target.name })
                if ($now.Count) {
                    $created = Get-SscCreatedMatch $target.name
                    if (-not $created -or $now.Count -ne 1 -or $created.guid -cne $now[0].Guid) { throw 'A previously absent pending distribution appeared without verified SSC creation.' }
                }
            }
            if ($target.guid) {
                $current = @(Get-WslRegistrationIds | Where-Object { $_.Name -ceq $target.name })
                if ($current.Count -ne 1 -or $current[0].Guid -cne $target.guid) { throw 'The pending WSL registration was replaced or removed; nothing was resumed.' }
            }
        }
        return $saved
    }
    function Write-SscPending($Pending) {
        New-Item -ItemType Directory -Force -Path $stateFolder | Out-Null
        Write-SscFile (Get-SscPendingPath) ((New-Object Text.UTF8Encoding $false).GetBytes((ConvertTo-Json -InputObject $Pending -Depth 8)))
    }
    function Save-SscPendingTargets($Record, [object[]]$Targets) {
        $copy = if ($Record.installerPending) { $Record.installerPending } else { $Record.installer }
        if (-not $copy -or $copy.version -cne $version -or
                (Get-Sha256 (Join-Path (Get-InstallerFolder) $copy.file)) -cne $copy.sha256) {
            throw 'SSC needs a verified local recovery copy before it can record this installation.'
        }
        $remaining = @(foreach ($target in $Targets) {
            $name = if ($target.Kind -eq 'wsl') { $target.Choice.Name } elseif ($target.Kind -eq 'wsl-platform') { [string](Get-Variable -Name Distribution -ValueOnly -ErrorAction SilentlyContinue) } else { '' }
            $guid = ''
            if ($name -and $target.Kind -eq 'wsl') {
                $registration = @(Get-WslRegistrationIds | Where-Object { $_.Name -ceq $name })
                if ($registration.Count -eq 1) { $guid = $registration[0].Guid }
            }
            $entry = [pscustomobject]@{ kind = $target.Kind; name = $name; guid = $guid }
            # A fresh instance under a name of its own (#93) keeps its catalog
            # distribution, so a resume installs the same one.
            if ($target.Kind -eq 'wsl' -and $target.Choice.PSObject.Properties['Catalog'] -and $target.Choice.Catalog -and $target.Choice.Action -eq 'install') {
                $entry | Add-Member -NotePropertyName catalog -NotePropertyValue ([string]$target.Choice.Catalog)
            }
            $entry
        })
        $previous = Read-SscPending
        $completed = @(if ($previous) { $previous.completed })
        $saved = [pscustomobject]@{ schema = 1; account = Get-SscAccountSid; version = $version
            archive = $archiveSha256; get = $getSha256; installer = $copy
            remaining = $remaining; completed = $completed; stage = 'install'; tools = [bool](Get-Variable -Name WithTools -ValueOnly -ErrorAction SilentlyContinue)
            mode = "$(Get-Variable -Name setupMode -ValueOnly -ErrorAction SilentlyContinue)" }
        Write-SscPending $saved
    }
    function Set-SscPendingStage([string]$Stage) {
        $saved = Read-SscPending
        if (-not $saved) { return }
        $saved.stage = $Stage
        Write-SscPending $saved
    }
    function Complete-SscPendingTarget([string]$Kind, [string]$Name, [switch]$Discard) {
        $saved = Read-SscPending
        if (-not $saved) { return }
        if (-not @($saved.remaining | Where-Object { $_.kind -ceq $Kind -and $_.name -ceq $Name }).Count) { return }
        $saved.remaining = @($saved.remaining | Where-Object { $_.kind -cne $Kind -or $_.name -cne $Name })
        # Explicit cancellation/restore discards only this pending setup
        # target; it is not reported as a successful SSC installation.
        if (-not $Discard) { $saved.completed = @($saved.completed) + $(if ($Name) { "$Kind`: $Name" } else { $Kind }) }
        Write-SscPending $saved
    }
    function Consume-SscResumeTrigger {
        Remove-ItemProperty -Path $runOnce -Name $resumeName -ErrorAction SilentlyContinue
    }
    function Resume-SscPending($Saved) {
        # Execute exactly the bytes whose digest was recorded, including an
        # older internal build; a newer bootstrap never silently substitutes.
        $bytes = [IO.File]::ReadAllBytes((Join-Path (Get-InstallerFolder) $Saved.installer.file))
        if ((Get-Sha256Bytes $bytes) -cne $Saved.installer.sha256) { throw 'Pending installer checksum mismatch.' }
        & ([scriptblock]::Create([Text.Encoding]::UTF8.GetString($bytes))) -Resume
    }

    function Set-ResumeAfterReboot([string]$Command, [string]$Name) {
        Set-SscPendingStage 'wsl-restart'
        if (-not (Test-Path -LiteralPath $runOnce)) { New-Item -Path $runOnce -Force | Out-Null }
        if ($Name) {
            New-Item -ItemType Directory -Path $stateFolder -Force | Out-Null
            [IO.File]::WriteAllText((Join-Path $stateFolder 'resume-distribution'), $Name)
        }
        Set-ItemProperty -Path $runOnce -Name $resumeName -Value $Command -Force
    }
    function Clear-ResumeAfterReboot {
        Remove-ItemProperty -Path $runOnce -Name $resumeName -ErrorAction SilentlyContinue
        if ($stateFolder) {
            foreach ($file in @('resume-distribution', 'resume-stage', 'pending-install.json')) {
                Remove-Item -LiteralPath (Join-Path $stateFolder $file) -Force -ErrorAction SilentlyContinue
            }
        }
    }
    # Why the continuation was registered: 'firmware' for the restart into
    # UEFI (#90), '' for the restart that finishes a WSL installation.
    function Get-ResumeStage {
        try { $stage = [IO.File]::ReadAllText((Join-Path $stateFolder 'resume-stage')).Trim() } catch { return '' }
        if ($stage -eq 'firmware') { return $stage }
        return ''
    }
    # The continuation already pending, if any, so that a failed restart
    # into UEFI puts it back as it was.
    function Get-ResumeState {
        $state = @{ Command = (Get-ItemProperty -Path $runOnce -ErrorAction SilentlyContinue).$resumeName; Files = @{} }
        foreach ($file in @('resume-distribution', 'resume-stage', 'pending-install.json')) {
            $path = Join-Path $stateFolder $file
            if (Test-Path -LiteralPath $path) { $state.Files[$file] = [IO.File]::ReadAllText($path) }
        }
        return $state
    }
    function Restore-ResumeState($State) {
        Clear-ResumeAfterReboot
        foreach ($file in $State.Files.Keys) {
            New-Item -ItemType Directory -Path $stateFolder -Force | Out-Null
            [IO.File]::WriteAllText((Join-Path $stateFolder $file), $State.Files[$file])
        }
        if ($State.Command) { Set-ItemProperty -Path $runOnce -Name $resumeName -Value $State.Command -Force }
    }

    # The restart into UEFI (#90), after both confirmations: registers the
    # continuation (stage 'firmware', the distribution, this release), then
    # runs shutdown.exe /r /fw /t 0. No /f, and no positive /t, which
    # implies /f: open apps can still stop the restart. Administrator rights
    # are asked for only if shutdown.exe is refused without them. Returns
    # $true when Windows is restarting; otherwise everything this attempt
    # registered is undone and the way by hand is shown.
    function Invoke-FirmwareRestart([string]$Name) {
        $manual = "Open UEFI as shown above, enable CPU virtualization there, then continue with the exact verified installer: $(Get-SscCommand '-Resume')"
        $command = Get-ResumeCommand "$releaseUrl/get.ps1"
        if ($command.Length -gt 260) {
            Say "SSC cannot register its continuation (Windows allows 260 characters), so it does not restart. $manual" Yellow
            return $false
        }
        $saved = Get-ResumeState
        try {
            Consume-SscResumeTrigger
            Set-ResumeAfterReboot $command $Name
            New-Item -ItemType Directory -Path $stateFolder -Force | Out-Null
            [IO.File]::WriteAllText((Join-Path $stateFolder 'resume-stage'), 'firmware')
            Set-SscPendingStage 'firmware'
        } catch {
            Restore-ResumeState $saved
            Say "SSC could not register its continuation ($($_.Exception.Message)), so it does not restart. $manual" Yellow
            return $false
        }
        $code = Invoke-NativeConsole 'shutdown.exe' @('/r', '/fw', '/t', '0')
        if ($code -eq 5 -or $code -eq 1314) {
            Say 'Windows asks for administrator permission for this restart only.'
            $code = Invoke-ElevatedProgram 'shutdown.exe' '/r /fw /t 0'
        }
        if ($code -eq 0) {
            Say 'Windows restarts into the UEFI settings now. Enable CPU virtualization there, save and exit; SSC continues after you sign in.' Green
            return $true
        }
        Restore-ResumeState $saved
        $why = if ($code -eq 1223) { 'the administrator prompt was declined' } else { "shutdown.exe ended with code $code; this PC may not support restarting into its firmware settings" }
        Say "SSC could not restart into UEFI ($why). It removed the continuation it had registered." Yellow
        Say $manual
        return $false
    }
    # The distribution Set-ResumeAfterReboot kept; empty when there is none or
    # it is not a valid name.
    function Get-ResumeDistribution {
        try { $name = [IO.File]::ReadAllText((Join-Path $stateFolder 'resume-distribution')).Trim() } catch { return '' }
        if ($name -match '^[A-Za-z0-9._-]+$') { return $name }
        return ''
    }

    # Adapted from Microsoft's Install-WslPlatform: asks first, installs only
    # the platform (wsl.exe asks Windows for administrator rights itself),
    # offers the automatic continuation, and restarts only after a yes,
    # without forcing open apps to close.
    function Install-WslPlatform([string]$Wsl, [string]$Name) {
        Say 'SSC runs inside WSL2, which is not installed on this computer yet.'
        # After the restart into UEFI, the main flow has checked again; no
        # second offer in that run (#90).
        $state = if ($firmware.Resumed) { 'checked' } else { Get-VirtualizationState }
        if ($state -eq 'disabled') {
            Say 'Hardware virtualization looks off. WSL2 needs Intel VT-x or AMD-V (SVM), turned on in the' Yellow
            Say "computer's UEFI/BIOS settings (often under CPU or Advanced). SSC does not change firmware settings." Yellow
            $identity = Get-FirmwareIdentity
            if ($identity.Virtual) {
                Say '  This looks like a virtual machine: turn on nested virtualization for it on its host.'
            } else {
                Show-FirmwareGuidance $identity
                if ($DryRun) {
                    Say 'Dry run: on a PC that starts with UEFI, SSC would offer to restart into it and to continue after you sign in.' Yellow
                } elseif ((Test-InteractiveSession) -and (Test-UefiBoot)) {
                    Say 'Recommended: SSC restarts this PC into UEFI and continues after you sign in again.' Cyan
                    if (Read-YesNo 'Restart into UEFI and continue SSC after signing back in?' $false) {
                        if (Read-YesNo 'This PC will restart now. Have you saved all your work?' $false) {
                            if (Invoke-FirmwareRestart $Name) {
                                $firmware.Restarting = $true
                                $global:LASTEXITCODE = 0
                                return
                            }
                        } else {
                            Say 'No restart. Save your work, then run SSC again, or use the manual instructions.'
                        }
                    }
                }
            }
        } elseif ($state -eq 'unknown') {
            Say 'SSC cannot tell whether hardware virtualization is on. If WSL does not start later, enable Intel VT-x or AMD-V (SVM) in UEFI.' DarkGray
        }
        if ($DryRun) {
            Say 'Dry run: SSC would ask to run wsl --install --no-distribution, then to restart.' Yellow
            $global:LASTEXITCODE = 0
            return
        }
        # Recommended (#115): the one-shot continuation after the restart is
        # part of this consent, said here; Custom asks about it apart.
        $question = if (Test-SscRecommended) { 'Install WSL now? Windows asks for administrator permission. After the restart, SSC continues once by itself when you sign in, where Windows allows it.' }
        else { 'Install WSL now? Windows asks for administrator permission.' }
        if (-not (Read-YesNo $question $true)) {
            Say 'Nothing was changed. To install WSL yourself: wsl --install --no-distribution, then run SSC again.'
            $global:LASTEXITCODE = 1
            return
        }
        # A refused administrator prompt or a failed download can be tried
        # again here, after a yes each time, without choosing the setup
        # again (#108); Windows asks for permission again itself.
        for ($attempt = 1; ; $attempt++) {
            Say ''
            Say 'Installing WSL: Windows shows its own progress and asks for administrator permission.' Cyan
            $code = Invoke-NativeConsole $Wsl @('--install', '--no-distribution')
            if ($code -eq 0) { break }
            Say "WSL was not installed (exit code $code): the permission was refused, or the installation failed (see above)." Yellow
            if ($attempt -ge 3 -or -not (Read-YesNo 'Try again? Windows asks for permission again.' $false)) {
                return Stop-Ssc 'WSL is not installed. What SSC finished before stays; run SSC again to continue.'
            }
        }
        Say 'WSL is installed. Windows needs a restart to finish.' Green
        Set-SscPendingStage 'wsl-restart'
        # Offered only when the command fits RunOnce's 260 characters and
        # this account's execution policy runs SSC's local continuation file
        # (SSC never changes or bypasses the policy).
        $command = Get-ResumeCommand "$releaseUrl/get.ps1"
        $blocked = $command -match ' -File ' -and -not (Test-SscFileRuns)
        if ($blocked) {
            Say "PowerShell's execution policy here does not run script files, so SSC cannot continue by itself after the restart." Yellow
        }
        if (-not $blocked -and $command.Length -le 260 -and (Read-SscRoutine 'Continue the SSC setup automatically after the restart, when you sign in?' $true '')) {
            Set-ResumeAfterReboot $command $Name
            Say 'SSC opens a window once after you sign in and continues from here. Closing it skips that; nothing finished is lost.' DarkGray
            Say 'To continue by hand instead (also offline), run in PowerShell:' DarkGray
        } else {
            Say 'After the restart, run in PowerShell (also offline):' DarkGray
        }
        Say "  $(Get-SscCommand '-Resume')" Cyan
        $global:LASTEXITCODE = 0
        Say ''
        Say 'Save your work first: the PC restarts right away.' Yellow
        if (Read-YesNo 'Restart now?' $false) {
            Restart-Computer
        } else {
            Say 'Restart when you are ready.'
        }
    }

    # Whether powershell.exe -File runs SSC's local continuation file under
    # this account's effective execution policy (Restricted and AllSigned do
    # not: the file is not signed). Only read, never changed.
    function Test-SscFileRuns {
        try { $policy = "$(& powershell.exe -NoLogo -NoProfile -NonInteractive -Command 'Get-ExecutionPolicy' 2>$null)".Trim() } catch { return $true }
        return $policy -notin 'Restricted', 'AllSigned'
    }

    # A registration name for a fresh CATALOG instance (#93) that none of
    # TAKEN has: Ubuntu-2, Ubuntu-3... (WSL compares names without case).
    function Get-SscFreshName([string]$Catalog, [string[]]$Taken) {
        for ($i = 2; ; $i++) {
            $name = "$Catalog-$i"
            if (-not @($Taken | Where-Object { $_ -eq $name }).Count) { return $name }
        }
    }
    # Whether NAME can be a new WSL registration's name: WSL's own
    # characters, and no registration has it (any case).
    function Test-SscFreshName([string]$Name, [string[]]$Taken) {
        return $Name -match '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$' -and -not @($Taken | Where-Object { $_ -eq $Name }).Count
    }
    # Whether this WSL installs a catalog distribution under a name of its
    # own (wsl --install --name, WSL 2.4.4 and later): its help lists it.
    # Option names are not translated.
    function Test-WslNamedInstall([string]$Wsl) {
        $help = Invoke-WslText $Wsl @('--help')
        return [bool](@($help.Lines) -match '--name\b').Count
    }
    # Adapted from Microsoft's Install-NewDistro: installs without opening it
    # and checks that WSL lists it; Ubuntu and Debian instead of Ubuntu only.
    # NAME is the new registration, CATALOG the catalog distribution (NAME
    # when empty). A name that WSL has already is refused (#93): SSC never
    # reuses an existing distribution as a fresh one, so every registration
    # it installs is noted as its own (#107).
    function Install-NewDistro([string]$Wsl, [string]$Name, [string]$Catalog) {
        if (-not $Catalog) { $Catalog = $Name }
        $before = @(Get-WslRegistrationIds)
        $free = -not @($before | Where-Object { $_.Name -eq $Name }).Count
        if (-not $free) {
            Say "Error: a WSL distribution named $Name exists already. SSC never reuses it for a fresh installation; run SSC again and choose another name." Red
            return $false
        }
        $arguments = @('--install', '--distribution', $Catalog, '--no-launch')
        if ($Name -cne $Catalog) {
            if (-not (Test-WslNamedInstall $Wsl)) {
                Say "Error: this WSL cannot install a second $Catalog under its own name ($Name). Update WSL (wsl --update; WSL 2.4.4 or later), then run SSC again. Your existing distributions were not changed." Red
                return $false
            }
            $arguments += @('--name', $Name)
        }
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            Say "Installing $Name ($Catalog from Microsoft's WSL catalog)..." Cyan
            $code = Invoke-NativeConsole $Wsl $arguments
            if (@(Get-WslDistributions $Wsl | Where-Object { $_.Name -eq $Name }).Count) {
                if ($free) {
                    Add-SscCreated $Name @($before | ForEach-Object { $_.Guid })
                    $pendingCreation = Read-SscPending
                    if ($pendingCreation) {
                        $created = Get-SscCreatedMatch $Name
                        if (-not $created) { throw 'SSC could not bind the new registration to its pending operation.' }
                        foreach ($target in @($pendingCreation.remaining | Where-Object { $_.kind -eq 'wsl' -and $_.name -ceq $Name })) { $target.guid = $created.guid }
                        Write-SscPending $pendingCreation
                    }
                }
                return $true
            }
            if ($attempt -lt 3) {
                Say "  The installation did not finish (exit code $code). Trying again in $(5 * $attempt) seconds..." Yellow
                Start-Sleep -Seconds (5 * $attempt)
            }
        }
        Say "Error: $Name could not be installed. Check the internet connection (a VPN, proxy or firewall can block it) and run SSC again." Red
        return $false
    }

    # SSC's script for a new distribution's first run (wsl/first-run.sh from
    # the release archive, whose SHA-256 is pinned), run as root with ARGUMENTS.
    # The script goes in on standard input, so no Windows path has to be
    # visible inside Linux. Returns its exit code.
    # The login shell steps print markers for SSC (changed=/bin/bash), not
    # for the reader: their standard output is dropped (#108).
    function Invoke-FirstRunScript([string]$Wsl, [string]$Name, [string[]]$Arguments) {
        $script = Join-Path (Get-SscArchive) 'wsl\first-run.sh'
        # PowerShell names are case-insensitive: not $arguments, which is $Arguments.
        $command = @('--distribution', $Name, '--user', 'root', '--exec', 'sh', '-s', '--') + $Arguments
        if ($Arguments[0] -notin 'login-shell', 'restore-login-shell') { return Invoke-NativeConsole $Wsl $command $script }
        $markers = [IO.Path]::GetTempFileName()
        try { return Invoke-NativeConsole $Wsl $command $script $markers }
        finally { Remove-Item -LiteralPath $markers -Force -ErrorAction SilentlyContinue }
    }

    # The first run of a distribution whose own setup has not run yet (#93):
    #  1. As root, before any Linux account exists, SSC checks that it is
    #     Ubuntu or Debian and installs curl if missing (first-run.sh
    #     prepare). A command run this way does not start the distribution's
    #     setup: WSL runs that only for a session without a command.
    #  2. The distribution's own setup runs unchanged in this console: you
    #     create your Linux account and password there; SSC never sees them.
    #  3. The shell that WSL opens afterwards ends at once, through a one-shot
    #     file in /etc/profile.d that acts only in this session (a random token
    #     in SSC_FIRST_RUN, passed through WSLENV), and SSC goes on by itself.
    #  4. As root, SSC removes that file again, also when step 2 failed.
    #  5. As root, SSC notes the account the setup created (first-run.sh
    #     adopt): only an account that did not exist when SSC prepared the
    #     distribution. Its login shell is the only one SSC may change, also
    #     in a later run when this one is interrupted (Set-WslLoginShell).
    # Returns ready, unsupported, failed or no-user.
    function Initialize-Distro([string]$Wsl, [string]$Name) {
        $token = [guid]::NewGuid().ToString('N')
        Say "Preparing $Name for SSC before your Linux account exists (as root: checks the system, installs curl if missing)..." Cyan
        $code = Invoke-FirstRunScript $Wsl $Name @('prepare', $token)
        if ($code -eq 3) { return 'unsupported' }
        if ($code -ne 0) {
            Say "Error: SSC could not prepare $Name (exit code $code; see above). Check the internet connection, then run SSC again: $Name stays installed and SSC continues where it stopped." Red
            # A failed prepare can still have left its file.
            [void](Invoke-FirstRunScript $Wsl $Name @('finish', $token))
            return 'failed'
        }
        $savedToken = $env:SSC_FIRST_RUN
        $savedWslEnv = $env:WSLENV
        try {
            Say "$Name asks you now to create your Linux account: choose a user name and a password." Cyan
            Say 'SSC continues by itself afterwards. (If you see a Linux prompt instead, type exit.)' DarkGray
            $env:SSC_FIRST_RUN = $token
            $env:WSLENV = if ($savedWslEnv) { "${savedWslEnv}:SSC_FIRST_RUN" } else { 'SSC_FIRST_RUN' }
            [void](Invoke-NativeConsole $Wsl @('--distribution', $Name))
        } finally {
            $env:SSC_FIRST_RUN = $savedToken
            $env:WSLENV = $savedWslEnv
            $finish = Invoke-FirstRunScript $Wsl $Name @('finish', $token)
            if ($finish -ne 0) {
                Say "SSC could not remove /etc/profile.d/00-ssc-first-run-$token.sh in $Name (exit code $finish). It acts only in SSC's own session, and SSC removes it once your account is set up." Yellow
            }
        }
        $uid = Get-WslDefaultUid $Name
        if ($uid -le 0) { return 'no-user' }
        $adopt = Invoke-FirstRunScript $Wsl $Name @('adopt', "$uid")
        if ($adopt -ne 0) {
            Say "SSC could not note your new account in $Name as the one it set up (exit code $adopt), so it leaves its login shell as it is." Yellow
        }
        return 'ready'
    }

    # Whether SSC ran the first run of this distribution: its root-owned
    # state, readable by everyone (first-run.sh).
    function Test-SscFirstRun([string]$Wsl, [string]$Name) {
        return (Invoke-WslText $Wsl @('--distribution', $Name, '--exec', 'test', '-f', '/var/lib/sexy-shell-config/wsl-first-run')).Code -eq 0
    }
    # TEXT is said once, when it happens; SHORT is its line in the summary (#108).
    # A standard shell by its friendly name for the summary (#108); any other
    # by its exact path, so that it stays identifiable.
    function Get-SscShellName([string]$Path) {
        if ($Path -match '^(/usr)?/bin/(bash|zsh|sh|dash|ksh|fish)$') {
            switch ($Matches[2]) { 'bash' { return 'Bash' } 'zsh' { return 'Zsh' } 'dash' { return 'Dash' } 'ksh' { return 'Ksh' } 'fish' { return 'Fish' } default { return 'sh' } }
        }
        return $Path
    }
    function New-LoginShellNote([string]$Status, [string]$Text, [string]$Short) {
        if (-not $Short) { $Short = $Text }
        return [pscustomobject]@{ Status = $Status; Text = $Text; Short = $Short }
    }

    # After SSC is installed and checked in a distribution whose first run
    # SSC did (Test-SscFirstRun), in this run or an earlier one that was
    # interrupted: Zsh becomes the login shell of the account created in that
    # first run, so every ordinary way into it (wsl, the Start menu, Windows
    # Terminal) opens SSC. first-run.sh login-shell decides: only that
    # account, only the shell it was created with, once; the shell it had is
    # kept for Restore-WslLoginShell. Any other account is never changed.
    # Returns a note: Status changed, already, decided (in an earlier run),
    # kept, skipped (not that account) or failed, and the text to show.
    function Set-WslLoginShell([string]$Wsl, [string]$Name) {
        $uid = Get-WslDefaultUid $Name
        if ($uid -le 0) { return (New-LoginShellNote 'failed' "SSC could not tell which account is the default user of $Name.") }
        $code = Invoke-FirstRunScript $Wsl $Name @('login-shell', "$uid")
        switch ($code) {
            0 { }
            4 { return (New-LoginShellNote 'kept' "Your account in $Name has a login shell of its own, so SSC left it. Start SSC with: zsh -l" 'Login shell: your own, kept (start SSC with zsh -l)') }
            5 { return (New-LoginShellNote 'skipped' '') }
            6 { return (New-LoginShellNote 'decided' '') }
            default { return (New-LoginShellNote 'failed' "SSC could not make Zsh the login shell in $Name (exit code $code). To do it yourself: chsh -s /usr/bin/zsh" 'Login shell: not changed (see above)') }
        }
        # Checked as that account: not root, its own HOME, Zsh as login
        # shell; and what it had before, from first-run.sh's state.
        $probe = Invoke-WslText $Wsl @('--distribution', $Name, '--exec', 'sh', '-c',
            'echo uid=$(id -u); echo shell=$(getent passwd $(id -u) | cut -d: -f7); test -O $HOME && echo home=own; sed -n s/^login-shell=/decision=/p /var/lib/sexy-shell-config/wsl-first-run')
        $values = @{}
        foreach ($line in $probe.Lines) { if ($line -match '^(uid|shell|home|decision)=(.*)$') { $values[$Matches[1]] = $Matches[2].Trim() } }
        if ($values.uid -ne "$uid" -or $values.home -ne 'own' -or $values.shell -notmatch '/zsh$') {
            return (New-LoginShellNote 'failed' "SSC could not confirm Zsh as the login shell of your account in $Name." 'Login shell: not confirmed (see above)')
        }
        if ("$($values.decision)" -match '^changed (\S+) ') {
            $original = $Matches[1]
            return (New-LoginShellNote 'changed' ("Zsh is now the login shell of the account created in $Name's first run (it was $original), so opening $Name starts SSC. " +
                "SSC changed only this new account. To go back: chsh -s $original (restoring SSC in $Name with this installer does it for you).") "Login shell: $(Get-SscShellName $original) -> Zsh")
        }
        return (New-LoginShellNote 'already' "Zsh is the login shell of the account created in $Name's first run." 'Login shell: Zsh')
    }

    # After SSC was restored in a distribution whose first run SSC did: the
    # account gets back the login shell it had, unless it is no longer the
    # Zsh SSC set (then it was changed since, and stays).
    function Restore-WslLoginShell([string]$Wsl, [string]$Name) {
        $uid = Get-WslDefaultUid $Name
        if ($uid -le 0) { return }
        # Asked first (#93): whether SSC set Zsh and Zsh still is, from
        # first-run.sh's state (readable by everyone) and the account itself.
        $probe = Invoke-WslText $Wsl @('--distribution', $Name, '--exec', 'sh', '-c',
            'echo shell=$(getent passwd $(id -u) | cut -d: -f7); sed -n s/^login-shell=/decision=/p /var/lib/sexy-shell-config/wsl-first-run')
        $values = @{}
        foreach ($line in $probe.Lines) { if ($line -match '^(shell|decision)=(.*)$') { $values[$Matches[1]] = $Matches[2].Trim() } }
        if ("$($values.decision)" -match '^changed (\S+) (\S+)$' -and $values.shell -eq $Matches[2]) {
            $original = $Matches[1]
            Say "Zsh is the login shell of your account in $Name, set by SSC when the account was created; before, it was $original."
            if (-not (Read-YesNo "Set $original back as its login shell?" $true)) {
                Say "Zsh stays the login shell in $Name. Without a configuration, Zsh offers its own first-time setup when it starts (zsh-newuser-install): press q to leave it for now, or 0 for an empty ~/.zshrc. To use $original again later, in ${Name}: chsh -s $original" DarkGray
                return
            }
        }
        $code = Invoke-FirstRunScript $Wsl $Name @('restore-login-shell', "$uid")
        switch ($code) {
            0 { Say "The account in $Name has its login shell from before SSC again." Green }
            4 { Say "The login shell of your account in $Name was changed after SSC set Zsh, so SSC left it." DarkGray }
            6 { }
            default { Say "SSC could not give your account in $Name its earlier login shell back (exit code $code). To do it yourself: chsh -s /bin/bash" Yellow }
        }
    }

    # Adapted from Microsoft's Install-TerminalProfile: one fragment file per
    # distribution, so Windows Terminal's own settings.json is never edited
    # (only its date is touched so the Terminal reloads), with a GUID derived
    # from the name (SHA-256, not MD5, which FIPS mode refuses). SSC keeps the
    # Terminal's colors and sets only the font; it does not make the profile
    # the default.
    # The GUID of SSC's Terminal profile for NAME: the same in every run.
    function Get-TerminalProfileGuid([string]$Name) {
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $hash = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("sexy-shell-config:$Name")) } finally { $sha.Dispose() }
        return '{' + ([guid]::new([byte[]]$hash[0..15])).ToString() + '}'
    }
    # The name the Terminal shows for SSC's profile for NAME. Before v1.2.0 it
    # was 'Sexy Shell Config - NAME', which Get-SscProfileNames still reads.
    function Get-TerminalProfileName([string]$Name) { return "SSC - $Name" }
    # Native package assets only: Terminal supports local image paths, and
    # MSIX manifests declare logo paths (Microsoft Learn, profile-settings
    # and app-icon-construction). No Terminal-private resource URI or download.
    function Resolve-AppxIcon([string]$Root, [string]$Relative) {
        try {
            $rootPath = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
            if ([IO.Path]::IsPathRooted($Relative) -or $Relative -notmatch '(?i)\.(png|ico|jpg|jpeg)$') { return '' }
            $path = [IO.Path]::GetFullPath((Join-Path $Root $Relative))
            if (-not $path.StartsWith($rootPath, [StringComparison]::OrdinalIgnoreCase)) { return '' }
            if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
            $stem = [IO.Path]::GetFileNameWithoutExtension($path)
            $extension = [IO.Path]::GetExtension($path)
            $pattern = '^' + [regex]::Escape($stem) + '\.scale-[0-9]+' + [regex]::Escape($extension) + '$'
            $files = @(Get-ChildItem -LiteralPath (Split-Path $path -Parent) -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match $pattern } | Sort-Object Name)
            if ($files.Count) { return $files[0].FullName }
        } catch { }
        return ''
    }
    function Get-SscAppxPackages {
        if (-not (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue)) { return @() }
        return @(Get-AppxPackage -ErrorAction Stop)
    }
    # A modern (.wsl) distribution has no package. WSL itself generates its
    # Windows Terminal profile with the icon the distribution ships
    # (learn.microsoft.com, build-custom-distro). SSC reads that WSL-written
    # fragment (TerminalProfilePath of the registration) and uses its icon
    # only when the fragment is one profile that names this exact
    # registration GUID and the icon is an existing local .ico or .png file.
    # Anything else, an imported distribution included, gives '' (the
    # Terminal's own default icon). Nothing is written or downloaded.
    function Get-WslFragmentIcon($Registration) {
        try {
            $property = $Registration.PSObject.Properties['TerminalProfilePath']
            $id = "$($Registration.PSChildName)"
            if (-not $property -or -not "$($property.Value)" -or $id -notmatch '^\{[0-9A-Fa-f-]{36}\}$') { return '' }
            $text = [IO.File]::ReadAllText([Environment]::ExpandEnvironmentVariables("$($property.Value)"))
            $profiles = @((ConvertFrom-Json -InputObject $text).profiles)
            if ($profiles.Count -ne 1 -or $text.IndexOf($id, [StringComparison]::OrdinalIgnoreCase) -lt 0 -or -not $profiles[0].PSObject.Properties['icon']) { return '' }
            $icon = [Environment]::ExpandEnvironmentVariables("$($profiles[0].icon)")
            if ($icon -notmatch '^[A-Za-z]:\\' -or $icon -notmatch '(?i)\.(ico|png)$') { return '' }
            if (Test-Path -LiteralPath $icon -PathType Leaf) { return [IO.Path]::GetFullPath($icon) }
        } catch { }
        return ''
    }
    function Get-TerminalNativeIcon([string]$Name) {
        try {
            if ($Name -eq 'PowerShell 7') { $family = 'Microsoft.PowerShell_8wekyb3d8bbwe' }
            else {
                $registration = Get-WslRegistration $Name
                if (-not $registration) { return '' }
                if (-not $registration.PSObject.Properties['PackageFamilyName'] -or -not "$($registration.PackageFamilyName)") { return Get-WslFragmentIcon $registration }
                $family = "$($registration.PackageFamilyName)"
            }
            if (-not $family) { return '' }
            $packages = @(Get-SscAppxPackages | Where-Object { $_.PackageFamilyName -ceq $family })
            if ($packages.Count -ne 1) { return '' }
            $root = "$($packages[0].InstallLocation)"
            $xml = New-Object Xml.XmlDocument
            $xml.XmlResolver = $null
            $xml.Load((Join-Path $root 'AppxManifest.xml'))
            $logos = @($xml.SelectNodes("//*[local-name()='Applications']/*[local-name()='Application']/*[local-name()='VisualElements']/@Square44x44Logo"))
            if ($logos.Count -ne 1) { return '' }
            return Resolve-AppxIcon $root $logos[0].Value
        } catch { return '' }
    }

    # Windows Terminal's own profile for a WSL distribution (#109): the GUID
    # its WSL profile generator (Windows.Terminal.Wsl) gives NAME, a version 5
    # UUID of the name in UTF-16 in the Terminal's namespace.
    function Get-WslGeneratorGuid([string]$Name) {
        $space = ([guid]'{2bde4a90-d05f-401c-9492-e40884ead1d8}').ToByteArray()
        [Array]::Reverse($space, 0, 4); [Array]::Reverse($space, 4, 2); [Array]::Reverse($space, 6, 2)
        $sha = [Security.Cryptography.SHA1]::Create()
        try { $hash = $sha.ComputeHash([byte[]](@($space) + @([Text.Encoding]::Unicode.GetBytes($Name)))) } finally { $sha.Dispose() }
        $bytes = [byte[]]$hash[0..15]
        $bytes[6] = ($bytes[6] -band 0x0f) -bor 0x50
        $bytes[8] = ($bytes[8] -band 0x3f) -bor 0x80
        [Array]::Reverse($bytes, 0, 4); [Array]::Reverse($bytes, 4, 2); [Array]::Reverse($bytes, 6, 2)
        return '{' + ([guid]::new($bytes)).ToString() + '}'
    }
    # Whether the one Windows Terminal settings file turns off the profile
    # source SOURCE (disabledProfileSources).
    function Test-TerminalSourceDisabled([string]$Source) {
        $files = @(Get-TerminalSettingsFiles)
        if ($files.Count -ne 1) { return $false }
        try { $text = (Read-ProfileText $files[0]).Text } catch { return $false }
        $list = [regex]::Match($text, '"disabledProfileSources"\s*:\s*\[([^\]]*)\]')
        return $list.Success -and $list.Groups[1].Value -match ('"' + [regex]::Escape($Source) + '"')
    }
    # Windows Terminal's own profile for WSL distribution NAME (#109), as
    # @{ Guid; Label; Source; Problem }, or $null for a name WSL has not
    # registered. A modern distribution's profile is the one in the fragment WSL
    # wrote for this exact registration (TerminalProfilePath); any other is
    # the one the Terminal's WSL generator makes. Problem says why it cannot
    # be used: SSC cannot tell which it is, hidden, its command line changed,
    # or its source turned off.
    # Read only: nothing is written or started.
    function Get-WslNativeProfile([string]$Name) {
        $registration = Get-WslRegistration $Name
        if (-not $registration) { return $null }
        $id = "$($registration.PSChildName)"
        $property = $registration.PSObject.Properties['TerminalProfilePath']
        if ($property -and "$($property.Value)") {
            $unknown = [pscustomobject]@{ Guid = ''; Label = $Name; Source = 'fragment'; Problem = 'SSC cannot tell which Windows Terminal profile WSL made for it' }
            try {
                $text = [IO.File]::ReadAllText([Environment]::ExpandEnvironmentVariables("$($property.Value)"))
                # WSL's fragment also hides the generator's profile for the
                # distribution with an "updates" entry (seen on WSL 2.x): only
                # entries that are profiles of their own count.
                $items = @((ConvertFrom-Json -InputObject $text).profiles | Where-Object { -not $_.PSObject.Properties['updates'] })
            } catch { return $unknown }
            if ($items.Count -ne 1 -or -not $items[0].PSObject.Properties['guid'] -or "$($items[0].guid)" -notmatch '^\{[0-9A-Fa-f-]{36}\}$' -or
                $id -notmatch '^\{[0-9A-Fa-f-]{36}\}$' -or $text.IndexOf($id, [StringComparison]::OrdinalIgnoreCase) -lt 0) { return $unknown }
            $guid = "$($items[0].guid)"
            $label = if ($items[0].PSObject.Properties['name'] -and "$($items[0].name)".Trim()) { "$($items[0].name)" } else { $Name }
            $source = 'fragment'
        } else {
            $guid = Get-WslGeneratorGuid $Name
            $label = $Name
            $source = 'generator'
        }
        $problem = ''
        $override = Get-TerminalProfileOverride $guid
        if ($override -and $override.Ambiguous) { $problem = 'SSC cannot read its entry in Windows Terminal''s settings unambiguously' }
        elseif ($override) {
            if ("$($override.Name)".Trim()) { $label = $override.Name }
            if ($null -ne $override.CommandLine) { $problem = 'its command line was changed in Windows Terminal''s settings' }
            elseif ($override.Hidden) { $problem = 'it is hidden in Windows Terminal' }
        }
        if (-not $problem -and $source -eq 'generator' -and (Test-TerminalSourceDisabled 'Windows.Terminal.Wsl')) {
            $problem = 'Windows Terminal''s WSL profiles are turned off in its settings'
        }
        return [pscustomobject]@{ Guid = $guid; Label = $label; Source = $source; Problem = $problem }
    }
    # The login shell of the default user of distribution NAME, as a path, or ''.
    function Get-WslLoginShell([string]$Wsl, [string]$Name) {
        $probe = Invoke-WslText $Wsl @('--distribution', $Name, '--exec', 'sh', '-c', 'getent passwd $(id -u) | cut -d: -f7')
        if ($probe.Code -ne 0) { return '' }
        return "$(@($probe.Lines | Where-Object { "$_".Trim() })[0])".Trim()
    }
    # Which Windows Terminal profile opens SSC's Zsh in NAME (#109, #93):
    # Windows Terminal's own profile when it can be used and opens the login
    # shell, which is Zsh; otherwise SSC adds a profile of its own, and Why
    # says why. Returns @{ Native; Why }.
    function Get-WslTerminalReuse([string]$Wsl, [string]$Name) {
        $native = Get-WslNativeProfile $Name
        if (-not $native) { return @{ Native = $null; Why = '' } }
        if ($native.Problem) { return @{ Native = $null; Why = "Windows Terminal's own '$($native.Label)' profile is not used: $($native.Problem)." } }
        $shell = Get-WslLoginShell $Wsl $Name
        if ($shell -notmatch '/zsh$') {
            $what = if ($shell) { Get-SscShellName $shell } else { 'another shell' }
            return @{ Native = $null; Why = "Windows Terminal's own '$($native.Label)' profile opens your login shell ($what), not Zsh." }
        }
        return @{ Native = $native; Why = '' }
    }

    function Get-TerminalFragment([string]$Name, [string]$CommandLine) {
        $item = @{
            guid = Get-TerminalProfileGuid $Name
            name = Get-TerminalProfileName $Name
            font = @{ face = 'MesloLGS NF' }
        }
        if ($CommandLine) {
            # PowerShell 7 starts in the home folder, not in the folder the
            # Terminal itself started in (System32 when Windows starts it).
            $item.commandline = $CommandLine
            $item.startingDirectory = '%USERPROFILE%'
        } else {
            # SSC's profile starts SSC's Zsh, also where the login shell is another one.
            $item.commandline = "wsl.exe --distribution $Name --cd ~ --exec /usr/bin/zsh -l"
        }
        $icon = Get-TerminalNativeIcon $Name
        if ($icon) { $item.icon = $icon }
        return ConvertTo-Json -InputObject @{ profiles = @($item) } -Depth 5
    }
    function Get-TerminalFolder { return Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\Fragments\Sexy Shell Config' }
    function Test-WindowsTerminal {
        return [bool](Get-Command wt.exe -ErrorAction SilentlyContinue) -or
            (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal'))
    }
    # Writes SSC's fragment for NAME (COMMANDLINE and FILE as for
    # Get-TerminalFragment; FILE defaults to NAME.json) and returns its path.
    # A file already there is replaced only when the record lists it and it
    # still has what SSC wrote; any other file is left as it is and $null is
    # returned, also one with SSC's content that was there before SSC. The
    # record entry is saved before the file is written.
    function Install-TerminalProfile([string]$Name, $Record, [string]$CommandLine, [string]$File) {
        $folder = Get-TerminalFolder
        if (-not $File) {
            $File = "$($Name.ToLowerInvariant()).json"
            # A named WSL instance may be called powershell-7. Its fragment
            # must not replace the native engine's reserved file.
            if ($Name -ne 'PowerShell 7' -and $File -eq 'powershell-7.json') {
                $File = 'wsl-' + (Get-TerminalProfileGuid $Name).Trim('{', '}') + '.json'
            }
        }
        $path = Join-Path $folder $File
        $bytes = (New-Object Text.UTF8Encoding $false).GetBytes((Get-TerminalFragment $Name $CommandLine))
        $sha = Get-Sha256Bytes $bytes
        $entry = @($Record.profiles | Where-Object { $_.file -eq $path })[0]
        if (Test-Path -LiteralPath $path) {
            # Only a file the record lists is SSC's: one that was there
            # before SSC stays the user's, even with the same content.
            if (-not $entry) { return $null }
            try {
                $existing = @((ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path))).profiles)
                if ($existing.Count -ne 1 -or $existing[0].guid -ne (Get-TerminalProfileGuid $Name)) { return $null }
            } catch { return $null }
            $current = Get-Sha256 $path
            if ($current -ne $sha -and $current -ne $entry.sha256) { return $null }
        }
        if ($entry) { $entry.sha256 = $sha } else { $Record.profiles += @{ file = $path; sha256 = $sha } }
        # Identity belongs to the ownership record, not the mutable label.
        $identity = @((ConvertFrom-Json -InputObject ([Text.Encoding]::UTF8.GetString($bytes))).profiles)[0]
        if (-not $entry) { $entry = @($Record.profiles | Where-Object { $_.file -eq $path })[0] }
        $kind = if ($Name -eq 'PowerShell 7') { 'powershell' } else { 'wsl' }
        $registration = ''
        if ($kind -eq 'wsl') {
            $matches = @(Get-WslRegistrationIds | Where-Object { $_.Name -ceq $Name })
            if ($matches.Count -eq 1) { $registration = $matches[0].Guid }
        }
        foreach ($pair in @(@('target', $Name), @('guid', "$($identity.guid)"), @('commandline', "$($identity.commandline)"), @('kind', $kind), @('registration', $registration))) {
            if ($entry -is [Collections.IDictionary]) { $entry[$pair[0]] = $pair[1] }
            else { $entry | Add-Member -NotePropertyName $pair[0] -NotePropertyValue $pair[1] -Force }
        }
        Save-SscRecord $Record
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        Write-SscFile $path $bytes
        $rename = Update-TerminalLegacyName $Name
        if ($rename) { Say $rename Yellow }
        foreach ($file in @(Get-TerminalSettingsFiles)) {
            try { (Get-Item -LiteralPath $file).LastWriteTime = Get-Date } catch { }
        }
        return $path
    }

    # Windows Terminal's own profile NATIVE (Get-WslNativeProfile) for WSL
    # distribution NAME, with SSC's font (#109): a fragment of SSC's that
    # only updates that profile, so the Terminal lists no second entry and
    # the native name and icon stay. Restoring removes only this fragment,
    # never the Terminal's own profile. SSC's earlier profile for NAME goes,
    # when it is still as SSC wrote it, with the Terminal's copy of it; a
    # default SSC set to it moves to the native profile, a default the user
    # chose keeps it. Returns @{ Path; Notes }; Path is $null when a file
    # SSC did not write is in the way.
    function Install-TerminalNativeProfile([string]$Name, $Record, $Native) {
        $folder = Get-TerminalFolder
        $path = Join-Path $folder ('native-' + (Get-TerminalProfileGuid $Name).Trim('{', '}') + '.json')
        $notes = @()
        $item = [ordered]@{ updates = $Native.Guid; font = @{ face = 'MesloLGS NF' } }
        $bytes = (New-Object Text.UTF8Encoding $false).GetBytes((ConvertTo-Json -InputObject @{ profiles = @($item) } -Depth 5))
        $sha = Get-Sha256Bytes $bytes
        $entry = @($Record.profiles | Where-Object { $_.file -eq $path })[0]
        if (Test-Path -LiteralPath $path) {
            if (-not $entry) { return @{ Path = $null; Notes = $notes } }
            $current = Get-Sha256 $path
            if ($current -ne $sha -and $current -ne $entry.sha256) { return @{ Path = $null; Notes = $notes } }
        }
        $registration = ''
        $ids = @(Get-WslRegistrationIds | Where-Object { $_.Name -ceq $Name })
        if ($ids.Count -eq 1) { $registration = $ids[0].Guid }
        if (-not $entry) { $Record.profiles += @{ file = $path; sha256 = $sha }; $entry = @($Record.profiles | Where-Object { $_.file -eq $path })[0] }
        foreach ($pair in @(@('sha256', $sha), @('target', $Name), @('guid', $Native.Guid), @('commandline', ''), @('kind', 'wsl-native'), @('registration', $registration), @('label', $Native.Label))) {
            if ($entry -is [Collections.IDictionary]) { $entry[$pair[0]] = $pair[1] }
            else { $entry | Add-Member -NotePropertyName $pair[0] -NotePropertyValue $pair[1] -Force }
        }
        Save-SscRecord $Record
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        Write-SscFile $path $bytes
        # SSC's own profile for NAME from an earlier run: now a duplicate.
        $files = @(Get-TerminalSettingsFiles)
        $default = $null
        if ($files.Count -eq 1) { try { $default = Find-JsoncTopLevelString (Read-ProfileText $files[0]).Text 'defaultProfile' } catch { } }
        foreach ($old in @($Record.profiles | Where-Object { "$(Get-SscProfileField $_ 'kind')" -cne 'wsl-native' -and (Test-SscWslProfileEntry $_ $Name) })) {
            $guid = Get-SscEntryGuid $old
            $label = Get-TerminalProfileName $Name
            if ($guid -and $default -and $default.Raw -eq ('"' + $guid + '"')) {
                if (-not ($Record.terminal -and "$($Record.terminal.value)" -eq ('"' + $guid + '"'))) {
                    $notes += "SSC keeps its profile '$label': new Windows Terminal tabs open it, as you chose."
                    continue
                }
                $problem = Set-TerminalDefaultProfile $Record $Name $Native.Guid $Native.Label
                if ($problem) { $notes += "SSC keeps its profile '$label'. $problem"; continue }
                $notes += "New Windows Terminal tabs open '$($Native.Label)' now, instead of '$label'."
            }
            if (Test-Path -LiteralPath "$($old.file)") {
                if ((Get-Sha256 "$($old.file)") -ne "$($old.sha256)") { $notes += "SSC keeps its profile '$label': it has your changes."; continue }
                try { Remove-Item -LiteralPath "$($old.file)" -Force -ErrorAction Stop } catch { $notes += "SSC could not remove its profile '$label' ($($_.Exception.Message))."; continue }
            }
            if ($guid) {
                $stub = Remove-TerminalProfileStub $Name $guid
                if ($stub.Text) { $notes += $stub.Text }
            }
            $Record.profiles = @($Record.profiles | Where-Object { $_.file -ne $old.file })
            Save-SscRecord $Record
            $notes += "Removed SSC's duplicate profile '$label'."
        }
        foreach ($file in $files) { try { (Get-Item -LiteralPath $file).LastWriteTime = Get-Date } catch { } }
        return @{ Path = $path; Notes = $notes }
    }

    # SSC's font fragment for the native profile of NAME, when SSC adds its
    # own profile for NAME instead (#109): one profile per distribution.
    # Only while the file is as SSC wrote it.
    function Remove-TerminalNativeFragment([string]$Name, $Record) {
        foreach ($entry in @($Record.profiles | Where-Object { "$(Get-SscProfileField $_ 'kind')" -ceq 'wsl-native' -and "$(Get-SscProfileField $_ 'target')" -ceq $Name })) {
            $path = "$($entry.file)"
            if (-not (Test-InFolder $path (Get-TerminalFolder) '.json')) { continue }
            if (Test-Path -LiteralPath $path) {
                if ((Get-Sha256 $path) -ne "$($entry.sha256)") { continue }
                try { Remove-Item -LiteralPath $path -Force -ErrorAction Stop } catch { continue }
            }
            $Record.profiles = @($Record.profiles | Where-Object { $_.file -ne $path })
            Save-SscRecord $Record
        }
    }

    # Before v1.2.0 SSC's profiles were named 'Sexy Shell Config - NAME'. The
    # Terminal copies a fragment profile's name into its settings.json when it
    # first shows it, and that copy wins over the fragment's new name (#109).
    # Only that copy is renamed, in the one profile entry with SSC's GUID for
    # NAME and exactly the old name: a name the user gave it stays, as does
    # every other setting. Backed up first and written only while the file
    # still has what SSC read. Returns what to do by hand, or ''.
    function Update-TerminalLegacyName([string]$Name) {
        $legacy = "Sexy Shell Config - $Name"
        $guid = [regex]::Escape((Get-TerminalProfileGuid $Name))
        $pattern = '\{(?:[^{}]|\{[^{}]*\})*"guid"\s*:\s*"' + $guid + '"(?:[^{}]|\{[^{}]*\})*\}'
        $nameValue = '"name"\s*:\s*"' + [regex]::Escape($legacy) + '"'
        foreach ($path in @(Get-TerminalSettingsFiles)) {
            try { $read = Read-ProfileText $path } catch { continue }
            $objects = @([regex]::Matches($read.Text, $pattern, 'IgnoreCase') | Where-Object { [regex]::IsMatch($_.Value, $nameValue) })
            if (-not $objects.Count) { continue }
            $manual = "In Windows Terminal: Settings, '$legacy', Name: $(Get-TerminalProfileName $Name)."
            if ($objects.Count -ne 1 -or @([regex]::Matches($objects[0].Value, $nameValue)).Count -ne 1) { return "SSC did not rename its old profile name. $manual" }
            $object = $objects[0]
            $renamed = [regex]::Replace($object.Value, $nameValue, ('"name": "' + (Get-TerminalProfileName $Name) + '"'))
            $backups = Join-Path $stateFolder 'terminal'
            try {
                New-Item -ItemType Directory -Path $backups -Force | Out-Null
                Copy-Item -LiteralPath $path -Destination (Join-Path $backups ('settings-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-name.json')) -Force
                $text = $read.Text.Substring(0, $object.Index) + $renamed + $read.Text.Substring($object.Index + $object.Length)
                Write-ProfileText $path $text $read.Encoding $read.Sha256
            } catch { return "SSC did not rename its old profile name: $($_.Exception.Message) $manual" }
        }
        return ''
    }
    # What Windows Terminal's settings.json holds for the profile with GUID
    # (#94): the user's own name, command line and hidden flag there win over
    # the fragment's. Read only, from the one settings file, with the same
    # scan as the legacy rename. $null when there is no such entry (or no
    # single settings file); Ambiguous when SSC cannot tell, so it does not
    # guess. Only the entry's own keys count, not those of nested objects.
    function Get-TerminalProfileOverride([string]$Guid) {
        $files = @(Get-TerminalSettingsFiles)
        if ($files.Count -ne 1) { return $null }
        try { $text = (Read-ProfileText $files[0]).Text } catch { return @{ Ambiguous = $true } }
        $guidValue = '"guid"\s*:\s*"' + [regex]::Escape($Guid) + '"'
        $entries = @([regex]::Matches($text, $guidValue, 'IgnoreCase')).Count
        if (-not $entries) { return $null }
        $pattern = '\{(?:[^{}]|\{[^{}]*\})*' + $guidValue + '(?:[^{}]|\{[^{}]*\})*\}'
        $objects = @([regex]::Matches($text, $pattern, 'IgnoreCase'))
        if ($entries -ne 1 -or $objects.Count -ne 1) { return @{ Ambiguous = $true } }
        $own = [regex]::Replace($objects[0].Value.Substring(1, $objects[0].Length - 2), '\{[^{}]*\}', '{}')
        $result = @{ Ambiguous = $false; Name = $null; CommandLine = $null; Hidden = $false; Source = $null }
        foreach ($pair in @(@('name', 'Name'), @('commandline', 'CommandLine'), @('source', 'Source'))) {
            $values = @([regex]::Matches($own, '"' + $pair[0] + '"\s*:\s*("(?:[^"\\]|\\.)*")'))
            if ($values.Count -gt 1) { return @{ Ambiguous = $true } }
            if ($values.Count) {
                try { $result[$pair[1]] = [string](ConvertFrom-Json -InputObject $values[0].Groups[1].Value) } catch { return @{ Ambiguous = $true } }
            }
        }
        $result.Hidden = [regex]::IsMatch($own, '"hidden"\s*:\s*true')
        return $result
    }
    # What Windows Terminal opens for the default profile value RAW (a JSON
    # string token, as recorded) (#107, #94): @{ Ok; Name; Why }. A profile
    # is not Ok when Windows Terminal would not open what its name says:
    # its settings entry is all that is left of a WSL distribution that is
    # no longer registered (removed, or installed again under a new
    # identity) or of a fragment that is gone, or it has no command line;
    # Windows Terminal then opens Command Prompt under that name. Also not
    # Ok: hidden, or no profile with that GUID at all. Profiles SSC cannot
    # check (another program's, a name instead of a GUID, two settings
    # files) are Ok: they are the user's. Read only.
    function Resolve-TerminalProfile([string]$Raw) {
        try { $value = [string](ConvertFrom-Json -InputObject $Raw) } catch { $value = '' }
        if ($value -notmatch '^\{[0-9A-Fa-f-]{36}\}$' -or @(Get-TerminalSettingsFiles).Count -ne 1) { return @{ Ok = $true; Name = ''; Why = '' } }
        $key = $value.ToLowerInvariant()
        $builtin = @{ '{61c54bbd-c2c6-5271-96e7-009a87ff44bf}' = 'Windows PowerShell'; '{0caa0dad-35be-5f56-a8ff-afceeeaa6101}' = 'Command Prompt'
            '{574e775e-4f2a-5b96-ac1e-a2962a402336}' = 'PowerShell'; '{b453ae62-4e3d-5e58-b989-0a998ec441b8}' = 'Azure Cloud Shell' }
        # The profiles of the distributions WSL has now, by GUID.
        $wsl = @{}
        foreach ($registration in @(Get-WslRegistrationIds)) {
            $native = Get-WslNativeProfile $registration.Name
            if ($native -and $native.Guid) { $wsl[$native.Guid.ToLowerInvariant()] = $native.Label }
        }
        # SSC's own fragments that are still there.
        $own = @{}
        foreach ($file in @(Get-ChildItem -LiteralPath (Get-TerminalFolder) -Filter '*.json' -File -ErrorAction SilentlyContinue)) {
            try { foreach ($item in @((ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($file.FullName))).profiles)) { if ($item.PSObject.Properties['guid']) { $own["$($item.guid)".ToLowerInvariant()] = "$($item.name)" } } } catch { }
        }
        $entry = Get-TerminalProfileOverride $value
        if ($entry -and $entry.Ambiguous) { return @{ Ok = $true; Name = ''; Why = '' } }
        if (-not $entry) {
            # Not saved in the settings yet: a profile the Terminal generates.
            foreach ($known in @($wsl, $own, $builtin)) { if ($known.ContainsKey($key)) { return @{ Ok = $true; Name = $known[$key]; Why = '' } } }
            return @{ Ok = $false; Name = ''; Why = 'Windows Terminal has no profile with it' }
        }
        $name = if ("$($entry.Name)".Trim()) { "$($entry.Name)" } elseif ($builtin.ContainsKey($key)) { $builtin[$key] } else { '' }
        if ($entry.Hidden) { return @{ Ok = $false; Name = $name; Why = 'it is hidden in Windows Terminal' } }
        if ($null -ne $entry.CommandLine) { return @{ Ok = $true; Name = $name; Why = '' } }
        $source = "$($entry.Source)"
        $cmd = 'so Windows Terminal would open Command Prompt under that name'
        if ($source -match '(?i)wsl') {
            if ($wsl.ContainsKey($key)) { return @{ Ok = $true; Name = $name; Why = '' } }
            return @{ Ok = $false; Name = $name; Why = "its WSL distribution is no longer registered (removed, or installed again), $cmd" }
        }
        if ($source -ceq 'Sexy Shell Config') {
            if ($own.ContainsKey($key)) { return @{ Ok = $true; Name = $name; Why = '' } }
            return @{ Ok = $false; Name = $name; Why = "SSC's profile for it was removed, $cmd" }
        }
        if ($source -or $builtin.ContainsKey($key)) { return @{ Ok = $true; Name = $name; Why = '' } }
        return @{ Ok = $false; Name = $name; Why = "it has no command line, $cmd" }
    }
    # A valid profile for new tabs instead of an invalid default from before
    # SSC (#107): Windows PowerShell or a registered distribution's own
    # profile, by number; Enter (or no input) keeps the current default.
    # Returns @{ Raw; Name }, or $null to keep it.
    function Read-TerminalReplacement {
        $choices = @([pscustomobject]@{ Raw = '"{61c54bbd-c2c6-5271-96e7-009a87ff44bf}"'; Name = 'Windows PowerShell' })
        foreach ($registration in @(Get-WslRegistrationIds)) {
            $native = Get-WslNativeProfile $registration.Name
            if ($native -and $native.Guid -and -not $native.Problem) { $choices += [pscustomobject]@{ Raw = '"' + $native.Guid + '"'; Name = $native.Label } }
        }
        $keep = $choices.Count + 1
        Say 'Which profile should new Windows Terminal windows and tabs open instead?'
        for ($i = 0; $i -lt $choices.Count; $i++) { Say "  $($i + 1)) $($choices[$i].Name)" }
        # What new tabs open now, by name (#108); no placeholder.
        $current = Get-TerminalCurrentDefault
        Say "  $keep) Keep the current default for now$(if ($current) { " ($current)" })"
        while ($true) {
            Reset-TerminalInputMode
            $answer = Read-Host "Default profile [1-$keep, Enter for $keep]"
            if ($null -eq $answer) { return $null }
            $answer = "$answer".Trim()
            if ($answer -eq '' -or $answer -eq "$keep") { return $null }
            $number = 0
            if ([int]::TryParse($answer, [ref]$number) -and $number -ge 1 -and $number -lt $keep) { return $choices[$number - 1] }
            Say "  Enter a number from 1 to $keep (Enter keeps the current default)." Yellow
        }
    }

    # After SSC removes its fragment for NAME (#107): Windows Terminal's own
    # copy of that profile in settings.json, which it wrote when it first
    # showed the profile, goes too, so the profile does not stay in the list.
    # Only the one entry with SSC's GUID for NAME, and only while it holds
    # nothing of the user's: its keys are guid, name (SSC's name, old or new),
    # hidden (false) and source, nothing else. Backed up first and written
    # only while the file still has what SSC read. Returns @{ Status; Text }:
    # Status none (no entry), removed, kept (the user's changes are in it) or
    # failed; Text says what to do by hand, or ''.
    function Remove-TerminalProfileStub([string]$Name, [string]$Guid) {
        if (-not $Guid) { $Guid = Get-TerminalProfileGuid $Name }
        $names = @((Get-TerminalProfileName $Name), "Sexy Shell Config - $Name")
        $result = @{ Status = 'none'; Text = '' }
        $guidValue = '"guid"\s*:\s*"' + [regex]::Escape($Guid) + '"'
        $pattern = '\{(?:[^{}]|\{[^{}]*\})*' + $guidValue + '(?:[^{}]|\{[^{}]*\})*\}'
        foreach ($path in @(Get-TerminalSettingsFiles)) {
            try { $read = Read-ProfileText $path } catch { continue }
            if (-not [regex]::IsMatch($read.Text, $guidValue, 'IgnoreCase')) { continue }
            $manual = "In Windows Terminal: Settings, the profile '$($names[0])', Delete profile."
            $objects = @([regex]::Matches($read.Text, $pattern, 'IgnoreCase'))
            if ($objects.Count -ne 1 -or @([regex]::Matches($read.Text, $guidValue, 'IgnoreCase')).Count -ne 1) {
                return @{ Status = 'kept'; Text = "SSC cannot tell its profile entry in $path apart, so it stays. $manual" }
            }
            $object = $objects[0]
            $stub = $false
            try {
                $item = ConvertFrom-Json -InputObject $object.Value -ErrorAction Stop
                $keys = @($item.PSObject.Properties.Name)
                $stub = -not @($keys | Where-Object { $_ -notin 'guid', 'name', 'hidden', 'source' }).Count -and
                    $names -contains [string]$item.name -and
                    (-not $item.PSObject.Properties['hidden'] -or $item.hidden -eq $false) -and
                    (-not $item.PSObject.Properties['source'] -or $item.source -is [string])
            } catch { $stub = $false }
            if (-not $stub) {
                return @{ Status = 'kept'; Text = "Windows Terminal's entry for '$($names[0])' has your own changes, so it stays. $manual" }
            }
            # The entry and one comma next to it, so the list stays valid
            # JSON; anything but white space next to it, and SSC leaves it.
            $start = $object.Index; $end = $object.Index + $object.Length
            $after = [regex]::Match($read.Text.Substring($end), '^\s*,')
            if ($after.Success) { $end += $after.Length }
            else {
                $before = [regex]::Match($read.Text.Substring(0, $start), ',\s*$')
                if ($before.Success) { $start = $before.Index }
                elseif (-not [regex]::IsMatch($read.Text.Substring(0, $start), '\[\s*$') -or -not [regex]::IsMatch($read.Text.Substring($end), '^\s*\]')) {
                    return @{ Status = 'kept'; Text = "SSC cannot remove its profile entry from $path safely, so it stays. $manual" }
                }
            }
            if ($DryRun) { return @{ Status = 'removed'; Text = "Would remove Windows Terminal's entry for '$($names[0])' from $path" } }
            try {
                $backups = Join-Path $stateFolder 'terminal'
                New-Item -ItemType Directory -Path $backups -Force | Out-Null
                Copy-Item -LiteralPath $path -Destination (Join-Path $backups ('settings-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-profile.json')) -Force
                Write-ProfileText $path ($read.Text.Substring(0, $start) + $read.Text.Substring($end)) $read.Encoding $read.Sha256
                $result = @{ Status = 'removed'; Text = '' }
            } catch { return @{ Status = 'failed'; Text = "SSC could not remove its profile entry from $($path): $($_.Exception.Message) $manual" } }
        }
        return $result
    }
    # Windows Terminal's settings.json files that exist: the Store version,
    # its Preview, an unpackaged install (Microsoft's documented places).
    function Get-TerminalSettingsCandidates {
        return @(foreach ($settings in @(
                'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json',
                'Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json',
                'Microsoft\Windows Terminal\settings.json')) { Join-Path $env:LOCALAPPDATA $settings })
    }
    function Get-TerminalSettingsFiles {
        return @(Get-TerminalSettingsCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
    }

    # The top-level "KEY": "value" of Windows Terminal's settings.json, which
    # may have comments and trailing commas, so it is scanned, not parsed:
    # strings, // and /* */ comments are skipped, and only the outermost
    # object counts. Returns @{ Index; Length; Raw } of the value's string
    # token, quotes included, or $null when the key is missing, there more
    # than once, or not a string: SSC then does not guess.
    function Find-JsoncTopLevelString([string]$Text, [string]$Key) {
        $want = '"' + $Key + '"'
        $depth = 0; $i = 0; $n = $Text.Length
        $lastKey = $null; $expectValue = $false; $keys = 0; $found = $null
        while ($i -lt $n) {
            $c = $Text[$i]
            if ($c -eq '/' -and $i + 1 -lt $n -and $Text[$i + 1] -eq '/') {
                $end = $Text.IndexOf("`n", $i)
                $i = if ($end -lt 0) { $n } else { $end }
                continue
            }
            if ($c -eq '/' -and $i + 1 -lt $n -and $Text[$i + 1] -eq '*') {
                $end = $Text.IndexOf('*/', $i + 2)
                if ($end -lt 0) { return $null }
                $i = $end + 2
                continue
            }
            if ($c -eq '"') {
                $start = $i
                $i++
                while ($i -lt $n -and $Text[$i] -ne '"') { if ($Text[$i] -eq '\') { $i++ }; $i++ }
                if ($i -ge $n) { return $null }
                $i++
                if ($depth -eq 1) {
                    $token = $Text.Substring($start, $i - $start)
                    if ($expectValue) {
                        if ($lastKey -ceq $want) { $found = @{ Index = $start; Length = $i - $start; Raw = $token } }
                        $expectValue = $false
                    } else {
                        $lastKey = $token
                    }
                }
                continue
            }
            switch ($c) {
                ':' { if ($depth -eq 1) { $expectValue = $true; if ($lastKey -ceq $want) { $keys++ } } }
                ',' { if ($depth -eq 1) { $expectValue = $false } }
                { $_ -eq '{' -or $_ -eq '[' } { if ($depth -eq 1) { $expectValue = $false }; $depth++ }
                { $_ -eq '}' -or $_ -eq ']' } { $depth-- }
            }
            $i++
        }
        if ($keys -ne 1 -or -not $found) { return $null }
        return $found
    }

    # Makes SSC's profile for NAME (GUID as in its fragment) the default for
    # new Windows Terminal windows and tabs (#6), only after the user said
    # yes. Only the top-level "defaultProfile" value changes; the file is
    # backed up first, the value it had is recorded before the change, and
    # the file is written in one step only while it still has what SSC read.
    # PowerShell and every other profile stay in the Terminal's list.
    # Returns '' when done, else what to do by hand.
    function Set-TerminalDefaultProfile($Record, [string]$Name, [string]$Guid, [string]$Label) {
        if (-not $Label) { $Label = Get-TerminalProfileName $Name }
        $manual = "In Windows Terminal: Settings, Startup, Default profile, then '$Label'."
        $files = @(Get-TerminalSettingsFiles)
        if ($files.Count -ne 1) {
            $why = if ($files.Count) { 'more than one Windows Terminal is installed' } else { 'Windows Terminal has no settings file yet (open it once)' }
            return "SSC did not change the default profile: $why. $manual"
        }
        $path = $files[0]
        $read = Read-ProfileText $path
        $token = Find-JsoncTopLevelString $read.Text 'defaultProfile'
        if (-not $token) { return "SSC did not change the default profile: it found no single defaultProfile setting in $path. $manual" }
        $value = '"' + $Guid + '"'
        if ($token.Raw -ceq $value) { return '' }
        $backups = Join-Path $stateFolder 'terminal'
        New-Item -ItemType Directory -Path $backups -Force | Out-Null
        $backup = Join-Path $backups ('settings-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.json')
        Copy-Item -LiteralPath $path -Destination $backup -Force
        # previous: the value from before SSC, kept when SSC changes its own
        # choice again. last: the value right before this change, which
        # ssc default-shell restore sets back (#94).
        $before = $Record.terminal
        $previous = if ($before -and "$($before.settings)" -eq $path) { "$($before.previous)" } else { $token.Raw }
        $Record.terminal = @{ settings = $path; previous = $previous; value = $value; backup = $backup; last = $token.Raw }
        Save-SscRecord $Record
        try {
            $text = $read.Text.Substring(0, $token.Index) + $value + $read.Text.Substring($token.Index + $token.Length)
            Write-ProfileText $path $text $read.Encoding $read.Sha256
        } catch {
            $Record.terminal = $before
            Save-SscRecord $Record
            return "SSC did not change the default profile: $($_.Exception.Message) $manual"
        }
        return ''
    }

    # Asks which of SSC's Zsh profiles new Terminal windows and tabs open, if
    # any (Enter keeps the current default). Returns the name, or ''.
    # The profile new Terminal tabs open now, by what the Terminal would
    # really open (#108): its name, 'does not work', or '' when SSC cannot
    # tell. Read only.
    # The GUID new tabs open now, lower case, from the one settings file;
    # '' when there is none or it cannot be read. Reads only.
    function Get-TerminalDefaultGuid {
        $files = @(Get-TerminalSettingsFiles)
        if ($files.Count -ne 1) { return '' }
        try { $token = Find-JsoncTopLevelString (Read-ProfileText $files[0]).Text 'defaultProfile' } catch { return '' }
        if (-not $token) { return '' }
        try { return ([string](ConvertFrom-Json -InputObject $token.Raw)).ToLowerInvariant() } catch { return '' }
    }
    function Get-TerminalCurrentDefault {
        $files = @(Get-TerminalSettingsFiles)
        if ($files.Count -ne 1) { return '' }
        try { $token = Find-JsoncTopLevelString (Read-ProfileText $files[0]).Text 'defaultProfile' } catch { return '' }
        if (-not $token) { return '' }
        $check = Resolve-TerminalProfile $token.Raw
        if (-not $check.Ok) { return $(if ($check.Name) { "$($check.Name), which does not work" } else { 'a profile that does not work' }) }
        # Windows PowerShell 5.1 or PowerShell 7 only when Windows Terminal's
        # own profile for it is positively that one (#108): its GUID, and no
        # command line of another program; a name of your own stays.
        try { $value = [string](ConvertFrom-Json -InputObject $token.Raw) } catch { $value = '' }
        $kinds = @{ '{61c54bbd-c2c6-5271-96e7-009a87ff44bf}' = @('powershell\.exe', 'Windows PowerShell', 'Windows PowerShell 5.1')
            '{574e775e-4f2a-5b96-ac1e-a2962a402336}' = @('pwsh\.exe', 'PowerShell', "PowerShell 7, Windows Terminal's own without SSC") }
        $kind = $kinds[$value.ToLowerInvariant()]
        if (-not $kind -or -not $check.Name) { return $check.Name }
        $entry = Get-TerminalProfileOverride $value
        if ($entry -and $entry.Ambiguous) { return $check.Name }
        $line = if ($entry) { "$($entry.CommandLine)" } else { '' }
        if ($line -and $line -notmatch ('(?i)(^|[\\/"\s])' + $kind[0] + '"?(\s|$)')) { return $check.Name }
        if ($check.Name -ceq $kind[1]) { return $kind[2] }
        return "$($check.Name), $($kind[2])"
    }
    # The PowerShell choice for new tabs (#108): SSC's PowerShell 7 profile
    # when it is there and usable, else Windows Terminal's own PowerShell 7
    # profile when its settings have exactly one that is not hidden. Returns
    # @{ Name; Label; Guid } or $null. Nothing is installed or written.
    function Get-TerminalPowerShellChoice($Record, [string[]]$Added) {
        $own = @(Get-SscProfileTargets $Record | Where-Object { $_.Target -eq 'PowerShell 7' })
        if ($own.Count -eq 1) { return @{ Name = 'PowerShell 7'; Label = $own[0].Label; Guid = $own[0].Guid } }
        if ($Added -contains 'PowerShell 7') { return @{ Name = 'PowerShell 7'; Label = (Get-TerminalProfileName 'PowerShell 7'); Guid = (Get-TerminalProfileGuid 'PowerShell 7') } }
        $files = @(Get-TerminalSettingsFiles)
        if ($files.Count -ne 1) { return $null }
        try { $text = (Read-ProfileText $files[0]).Text } catch { return $null }
        # Profile objects, with one level of nesting such as a font, and
        # GUIDs, which have braces too, inside them.
        $found = @()
        $pattern = '\{(?:[^{}]|\{[^{}]*\})*"source"\s*:\s*"Windows\.Terminal\.PowershellCore"(?:[^{}]|\{[^{}]*\})*\}'
        foreach ($object in [regex]::Matches($text, $pattern)) {
            $guids = @([regex]::Matches($object.Value, '"guid"\s*:\s*"(\{[0-9A-Fa-f-]{36}\})"'))
            if ($guids.Count -ne 1) { continue }
            $entry = Get-TerminalProfileOverride $guids[0].Groups[1].Value
            if (-not $entry -or $entry.Ambiguous -or $entry.Hidden) { continue }
            $found += @{ Guid = $guids[0].Groups[1].Value; Name = $entry.Name }
        }
        if ($found.Count -ne 1) { return $null }
        $name = if ("$($found[0].Name)".Trim()) { "$($found[0].Name)" } else { 'PowerShell' }
        return @{ Name = '#pwsh'; Label = "$name (Windows Terminal's own, without SSC)"; Guid = $found[0].Guid }
    }
    function Read-TerminalDefaultChoice([string[]]$Names, [hashtable]$Labels = @{}, [string]$Current) {
        $display = { param($Name) if ($Labels.ContainsKey($Name)) { $Labels[$Name] } else { Get-TerminalProfileName $Name } }
        if ($Names.Count -eq 1) {
            $question = "Make '$(& $display $Names[0])' the default profile for new Windows Terminal windows and tabs?"
            if (Read-YesNo $question $false) { return $Names[0] }
            return ''
        }
        # Keeping the current default is the last number and Enter (#108),
        # with the name of what new tabs open now.
        $keep = $Names.Count + 1
        Say ''
        Say 'Which profile should new Windows Terminal windows and tabs open?'
        for ($i = 0; $i -lt $Names.Count; $i++) { Say "  $($i + 1)) $(& $display $Names[$i])" }
        Say "  $keep) Keep the current default$(if ($Current) { " ($Current)" })"
        while ($true) {
            Reset-TerminalInputMode
            $answer = Read-Host "Default profile [1-$keep, Enter for $keep]"
            if ($null -eq $answer) { return '' }
            $answer = "$answer".Trim()
            $number = 0
            if ($answer -eq '' -or $answer -eq "$keep") { return '' }
            if ([int]::TryParse($answer, [ref]$number) -and $number -ge 1 -and $number -le $Names.Count) { return $Names[$number - 1] }
            Say "  Enter a number from 1 to $keep (Enter keeps the current default)." Yellow
        }
    }

    # What SSC changed in Windows, for -Restore: each font file and its
    # registry value, and each Terminal fragment, with the SHA-256 of what
    # SSC wrote; the WinGet packages it installed; its block in PowerShell 7's
    # profile. Only what was not there before is recorded, and each entry is
    # saved before its change is made, so an interrupted run can still be
    # undone; -Restore removes a file or value only while it is still SSC's.
    # installer: SSC's local copy of get.ps1 (#107), which is not a change to
    # Windows: it goes once nothing else is recorded.
    # A record that cannot be read throws: nothing is changed then.
    function Read-SscRecord {
        $record = @{ fonts = @(); profiles = @(); packages = @(); powershell = $null; terminal = $null; explorer = $null; vscode = $null; installer = $null; installerPending = $null; installerPrevious = $null }
        if (-not (Test-Path -LiteralPath $recordPath)) { return $record }
        $saved = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($recordPath)) -ErrorAction Stop
        if ($null -eq $saved) { throw 'it is empty' }
        $record.fonts = @($saved.fonts | Where-Object { $_ })
        $record.profiles = @($saved.profiles | Where-Object { $_ })
        $record.packages = @($saved.packages | Where-Object { $_ })
        foreach ($key in 'installer', 'installerPending', 'installerPrevious') {
            if ($saved.PSObject.Properties[$key] -and $saved.$key -and $saved.$key.file) {
                $entry = $saved.$key
                $record[$key] = @{ file = "$($entry.file)"; version = "$($entry.version)"; sha256 = "$($entry.sha256)" }
            }
        }
        # terminal: Windows Terminal's default profile as SSC set it (#6).
        if ($saved.PSObject.Properties['terminal'] -and $saved.terminal -and $saved.terminal.settings) {
            $record.terminal = @{ settings = "$($saved.terminal.settings)"; previous = "$($saved.terminal.previous)"; value = "$($saved.terminal.value)"; backup = "$($saved.terminal.backup)" }
            # last: missing in records from before v1.2.0-beta.9; '' once set back.
            if ($saved.terminal.PSObject.Properties['last']) { $record.terminal.last = "$($saved.terminal.last)" }
        }
        if ($saved.powershell -and $saved.powershell.profile) {
            # files: the SHA-256 of each of SSC's PowerShell files as SSC wrote it.
            $files = @{}
            if ($saved.powershell.files) { foreach ($item in $saved.powershell.files.PSObject.Properties) { $files[$item.Name] = "$($item.Value)" } }
            $record.powershell = @{ profile = $saved.powershell.profile; created = [bool]$saved.powershell.created; backup = $saved.powershell.backup; files = $files }
        }
        # explorer: the command of Explorer's Run with PowerShell 7 as SSC wrote it (#94).
        if ($saved.PSObject.Properties['explorer'] -and $saved.explorer -and $saved.explorer.command) {
            $record.explorer = @{ command = "$($saved.explorer.command)" }
        }
        # vscode: the font line ssc vscode added to VS Code's settings (#109).
        if ($saved.PSObject.Properties['vscode'] -and $saved.vscode -and $saved.vscode.settings) {
            $record.vscode = @{ settings = "$($saved.vscode.settings)"; value = "$($saved.vscode.value)"; after = "$($saved.vscode.after)"; created = [bool]$saved.vscode.created }
        }
        return $record
    }
    function Test-RecordEmpty($Record) {
        return -not ($Record.fonts.Count -or $Record.profiles.Count -or $Record.packages.Count -or $Record.powershell -or $Record.terminal -or $Record.explorer -or $Record.vscode)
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
        $source = Join-Path (Get-SscArchive) 'fonts\meslo'
        $folder = Get-FontFolder
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        if (-not (Test-Path -LiteralPath $fontRegistry)) { New-Item -Path $fontRegistry -Force | Out-Null }
        foreach ($font in $fonts) {
            $target = Join-Path $folder "$font.ttf"
            $name = "$font (TrueType)"
            # A font file or a registration already there is left as it is.
            if ((Test-Path -LiteralPath $target) -or
                    $null -ne (Get-ItemProperty -LiteralPath $fontRegistry -Name $name -ErrorAction SilentlyContinue)) { continue }
            $file = Join-Path $source "$font.ttf"
            $Record.fonts += @{ file = $target; name = $name; sha256 = (Get-Sha256 $file) }
            Save-SscRecord $Record
            Copy-Item -LiteralPath $file -Destination $target
            New-ItemProperty -LiteralPath $fontRegistry -Name $name -Value $target -PropertyType String | Out-Null
        }
    }

    # -Restore: removes only what SSC recorded (its fonts, Terminal profiles,
    # PowerShell profile block and files) and a pending automatic
    # continuation. The programs SSC installed with WinGet stay, with a note
    # on each and no uninstall commands (#111; Get-SscPackageNotes); WSL,
    # its distributions and everything inside Linux stay too. Inside
    # Linux, ssc restore undoes SSC. A file or registry value is removed only
    # while it is still what SSC wrote; one changed since is left and named.
    # What could not be removed stays in the record for the next -Restore.
    # SCOPE 'all' removes every Windows change SSC recorded. 'powershell'
    # (-Restore -PowerShell, #94) removes only the PowerShell 7 target: its
    # profile block and files, its Terminal profile and the package list.
    # The Zsh Terminal profiles, the default profile, the fonts and a pending
    # continuation stay, and stay in the record for a later -Restore.
    # SSC's local copy of get.ps1 goes once nothing else is recorded.
    function Test-SscNativePowerShellProfile($Entry) {
        if (-not (Test-InFolder "$($Entry.file)" (Get-TerminalFolder) '.json')) { return $false }
        $kind = Get-SscProfileField $Entry 'kind'
        if ($kind -and $kind -cne 'powershell') { return $false }
        $guid = Get-SscProfileField $Entry 'guid'
        if ($guid) { return $guid -eq (Get-TerminalProfileGuid 'PowerShell 7') }
        # Legacy entries need actual unchanged fragment identity; a reserved
        # filename may instead belong to a same-named WSL registration.
        try {
            if ((Get-Sha256 $Entry.file) -ne $Entry.sha256) { return $false }
            $items = @((ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($Entry.file))).profiles)
            return $items.Count -eq 1 -and $items[0].guid -eq (Get-TerminalProfileGuid 'PowerShell 7')
        } catch { return $false }
    }
    # A record entry that is SSC's Terminal profile for WSL distribution NAME:
    # by its recorded target and kind, or for a legacy entry by its unchanged
    # fragment with SSC's GUID for NAME. Never by the label alone.
    function Test-SscWslProfileEntry($Entry, [string]$Name) {
        if (-not (Test-InFolder "$($Entry.file)" (Get-TerminalFolder) '.json')) { return $false }
        $target = Get-SscProfileField $Entry 'target'
        $kind = Get-SscProfileField $Entry 'kind'
        if ($target) { return $target -ceq $Name -and (-not $kind -or $kind -ceq 'wsl' -or $kind -ceq 'wsl-native') -and $Name -ne 'PowerShell 7' }
        try {
            if ((Get-Sha256 $Entry.file) -ne $Entry.sha256) { return $false }
            $items = @((ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($Entry.file))).profiles)
            return $items.Count -eq 1 -and $items[0].guid -eq (Get-TerminalProfileGuid $Name) -and
                "$($items[0].commandline)" -ceq "wsl.exe --distribution $Name --cd ~ --exec /usr/bin/zsh -l"
        } catch { return $false }
    }
    # The GUID of a record entry's profile: recorded, else from its fragment.
    function Get-SscEntryGuid($Entry) {
        $guid = Get-SscProfileField $Entry 'guid'
        if ($guid) { return [string]$guid }
        try { return [string]@((ConvertFrom-Json -InputObject ([IO.File]::ReadAllText("$($Entry.file)"))).profiles)[0].guid } catch { return '' }
    }
    function Get-SscEntryTarget($Entry) {
        $target = Get-SscProfileField $Entry 'target'
        if ($target) { return [string]$target }
        $guid = Get-SscEntryGuid $Entry
        if ($guid -eq (Get-TerminalProfileGuid 'PowerShell 7')) { return 'PowerShell 7' }
        try {
            $line = "$(@((ConvertFrom-Json -InputObject ([IO.File]::ReadAllText("$($Entry.file)"))).profiles)[0].commandline)"
            if ($line -match '^wsl\.exe --distribution ([A-Za-z0-9._-]+) ' -and (Get-TerminalProfileGuid $Matches[1]) -eq $guid) { return $Matches[1] }
        } catch { }
        return ''
    }
    # ---- Explorer: Run with PowerShell 7 for .ps1 files (#94) ----
    # A verb of SSC's own for this account (HKCU), shown when a .ps1 file is
    # right-clicked (on Windows 11 under Show more options). It runs the
    # script with -File, so PowerShell's execution policy and its checks of
    # downloaded scripts apply as always, and -NoExit keeps the window open
    # afterwards. The file association, double-click, Windows PowerShell's
    # own Run with PowerShell and machine settings stay as they are.
    # Opt-outs, kept across updates: the marker files explorer-off and
    # explorer-noexit-off (ssc explorer off, ssc explorer noexit off).
    function Get-SscExplorerLauncher([string]$Path) {
        # The Store package's folder changes with each update: its app
        # execution alias stays. '' when there is no stable launcher.
        if (-not $Path) { return '' }
        if ($Path -match '(?i)\\WindowsApps\\[^\\]+\\pwsh\.exe$') {
            $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\pwsh.exe'
            if (Test-Path -LiteralPath $alias) { return $alias }
            return ''
        }
        return $Path
    }
    function Get-SscExplorerCommand([string]$Launcher, [bool]$NoExit) {
        return '"' + $Launcher + '" -NoLogo' + $(if ($NoExit) { ' -NoExit' } else { '' }) + ' -File "%1"'
    }
    # @{ Present; Command } of the verb now. Reads only.
    function Get-SscExplorerState {
        $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($explorerKey)
        if (-not $key) { return @{ Present = $false; Command = '' } }
        try {
            $command = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("$explorerKey\command")
            $value = if ($command) { try { "$($command.GetValue(''))" } finally { $command.Dispose() } } else { '' }
        } finally { $key.Dispose() }
        return @{ Present = $true; Command = $value }
    }
    function Test-SscExplorerOff([string]$Name) { return Test-Path -LiteralPath (Join-Path $stateFolder $Name) -PathType Leaf }
    # Adds or updates the verb for the PowerShell 7 at PATH and records it.
    # Returns a problem to report, or ''. A verb SSC did not write, or one
    # changed since, is left as it is.
    function Set-SscExplorerVerb($Record, [string]$Path) {
        if (-not $explorerKey -or (Test-SscExplorerOff 'explorer-off')) { return '' }
        $launcher = Get-SscExplorerLauncher $Path
        if (-not $launcher) { return 'Explorer: SSC finds no PowerShell 7 launcher that stays the same across updates, so it adds no Run with PowerShell 7 action.' }
        $command = Get-SscExplorerCommand $launcher (-not (Test-SscExplorerOff 'explorer-noexit-off'))
        $now = Get-SscExplorerState
        if ($now.Present -and -not ($Record.explorer -and $now.Command -ceq "$($Record.explorer.command)")) {
            if ($now.Command -cne $command) { return "Explorer: a Run with PowerShell 7 action that SSC did not write (or changed since) is there, so SSC leaves it. To use SSC's, delete HKEY_CURRENT_USER\$explorerKey and run SSC again." }
        }
        if ($now.Present -and $now.Command -ceq $command -and $Record.explorer) { return '' }
        if ($DryRun) { Say "  add Run with PowerShell 7 for .ps1 files in Explorer (keeps the window open)"; return '' }
        # Recorded first, so -Restore finds it even after an interruption.
        $Record.explorer = @{ command = $command }
        Save-SscRecord $Record
        $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($explorerKey)
        try {
            $key.SetValue('MUIVerb', 'Run with PowerShell 7')
            $key.SetValue('Icon', '"' + $launcher + '",0')
            $sub = $key.CreateSubKey('command')
            try { $sub.SetValue('', $command) } finally { $sub.Dispose() }
        } finally { $key.Dispose() }
        $how = if ($command -match ' -NoExit ') { ' The window stays open after the script (ssc explorer noexit off to close it).' } else { '' }
        Say "Explorer: right-click a .ps1 file, Run with PowerShell 7 (on Windows 11 under Show more options).$how ssc explorer off removes it." Green
        return ''
    }
    # Removes the verb while it is what SSC wrote. Returns removed, gone,
    # kept (changed since: the user's now) or failed.
    function Remove-SscExplorerVerb($Entry) {
        $now = Get-SscExplorerState
        if (-not $now.Present) { return 'gone' }
        if ($now.Command -cne "$($Entry.command)") {
            Say "Left: Explorer's Run with PowerShell 7 action (HKEY_CURRENT_USER\$explorerKey) changed after SSC added it, so it is yours now." Yellow
            return 'kept'
        }
        if ($DryRun) { Say "Would remove Explorer's Run with PowerShell 7 action for .ps1 files"; return 'removed' }
        try { [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($explorerKey, $false); return 'removed' }
        catch { Say "SSC could not remove Explorer's Run with PowerShell 7 action ($($_.Exception.Message))." Yellow; return 'failed' }
    }
    # -Explorer (ssc explorer on Windows): show, on, off, noexit-on, noexit-off.
    function Invoke-SscExplorer([string]$Choice) {
        try { $record = Read-SscRecord } catch { return Stop-Ssc "SSC cannot read its record $recordPath ($($_.Exception.Message)). Nothing was changed." }
        $off = Test-SscExplorerOff 'explorer-off'
        $noExitOff = Test-SscExplorerOff 'explorer-noexit-off'
        if ($Choice -eq 'show') {
            $now = Get-SscExplorerState
            if ($off) { Say 'Run with PowerShell 7 in Explorer is off. Turn it on with: ssc explorer on' }
            elseif ($record.explorer -and $now.Present -and $now.Command -ceq "$($record.explorer.command)") {
                Say "Run with PowerShell 7 in Explorer is on$(if ($now.Command -match ' -NoExit ') { ', and the window stays open after the script' } else { '; the window closes after the script' })."
            } elseif ($now.Present) { Say 'Explorer has a Run with PowerShell 7 action that SSC did not write (or changed since); SSC leaves it.' }
            else { Say 'Run with PowerShell 7 in Explorer is not set up. Add it with: ssc explorer on' }
            $global:LASTEXITCODE = 0
            return
        }
        $marker = if ($Choice -like 'noexit-*') { 'explorer-noexit-off' } else { 'explorer-off' }
        $wantOff = $Choice -like '*off'
        $path = Join-Path $stateFolder $marker
        if ($wantOff) { New-Item -ItemType Directory -Path $stateFolder -Force | Out-Null; [IO.File]::WriteAllText($path, '') }
        else { Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue }
        if ($Choice -eq 'off') {
            if ($record.explorer) {
                $outcome = Remove-SscExplorerVerb $record.explorer
                if ($outcome -ne 'failed') { $record.explorer = $null; Save-SscRecord $record }
                if ($outcome -eq 'failed') { $global:LASTEXITCODE = 1; return }
            }
            Say 'Run with PowerShell 7 in Explorer is off, also after updates. Turn it on with: ssc explorer on' Green
            $global:LASTEXITCODE = 0
            return
        }
        if ($Choice -like 'noexit-*' -and (Test-SscExplorerOff 'explorer-off')) {
            Say "Saved: the window $(if ($wantOff) { 'closes' } else { 'stays open' }) after the script once Run with PowerShell 7 is on (ssc explorer on)." Green
            $global:LASTEXITCODE = 0
            return
        }
        $pwsh = Find-SscTool (Get-SscPackageList)[0]
        if (-not $pwsh) { return Stop-Ssc 'SSC finds no PowerShell 7 (pwsh), so Explorer gets no Run with PowerShell 7 action.' }
        $problem = Set-SscExplorerVerb $record $pwsh.Path
        if ($problem) { return Stop-Ssc $problem }
        if ($Choice -like 'noexit-*') { Say "The window $(if ($wantOff) { 'closes' } else { 'stays open' }) after a script run from Explorer." Green }
        $global:LASTEXITCODE = 0
    }
    # ---- VS Code's terminal font (#109): ssc vscode, on request only ----
    # MesloLGS NF in VS Code's integrated terminal for SSC's prompt icons:
    # "terminal.integrated.fontFamily" is added to VS Code's user settings
    # only where it is missing (a font of the user's own stays), as one line
    # of a file that may have comments and trailing commas, after a backup.
    # -Restore and ssc vscode off take it out again while it is what SSC
    # wrote. Nothing is asked during setup; VS Code is never started.
    # vscode_font.py does the same on macOS and Linux.
    $vsCodeKey = '"terminal.integrated.fontFamily"'
    $vsCodeValue = '"MesloLGS NF"'
    function Get-SscVsCodeSettings { return Join-Path $env:APPDATA 'Code\User\settings.json' }
    function Skip-SscJsonc([string]$Text, [int]$Index) {
        $n = $Text.Length
        while ($Index -lt $n) {
            $c = $Text[$Index]
            if (" `t`r`n".IndexOf($c) -ge 0 -or [int]$c -eq 0xFEFF) { $Index++; continue }
            if ($c -eq '/' -and $Index + 1 -lt $n -and $Text[$Index + 1] -eq '/') {
                $end = $Text.IndexOf("`n", $Index)
                $Index = if ($end -lt 0) { $n } else { $end }
                continue
            }
            if ($c -eq '/' -and $Index + 1 -lt $n -and $Text[$Index + 1] -eq '*') {
                $end = $Text.IndexOf('*/', $Index + 2)
                if ($end -lt 0) { throw 'a comment is not closed' }
                $Index = $end + 2
                continue
            }
            return $Index
        }
        return $Index
    }
    function Get-SscJsoncStringEnd([string]$Text, [int]$Index) {
        $n = $Text.Length
        $Index++
        while ($Index -lt $n -and $Text[$Index] -ne '"') {
            if ($Text[$Index] -eq '\') { $Index++ } elseif ($Text[$Index] -eq "`n") { throw 'a string is not closed' }
            $Index++
        }
        if ($Index -ge $n) { throw 'a string is not closed' }
        return $Index + 1
    }
    function Get-SscJsoncValueEnd([string]$Text, [int]$Index) {
        $n = $Text.Length
        if ($Text[$Index] -eq '"') { return Get-SscJsoncStringEnd $Text $Index }
        if ($Text[$Index] -eq '{' -or $Text[$Index] -eq '[') {
            $depth = 0
            while ($Index -lt $n) {
                $Index = Skip-SscJsonc $Text $Index
                if ($Index -ge $n) { break }
                $c = $Text[$Index]
                if ($c -eq '"') { $Index = Get-SscJsoncStringEnd $Text $Index; continue }
                if ($c -eq '{' -or $c -eq '[') { $depth++ }
                elseif ($c -eq '}' -or $c -eq ']') { $depth--; if ($depth -eq 0) { return $Index + 1 } }
                $Index++
            }
            throw 'an object or array is not closed'
        }
        $start = $Index
        while ($Index -lt $n -and ",}] `t`r`n/".IndexOf($Text[$Index]) -lt 0) { $Index++ }
        if ($Index -eq $start) { throw "unexpected '$($Text[$Index])'" }
        return $Index
    }
    # The top-level object of TEXT: @{ Open; Members }, each member
    # @{ Key (raw, quotes included); Start; ValueStart; ValueEnd }. Throws
    # what makes it one SSC does not change.
    function Get-SscJsoncMembers([string]$Text) {
        $i = Skip-SscJsonc $Text 0
        if ($i -ge $Text.Length -or $Text[$i] -ne '{') { throw 'it is not one JSON object' }
        $open = $i
        $members = New-Object 'System.Collections.Generic.List[object]'
        $i = Skip-SscJsonc $Text ($i + 1)
        while ($true) {
            if ($i -ge $Text.Length) { throw 'the object is not closed' }
            if ($Text[$i] -eq '}') { break }
            if ($Text[$i] -ne '"') { throw "unexpected '$($Text[$i])'" }
            $keyEnd = Get-SscJsoncStringEnd $Text $i
            $colon = Skip-SscJsonc $Text $keyEnd
            if ($colon -ge $Text.Length -or $Text[$colon] -ne ':') { throw 'a key has no value' }
            $start = Skip-SscJsonc $Text ($colon + 1)
            if ($start -ge $Text.Length) { throw 'a key has no value' }
            $end = Get-SscJsoncValueEnd $Text $start
            $members.Add(@{ Key = $Text.Substring($i, $keyEnd - $i); Start = $i; ValueStart = $start; ValueEnd = $end })
            $i = Skip-SscJsonc $Text $end
            if ($i -lt $Text.Length -and $Text[$i] -eq ',') { $i = Skip-SscJsonc $Text ($i + 1) }
            elseif ($i -lt $Text.Length -and $Text[$i] -ne '}') { throw "unexpected '$($Text[$i])'" }
        }
        if ((Skip-SscJsonc $Text ($i + 1)) -ne $Text.Length) { throw 'there is more after the object' }
        return @{ Open = $open; Members = $members }
    }
    # The raw fontFamily value ('' when missing). Throws when it is there more
    # than once or not a string.
    function Get-SscVsCodeFont([string]$Text) {
        $found = @((Get-SscJsoncMembers $Text).Members | Where-Object { $_.Key -ceq $vsCodeKey })
        if ($found.Count -gt 1) { throw 'terminal.integrated.fontFamily is there more than once' }
        if (-not $found.Count) { return '' }
        $raw = $Text.Substring($found[0].ValueStart, $found[0].ValueEnd - $found[0].ValueStart)
        if (-not $raw.StartsWith('"')) { throw 'terminal.integrated.fontFamily is not a text value' }
        return $raw
    }
    # Whether a fontFamily value has a Nerd Font SSC's prompt can use already.
    function Test-SscNerdFont([string]$Raw) {
        try { $value = [string](ConvertFrom-Json -InputObject $Raw) } catch { return $false }
        foreach ($family in $value -split ',') {
            $name = $family.Trim().Trim("'", '"').ToLowerInvariant()
            if ($name -eq 'meslolgs nf' -or $name.Contains('nerd font') -or $name -match '(^| )nf[mp]?$') { return $true }
        }
        return $false
    }
    function Add-SscVsCodeFont([string]$Text) {
        $scan = Get-SscJsoncMembers $Text
        $newline = if ($Text.Contains("`r`n")) { "`r`n" } else { "`n" }
        $indent = '    '
        if ($scan.Members.Count) {
            $first = $scan.Members[0].Start
            $lineStart = $Text.LastIndexOf("`n", [Math]::Max(0, $first - 1)) + 1
            $spaces = $Text.Substring($lineStart, $first - $lineStart)
            if ($lineStart -gt $scan.Open -and $spaces -and -not $spaces.Trim()) { $indent = $spaces }
        }
        $line = "$indent$($vsCodeKey): $vsCodeValue"
        if ($scan.Members.Count) { return $Text.Substring(0, $scan.Open + 1) + $newline + $line + ',' + $Text.Substring($scan.Open + 1) }
        $close = $Text.IndexOf('}', $scan.Open)
        return $Text.Substring(0, $scan.Open + 1) + $newline + $line + $newline + $Text.Substring($close)
    }
    function Remove-SscVsCodeFontLine([string]$Text) {
        $members = (Get-SscJsoncMembers $Text).Members
        for ($index = 0; $index -lt $members.Count; $index++) { if ($members[$index].Key -ceq $vsCodeKey) { break } }
        $start = $members[$index].Start; $end = $members[$index].ValueEnd
        $after = Skip-SscJsonc $Text $end
        if ($after -lt $Text.Length -and $Text[$after] -eq ',') { $end = $after + 1 }
        elseif ($index) {
            $comma = Skip-SscJsonc $Text $members[$index - 1].ValueEnd
            if ($comma -lt $start -and $Text[$comma] -eq ',') { $start = $comma }
        }
        $lineStart = $Text.LastIndexOf("`n", [Math]::Max(0, $start - 1)) + 1
        $lineEnd = $Text.IndexOf("`n", $end)
        $lineEnd = if ($lineEnd -lt 0) { $Text.Length } else { $lineEnd + 1 }
        if (-not $Text.Substring($lineStart, $start - $lineStart).Trim() -and -not $Text.Substring($end, $lineEnd - $end).Trim()) {
            return $Text.Substring(0, $lineStart) + $Text.Substring($lineEnd)
        }
        return $Text.Substring(0, $start) + $Text.Substring($end)
    }
    function Get-SscVsCodeManual { return 'In VS Code: Settings, search terminal font family, and enter MesloLGS NF.' }
    # Takes SSC's line out while it is what SSC wrote: the exact bytes from
    # before while the file is unchanged since, else only that line. Returns
    # removed, gone, kept (the user's now) or failed.
    function Remove-SscVsCodeFont($Entry) {
        $path = "$($Entry.settings)"
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return 'gone' }
        try {
            $read = Read-ProfileText $path
            $raw = Get-SscVsCodeFont $read.Text
        } catch {
            Say "Left: VS Code's settings.json as it is; SSC cannot change it safely ($($_.Exception.Message)). Remove terminal.integrated.fontFamily there by hand if you do not want it." Yellow
            return 'kept'
        }
        if ($raw -cne "$($Entry.value)") {
            if ($raw) { Say "Left: VS Code's terminal font changed after SSC set it, so it is yours now." Yellow }
            return $(if ($raw) { 'kept' } else { 'gone' })
        }
        if ($DryRun) { Say "Would remove MesloLGS NF from VS Code's terminal settings"; return 'removed' }
        try {
            $before = Join-Path $stateFolder 'vscode-settings.before.json'
            if ($read.Sha256 -eq "$($Entry.after)" -and [bool]$Entry.created) { Remove-Item -LiteralPath $path -Force }
            elseif ($read.Sha256 -eq "$($Entry.after)" -and (Test-Path -LiteralPath $before -PathType Leaf)) { Write-SscFile $path ([IO.File]::ReadAllBytes($before)) }
            else { Write-ProfileText $path (Remove-SscVsCodeFontLine $read.Text) $read.Encoding $read.Sha256 }
            Remove-Item -LiteralPath $before -Force -ErrorAction SilentlyContinue
            Say "Removed MesloLGS NF from VS Code's terminal settings." Green
            return 'removed'
        } catch { Say "SSC could not change VS Code's settings.json ($($_.Exception.Message))." Yellow; return 'failed' }
    }
    # -VsCode (ssc vscode on Windows): show, on, off.
    function Invoke-SscVsCode([string]$Choice) {
        try { $record = Read-SscRecord } catch { return Stop-Ssc "SSC cannot read its record $recordPath ($($_.Exception.Message)). Nothing was changed." }
        $path = Get-SscVsCodeSettings
        if ($Choice -eq 'off') {
            if ($record.vscode) {
                $outcome = Remove-SscVsCodeFont $record.vscode
                if ($outcome -eq 'failed') { $global:LASTEXITCODE = 1; return }
                if (-not $DryRun) { $record.vscode = $null; Save-SscRecord $record }
            } else { Say "SSC has not changed VS Code's settings. Nothing to do." }
            $global:LASTEXITCODE = 0
            return
        }
        if (-not (Test-Path -LiteralPath (Split-Path -Parent $path) -PathType Container)) {
            Say 'VS Code has no settings for this account (not installed, or never started). Nothing to do.'
            $global:LASTEXITCODE = $(if ($Choice -eq 'on') { 1 } else { 0 })
            return
        }
        $exists = Test-Path -LiteralPath $path -PathType Leaf
        try {
            $read = if ($exists) { Read-ProfileText $path } else { @{ Text = "{`n}`n"; Encoding = (New-Object Text.UTF8Encoding $false); Sha256 = '' } }
            $raw = Get-SscVsCodeFont $read.Text
        } catch {
            Say "SSC cannot read VS Code's settings.json safely ($($_.Exception.Message)), so it changes nothing. $(Get-SscVsCodeManual)" Yellow
            $global:LASTEXITCODE = 1
            return
        }
        $ours = $record.vscode -and "$($record.vscode.settings)" -eq $path -and $raw -ceq "$($record.vscode.value)"
        $font = if ($raw) { [string](ConvertFrom-Json -InputObject $raw) } else { '' }
        if ($Choice -eq 'show') {
            if (-not $raw) { Say "VS Code's terminal uses its default font, without SSC's prompt icons. To use MesloLGS NF: ssc vscode on" }
            elseif ($ours) { Say "VS Code's terminal uses MesloLGS NF, set by SSC. To remove it: ssc vscode off" }
            elseif (Test-SscNerdFont $raw) { Say "VS Code's terminal uses a Nerd Font already ($font). Nothing to do." }
            else { Say "VS Code's terminal uses $font, your own choice, so SSC leaves it. For SSC's prompt icons: $(Get-SscVsCodeManual)" }
            $global:LASTEXITCODE = 0
            return
        }
        if ($raw) {
            if (Test-SscNerdFont $raw) { Say "VS Code's terminal uses a Nerd Font already ($font). Nothing was changed."; $global:LASTEXITCODE = 0 }
            else { Say "VS Code's terminal uses $font, your own choice, so SSC leaves it. $(Get-SscVsCodeManual)"; $global:LASTEXITCODE = 1 }
            return
        }
        if (-not (Test-FontsPresent)) { return Stop-Ssc 'MesloLGS NF is not installed for this account, so SSC does not set it in VS Code. Run the SSC setup for PowerShell 7 first, which installs it.' }
        if ($DryRun) { Say "  add MesloLGS NF to VS Code's terminal settings ($path)"; $global:LASTEXITCODE = 0; return }
        try { Assert-ProfileNotLink $path } catch { return Stop-Ssc "$($_.Exception.Message) $(Get-SscVsCodeManual)" }
        $text = Add-SscVsCodeFont $read.Text
        $bytes = [byte[]](@($read.Encoding.GetPreamble()) + @($read.Encoding.GetBytes($text)))
        New-Item -ItemType Directory -Path $stateFolder -Force | Out-Null
        $before = Join-Path $stateFolder 'vscode-settings.before.json'
        if ($exists) { Copy-Item -LiteralPath $path -Destination $before -Force }
        # Recorded first, so -Restore finds it even after an interruption.
        $record.vscode = @{ settings = $path; value = $vsCodeValue; after = (Get-Sha256Bytes $bytes); created = (-not $exists) }
        Save-SscRecord $record
        try { Write-ProfileText $path $text $read.Encoding $read.Sha256 }
        catch {
            $record.vscode = $null
            Save-SscRecord $record
            return Stop-Ssc "SSC could not change VS Code's settings.json ($($_.Exception.Message)). Nothing was changed."
        }
        Say "VS Code's terminal now uses MesloLGS NF: open a new terminal there. ssc vscode off removes it." Green
        $global:LASTEXITCODE = 0
    }
    function Restore-WindowsSetup([string]$Scope = 'all', [string]$Name) {
        $powershellOnly = $Scope -eq 'powershell'
        # terminal: only Windows Terminal's default profile, back to the one
        # before SSC's most recent change (ssc default-shell restore, #94).
        # terminal-original: back to the one from before SSC (--original).
        $terminalOnly = $Scope -in 'terminal', 'terminal-original'
        $undoLast = $Scope -eq 'terminal'
        $hasLast = $false
        # wsl: only the Windows Terminal profile of distribution NAME, after
        # SSC was restored inside it (#107); what others use stays.
        $wslOnly = $Scope -eq 'wsl'
        $pending = [bool]((Get-ItemProperty -Path $runOnce -ErrorAction SilentlyContinue).$resumeName -or (Test-Path -LiteralPath (Get-SscPendingPath)))
        if ($powershellOnly -or $terminalOnly -or $wslOnly) { }
        elseif ($pending -and $DryRun) { Say 'Would cancel the automatic continuation after the next sign-in' }
        elseif ($pending) { Clear-ResumeAfterReboot }
        try { $record = Read-SscRecord } catch {
            Say "SSC cannot read its record $recordPath ($($_.Exception.Message)), so it removes nothing." Yellow
            $global:LASTEXITCODE = 1
            return
        }
        $left = @{ fonts = @(); profiles = @(); packages = @(); powershell = $null; terminal = $null; explorer = $null; vscode = $null }
        # What the scope leaves on purpose; not a failure.
        $stay = @{ fonts = @(); profiles = @(); terminal = $null; packages = @(); powershell = $null; explorer = $null; vscode = $null }
        # Explorer's Run with PowerShell 7 goes with the PowerShell 7 setup (#94).
        if ($terminalOnly -or $wslOnly) { $stay.explorer = $record.explorer; $record.explorer = $null }
        # VS Code's terminal font (#109) serves PowerShell and Zsh alike: only
        # a full restore (or ssc vscode off) takes it out.
        if ($Scope -ne 'all') { $stay.vscode = $record.vscode; $record.vscode = $null }
        if ($terminalOnly) {
            if (-not $record.terminal) { Say "SSC has not changed Windows Terminal's default profile, so there is nothing to set back." }
            $stay.fonts = @($record.fonts)
            $stay.profiles = @($record.profiles)
            $stay.packages = @($record.packages)
            $stay.powershell = $record.powershell
            $record.fonts = @()
            $record.profiles = @()
            $record.packages = @()
            $record.powershell = $null
            # Undo of the most recent change (#94): its value, unless that
            # is the one from before SSC anyway or an older record has none.
            $entry = $record.terminal
            $hasLast = $undoLast -and $entry -is [hashtable] -and $entry.ContainsKey('last') -and "$($entry.last)" -cne "$($entry.previous)"
            if ($hasLast -and -not "$($entry.last)") {
                Say "SSC already set its last change of the default profile back, so there is nothing more to undo. The default from before SSC: ssc default-shell restore --original"
                $stay.terminal = $entry
                $record.terminal = $null
            }
        }
        if ($powershellOnly) {
            $stay.fonts = @($record.fonts)
            $stay.terminal = $record.terminal
            $stay.profiles = @($record.profiles | Where-Object { -not (Test-SscNativePowerShellProfile $_) })
            $record.fonts = @()
            $record.terminal = $null
            $record.profiles = @($record.profiles | Where-Object { Test-SscNativePowerShellProfile $_ })
        }
        if ($wslOnly) {
            $stay.fonts = @($record.fonts)
            $stay.packages = @($record.packages)
            $stay.powershell = $record.powershell
            $stay.profiles = @($record.profiles | Where-Object { -not (Test-SscWslProfileEntry $_ $Name) })
            $record.profiles = @($record.profiles | Where-Object { Test-SscWslProfileEntry $_ $Name })
            $record.fonts = @()
            $record.packages = @()
            $record.powershell = $null
            # The default goes back only when SSC made this profile the default.
            $own = @($record.profiles | ForEach-Object { Get-SscEntryGuid $_ } | Where-Object { $_ })
            $stay.terminal = $record.terminal
            $record.terminal = $null
            if ($stay.terminal -and @($own | Where-Object { "$($stay.terminal.value)" -eq ('"' + $_ + '"') }).Count) {
                $record.terminal = $stay.terminal
                $stay.terminal = $null
            }
            if (-not $record.profiles.Count) { Say "SSC has no Windows Terminal profile for $Name, so there is nothing to remove in Windows." }
        }
        # -Restore -PowerShell removes SSC's PowerShell 7 profile. While new
        # Terminal tabs open that profile, they need another one (#107): the
        # one from before SSC, or Windows Terminal's own PowerShell 7 profile
        # (its fixed GUID for PowerShell 7), which now starts without SSC.
        if ($powershellOnly -and $stay.terminal -and "$($stay.terminal.value)" -match [regex]::Escape((Get-TerminalProfileGuid 'PowerShell 7'))) {
            $entry = $stay.terminal
            Say "New Windows Terminal tabs open 'SSC - PowerShell 7', which this removes. They open instead:"
            Say "  1) the default profile from before SSC (Enter)"
            Say "  2) PowerShell 7 without SSC (Windows Terminal's own PowerShell profile)"
            $answer = if ($DryRun) { '1' } else { "$(Read-Host 'Your choice [1/2]')".Trim() }
            while ($answer -notin '', '1', '2') { Say '  Enter 1 or 2.' Yellow; $answer = "$(Read-Host 'Your choice [1/2]')".Trim() }
            if ($answer -eq '2') {
                $entry = [pscustomobject]@{ settings = $entry.settings; value = $entry.value; backup = $entry.backup
                    previous = '"{574e775e-4f2a-5b96-ac1e-a2962a402336}"'; label = 'PowerShell 7 without SSC' }
            }
            $record.terminal = $entry
            $stay.terminal = $null
        }
        $kept = @()
        $defaultInvalid = $false
        # Windows Terminal's default profile first, while SSC's profile is
        # still there: back to the value it had, only while it is still the
        # one SSC set and only in one of the Terminal's own settings files.
        if ($record.terminal) {
            $entry = $record.terminal
            $path = "$($entry.settings)"
            if (@(Get-TerminalSettingsCandidates) -notcontains $path) {
                Say "Skipped a record entry that is not Windows Terminal's settings: $path" Yellow
            } elseif (Test-Path -LiteralPath $path) {
                try {
                    $read = Read-ProfileText $path
                    $token = Find-JsoncTopLevelString $read.Text 'defaultProfile'
                    # The default from before SSC only when it still opens what
                    # its name says (#107): never a leftover entry that would
                    # open Command Prompt under a distribution's name.
                    $target = "$($entry.previous)"
                    $recent = $hasLast -and "$($entry.last)"
                    if ($recent) { $target = "$($entry.last)" }
                    $label = if ($entry.PSObject.Properties['label']) { "$($entry.label)" } else { '' }
                    $check = if ($token -and $token.Raw -ceq "$($entry.value)") { Resolve-TerminalProfile $target } else { $null }
                    if (-not $token -or $token.Raw -cne "$($entry.value)") {
                        $kept += "Windows Terminal's default profile"
                    } elseif (-not $check.Ok) {
                        $what = if ($check.Name) { "'$($check.Name)'" } else { 'the profile' }
                        $when = if ($recent) { 'from before your last change' } else { 'from before SSC' }
                        Say "SSC does not set the default $when back: $what no longer works, because $($check.Why)." Yellow
                        $choice = if ($DryRun) { $null } else { Read-TerminalReplacement }
                        if ($choice) { $target = $choice.Raw; $label = "'$($choice.Name)'" }
                        else {
                            Say "New Windows Terminal tabs keep opening the current default. To choose: Windows Terminal, Settings, Startup, Default profile; then run this again." Yellow
                            $left.terminal = $entry
                            $defaultInvalid = $true
                            $target = ''
                        }
                    }
                    if (-not $target -or -not $token -or $token.Raw -cne "$($entry.value)") { }
                    elseif ($DryRun) {
                        $name = if ($label) { $label } elseif ($check.Name) { "'$($check.Name)'" } else { $target }
                        Say "Would set Windows Terminal's default profile back to $name"
                    } else {
                        $text = $read.Text.Substring(0, $token.Index) + $target + $read.Text.Substring($token.Index + $token.Length)
                        Write-ProfileText $path $text $read.Encoding $read.Sha256
                        if ($label) { Say "New Windows Terminal tabs open $label now." Green }
                        elseif ($recent -and $check.Name) { Say "New Windows Terminal tabs open '$($check.Name)' again, as before your last change." Green }
                        elseif ($check.Name) { Say "New Windows Terminal tabs open '$($check.Name)' again, as before SSC." Green }
                        else { Say "Windows Terminal's default profile from before SSC is set again." Green }
                        # Not back at the one from before SSC yet: the entry
                        # stays, so --original and a full restore still can.
                        if ($recent -and $target -ceq "$($entry.last)") {
                            $stay.terminal = @{ settings = $path; previous = "$($entry.previous)"; value = $target; backup = "$($entry.backup)"; last = '' }
                        }
                    }
                } catch {
                    Say "SSC could not set Windows Terminal's default profile back ($($_.Exception.Message)). Its backup: $($entry.backup)" Yellow
                    $left.terminal = $entry
                }
            }
        }
        # Which profile new tabs open now, after the step above: SSC does not
        # remove the profile they open, so the default never points to nothing.
        $defaultNow = $null
        $settingsFiles = @(Get-TerminalSettingsFiles)
        if ($settingsFiles.Count -eq 1) {
            try { $defaultNow = Find-JsoncTopLevelString (Read-ProfileText $settingsFiles[0]).Text 'defaultProfile' } catch { }
        }
        $manualNotes = @()
        $defaultKept = 0
        foreach ($entry in $record.profiles) {
            $path = "$($entry.file)"
            if (-not (Test-InFolder $path (Get-TerminalFolder) '.json')) { Say "Skipped a record entry outside SSC's Terminal folder: $path" Yellow; continue }
            $guid = Get-SscEntryGuid $entry
            $target = Get-SscEntryTarget $entry
            # Windows Terminal's own profile with SSC's font (#109): only
            # SSC's fragment goes; the profile itself, and its entry in the
            # Terminal's settings, stay, so a default that opens it still works.
            $native = "$(Get-SscProfileField $entry 'kind')" -ceq 'wsl-native'
            if (-not $native -and $guid -and $defaultNow -and $defaultNow.Raw -eq ('"' + $guid + '"') -and -not ($DryRun -and $record.terminal)) {
                $label = if ($target) { Get-TerminalProfileName $target } else { $path }
                Say "New Windows Terminal tabs open '$label', so SSC keeps it. Choose another default profile in Windows Terminal (Settings, Startup, Default profile), then run the restore again." Yellow
                $left.profiles += $entry
                $defaultKept += 1
                continue
            }
            if (Test-Path -LiteralPath $path) {
                if ((Get-Sha256 $path) -ne "$($entry.sha256)") { $kept += $path; continue }
                if ($DryRun) { Say "Would remove $path" }
                else {
                    try { Remove-Item -LiteralPath $path -Force -ErrorAction Stop } catch { $left.profiles += $entry; continue }
                }
            }
            # Windows Terminal's own copy of the profile (#107), also when
            # an earlier restore already removed the fragment.
            if ($target -and $guid -and -not $native) {
                $stub = Remove-TerminalProfileStub $target $guid
                if ($stub.Text) { if ($DryRun) { Say $stub.Text } else { $manualNotes += $stub.Text } }
            }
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
        # SSC's block and profile files, each only while it is as SSC wrote
        # it; your profile.local.ps1 next to them stays. What could not be
        # removed stays in the record, so -Restore can try again.
        $folder = Join-Path $stateFolder 'powershell'
        if ($record.powershell) {
            $blockLeft = $false
            if ($DryRun) {
                Say "Would remove SSC's block from $($record.powershell.profile)"
            } else {
                try { Remove-SscProfileBlock $record.powershell.profile $record.powershell.created }
                catch { Say "$($_.Exception.Message)" Yellow; $blockLeft = $true }
            }
            $files = @{}
            foreach ($name in 'profile.ps1', 'ssc.omp.json') {
                $path = Join-Path $folder $name
                $owned = "$($record.powershell.files[$name])"
                if (-not $owned -or -not (Test-Path -LiteralPath $path)) { continue }
                if ((Get-Sha256 $path) -ne $owned) { $kept += $path; continue }
                if ($DryRun) { Say "Would remove $path"; continue }
                try { Remove-Item -LiteralPath $path -Force -ErrorAction Stop }
                catch { Say "SSC could not remove $path ($($_.Exception.Message))." Yellow; $files[$name] = $owned }
            }
            if ($blockLeft -or $files.Count) {
                $left.powershell = @{ profile = $record.powershell.profile; created = $record.powershell.created; backup = $record.powershell.backup; files = $files }
            }
        }
        if ($record.explorer -and (Remove-SscExplorerVerb $record.explorer) -eq 'failed') { $left.explorer = $record.explorer }
        if ($record.vscode -and (Remove-SscVsCodeFont $record.vscode) -eq 'failed') { $left.vscode = $record.vscode }
        if (-not $terminalOnly -and -not $wslOnly) {
            foreach ($marker in 'explorer-off', 'explorer-noexit-off') {
                $path = Join-Path $stateFolder $marker
                if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
                if ($DryRun) { Say "Would remove $path" } else { Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue }
            }
        }
        # The distribution chosen with ssc shell zsh --default (#94): SSC's
        # own setting for a profile command that goes with the profile.
        $preference = Join-Path $stateFolder 'zsh-distribution'
        $preferenceGoes = Test-Path -LiteralPath $preference -PathType Leaf
        if ($preferenceGoes -and $wslOnly) {
            # Only when it names the distribution that no longer has SSC.
            $preferenceGoes = "$(try { [IO.File]::ReadAllText($preference) } catch { '' })".Trim() -ceq $Name
        }
        if ($preferenceGoes) {
            if ($DryRun) { Say "Would remove $preference" }
            else { Remove-Item -LiteralPath $preference -Force -ErrorAction SilentlyContinue }
        }
        # The update notices' small files (#94), which only the profile uses;
        # a link in their place is not followed.
        $updates = Join-Path $stateFolder 'updates'
        $updatesItem = Get-Item -LiteralPath $updates -Force -ErrorAction SilentlyContinue
        if (-not $wslOnly -and $updatesItem -and $updatesItem.PSIsContainer -and -not ($updatesItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            if ($DryRun) { Say "Would remove $updates" }
            else { Remove-Item -LiteralPath $updates -Recurse -Force -ErrorAction SilentlyContinue }
        }
        if (-not $DryRun -and (Test-Path -LiteralPath $folder) -and -not @(Get-ChildItem -LiteralPath $folder -Force).Count) {
            Remove-Item -LiteralPath $folder -Force -ErrorAction SilentlyContinue
        }
        foreach ($item in $kept) { Say "Left: $item changed after SSC added it, so it is yours now." Yellow }
        foreach ($item in $manualNotes) { Say $item Yellow }
        if ($powershellOnly -and ($stay.profiles.Count -or $stay.fonts.Count -or $stay.terminal -or $pending)) {
            # The verified command is in RECOVERY.txt when SSC wrote it (#108).
            $note = Get-RecoveryNotePath
            $how = if (Test-Path -LiteralPath $note) { "run the command in $note" } else { Get-SscCommand '-Restore' }
            Say "Kept for Zsh in WSL: its Windows Terminal profiles, the default profile, the fonts and a pending continuation. To remove them too (also offline): $how" DarkGray
        }
        # The programs SSC installed: after the restore, apart from it (#111).
        $notes = @(Get-SscPackageNotes @($record.packages))
        if ($DryRun) {
            if (-not $powershellOnly -and -not $terminalOnly -and -not $wslOnly) {
                foreach ($name in @(Get-SscRemovableNames)) { Say "Would then ask whether to remove the distribution $name, which SSC installed (No unless you choose otherwise)" }
            }
            if (-not $powershellOnly -and -not $terminalOnly -and -not $wslOnly -and $record.installer) {
                Say "Would remove SSC's local copy of get.ps1, $(Join-Path (Get-InstallerFolder) $record.installer.file)"
            }
            Show-SscPackageNotes $notes
            $global:LASTEXITCODE = 0
            return
        }
        $save = @{
            fonts = @($left.fonts) + @($stay.fonts); profiles = @($left.profiles) + @($stay.profiles); packages = @($stay.packages)
            powershell = $(if ($left.powershell) { $left.powershell } else { $stay.powershell }); terminal = $(if ($left.terminal) { $left.terminal } else { $stay.terminal })
            explorer = $(if ($left.explorer) { $left.explorer } else { $stay.explorer })
            vscode = $(if ($left.vscode) { $left.vscode } else { $stay.vscode })
            installer = $record.installer; installerPending = $record.installerPending; installerPrevious = $record.installerPrevious
        }
        if (Test-RecordEmpty $left) {
            if ((Test-RecordEmpty $save) -and -not (($powershellOnly -or $terminalOnly -or $wslOnly) -and $pending)) {
                # Nothing of SSC is left to undo, so its copy of get.ps1 goes too.
                Remove-Item -LiteralPath (Get-RecoveryNotePath) -Force -ErrorAction SilentlyContinue
                foreach ($entry in @($record.installer, $record.installerPending, $record.installerPrevious)) {
                    $copy = Remove-InstallerCopy $entry
                    if ($copy) { Say "Left: $copy, SSC's copy of get.ps1 (changed since SSC wrote it, or in use). Delete it yourself if you do not need it." Yellow }
                }
                $copies = Get-InstallerFolder
                if ((Test-Path -LiteralPath $copies) -and -not @(Get-ChildItem -LiteralPath $copies -Force).Count) {
                    Remove-Item -LiteralPath $copies -Force -ErrorAction SilentlyContinue
                }
                Remove-Item -LiteralPath $recordPath -Force -ErrorAction SilentlyContinue
            } else {
                try { Save-SscRecord $save } catch {
                    Say "SSC could not update $recordPath ($($_.Exception.Message))." Yellow
                    $global:LASTEXITCODE = 1
                    return
                }
            }
            $global:LASTEXITCODE = 0
            if ($terminalOnly) { }
            elseif ($wslOnly) {
                if ($record.profiles.Count) { Say "SSC's Windows Terminal profile for $Name is removed. Close and reopen Windows Terminal to see the change." Green }
                return
            }
            elseif ($powershellOnly) { Say "SSC's PowerShell 7 changes on Windows are removed. WSL and your Linux distributions are unchanged." Green }
            else { Say "SSC's Windows changes are removed. WSL and your Linux distributions are unchanged." Green }
            if (-not $terminalOnly) {
                # What stays, and how to undo the rest (#107).
                Say "PowerShell 7 (pwsh) stays installed and now starts without SSC. Windows PowerShell 5.1 (powershell.exe) is a separate program that SSC never changed; both stay." DarkGray
                Say "SSC in a WSL distribution is separate: to restore it there, run ssc restore in that distribution (it works offline)." DarkGray
            }
            Show-SscPackageNotes $notes
            if (-not $terminalOnly -and -not $powershellOnly) { Invoke-SscRemovalOffer }
            return
        }
        try { Save-SscRecord $save } catch { Say "SSC could not update $recordPath ($($_.Exception.Message))." Yellow }
        if ($left.fonts.Count -or $left.profiles.Count -gt $defaultKept) { Say 'Some files or registry values could not be removed (a font in use, say). Close Windows Terminal (or sign out), then run -Restore again.' Yellow }
        if ($left.powershell) { Say "Some of SSC's PowerShell 7 changes are still there (see above). Once that is sorted out, run -Restore again." Yellow }
        if ($left.terminal -and -not $defaultInvalid) { Say "Windows Terminal's default profile is still SSC's (see above). Close Windows Terminal, then run -Restore again." Yellow }
        Show-SscPackageNotes $notes
        $global:LASTEXITCODE = 1
    }

    # The distributions that SSC installed and WSL still has exactly as noted.
    function Get-SscRemovableNames {
        try { $entries = @(Read-SscCreated) } catch { return @() }
        foreach ($entry in $entries) { if (Get-SscCreatedMatch $entry.name) { $entry.name } }
    }
    # After a full -Restore: one separate offer per distribution SSC
    # installed (#107), only with a person at the keyboard. Removal is never
    # part of a restore that runs by itself.
    function Invoke-SscRemovalOffer {
        $names = @(Get-SscRemovableNames)
        if (-not $names.Count) { return }
        $wsl = Get-WslPath
        if (-not $wsl) { return }
        if (-not (Test-InteractiveSession)) {
            Say "SSC installed $(Join-Done $names) in WSL. They stay; SSC offers to remove them only when -Restore runs in an interactive window." DarkGray
            return
        }
        $failed = $false
        foreach ($name in $names) {
            if ((Remove-SscDistribution $wsl $name) -eq 'failed') { $failed = $true }
        }
        # wsl.exe's own calls set LASTEXITCODE too: the outcome decides it.
        $global:LASTEXITCODE = $(if ($failed) { 1 } else { 0 })
    }

    # What -Restore says about the programs SSC installed with WinGet (#111).
    # They stay: undoing SSC never needs them removed, and SSC prints no
    # uninstall commands. SSC recorded a package only when its command was
    # missing and SSC's own WinGet installation of it succeeded; that does not
    # show that nothing else uses it now. PowerShell 7 and Git are shared by
    # other programs and scripts, so SSC suggests keeping them; so it does
    # with an ID that is not one of SSC's packages. The others are marked
    # optional, to remove by hand one at a time as INSTALLATION.md describes.
    # Get-SscPackageNotes' lines as a section of its own (#109, docs/COLORS.md):
    # an empty line, the heading as a title, the packages to keep and the
    # closing hint as secondary text, the optional ones plain.
    function Show-SscPackageNotes([string[]]$Notes) {
        if (-not $Notes.Count) { return }
        Say ''
        for ($i = 0; $i -lt $Notes.Count; $i++) {
            $line = $Notes[$i]
            if ($i -eq 0) { Say $line Magenta }
            elseif ($line.StartsWith('Warning:')) { Say $line Yellow }
            elseif ($line.StartsWith('  winget list ')) { Say $line Cyan }
            elseif ($i -eq $Notes.Count - 1 -or $line.StartsWith('These commands inspect') -or $line -match ': keep it\.') { Say $line DarkGray }
            else { Say $line }
        }
    }
    function Get-SscPackageNotes([string[]]$Ids) {
        $Ids = @($Ids | Where-Object { $_ })
        if (-not $Ids.Count) { return @() }
        $known = @(Get-SscPackageList) + @(Get-SscExtraPackageList)
        $shared = @('Microsoft.PowerShell', 'Git.Git')
        $lines = @('The programs SSC installed with WinGet stay installed. Undoing SSC does not need them removed, and keeping them is the safe choice:')
        foreach ($id in $Ids) {
            $package = $known | Where-Object { $_.Id -eq $id } | Select-Object -First 1
            if (-not $package) { $lines += "  ${id}: keep it. It is not one of SSC's packages." }
            elseif ($shared -contains $id) { $lines += "  $($package.Name) ($id): keep it. Other programs and scripts use it." }
            else { $lines += "  $($package.Name) ($id): optional. SSC's profile used it; you or other programs may use it too." }
        }
        $lines += 'Warning: optional tools may be shared too. Uninstall side effects, including the unresolved network risk, are not ruled out for any package.'
        foreach ($id in $Ids) {
            if ($known.Id -contains $id) { $lines += "  winget list --id $id --exact" }
        }
        $lines += 'These commands inspect registrations only; they do not prove exclusive ownership or safe removal.'
        $lines += 'To remove an optional one anyway, see INSTALLATION.md, "Programs SSC installed": one at a time, after checking that nothing else needs it.'
        return $lines
    }

    # The names of SSC's Windows Terminal profiles in the record: 'PowerShell 7'
    # and each WSL distribution, as in 'SSC - NAME' (or 'Sexy Shell Config -
    # NAME', from an SSC before v1.2.0 that has not updated the file yet).
    function Get-SscProfileField($Entry, [string]$Name) {
        if ($Entry -is [Collections.IDictionary]) { return $Entry[$Name] }
        if ($Entry.PSObject.Properties[$Name]) { return $Entry.$Name }
        return $null
    }
    # SSC's Terminal profiles by verified identity (#94). Each has Target,
    # Guid, Kind, Registration, Label (the effective name the Terminal
    # shows) and Problem: why it cannot be chosen as the default, or ''.
    # Without -All only the profiles without a problem are returned.
    function Get-SscProfileTargets($Record, [switch]$All) {
        $targets = @()
        foreach ($entry in @($Record.profiles)) {
            try {
                $items = @((ConvertFrom-Json -InputObject ([IO.File]::ReadAllText("$($entry.file)")) -ErrorAction Stop).profiles)
                if ($items.Count -ne 1) { continue }
                $item = $items[0]
                $target = Get-SscProfileField $entry 'target'
                $recordedKind = Get-SscProfileField $entry 'kind'
                if ($recordedKind -ceq 'wsl-native') {
                    # Windows Terminal's own profile with SSC's font (#109).
                    if (-not $target -or $target -eq 'PowerShell 7' -or -not $entry.guid -or "$($item.updates)" -ne "$($entry.guid)") { continue }
                    $registration = Get-SscProfileField $entry 'registration'
                    if ($registration) {
                        $actual = @(Get-WslRegistrationIds | Where-Object { $_.Name -ceq $target })
                        if ($actual.Count -ne 1 -or $actual[0].Guid -ne $registration) { continue }
                    }
                    $label = if ("$(Get-SscProfileField $entry 'label')".Trim()) { [string](Get-SscProfileField $entry 'label') } else { $target }
                    $problem = ''
                    $override = Get-TerminalProfileOverride ([string]$entry.guid)
                    if ($override -and $override.Ambiguous) { $problem = 'SSC cannot read its entry in Windows Terminal''s settings unambiguously' }
                    elseif ($override) {
                        if ("$($override.Name)".Trim()) { $label = $override.Name }
                        if ($null -ne $override.CommandLine) { $problem = 'its command line was changed in Windows Terminal''s settings' }
                        elseif ($override.Hidden) { $problem = 'it is hidden in Windows Terminal' }
                    }
                    $targets += [pscustomobject]@{ Target = $target; Guid = [string]$entry.guid; Kind = 'wsl-native'; Registration = $registration; Label = $label; Problem = $problem }
                    continue
                }
                if ($target) {
                    if ($item.guid -ne (Get-TerminalProfileGuid $target) -or $item.guid -ne $entry.guid -or $item.commandline -cne $entry.commandline) { continue }
                } else {
                    if ((Get-Sha256 $entry.file) -ne $entry.sha256) { continue }
                    $registered = @('PowerShell 7') + @(Get-WslRegistrationIds | ForEach-Object { $_.Name })
                    $matches = @($registered | Where-Object { (Get-TerminalProfileGuid $_) -eq $item.guid })
                    if ($matches.Count -ne 1) { continue }
                    $target = $matches[0]
                }
                $kind = if ($target -eq 'PowerShell 7') { 'powershell' } else { 'wsl' }
                if ($recordedKind -and $recordedKind -cne $kind) { continue }
                $registration = Get-SscProfileField $entry 'registration'
                if ($kind -eq 'wsl' -and $registration) {
                    $actual = @(Get-WslRegistrationIds | Where-Object { $_.Name -ceq $target })
                    if ($actual.Count -ne 1 -or $actual[0].Guid -ne $registration) { continue }
                }
                $label = if ($item.PSObject.Properties['name'] -and "$($item.name)".Trim()) { [string]$item.name } else { Get-TerminalProfileName $target }
                # The Terminal's own settings win over the fragment: a name the
                # user gave it is shown; a changed command line or a hidden
                # profile is reported, never chosen.
                $problem = ''
                $override = Get-TerminalProfileOverride ([string]$item.guid)
                if ($override -and $override.Ambiguous) { $problem = 'SSC cannot read its entry in Windows Terminal''s settings unambiguously' }
                elseif ($override) {
                    if ("$($override.Name)".Trim()) { $label = $override.Name }
                    if ($null -ne $override.CommandLine -and $override.CommandLine -cne [string]$item.commandline) { $problem = 'its command line was changed in Windows Terminal''s settings' }
                    elseif ($override.Hidden) { $problem = 'it is hidden in Windows Terminal' }
                }
                $targets += [pscustomobject]@{ Target = $target; Guid = [string]$item.guid; Kind = $kind; Registration = $registration; Label = $label; Problem = $problem }
            } catch { continue }
        }
        # Two ownership entries for one GUID are ambiguous, even if labels
        # differ. Preserve record order while refusing every duplicate.
        $counts = @{}
        foreach ($item in $targets) { $counts[$item.Guid] += 1 }
        return @($targets | Where-Object { $counts[$_.Guid] -eq 1 -and ($All -or -not $_.Problem) })
    }
    function Get-SscProfileNames($Record) {
        return @(Get-SscProfileTargets $Record | ForEach-Object { $_.Target })
    }

    # -DefaultShell (ssc default-shell on Windows): shows or sets which of
    # SSC's profiles new Windows Terminal windows and tabs open, with the same
    # backup and record as the setup's question; restore sets back the one
    # from before SSC's most recent change, original the one from before SSC.
    function Invoke-DefaultShell([string]$Choice) {
        if ($Choice -eq 'restore') { return Restore-WindowsSetup 'terminal' }
        if ($Choice -eq 'original') { return Restore-WindowsSetup 'terminal-original' }
        try { $record = Read-SscRecord } catch { return Stop-Ssc "SSC cannot read its record $recordPath ($($_.Exception.Message))." }
        $all = @(Get-SscProfileTargets $record -All)
        $profiles = @($all | Where-Object { -not $_.Problem })
        $names = @($profiles | ForEach-Object { $_.Target })
        $global:LASTEXITCODE = 0
        if ($Choice -eq 'show') {
            $files = @(Get-TerminalSettingsFiles)
            if ($files.Count -ne 1) { Say 'SSC finds no single Windows Terminal settings file, so it cannot tell which profile new tabs open.'; return }
            $token = Find-JsoncTopLevelString (Read-ProfileText $files[0]).Text 'defaultProfile'
            $current = @($all | Where-Object { $token -and $token.Raw -eq ('"' + $_.Guid + '"') })
            if ($current.Count) { Say "New Windows Terminal tabs open '$($current[0].Label)'." }
            elseif (-not $token) { Say 'New Windows Terminal tabs open a profile that is not one of SSC''s.' }
            else {
                # By what the Terminal would really open (#94, #107), not the label.
                $check = Resolve-TerminalProfile $token.Raw
                $what = if ($check.Name) { "'$($check.Name)'" } else { 'a profile' }
                if (-not $check.Ok) { Say "New Windows Terminal tabs open $what, which does not work: $($check.Why). Choose another one with ssc default-shell pwsh or zsh, or in Windows Terminal's settings." Yellow }
                else { Say "New Windows Terminal tabs open $what, which is not one of SSC's." }
            }
            # SSC's profiles as the Terminal shows them (#109): a name changed
            # in the Terminal's own settings wins over SSC's and is said so.
            foreach ($item in $all) {
                if ($item.Kind -eq 'wsl-native') {
                    $why = if ($item.Problem) { "; not offered, because $($item.Problem)" } else { '' }
                    Say "  Windows Terminal's own profile for $($item.Target): '$($item.Label)', with SSC's font$why" DarkGray
                    continue
                }
                $note = if ($item.Label -cne (Get-TerminalProfileName $item.Target)) { " (shown as '$($item.Label)': a name set in Windows Terminal's settings)" } else { '' }
                $why = if ($item.Problem) { "; not offered, because $($item.Problem)" } else { '' }
                Say "  SSC's profile for $($item.Target): '$(Get-TerminalProfileName $item.Target)'$note$why" DarkGray
            }
            Say 'Choose with: ssc default-shell pwsh, ssc default-shell zsh, or ssc default-shell restore' DarkGray
            return
        }
        if ($Choice -eq 'pwsh') {
            if ($names -notcontains 'PowerShell 7') { return Stop-Ssc "SSC's Windows Terminal profile for PowerShell 7 is not installed. Run ssc update first." }
            $name = 'PowerShell 7'
        } else {
            $zsh = @($names | Where-Object { $_ -ne 'PowerShell 7' })
            if ($Distribution) { $zsh = @($zsh | Where-Object { $_ -eq $Distribution }) }
            $labels = @{}
            foreach ($item in $profiles) {
                $labels[$item.Target] = if ($item.Label -eq (Get-TerminalProfileName $item.Target) -or $item.Label -eq $item.Target) { $item.Label } else { "$($item.Label) [$($item.Target)]" }
            }
            # SSC installed in a distribution without SSC's Terminal profile
            # counts too (#94): found by checking the installation itself, not
            # by profile names. A profile SSC knows but cannot use (hidden,
            # changed command line) is not replaced; it is reported instead.
            foreach ($item in $all) { if ($item.Kind -like 'wsl*' -and $item.Problem) { Say "Not offered: '$($item.Label)' [$($item.Target)], because $($item.Problem)." DarkGray } }
            $owned = @($all | ForEach-Object { $_.Target })
            $other = @(Get-WslRegistrationIds | ForEach-Object { $_.Name } | Where-Object { $_ -and $owned -notcontains $_ -and (-not $Distribution -or $_ -eq $Distribution) } | Select-Object -Unique)
            $missing = @()
            if ($other.Count) {
                Say 'Checking WSL distributions for SSC (this can start a stopped one)...' DarkGray
                $missing = @($other | Where-Object { Test-WslSscZsh $_ })
                foreach ($item in $missing) { $labels[$item] = "Zsh in $item [no SSC Terminal profile yet]" }
            }
            $zsh = @($zsh) + @($missing)
            if (-not $zsh.Count) {
                $where = if ($Distribution) { "in $Distribution" } else { 'in any WSL distribution' }
                return Stop-Ssc "SSC has no Windows Terminal profile for Zsh $where, and SSC's Zsh was not found set up there. Install SSC in WSL with get.ps1$(if ($Distribution) { " -Distribution $Distribution" }) first."
            }
            # With what new tabs open now, as the setup shows it (#108).
            $name = Read-TerminalDefaultChoice $zsh $labels (Get-TerminalCurrentDefault)
            if (-not $name) { Say 'Nothing was changed.'; return }
            if ($missing -contains $name) {
                # Only with the user's yes: the minimal profile, through the
                # same ownership record as the setup. Nothing in WSL changes.
                if (-not (Read-YesNo "SSC's Zsh is set up in $name, but SSC has no Windows Terminal profile for it. Add 'SSC - $name' to Windows Terminal?" $false)) { Say 'Nothing was changed.'; return }
                if ($DryRun) { Say "Would add the Windows Terminal profile 'SSC - $name' and make it the default for new windows and tabs."; return }
                if (-not (Install-TerminalProfile $name $record)) { return Stop-Ssc "SSC did not add a Windows Terminal profile for $($name): a file it did not write is in its place. Nothing else was changed." }
                $profiles = @(Get-SscProfileTargets $record)
            }
        }
        $chosen = @($profiles | Where-Object { $_.Target -ceq $name })[0]
        if (-not $chosen) { return Stop-Ssc 'The selected Terminal identity is no longer available. Nothing was changed.' }
        if ($DryRun) { Say "Would make '$($chosen.Label)' the default profile for new Windows Terminal windows and tabs."; return }
        $problem = Set-TerminalDefaultProfile $record $name $chosen.Guid $chosen.Label
        if ($problem) { Say $problem Yellow; $global:LASTEXITCODE = 1; return }
        Say "New Windows Terminal windows and tabs open '$($chosen.Label)'. ssc default-shell restore sets the earlier default back." Green
    }

    function Join-Done([string[]]$Items, [string]$Last = 'and') {
        if ($Items.Count -le 1) { return "$Items" }
        return ($Items[0..($Items.Count - 2)] -join ', ') + " $Last " + $Items[-1]
    }

    # The closing line: where to use SSC now. OUTCOMES have Open (what to
    # start) and Profile (the name of its Terminal profile); ADDED are the
    # profiles added in this run, which are named instead. PARTLY: another
    # environment was not finished.
    # The next step after the summary (#108): short, with the actual
    # profiles; DEFAULT is the profile new Terminal tabs open, if SSC made it so.
    function Get-DoneText($Outcomes, [string[]]$Added, [switch]$Partly, [string]$Default, [hashtable]$Labels = @{}) {
        $name = { param($Target) if ($Labels.ContainsKey($Target)) { $Labels[$Target] } else { Get-TerminalProfileName $Target } }
        $profiles = @($Outcomes | Where-Object { $Added -contains $_.Profile } | ForEach-Object { "'$(& $name $_.Profile)'" })
        $others = @($Outcomes | Where-Object { $Added -notcontains $_.Profile } | ForEach-Object { $_.Open })
        if ($Partly) {
            $ways = @()
            if ($profiles.Count) { $ways += "choose $(Join-Done $profiles 'or') in Windows Terminal (the arrow next to the tabs)" }
            if ($others.Count) { $ways += "open $(Join-Done $others 'or')" }
            return "To use what SSC set up, $($ways -join ', or ')."
        }
        if (-not $profiles.Count) { return "To get started, open $(Join-Done $others 'or')." }
        $text = 'Open Windows Terminal to get started'
        if ($Default -and $Added -contains $Default) { $text += ": new tabs open '$(& $name $Default)'" }
        else { $text += ", then choose $(Join-Done $profiles 'or') (the arrow next to the tabs)" }
        if ($others.Count) { $text += ". Or open $(Join-Done $others 'or')" }
        return "$text."
    }

    # A program's captured output and exit code. Windows PowerShell 5.1 turns
    # stderr into errors, which 'Stop' would throw, so this continues on them.
    function Invoke-NativeText([string]$FilePath, [string[]]$Arguments) {
        $ErrorActionPreference = 'Continue'
        $output = & $FilePath @Arguments 2>&1 | ForEach-Object { "$_" }
        return @{ Lines = @($output); Code = $LASTEXITCODE }
    }

    # ---- Choosing what to configure (issue #38) ----

    # The entries chosen in a numbered menu of COUNT entries, in menu order and
    # without duplicates; an empty list for X (cancel); $null when the answer is
    # not valid, so the menu asks again. A means all. Numbers can be separated
    # by commas, semicolons or spaces, mixed. With at most nine entries, digits
    # can also be written together (123); with ten or more, 12 is entry 12.
    # The answer is only parsed, never run.
    function ConvertFrom-SscSelection([string]$Text, [int]$Count) {
        $value = "$Text".Trim()
        if ($value -cmatch '^[Xx]$') { return , @() }
        if ($value -cmatch '^[Aa]$') { return , @(1..$Count) }
        if ($value -notmatch '^[0-9,;\s]+$' -or $value -notmatch '[0-9]') { return $null }
        $chosen = New-Object 'System.Collections.Generic.SortedSet[int]'
        foreach ($token in ($value -split '[,;\s]+')) {
            if (-not $token) { continue }
            $numbers = @()
            if ($Count -le 9) {
                foreach ($digit in $token.ToCharArray()) { $numbers += [int]"$digit" }
            } else {
                $number = 0
                if (-not [int]::TryParse($token, [ref]$number)) { return $null }
                $numbers += $number
            }
            foreach ($number in $numbers) {
                if ($number -lt 1 -or $number -gt $Count) { return $null }
                [void]$chosen.Add($number)
            }
        }
        return , @($chosen)
    }

    # The WSL menu's answer (#93): ConvertFrom-SscSelection's numbers, and A
    # (any case, its own token) for every EXISTING index, also mixed with
    # numbers (A,3,4). A alone never installs anything: fresh entries need
    # their number. Indexes from 0 in menu order without duplicates, an
    # empty list for X, $null for an answer that is not valid as a whole.
    function ConvertFrom-SscWslSelection([string]$Text, [int]$Count, [int[]]$Existing) {
        $tokens = @("$Text".Trim() -split '[,;\s]+' | Where-Object { $_ })
        $all = @($tokens | Where-Object { $_ -cmatch '^[Aa]$' })
        if (-not $all.Count) {
            $numbers = ConvertFrom-SscSelection $Text $Count
            if ($null -eq $numbers) { return $null }
            return , @($numbers | ForEach-Object { $_ - 1 })
        }
        if (-not $Existing.Count) { return $null }
        $chosen = New-Object 'System.Collections.Generic.SortedSet[int]'
        foreach ($i in $Existing) { [void]$chosen.Add($i) }
        $rest = @($tokens | Where-Object { $_ -cnotmatch '^[Aa]$' })
        if ($rest.Count) {
            $numbers = ConvertFrom-SscSelection ($rest -join ',') $Count
            if ($null -eq $numbers -or -not $numbers.Count) { return $null }
            foreach ($number in $numbers) { [void]$chosen.Add($number - 1) }
        }
        return , @($chosen)
    }

    # The WSL targets (#93): existing distributions to configure apart from
    # fresh instances to install, the syntax before the first answer, A for
    # every existing one only. CHOICES are Get-WslChoices' targets. Writes
    # the chosen indexes (from 0) to the pipeline, nothing to cancel.
    function Show-SscWslMenu([object[]]$Choices) {
        # One blank line before each menu heading (#108).
        Say ''
        Say 'Which WSL environments would you like to set up?'
        $existing = @(for ($i = 0; $i -lt $Choices.Count; $i++) { if ($Choices[$i].Action -ne 'install') { $i } })
        $fresh = @(for ($i = 0; $i -lt $Choices.Count; $i++) { if ($Choices[$i].Action -eq 'install') { $i } })
        if ($existing.Count) {
            Say ''
            Say 'Configure existing WSL distributions' Cyan
            foreach ($i in $existing) {
                $notes = @()
                if ($Choices[$i].Default) { $notes += 'WSL default' }
                if ($Choices[$i].Note) { $notes += $Choices[$i].Note }
                Say "  $($i + 1)) $($Choices[$i].Name)$(if ($notes) { " ($($notes -join ', '))" })"
            }
            # A belongs to this group (#93): it never installs anything.
            Say '  A) All existing distributions above'
        }
        if ($fresh.Count) {
            Say ''
            Say 'Install a new WSL distribution with SSC' Cyan
            foreach ($i in $fresh) {
                $catalog = if ($Choices[$i].PSObject.Properties['Catalog'] -and $Choices[$i].Catalog) { $Choices[$i].Catalog } else { $Choices[$i].Name }
                Say "  $($i + 1)) Fresh $catalog installation"
            }
        }
        Say ''
        Say '  X) Cancel'
        Say ''
        if ($existing.Count -and $fresh.Count) {
            Say 'Existing distributions keep their files and applications.' DarkGray
            Say 'Fresh installations create separate WSL instances.' DarkGray
        }
        $example = if ($Choices.Count -gt 1) { "one or more numbers (for example 1,$($Choices.Count))" } else { '1' }
        if ($existing.Count -and $fresh.Count) { Say "Enter $example, A, or A with numbers (for example A,$($fresh[0] + 1)), or X." DarkGray }
        else { Say "Enter $example$(if ($existing.Count) { ', A' }) or X." DarkGray }
        if ($Choices.Count -ge 10) { Say 'Separate numbers with commas or spaces: 12 means entry 12.' DarkGray }
        return $existing
    }
    function Read-SscWslSelection([object[]]$Choices) {
        $existing = @(Show-SscWslMenu $Choices)
        while ($true) {
            Reset-TerminalInputMode
            $answer = Read-Host 'Select environments'
            if ($null -eq $answer) { return }
            $indexes = ConvertFrom-SscWslSelection $answer $Choices.Count $existing
            if ($null -ne $indexes) { return $indexes }
            Say "  Enter numbers from the list (for example 1,2)$(if ($existing.Count) { ', A for all existing ones (also with numbers, A,3)' }), or X to cancel." Yellow
        }
    }
    # The name of a fresh instance of a distribution that is installed
    # already (#93): suggested, or the user's own, checked before anything
    # changes. $null to cancel.
    function Read-SscFreshName($Choice, [string[]]$Taken) {
        Say ''
        Say "Fresh $($Choice.Catalog) installation" Cyan
        Say "$($Choice.Catalog) is already installed. SSC will create a separate $($Choice.Catalog) instance without modifying the existing one."
        while ($true) {
            Reset-TerminalInputMode
            $answer = Read-Host "Enter a name [$($Choice.Name)]"
            if ($null -eq $answer) { return $null }
            $value = "$answer".Trim()
            if (-not $value) { return $Choice.Name }
            if (Test-SscFreshName $value $Taken) { return $value }
            Say '  Use letters, digits, ., _ or - (up to 64), a name no WSL distribution has yet.' Yellow
        }
    }

    # The three setups (#6). Enter takes the recommended one.
    function Show-SscSetupChoices {
        Say ''
        Say 'Which setup would you like?'
        Say '  1) Zsh + PowerShell (recommended): PowerShell 7 first, then Zsh in WSL2'
        Say '  2) PowerShell only: WSL is not used or changed'
        Say '  3) Zsh only: your PowerShell profile is not changed'
        Say '  X) Cancel'
    }
    # Returns both, powershell or zsh; nothing to cancel (X, or the end of input).
    function Read-SscSetupChoice {
        Show-SscSetupChoices
        while ($true) {
            Reset-TerminalInputMode
            $answer = Read-Host 'Your choice [1/2/3/X, Enter for 1]'
            if ($null -eq $answer) { return }
            switch -Regex ("$answer".Trim()) {
                '^1?$' { return 'both' }
                '^2$' { return 'powershell' }
                '^3$' { return 'zsh' }
                '^[Xx]$' { return }
            }
            Say '  Enter 1, 2 or 3 (Enter for 1), or X to cancel.' Yellow
        }
    }

    # ---- PowerShell 7 on Windows (issue #38): WinGet, native builds ----

    # WinGet's architecture name for native 64-bit Windows; $null for others.
    function ConvertTo-PackageArchitecture([string]$Native) {
        switch ($Native) {
            'AMD64' { return 'x64' }
            'ARM64' { return 'arm64' }
        }
        return $null
    }

    # The packages for PowerShell 7 on Windows, by exact ID in the winget
    # source. Their manifests (checked 2026-12-06) have native x64 and ARM64
    # installers: PowerShell and Oh My Posh are MSIX packages (installed for
    # the current user), Fastfetch, zoxide and fzf portable zips, Git has a
    # per-user installer. eza has an x64 build only: on Windows on ARM, the
    # profile lists files without it. Family: the MSIX package family.
    function Get-SscPackageList {
        $both = @('x64', 'arm64')
        return @(
            [pscustomobject]@{ Id = 'Microsoft.PowerShell'; Name = 'PowerShell 7'; Command = 'pwsh'; Architectures = $both; Options = @(); Family = 'Microsoft.PowerShell_8wekyb3d8bbwe' }
            [pscustomobject]@{ Id = 'JanDeDobbeleer.OhMyPosh'; Name = 'Oh My Posh'; Command = 'oh-my-posh'; Architectures = $both; Options = @(); Family = 'ohmyposh.cli_96v55e8n804z4' }
            [pscustomobject]@{ Id = 'Git.Git'; Name = 'Git'; Command = 'git'; Architectures = $both; Options = @('--scope', 'user'); Family = '' }
            [pscustomobject]@{ Id = 'Fastfetch-cli.Fastfetch'; Name = 'Fastfetch'; Command = 'fastfetch'; Architectures = $both; Options = @(); Family = '' }
            [pscustomobject]@{ Id = 'ajeetdsouza.zoxide'; Name = 'zoxide'; Command = 'zoxide'; Architectures = $both; Options = @(); Family = '' }
            [pscustomobject]@{ Id = 'junegunn.fzf'; Name = 'fzf'; Command = 'fzf'; Architectures = $both; Options = @('--installer-type', 'portable'); Family = '' }
            [pscustomobject]@{ Id = 'eza-community.eza'; Name = 'eza'; Command = 'eza'; Architectures = @('x64'); Options = @(); Family = '' }
        )
    }

    # The optional tools of -WithTools, the Windows part of --with-tools. Their
    # manifests (checked 2026-12-06, #67) have portable native x64 and ARM64
    # builds, installed for the current user without administrator rights.
    # Not here: Python (nothing in SSC for Windows needs it, and a Store alias
    # named python.exe would hide whether it works), toilet (no Windows build)
    # and Docker (needs administrator rights and its own setup).
    function Get-SscExtraPackageList {
        $both = @('x64', 'arm64')
        return @(
            [pscustomobject]@{ Id = 'jqlang.jq'; Name = 'jq'; Command = 'jq'; Architectures = $both; Options = @(); Family = '' }
            [pscustomobject]@{ Id = 'BurntSushi.ripgrep.MSVC'; Name = 'ripgrep'; Command = 'rg'; Architectures = $both; Options = @(); Family = '' }
            [pscustomobject]@{ Id = 'sharkdp.fd'; Name = 'fd'; Command = 'fd'; Architectures = $both; Options = @(); Family = '' }
            [pscustomobject]@{ Id = 'sharkdp.bat'; Name = 'bat'; Command = 'bat'; Architectures = $both; Options = @(); Family = '' }
            [pscustomobject]@{ Id = 'JesseDuffield.lazygit'; Name = 'lazygit'; Command = 'lazygit'; Architectures = $both; Options = @(); Family = '' }
        )
    }

    # The CPU a Windows program is built for, from its PE header: x64, arm64
    # (also ARM64X), x86, arm or other; $null if it is not a program. ARM64EC
    # programs carry the x64 value and count as x64.
    function Get-PeArchitecture([string]$Path) {
        try {
            $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        } catch { return $null }
        try {
            $reader = New-Object IO.BinaryReader($stream)
            if ($stream.Length -lt 64 -or $reader.ReadUInt16() -ne 0x5A4D) { return $null }
            $stream.Position = 0x3C
            $offset = $reader.ReadInt32()
            if ($offset -lt 64 -or $offset + 6 -gt $stream.Length) { return $null }
            $stream.Position = $offset
            if ($reader.ReadUInt32() -ne 0x4550) { return $null }
            switch ([int]$reader.ReadUInt16()) {
                0x8664 { return 'x64' }
                0xAA64 { return 'arm64' }
                0x014C { return 'x86' }
                0x01C4 { return 'arm' }
            }
            return 'other'
        } finally { $stream.Dispose() }
    }

    # The architecture of an installed MSIX package, from its full name
    # (NAME_VERSION_ARCH__PUBLISHER) in the current user's package repository.
    # Its command is an execution alias, which has no PE header to read.
    function Get-MsixArchitecture([string]$Family) {
        $name, $publisher = $Family -split '_', 2
        $root = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\Repository\Packages'
        foreach ($key in @(Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue)) {
            $parts = $key.PSChildName -split '_'
            if ($parts.Count -eq 5 -and $parts[0] -eq $name -and $parts[4] -eq $publisher -and $parts[2] -ne 'neutral') {
                return $parts[2].ToLowerInvariant()
            }
        }
        return $null
    }

    # The package's command on PATH and the CPU it is built for.
    function Find-SscTool($Package) {
        $candidates = @(Get-Command $Package.Command -CommandType Application -All -ErrorAction SilentlyContinue | ForEach-Object { $_.Source })
        if ($Package.Id -eq 'Microsoft.PowerShell') {
            # Preview has a separate package and must never be selected as
            # stable merely because it comes first on PATH.
            if ($env:ProgramFiles) { $candidates += Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe' }
            $candidates += Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\pwsh.exe'
        }
        $path = ''
        foreach ($candidate in $candidates) {
            if ($Package.Id -eq 'Microsoft.PowerShell' -and $candidate -match '(?i)[\\/]7-preview[\\/]|pwsh-preview\.exe$') { continue }
            if (Test-Path -LiteralPath $candidate) { $path = $candidate; break }
        }
        if (-not $path) { return $null }
        $architecture = $null
        if ($Package.Family -and (Split-Path $path -Parent) -like '*\Microsoft\WindowsApps') {
            $architecture = Get-MsixArchitecture $Package.Family
        }
        if (-not $architecture) { $architecture = Get-PeArchitecture $path }
        return [pscustomobject]@{ Path = $path; Architecture = $architecture }
    }

    # For each package: present (native or of unknown build), foreign (built
    # for another CPU, so it runs emulated; kept, and not installed twice),
    # missing, or unavailable (no native build). With -WithTools, the optional
    # tools follow, marked Extra.
    function Get-SscToolPlan([string]$Architecture) {
        $packages = @(Get-SscPackageList | ForEach-Object { @{ Package = $_; Extra = $false } })
        if ($WithTools) { $packages += @(Get-SscExtraPackageList | ForEach-Object { @{ Package = $_; Extra = $true } }) }
        foreach ($entry in $packages) {
            $package = $entry.Package
            $found = Find-SscTool $package
            $state = 'missing'
            if ($found -and $found.Architecture -and $found.Architecture -ne 'other' -and $found.Architecture -ne $Architecture) { $state = 'foreign' }
            elseif ($found) { $state = 'present' }
            elseif ($package.Architectures -notcontains $Architecture) { $state = 'unavailable' }
            [pscustomobject]@{ Package = $package; State = $state; Path = $found.Path; Architecture = $found.Architecture; Extra = $entry.Extra }
        }
    }

    # WinGet when it works: App Installer's winget.exe answers --version.
    function Get-WinGetPath {
        $candidates = @()
        $command = Get-Command winget.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($command) { $candidates += $command.Source }
        $candidates += Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
        foreach ($path in $candidates) {
            if (-not (Test-Path -LiteralPath $path)) { continue }
            try { if ((Invoke-NativeText $path @('--version')).Code -eq 0) { return $path } } catch { }
        }
        return $null
    }

    # Microsoft's documented fix when App Installer is on Windows but WinGet is
    # not registered for this account: register it by its package family. No
    # download and no administrator rights. Windows PowerShell runs it, whose
    # Appx module works in every version. SSC does not install App Installer.
    function Register-WinGet {
        $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $code = Invoke-NativeConsole $powershell @('-NoProfile', '-NonInteractive', '-Command',
            'Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe')
        if ($code -ne 0) { Say "  Windows could not register App Installer (exit code $code)." Yellow }
        return Get-WinGetPath
    }

    # One package, unattended: exact ID from the winget source, the native
    # architecture, the package's own options (per-user scope where offered),
    # no prompts. Returns WinGet's exit code. Without --no-upgrade, WinGet
    # upgrades a package that is installed already but whose command SSC did
    # not find (not on this session's PATH, say); SSC only adds what is missing.
    # --retro uses the terminal foreground for progress instead of the
    # Windows accent color, per invocation without changing user settings.
    function Install-WinGetPackage([string]$WinGet, $Package, [string]$Architecture) {
        $arguments = @('install', '--id', $Package.Id, '--exact', '--source', 'winget', '--architecture', $Architecture) +
            @($Package.Options) + @('--no-upgrade', '--silent', '--disable-interactivity', '--accept-package-agreements', '--accept-source-agreements', '--retro')
        return Invoke-NativeConsole $WinGet $arguments
    }

    # WinGet's codes for a package that is already installed.
    function Test-AlreadyInstalled([int]$Code) { return $Code -eq -1978335189 -or $Code -eq -1978335135 }

    # PATH for this session after installations: the current entries first,
    # in their order, then the new entries of the saved machine and user PATH.
    # Nothing is removed, so entries of this session stay.
    function Merge-SscPath([string]$Current, [string]$Machine, [string]$User) {
        $entries = [Collections.Generic.List[string]]::new()
        $seen = @{}
        foreach ($entry in @("$Current" -split ';') + @("$Machine" -split ';') + @("$User" -split ';')) {
            $value = [Environment]::ExpandEnvironmentVariables($entry.Trim())
            if (-not $value) { continue }
            $key = $value.TrimEnd('\').ToLowerInvariant()
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true
            $entries.Add($value)
        }
        return $entries -join ';'
    }
    function Update-SscPath {
        $env:Path = Merge-SscPath $env:Path ([Environment]::GetEnvironmentVariable('Path', 'Machine')) ([Environment]::GetEnvironmentVariable('Path', 'User'))
    }

    # ---- SSC's PowerShell profile ----

    # The lines SSC adds to PowerShell 7's own profile: they load SSC's profile
    # from SSC's folder, while it is there. ASCII, with no user-specific path.
    function Get-SscProfileBlock {
        return @(
            '# >>> Sexy Shell Config >>>'
            '# Added by SSC (get.ps1 -Restore removes it). Your settings after this block win.'
            'if (Test-Path -LiteralPath "$env:LOCALAPPDATA\Sexy Shell Config\powershell\profile.ps1") { . "$env:LOCALAPPDATA\Sexy Shell Config\powershell\profile.ps1" }'
            '# <<< Sexy Shell Config <<<'
        )
    }

    # A profile file's text and the encoding to write it back with. No BOM is
    # read as UTF-8, as PowerShell 7 does; invalid UTF-8 throws, so a file in
    # another encoding is never rewritten.
    function Read-ProfileText([string]$Path) {
        $bytes = [IO.File]::ReadAllBytes($Path)
        $encoding = New-Object Text.UTF8Encoding $false, $true
        $skip = 0
        if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { $encoding = New-Object Text.UTF8Encoding $true, $true; $skip = 3 }
        elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) { $encoding = New-Object Text.UnicodeEncoding $false, $true, $true; $skip = 2 }
        elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) { $encoding = New-Object Text.UnicodeEncoding $true, $true, $true; $skip = 2 }
        return @{ Text = $encoding.GetString($bytes, $skip, $bytes.Length - $skip); Encoding = $encoding; Sha256 = (Get-Sha256Bytes $bytes) }
    }
    # Writes the profile in one step (Write-SscFile), and only while it still
    # has EXPECTED, the SHA-256 SSC read it with ('' for a file that was not
    # there): a change made meanwhile, in an editor say, is never overwritten.
    function Write-ProfileText([string]$Path, [string]$Text, $Encoding, [string]$Expected) {
        $now = if (Test-Path -LiteralPath $Path) { Get-Sha256 $Path } else { '' }
        if ($now -ne $Expected) { throw "$Path changed while SSC was working on it, so SSC did not change it." }
        $bytes = @($Encoding.GetPreamble()) + @($Encoding.GetBytes($Text))
        Write-SscFile $Path ([byte[]]$bytes)
    }
    # A profile that is a symbolic link (to a dotfiles folder, say) is not
    # replaced: writing would turn the link into a file.
    function Assert-ProfileNotLink([string]$Path) {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
        if ($item -and $item.LinkType -eq 'SymbolicLink') { throw "$Path is a symbolic link, so SSC did not change it." }
    }

    # Adds SSC's block at the top of the profile, after any using statements
    # and param block (which must come first), so that the settings already in
    # it run after SSC's and win. The file keeps its encoding and line endings,
    # and a copy goes to BACKUPS first. Returns $null if the block is already
    # there, else @{ Created; Backup }. A profile that does not parse is not changed.
    function Add-SscProfileBlock([string]$Path, [string]$Backups) {
        $block = Get-SscProfileBlock
        $created = -not (Test-Path -LiteralPath $Path)
        $text = ''
        $encoding = New-Object Text.UTF8Encoding $false
        $backup = $null
        $expected = ''
        if (-not $created) {
            Assert-ProfileNotLink $Path
            try { $read = Read-ProfileText $Path } catch { throw "$Path is not UTF-8 or UTF-16 text, so SSC did not change it." }
            $text = $read.Text
            $encoding = $read.Encoding
            $expected = $read.Sha256
            if ($text.Contains($block[0])) { return $null }
            $errors = $null
            $ast = [Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$errors)
            if ($errors) { throw "$Path has a syntax error ($($errors[0].Message)), so SSC did not change it." }
            $last = 0
            foreach ($statement in @($ast.UsingStatements)) { if ($statement.Extent.EndOffset -gt $last) { $last = $statement.Extent.EndOffset } }
            if ($ast.ParamBlock -and $ast.ParamBlock.Extent.EndOffset -gt $last) { $last = $ast.ParamBlock.Extent.EndOffset }
            New-Item -ItemType Directory -Path $Backups -Force | Out-Null
            $backup = Join-Path $Backups ('profile-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.ps1')
            Copy-Item -LiteralPath $Path -Destination $backup -Force
        } else {
            New-Item -ItemType Directory -Path (Split-Path $Path -Parent) -Force | Out-Null
            $last = 0
        }
        # The file's own line endings; a new or one-line file gets the system's
        # (CRLF on Windows, LF where install.py runs this on macOS and Linux).
        $newline = if ($text.Contains("`r`n")) { "`r`n" } elseif ($text.Contains("`n")) { "`n" } else { [Environment]::NewLine }
        $at = 0
        if ($last -gt 0) {
            $end = $text.IndexOf("`n", $last)
            $rest = if ($end -lt 0) { $text.Substring($last) } else { $text.Substring($last, $end - $last) }
            # Code on the same line after the param block or a using statement,
            # or no line break after it: the block starts right there (its
            # first line is a comment), so that code still comes after the
            # block and -Restore gives back the exact bytes.
            if ($end -lt 0 -or $rest.Trim()) { $at = $last } else { $at = $end + 1 }
        }
        $new = $text.Insert($at, ($block -join $newline) + $newline)
        $errors = $null
        [void][Management.Automation.Language.Parser]::ParseInput($new, [ref]$null, [ref]$errors)
        if ($errors) { throw "$Path would not parse with SSC's block ($($errors[0].Message)), so SSC did not change it." }
        Write-ProfileText $Path $new $encoding $expected
        return @{ Created = $created; Backup = $backup }
    }

    # Takes SSC's block out of the profile again; removes the file if SSC
    # created it and nothing else is in it. Only SSC's block exactly as SSC
    # wrote it is removed: a block with lines changed inside it is left, with
    # a message (throws), so -Restore keeps it in the record and can retry.
    function Remove-SscProfileBlock([string]$Path, [bool]$Created) {
        if (-not (Test-Path -LiteralPath $Path)) { return }
        $read = Read-ProfileText $Path
        $block = Get-SscProfileBlock
        $start = $read.Text.IndexOf($block[0], [StringComparison]::Ordinal)
        if ($start -lt 0) { return }
        $end = $read.Text.IndexOf($block[-1], $start, [StringComparison]::Ordinal)
        if ($end -lt 0) { throw "SSC's block in $Path has no end line, so SSC left it; remove it yourself." }
        $end += $block[-1].Length
        $lines = @($read.Text.Substring($start, $end - $start) -split "`r?`n")
        if (($lines -join "`n") -cne ($block -join "`n")) {
            throw "SSC's block in $Path was changed after SSC added it, so SSC left it. Move your lines out of it (or remove it yourself), then run -Restore again."
        }
        Assert-ProfileNotLink $Path
        if ($read.Text.Substring($end).StartsWith("`r`n")) { $end += 2 } elseif ($read.Text.Substring($end).StartsWith("`n")) { $end += 1 }
        $text = $read.Text.Remove($start, $end - $start)
        if ($Created -and -not $text.Trim()) {
            if ((Get-Sha256 $Path) -ne $read.Sha256) { throw "$Path changed while SSC was working on it, so SSC did not change it." }
            Remove-Item -LiteralPath $Path -Force -ErrorAction Stop
            return
        }
        Write-ProfileText $Path $text $read.Encoding $read.Sha256
    }

    # SSC's release archive, downloaded once per run, checked against its
    # pinned SHA-256 and unpacked (fonts, the PowerShell profile, the WSL
    # first-run script and get.ps1 before the release filled in its pinned
    # values) to a temporary folder. Returns the ssc-VERSION folder inside it.
    function Get-SscArchive {
        if ($runCache.Archive) { return $runCache.Archive }
        $temp = Join-Path ([IO.Path]::GetTempPath()) ("ssc-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $temp -Force | Out-Null
        $runCache.Temp = $temp
        $archive = Join-Path $temp 'ssc.tar.gz'
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -Uri "$releaseUrl/ssc-$version.tar.gz" -OutFile $archive -UseBasicParsing -TimeoutSec 120
        if ((Get-Sha256 $archive) -ne $archiveSha256.ToLowerInvariant()) {
            throw 'The SSC archive does not match its checksum; nothing from it was installed.'
        }
        $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
        # Run in the temporary folder with relative, ASCII-only arguments
        # (#108): the folder is under the account's profile, whose name can
        # hold letters that tar.exe's command line (the ANSI code page) cannot
        # represent. Windows passes the working directory itself as Unicode.
        Push-Location -LiteralPath $temp
        try {
            & $tar -xzf 'ssc.tar.gz' "ssc-$version/fonts/meslo" "ssc-$version/config/powershell" "ssc-$version/wsl" "ssc-$version/get.ps1"
            $code = $LASTEXITCODE
        } finally {
            Pop-Location
        }
        if ($code -ne 0) { throw "tar.exe could not unpack the SSC archive (exit code $code)." }
        $runCache.Archive = Join-Path $temp "ssc-$version"
        return $runCache.Archive
    }

    # SSC's local copy of this release's get.ps1 (#107): ssc restore and ssc
    # default-shell run it, and the closing lines name it, so undoing SSC
    # needs neither the network nor a published release. It is made the way
    # the release workflow makes get.ps1: the file from the archive above
    # (SHA-256 pinned in this script) with this script's own pinned values
    # filled in. So it is this release's get.ps1, and nothing unverified is
    # kept. It is written through a new file; the record then names it with
    # its version and SHA-256, which the profile checks before it runs it,
    # and only after that does the previous release's copy go.
    function Get-InstallerFolder { return Join-Path $stateFolder 'installer' }
    function Get-InstallerCopyText {
        $text = [IO.File]::ReadAllText((Join-Path (Get-SscArchive) 'get.ps1'))
        # The placeholders, split so that the release workflow fills in only
        # the three pinned values near the top of this file.
        $text = $text.Replace('@' + 'SSC_VERSION@', $version).Replace('@' + 'SSC_GET_SHA256@', $getSha256).Replace('@' + 'SSC_SHA256@', $archiveSha256)
        foreach ($line in @("    `$version = '$version'", "    `$getSha256 = '$getSha256'", "    `$archiveSha256 = '$archiveSha256'")) {
            if (-not ($text -split "`r?`n" -ccontains $line)) { throw 'the get.ps1 in the SSC archive is not the one this release pins.' }
        }
        if ($text.Contains('@' + 'SSC_')) { throw 'the get.ps1 in the SSC archive is not the one this release pins.' }
        return $text
    }
    function Save-SscInstallerCopy($Record) {
        $bytes = (New-Object Text.UTF8Encoding $false).GetBytes((Get-InstallerCopyText))
        $sha = Get-Sha256Bytes $bytes
        # Immutable names also distinguish two unpublished builds of v0.0.0.
        $name = "get-$version-$($sha.Substring(0, 12)).ps1"
        $folder = Get-InstallerFolder
        $path = Join-Path $folder $name
        $current = if (Test-Path -LiteralPath $path) { Get-Sha256 $path } else { '' }
        if ($current -and $current -ne $sha) { throw "SSC left $path because its recovery copy changed." }
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        if (-not $current) { Write-SscFile $path $bytes }
        $entry = @{ file = $name; version = $version; sha256 = $sha }
        if (-not ($Record.installer -and $Record.installer.file -eq $name)) {
            $oldPending = $Record.installerPending
            $Record.installerPending = $entry
            try { Save-SscRecord $Record } catch { $Record.installerPending = $oldPending; throw }
            # A replaced staging copy was never the active recovery copy.
            if ($oldPending -and $oldPending.file -ne $name -and
                    (-not $Record.installer -or $oldPending.file -ne $Record.installer.file) -and
                    (-not $Record.installerPrevious -or $oldPending.file -ne $Record.installerPrevious.file)) {
                [void](Remove-InstallerCopy $oldPending)
            }
        }
        $installerCopy.Name = $name
        $installerCopy.Sha256 = $sha
    }

    # Promote the verified staged copy with one atomic record replacement.
    # Keep the active predecessor until a later successful promotion: if the
    # process stops before the version file changes, the profile can still
    # recover the release that version names. No second installer framework.
    function Complete-SscInstallerCopy($Record) {
        if (-not $Record.installerPending) { return }
        $pending = $Record.installerPending
        if ($pending.version -cne $version) { throw 'SSC recovery staging copy is for another release.' }
        $path = Join-Path (Get-InstallerFolder) $pending.file
        if (-not (Test-InFolder $path (Get-InstallerFolder) '.ps1') -or
                (Get-Sha256 $path) -ne $pending.sha256) { throw 'SSC recovery staging copy does not match its checksum.' }
        $old = $Record.installer
        $previous = $Record.installerPrevious
        $Record.installer = $pending
        $Record.installerPending = $null
        $marker = Join-Path $stateFolder 'version'
        $installed = if (Test-Path -LiteralPath $marker) { [IO.File]::ReadAllText($marker).Trim() } else { '' }
        if ($previous -and $previous.version -eq $installed -and $old -and $old.version -ne $installed) {
            # Retrying after an earlier promotion stopped before its marker:
            # retain the version still installed, even across a second update.
            $Record.installerPrevious = $previous
        } elseif ($old -and $old.file -ne $pending.file) { $Record.installerPrevious = $old }
        try { Save-SscRecord $Record } catch {
            $Record.installer = $old; $Record.installerPending = $pending; $Record.installerPrevious = $previous
            throw
        }
        if ($previous -and $previous.file -ne $Record.installer.file -and
                (-not $Record.installerPrevious -or $previous.file -ne $Record.installerPrevious.file)) {
            [void](Remove-InstallerCopy $previous)
        }
    }
    # Removes the copy ENTRY names, only while it is as SSC wrote it, and the
    # folder once it is empty. Returns '' when it is gone (or was never
    # there), else the path SSC left: changed since, or it could not be removed.
    function Remove-InstallerCopy($Entry) {
        if (-not $Entry) { return '' }
        $folder = Get-InstallerFolder
        $path = Join-Path $folder "$($Entry.file)"
        if (-not (Test-InFolder $path $folder '.ps1')) { return '' }
        if (Test-Path -LiteralPath $path) {
            if ((Get-Sha256 $path) -ne "$($Entry.sha256)") { return $path }
            try { Remove-Item -LiteralPath $path -Force -ErrorAction Stop } catch { return $path }
        }
        if ((Test-Path -LiteralPath $folder) -and -not @(Get-ChildItem -LiteralPath $folder -Force).Count) {
            Remove-Item -LiteralPath $folder -Force -ErrorAction SilentlyContinue
        }
        return ''
    }

    # RECOVERY.txt next to SSC's copy of get.ps1 (#108): the verified
    # command that undoes SSC's Windows changes without the network, kept
    # where it can be found instead of printed after every success. Its
    # path, or '' when there is no local copy or it cannot be written.
    function Get-RecoveryNotePath { return Join-Path (Get-InstallerFolder) 'RECOVERY.txt' }
    function Write-SscRecoveryNote {
        if (-not $installerCopy.Name) { return '' }
        $path = Get-RecoveryNotePath
        $text = @(
            'Sexy Shell Config: undo SSC''s changes on Windows',
            '',
            'In an SSC shell: ssc restore',
            'Only the Windows Terminal default profile: ssc default-shell restore',
            '(undoes SSC''s most recent change of it; --original: the one from before SSC)',
            '',
            'Without SSC or without the network, paste a command into PowerShell. Each',
            'checks the SHA-256 of SSC''s local copy of get.ps1 before it runs it.',
            '',
            'Undo everything SSC changed on Windows:',
            '',
            (Get-SscCommand '-Restore'),
            '',
            'Only undo SSC''s most recent change of the Windows Terminal default profile:',
            '',
            (Get-SscCommand '-DefaultShell restore'),
            '',
            'Only set back the default profile from before SSC:',
            '',
            (Get-SscCommand '-DefaultShell original'),
            '',
            'To show or choose the default profile instead: the same command with',
            '-DefaultShell show, pwsh or zsh in place of -DefaultShell original.',
            ''
        ) -join "`r`n"
        try { Write-SscFile $path ([Text.Encoding]::ASCII.GetBytes($text)) } catch { return '' }
        return $path
    }

    # PowerShell 7's own view: its architecture, its profile path, its
    # execution policy and its version, from pwsh itself: a pwsh that starts
    # and answers, not only a package WinGet lists as installed (#108).
    function Get-PwshDetails([string]$Pwsh) {
        $result = Invoke-NativeText $Pwsh @('-NoProfile', '-NonInteractive', '-Command',
            '[Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString(); $PROFILE.CurrentUserAllHosts; (Get-ExecutionPolicy).ToString(); $PSVersionTable.PSVersion.ToString()')
        $lines = @($result.Lines | Where-Object { "$_".Trim() })
        if ($result.Code -ne 0 -or $lines.Count -lt 4) { return $null }
        return @{ Architecture = $lines[0].Trim().ToLowerInvariant(); Profile = $lines[1].Trim(); Policy = $lines[2].Trim(); Version = $lines[3].Trim() }
    }

    function Get-PwshProblem($Found, $Details, [string]$Architecture) {
        if (-not $Details) { return "PowerShell 7 ($($Found.Path)) does not start, so SSC did not set up its profile." }
        if (-not ($Details.Version -match '^(\d+)\.') -or [int]$Matches[1] -lt 7) {
            return "$($Found.Path) is PowerShell $($Details.Version), and SSC's profile needs PowerShell 7 or later, so SSC did not set it up."
        }
        if ($Details.Version -match '-') {
            return "$($Found.Path) is PowerShell Preview ($($Details.Version)), not stable PowerShell 7. SSC left it unchanged; install or repair stable PowerShell, then run SSC again."
        }
        if ($Details.Architecture -ne $Architecture) { return "PowerShell 7 runs as $($Details.Architecture), not native $Architecture." }
        return ''
    }

    # The PowerShell 7 target: the missing native tools with WinGet (after one
    # question), then SSC's profile from the release archive. Returns
    # @{ Ok; Configured; Problems; Notes }: Configured once PowerShell 7 loads
    # SSC's profile, Ok if nothing went wrong. A problem never undoes what
    # worked. What goes wrong with an optional tool (-WithTools) is a note:
    # the profile works without it, so the target still counts as done.
    # The command line of SSC's PowerShell 7 Terminal profile. Without the
    # native "Loading personal and system profiles took ...ms." line (#109,
    # #72) where pwsh has -NoProfileLoadTime (7.3 and later); errors still show.
    function Get-PwshCommandLine($Result) {
        $known = if ($Result.PSObject.Properties['PwshVersion']) { "$($Result.PwshVersion)" } else { '' }
        if ($known -match '^(\d+)\.(\d+)' -and ([int]$Matches[1] -gt 7 -or ([int]$Matches[1] -eq 7 -and [int]$Matches[2] -ge 3))) { return 'pwsh.exe -NoLogo -NoProfileLoadTime' }
        return 'pwsh.exe -NoLogo'
    }
    function Install-PowerShellTarget($Record, [string]$Architecture) {
        $result = [pscustomobject]@{ Ok = $false; Configured = $false; Problems = @(); Notes = @(); PwshVersion = '' }
        Say "PowerShell 7 on Windows ($Architecture)" Cyan
        $plan = @(Get-SscToolPlan $Architecture)
        foreach ($item in $plan) {
            $name = $item.Package.Name
            switch ($item.State) {
                'present' { Say "  ${name}: $($item.Path)" DarkGray }
                'foreign' { Say "  ${name}: $($item.Path) is built for $($item.Architecture), so it runs emulated. SSC leaves it and installs no second copy." Yellow }
                'unavailable' { Say "  ${name}: no native $Architecture build yet; the profile works without it." DarkGray }
                'missing' { Say "  ${name}: missing$(if ($item.Extra) { ' (optional)' })" }
            }
        }
        $missing = @($plan | Where-Object { $_.State -eq 'missing' })
        if ($DryRun) {
            foreach ($item in $missing) {
                Say "  would run: winget $((@('install', '--id', $item.Package.Id, '--exact', '--source', 'winget', '--architecture', $Architecture) + @($item.Package.Options) + @('--no-upgrade', '--silent', '--disable-interactivity', '--accept-package-agreements', '--accept-source-agreements', '--retro')) -join ' ')" Cyan
            }
            Say "  then put SSC's profile in $(Join-Path $stateFolder 'powershell') and load it from PowerShell 7's profile"
            if (-not (Test-SscExplorerOff 'explorer-off')) { Say '  and add Run with PowerShell 7 for .ps1 files in Explorer, for your account (ssc explorer off removes it)' }
            $result.Ok = $true
            return $result
        }
        $pwshPlan = @($plan | Where-Object { $_.Package.Id -eq 'Microsoft.PowerShell' })
        if ($pwshPlan.Count -and $pwshPlan[0].State -ne 'missing') {
            $found = Find-SscTool $pwshPlan[0].Package
            $problem = if ($found) { Get-PwshProblem $found (Get-PwshDetails $found.Path) $Architecture } else { 'SSC finds no stable PowerShell 7 (pwsh). Repair or install it, then run SSC again.' }
            if ($problem) { $result.Problems += $problem; return $result }
        }
        # With only optional tools missing, no WinGet or a no leaves them out
        # and SSC's profile is still set up.
        $required = @($missing | Where-Object { -not $_.Extra }).Count -gt 0
        if ($missing.Count) {
            $winget = Get-WinGetPath
            if (-not $winget) {
                Say 'WinGet (the Windows Package Manager in App Installer) is not available for your account.' Yellow
                if (Read-SscRoutine 'Register App Installer for your account now? Nothing is downloaded.' $true 'Registering App Installer for your account (nothing is downloaded).') { $winget = Register-WinGet }
                if (-not $winget) {
                    $guidance = 'Install App Installer as Microsoft describes at https://learn.microsoft.com/windows/package-manager/winget/ and run SSC again.'
                    if ($required) {
                        $result.Problems += "WinGet is not available, so nothing was installed. $guidance"
                        return $result
                    }
                    $result.Notes += "WinGet is not available, so the optional tools were not installed. $guidance"
                    $missing = @()
                }
            }
        }
        if ($missing.Count) {
            Say "SSC installs $(Join-Done @($missing | ForEach-Object { $_.Package.Name })) with WinGet: native $Architecture builds from the winget source, for your account where the package offers that."
            Say 'Installing accepts their licenses and the winget source agreement. Windows asks first if an installer needs administrator rights.' DarkGray
            if (-not (Read-YesNo 'Install them now?' $true)) {
                if ($required) {
                    $result.Problems += 'You declined the installation, so nothing was installed for PowerShell 7.'
                    return $result
                }
                $result.Notes += 'You declined the installation, so the optional tools were not installed.'
                $missing = @()
            }
        }
        if ($missing.Count) {
            $failed = @()
            $listed = @()
            $skipped = @()
            $stop = $false
            foreach ($item in $missing) {
                if ($stop) { $skipped += $item.Package.Id; continue }
                Say "Installing $($item.Package.Name) ($($item.Package.Id))..." Cyan
                $code = Install-WinGetPackage $winget $item.Package $Architecture
                if ($code -eq 0) {
                    if ($Record.packages -notcontains $item.Package.Id) { $Record.packages += $item.Package.Id }
                    Save-SscRecord $Record
                } elseif (Test-AlreadyInstalled $code) {
                    $listed += $item.Package.Id
                } else {
                    $failed += $item.Package.Id
                    $message = "$($item.Package.Name) could not be installed (WinGet exit code $code)."
                    if ($item.Extra) { $result.Notes += $message } else { $result.Problems += $message }
                }
                # PowerShell 7 comes first. Without it SSC's profile cannot be
                # set up, so the other tools are not installed for nothing (#108).
                if ($item.Package.Id -eq 'Microsoft.PowerShell') {
                    Update-SscPath
                    $found = Find-SscTool $item.Package
                    $stop = -not $found
                    if ($found) { $stop = [bool](Get-PwshProblem $found (Get-PwshDetails $found.Path) $Architecture) }
                }
            }
            # New commands work in this session at once, without a new window.
            Update-SscPath
            foreach ($item in $missing) {
                if ($skipped -contains $item.Package.Id) { continue }
                $found = Find-SscTool $item.Package
                $message = $null
                if (-not $found) {
                    $id = $item.Package.Id
                    $command = $item.Package.Command
                    # WinGet goes by its list of installed apps, which can
                    # name a program that is no longer there or does not
                    # work. SSC removes and reinstalls nothing itself (#108, #111).
                    if ($listed -contains $id) {
                        $message = "WinGet lists $($item.Package.Name) ($id) as already installed, but SSC finds no $command command, so SSC did not install it again. " +
                            "Repair $($item.Package.Name) in Settings, Apps, Installed apps (its menu: Modify or Advanced options), or reinstall it from its publisher, then run SSC again."
                    } elseif ($failed -notcontains $id) {
                        $message = "WinGet installed $($item.Package.Name), but SSC finds no $command command. Open a new PowerShell window and run SSC again."
                    }
                } elseif ($found.Architecture -and $found.Architecture -ne 'other' -and $found.Architecture -ne $Architecture) {
                    $message = "$($item.Package.Name) at $($found.Path) is built for $($found.Architecture), not $Architecture."
                }
                if (-not $message) { continue }
                if ($item.Extra) { $result.Notes += $message } else { $result.Problems += $message }
            }
            if ($skipped.Count) {
                $names = @($missing | Where-Object { $skipped -contains $_.Package.Id } | ForEach-Object { $_.Package.Name })
                $result.Notes += "SSC did not install $(Join-Done $names), because PowerShell 7 is not there to use them. Run SSC again once PowerShell 7 works."
            }
        }
        $pwsh = Find-SscTool (Get-SscPackageList)[0]
        if (-not $pwsh) {
            $result.Problems += 'SSC finds no PowerShell 7 (pwsh), so it did not set up its profile.'
            return $result
        }
        $details = Get-PwshDetails $pwsh.Path
        $problem = Get-PwshProblem $pwsh $details $Architecture
        if ($problem) { $result.Problems += $problem; return $result }
        $folder = Join-Path $stateFolder 'powershell'
        $source = Join-Path (Get-SscArchive) 'config\powershell'
        # PowerShell may now read another profile than the one recorded (say,
        # Documents moved to OneDrive). SSC's block leaves the old one first,
        # so the record never loses a block; an edited one stays recorded.
        if ($Record.powershell -and $Record.powershell.profile -and $Record.powershell.profile -ne $details.Profile) {
            try { Remove-SscProfileBlock $Record.powershell.profile ([bool]$Record.powershell.created) }
            catch {
                $result.Problems += "PowerShell 7 now reads its profile from $($details.Profile), so SSC did not set it up there: $($_.Exception.Message)"
                return $result
            }
        }
        # Recorded before anything changes, so -Restore finds the block and
        # the files even after an interruption (it removes only SSC's own).
        if (-not $Record.powershell -or $Record.powershell.profile -ne $details.Profile) {
            $files = if ($Record.powershell) { $Record.powershell.files } else { @{} }
            $Record.powershell = @{ profile = $details.Profile; created = -not (Test-Path -LiteralPath $details.Profile); backup = $null; files = $files }
            Save-SscRecord $Record
        }
        if ($null -eq $Record.powershell.files) { $Record.powershell.files = @{} }
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        # SSC's profile files are replaced only while they are SSC's: the
        # record has what SSC wrote. A file changed since, or one that was
        # there before SSC, stays as it is.
        foreach ($name in 'profile.ps1', 'ssc.omp.json') {
            $path = Join-Path $folder $name
            $bytes = [IO.File]::ReadAllBytes((Join-Path $source $name))
            $sha = Get-Sha256Bytes $bytes
            $owned = "$($Record.powershell.files[$name])"
            $current = if (Test-Path -LiteralPath $path) { Get-Sha256 $path } else { '' }
            if ($current -and $current -ne $sha -and $current -ne $owned) {
                $result.Problems += "$path is not what SSC wrote, so SSC left it. Your own settings go in profile.local.ps1 next to it; for SSC's version, delete $path and run SSC again."
                continue
            }
            if ($current -eq $sha -and -not $owned) { continue }
            if ($owned -ne $sha) {
                $Record.powershell.files[$name] = $sha
                Save-SscRecord $Record
            }
            if ($current -ne $sha) { Write-SscFile $path $bytes }
        }
        try {
            $added = Add-SscProfileBlock $details.Profile (Join-Path $stateFolder 'Backups')
        } catch {
            $result.Problems += "$($_.Exception.Message) To load SSC's profile, add this line to it yourself: $((Get-SscProfileBlock)[2])"
            return $result
        }
        if ($added -and $added.Backup) {
            $Record.powershell.backup = $added.Backup
            Save-SscRecord $Record
            Say "Your PowerShell profile is saved as $($added.Backup)." DarkGray
        }
        # Do not publish a new installed version when managed files could not
        # be deployed. Its predecessor remains usable after a partial update.
        if (-not $result.Problems.Count) {
            Complete-SscInstallerCopy $Record
            Write-SscFile (Join-Path $stateFolder 'version') ((New-Object Text.UTF8Encoding $false).GetBytes("$version`n"))
        }
        $result.Configured = $true
        $result.PwshVersion = "$($details.Version)"
        Say "PowerShell 7 loads SSC's profile from $($details.Profile)." Green
        # Not $explorer: that is the -Explorer parameter.
        try { $verbProblem = Set-SscExplorerVerb $Record $pwsh.Path } catch { $verbProblem = "Explorer: SSC could not add Run with PowerShell 7 ($($_.Exception.Message))." }
        if ($verbProblem) { $result.Notes += $verbProblem }
        if ($details.Policy -in @('Restricted', 'AllSigned')) {
            $result.Problems += "PowerShell 7's execution policy is $($details.Policy), so it runs no unsigned profile. SSC does not change it; see Get-Help about_Execution_Policies."
        }
        $result.Ok = ($result.Problems.Count -eq 0)
        return $result
    }

    # ---- Zsh in WSL ----

    # The WSL2 Ubuntu and Debian distributions SSC can use, set up or never
    # opened, and new ones it can install (ONLY: just that name). Read from
    # wsl --list and the registry only: no distribution is started before the
    # user chooses it (#58). One whose system the registry does not tell is
    # offered and checked once chosen. WSL1, other systems and root-only
    # distributions are listed and left alone. Set-up distributions come
    # first, the WSL default before others.
    function Get-WslChoices([string]$Wsl, [string]$Only) {
        $installed = @(Get-WslDistributions $Wsl)
        $choices = @()
        foreach ($item in $installed) {
            if ($Only -and $item.Name -ne $Only) { continue }
            if ($item.Version -ne 2) {
                Say "  $($item.Name): WSL1, skipped (SSC needs WSL2: wsl --set-version $($item.Name) 2)" DarkGray
                continue
            }
            $uid = Get-WslDefaultUid $item.Name
            $flavor = Get-WslFlavor $item.Name
            if ($flavor -and $supportedIds -notcontains $flavor) {
                Say "  $($item.Name): $flavor is not supported (Ubuntu or Debian)" DarkGray
            } elseif ($uid -eq 0 -and ($newDistributions -contains $item.Name -or $flavor) -and (Test-WslFirstRunPending $item.Name)) {
                # Installed, but its own first-run setup has not run yet: SSC
                # prepares it and runs that setup (Initialize-Distro).
                $choices += [pscustomobject]@{ Name = $item.Name; Default = $item.Default; Action = 'open'; Note = 'not set up yet' }
            } elseif ($uid -eq 0) {
                Say "  $($item.Name): its default user is root; open it once, create your Linux user, then run SSC again" DarkGray
            } else {
                $note = if ($flavor) { '' } else { 'system checked when chosen' }
                $choices += [pscustomobject]@{ Name = $item.Name; Default = $item.Default; Action = 'check'; Note = $note }
            }
        }
        # A fresh instance of each distribution SSC can install (#93), also
        # when one is installed already: then under a name of its own.
        foreach ($name in $newDistributions) {
            if ($Only -and $name -ne $Only) { continue }
            $taken = [bool]($installed | Where-Object { $_.Name -eq $name })
            # -Distribution NAME names one registration: never a second one.
            if ($Only -and $taken) { continue }
            $choices += [pscustomobject]@{ Name = $(if ($taken) { Get-SscFreshName $name @($installed | ForEach-Object { $_.Name }) } else { $name })
                Catalog = $name; Default = $false; Action = 'install'; Note = ''; NeedsName = $taken }
        }
        # Windows PowerShell 5.1 does not keep the order of equal items, so the list position is the last key.
        for ($i = 0; $i -lt $choices.Count; $i++) { $choices[$i] | Add-Member -NotePropertyName Order -NotePropertyValue $i }
        return @($choices | Sort-Object @{ Expression = { $_.Action -eq 'install' } }, @{ Expression = { -not $_.Default } }, Order)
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
            $(if (Test-SscRecommended) { 'SSC_SETUP_MODE=recommended ' } else { '' }) + 'SSC_RESULT=$r bash $f; s=$?; [ $s -eq 0 ] || exit $s; ' +
            'case $(cat $r) in install|update) exit 0 ;; restore) exit 80 ;; canceled) exit 81 ;; esac; exit 82'
    }

    function Show-WslPlan($Chosen) {
        $name = $Chosen.Name
        switch ($Chosen.Action) {
            'install' {
                $catalog = if ($Chosen.PSObject.Properties['Catalog'] -and $Chosen.Catalog) { $Chosen.Catalog } else { $name }
                $named = if ($catalog -cne $name) { " --name $name" } else { '' }
                Say "  install $name (wsl --install --distribution $catalog$named --no-launch), prepare it as root (system check, curl),"
                Say "  then run its own first-run setup, where you create your Linux account"
            }
            'open' { Say "  prepare $name as root (system check, curl), then run its own first-run setup, where you create your Linux account" }
            'curl' { Say "  ask to install curl in $name with apt" }
            'check' { Say "  check that $name is Ubuntu or Debian with curl (it starts $name; asks before installing curl with apt)" }
        }
        Say "  run SSC $version in $name, with the release's get.sh (SHA-256 $getSha256):"
        Say "    wsl --distribution $name --exec bash -c '$(Get-LinuxCommand "$releaseUrl/get.sh" $getSha256)'" Cyan
        if ($Chosen.Action -in @('install', 'open')) { Say "  then make Zsh the login shell of the account you create now (only that new account; chsh -s /bin/bash goes back)" }
    }

    # SSC in one WSL distribution: install it or create its Linux user if
    # needed, curl if missing, then the release's get.sh inside it. Returns
    # @{ Ok; Code; Installed }; Installed is false after a restore through get.sh.
    function Install-WslTarget([string]$Wsl, $Chosen) {
        $name = $Chosen.Name
        $result = [pscustomobject]@{ Ok = $false; Code = 1; Installed = $false; Status = 'done'; LoginShell = '' }
        # What this run changed before the Linux installer, for the message if it fails.
        $done = @()
        if ($Chosen.Action -eq 'install') {
            Say "SSC installs $name from Microsoft's WSL catalog, prepares it, and you create your Linux account in its own setup."
            Say "Then SSC is installed for that account and Zsh becomes its login shell." DarkGray
            # Chosen in the menu as a fresh installation (#93): no second question.
            $catalog = if ($Chosen.PSObject.Properties['Catalog'] -and $Chosen.Catalog) { $Chosen.Catalog } else { $name }
            if (-not (Install-NewDistro $Wsl $name $catalog)) { return $result }
            $done += "installed $name in WSL"
            $Chosen.Action = 'open'
        }
        if ($Chosen.Action -eq 'open') {
            switch (Initialize-Distro $Wsl $name) {
                'ready' { }
                'unsupported' {
                    $before = if ($done) { " This run $(Join-Done $done); it stays as it is." } else { ' Nothing was changed.' }
                    Say "Error: $name is not Ubuntu or Debian (see id= above); SSC supports Ubuntu and Debian in WSL.$before" Red
                    $result.Status = 'unsupported'
                    return $result
                }
                'no-user' {
                    Say "Error: $name has no Linux account yet, so SSC stopped here. Run SSC again: it continues with $name's account setup." Red
                    return $result
                }
                default { return $result }
            }
            $done += "created your Linux account in $name"
            $Chosen.Action = 'check'
        }
        if ($Chosen.Action -eq 'check') {
            $details = Get-WslDetails $Wsl $name
            if ($supportedIds -notcontains $details.id) {
                $what = if ($details.id -eq 'unknown') { "SSC could not read which system $name runs" } else { "$name runs $($details.id)" }
                $before = if ($done) { " This run $(Join-Done $done)." } else { ' Nothing was changed.' }
                Say "Error: $what; SSC supports Ubuntu and Debian in WSL.$before" Red
                $result.Status = 'unsupported'
                return $result
            }
            $Chosen.Action = if ($details.curl -eq 'yes') { 'ready' } else { 'curl' }
        }
        if ($Chosen.Action -eq 'curl') {
            Say "$name has no curl, which SSC's installer needs."
            if (-not (Read-SscRoutine "Install curl in $name with apt (as root inside $name)?" $true "Installing curl in $name with apt.")) {
                $before = if ($done) { "This run $(Join-Done $done)." } else { 'Nothing was changed.' }
                Say "Error: $before Install curl yourself (wsl -d $name -- sudo apt install curl), then run SSC again." Red
                return $result
            }
            $code = Invoke-NativeConsole $Wsl @('--distribution', $name, '--user', 'root', '--exec', 'sh', '-c',
                'apt-get update && apt-get install -y curl ca-certificates')
            if ($code -ne 0) { Say "Error: curl could not be installed in $name (exit code $code)." Red; return $result }
            $done += "installed curl in $name"
        }
        # Recommended asks nothing in Linux but sudo's password (#108).
        $asks = if (Test-SscRecommended) { 'Linux may ask for your password (sudo).' } else { 'The Linux installer asks its own questions now.' }
        Say "Installing SSC $version in $name. $asks" Cyan
        $code = Invoke-NativeConsole $Wsl @('--distribution', $name, '--exec', 'bash', '-c', (Get-LinuxCommand "$releaseUrl/get.sh" $getSha256))
        $result.Code = $code
        # How get.sh ended (Get-LinuxCommand): only an installation or update
        # goes on to the Windows parts for this distribution.
        $before = if ($done) { " Before it, this run $(Join-Done $done)." } else { '' }
        switch ($code) {
            80 {
                Say "SSC's configuration in $name is restored, so no Windows fonts or Terminal profile are offered for it.$before" DarkGray
                if (Test-SscFirstRun $Wsl $name) { Restore-WslLoginShell $Wsl $name }
                # Its Windows Terminal profile goes with it (#107); others stay.
                Restore-WindowsSetup 'wsl' $name
                $result.Ok = $true; $result.Code = 0; $result.Status = 'restored'; return $result
            }
            81 { Say "Canceled in $name.$before"; $result.Ok = $true; $result.Code = 0; $result.Status = 'canceled'; return $result }
            82 { Say "The installer in $name did not say how it ended, so SSC offers no Windows changes for it. Run SSC again.$before" Yellow; $result.Code = 1; return $result }
        }
        if ($code -ne 0) {
            Say "The installer in $name ended with code $code; its messages above say what it changed." Yellow
            if ($done) { Say "Before it, this run $(Join-Done $done). These stay; run SSC again to continue." Yellow }
            return $result
        }
        $result.Ok = $true
        # And SSC's state must be there now.
        $state = Invoke-WslText $Wsl @('--distribution', $name, '--exec', 'sh', '-c',
            'test -f ${XDG_DATA_HOME:-$HOME/.local/share}/ssc/state.json')
        $result.Installed = ($state.Code -eq 0)
        if (-not $result.Installed) {
            Say "SSC is not installed in $name now, so no Windows fonts or Terminal profile are offered for it. To undo SSC's Windows changes, run in PowerShell: $(Get-SscCommand '-Restore')" DarkGray
            return $result
        }
        # The account created in SSC's first run of this distribution (#93),
        # also when that run was interrupted before this point.
        if (Test-SscFirstRun $Wsl $name) {
            $note = Set-WslLoginShell $Wsl $name
            if ($note.Text) {
                Say $note.Text $(if ($note.Status -in @('changed', 'already')) { 'Green' } else { 'Yellow' })
                $result.LoginShell = $note.Short
            }
        }
        return $result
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
    # The distributions SSC installed (#107), apart from the record.
    $createdPath = Join-Path $stateFolder 'wsl-created.json'
    # Name: SSC's local copy of this get.ps1 once this run has it (#107).
    $installerCopy = @{ Name = '' }
    # Durable pending scope below resolves the distribution after identity
    # validation; stale one-shot trigger files cannot override that scope.
    # Set when this run follows the restart into UEFI (#90), and when it asks for one.
    $firmware = @{ Resumed = ($Resume -and (Get-ResumeStage) -eq 'firmware'); Restarting = $false }
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    if ($DefaultShell) {
        if ($DefaultShell -notin 'show', 'pwsh', 'zsh', 'restore', 'original') { return Stop-Ssc "-DefaultShell takes show, pwsh, zsh, restore or original, not $DefaultShell." }
        return Invoke-DefaultShell $DefaultShell
    }
    if ($Explorer) {
        if ($Explorer -notin 'show', 'on', 'off', 'noexit-on', 'noexit-off') { return Stop-Ssc "-Explorer takes show, on, off, noexit-on or noexit-off, not $Explorer." }
        return Invoke-SscExplorer $Explorer
    }
    if ($VsCode) {
        if ($VsCode -notin 'show', 'on', 'off') { return Stop-Ssc "-VsCode takes show, on or off, not $VsCode." }
        return Invoke-SscVsCode $VsCode
    }
    if ($Restore) {
        # -Restore -Distribution NAME: only that distribution's Windows
        # Terminal profile, after SSC was restored inside it (#107). SSC in
        # the distribution itself is restored there: ssc restore.
        if ($Distribution) {
            if ($PowerShell -or $Distribution -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') { return Stop-Ssc 'Use -Restore -Distribution NAME (one WSL distribution) or -Restore -PowerShell, not both.' }
            return Restore-WindowsSetup 'wsl' $Distribution
        }
        return Restore-WindowsSetup $(if ($PowerShell) { 'powershell' } else { 'all' })
    }
    $pending = $null
    if (-not $DryRun) {
        try { $pending = Read-SscPending } catch { return Stop-Ssc "SSC cannot safely resume pending work: $($_.Exception.Message) Keep its files and repair the exact recorded installer before retrying." }
        if ($pending -and -not $Resume) {
            Say "Unfinished SSC $($pending.version) installation. Completed: $(Join-Done @($pending.completed)). Pending: $(Join-Done @($pending.remaining | ForEach-Object { if ($_.name) { $_.name } else { $_.kind } }))." Cyan
            if (-not (Test-InteractiveSession)) { return Stop-Ssc 'Run the installer interactively to continue or explicitly discard the pending operation.' }
            Reset-TerminalInputMode
            $answer = "$(Read-Host 'Continue where you left off? [C] Continue, N discard/new, Q cancel')".Trim()
            if (-not $answer -or $answer -in 'c', 'C') { return Resume-SscPending $pending }
            if ($answer -notin 'n', 'N' -or -not (Read-YesNo 'Discard only the pending installation record and begin a new setup? Existing installations and data stay.' $false)) { Say 'Canceled; pending work stays recoverable.'; return }
            Clear-ResumeAfterReboot
            $pending = $null
        }
        if ($Resume -and -not $pending) { return Stop-Ssc 'No valid pending installation is recorded; run the installer normally to choose a new setup.' }
        if ($Resume -and -not @($pending.remaining).Count) { Say 'The recorded core targets have completed; no environment was reinstalled. Start a new explicit setup for any remaining optional Windows integration.'; Clear-ResumeAfterReboot; $global:LASTEXITCODE = 0; return }
        if ($Resume -and ($pending.version -cne $version -or $pending.archive -cne $archiveSha256 -or $pending.get -cne $getSha256)) { return Resume-SscPending $pending }
        Consume-SscResumeTrigger
    }
    if ($pending) {
        # The durable target wins even if RunOnce and its legacy distribution
        # file disappeared. An explicit override cannot broaden or silently
        # narrow a recorded multi-target continuation.
        $savedNames = @($pending.remaining | Where-Object { $_.kind -in 'wsl', 'wsl-platform' -and $_.name } | ForEach-Object { $_.name })
        if ($Distribution -and ($savedNames.Count -ne 1 -or $savedNames[0] -cne $Distribution)) {
            return Stop-Ssc 'The distribution argument differs from the recorded continuation scope. Run -Resume without a distribution override; pending work stays.'
        }
        $Distribution = if ($savedNames.Count -eq 1) { $savedNames[0] } else { '' }
        $WithTools = [bool]$pending.tools
        $firmware.Resumed = ($pending.stage -eq 'firmware')
    }
    if ($Resume) { Say 'Continuing the recorded SSC setup. Pending work stays until verified completion.' DarkGray }
    # After the restart into UEFI: virtualization is checked again before
    # anything in WSL, and this run offers no second restart into UEFI.
    if ($firmware.Resumed -and -not (Test-VirtualizationAfterFirmware)) { $global:LASTEXITCODE = 1; return }

    # 64-bit Windows on x86-64 or ARM64. The registry has the native
    # architecture also when this PowerShell runs as a 32-bit or emulated process.
    $native = Get-NativeArchitecture
    $architecture = ConvertTo-PackageArchitecture $native
    if (-not $architecture) {
        return Stop-Ssc "SSC supports 64-bit Windows on x86-64 or ARM64; this computer reports $native. Nothing was changed."
    }

    # The setup (#6), chosen before anything in WSL is looked at: Zsh +
    # PowerShell (recommended; PowerShell 7 first, then Zsh in WSL2),
    # PowerShell only (WSL is not used or changed) or Zsh only (PowerShell's
    # profile is not changed). -PowerShell and -Distribution choose without
    # asking; after the restart that finishes a WSL installation (-Resume),
    # only the WSL part is left to do. Finding wsl.exe starts nothing.
    $wsl = Get-WslPath
    if ($Resume) {
        $hasPS = @($pending.remaining | Where-Object { $_.kind -eq 'powershell' }).Count
        $hasWSL = @($pending.remaining | Where-Object { $_.kind -ne 'powershell' }).Count
        $setup = if ($hasPS -and $hasWSL) { 'both' } elseif ($hasPS) { 'powershell' } else { 'zsh' }
    }
    elseif ($PowerShell -and $Distribution) { $setup = 'both' }
    elseif ($PowerShell) { $setup = 'powershell' }
    elseif ($Distribution) { $setup = 'zsh' }
    elseif (-not $wsl) {
        Say 'Zsh in WSL is not offered: this Windows has no wsl.exe (WSL needs Windows 10 version 2004 or later).' DarkGray
        $setup = 'powershell'
    } elseif ($DryRun) {
        Show-SscSetupChoices
        Say 'Dry run: showing the recommended setup, Zsh + PowerShell.' DarkGray
        $setup = 'both'
    } else {
        $setup = Read-SscSetupChoice
        if (-not $setup) { Say 'Canceled. Nothing was changed.'; $global:LASTEXITCODE = 0; return }
    }

    $targets = @()
    if ($setup -in @('both', 'powershell')) {
        $note = if (Find-SscTool (Get-SscPackageList)[0]) { '' } else { 'installs PowerShell 7' }
        $targets += [pscustomobject]@{ Kind = 'powershell'; Label = 'PowerShell 7 (Windows)'; Note = $note; Choice = $null }
    }
    $zsh = @()
    if ($setup -in @('both', 'zsh')) {
        if (Test-WslReady $wsl) {
            foreach ($choice in @(Get-WslChoices $wsl $Distribution)) {
                $notes = @()
                if ($choice.Default) { $notes += 'WSL default' }
                if ($choice.Note) { $notes += $choice.Note }
                $zsh += [pscustomobject]@{ Kind = 'wsl'; Label = "Zsh ($($choice.Name) WSL2)"; Note = ($notes -join ', '); Choice = $choice }
            }
            if ($Distribution -and -not $zsh.Count) {
                return Stop-Ssc "SSC cannot use or install $Distribution (Ubuntu or Debian on WSL2). Nothing was changed."
            }
        } elseif ($wsl) {
            $zsh += [pscustomobject]@{ Kind = 'wsl-platform'; Label = 'Zsh (WSL2)'; Note = 'installs WSL first, then Windows restarts'; Choice = $null }
        } else {
            return Stop-Ssc 'This Windows has no wsl.exe. SSC needs Windows 10 version 2004 or later for WSL.'
        }
        if (-not $zsh.Count) {
            if ($setup -eq 'zsh') { return Stop-Ssc 'No WSL distribution is ready for SSC (see above). Nothing was changed.' }
            Say 'No WSL distribution is ready for SSC (see above), so only PowerShell 7 is configured.' Yellow
        }
        # A pending fresh instance under its own name that WSL does not have
        # yet (#93): installed again from its recorded catalog distribution.
        if ($pending) {
            $registered = @(Get-WslRegistrationIds | ForEach-Object { $_.Name })
            foreach ($target in @($pending.remaining | Where-Object { $_.kind -eq 'wsl' -and $_.PSObject.Properties['catalog'] })) {
                if (@($zsh | Where-Object { $_.Choice.Name -ceq $target.name }).Count -or $registered -contains $target.name) { continue }
                $choice = [pscustomobject]@{ Name = $target.name; Catalog = $target.catalog; Default = $false; Action = 'install'; Note = ''; NeedsName = $false }
                $zsh += [pscustomobject]@{ Kind = 'wsl'; Label = "Zsh ($($target.name) WSL2)"; Note = ''; Choice = $choice }
            }
        }
        # Which distributions, when there is more than one to choose from.
        if ($pending -and -not @($pending.remaining | Where-Object { $_.kind -eq 'wsl-platform' }).Count) {
            $allowed = @($pending.remaining | Where-Object { $_.kind -eq 'wsl' } | ForEach-Object { $_.name })
            $zsh = @($zsh | Where-Object { $allowed -ccontains $_.Choice.Name })
        }
        # The menu also for a single entry (#93): configuring an existing
        # distribution and installing a fresh one are different choices.
        if ($zsh.Count -and -not $Distribution -and -not $pending -and @($zsh | Where-Object { $_.Kind -eq 'wsl' }).Count) {
            $choices = @($zsh | ForEach-Object { $_.Choice })
            if ($DryRun) {
                [void](Show-SscWslMenu $choices)
                $zsh = @($zsh | Where-Object { $_.Choice.Action -ne 'install' -or -not $_.Choice.NeedsName })
            } else {
                $indexes = @(Read-SscWslSelection $choices)
                $taken = @(Get-WslRegistrationIds | ForEach-Object { $_.Name })
                $picked = @()
                foreach ($index in $indexes) {
                    $item = $zsh[$index]
                    if ($item.Choice.Action -eq 'install' -and $item.Choice.NeedsName) {
                        $name = Read-SscFreshName $item.Choice $taken
                        if (-not $name) { $indexes = @(); $picked = @(); break }
                        $item.Choice.Name = $name
                        $item.Label = "Zsh ($name WSL2)"
                        $taken += $name
                    }
                    $picked += $item
                }
                if (-not $picked.Count) {
                    if ($setup -eq 'zsh') { Say 'Canceled. Nothing was changed.'; $global:LASTEXITCODE = 0; return }
                    Say 'No WSL environment chosen, so only PowerShell 7 is configured.' Yellow
                }
                $zsh = $picked
            }
        }
    }
    if ($pending -and -not @($pending.remaining | Where-Object { $_.kind -eq 'wsl-platform' }).Count) {
        $allowed = @($pending.remaining | Where-Object { $_.kind -eq 'wsl' } | ForEach-Object { $_.name })
        $zsh = @($zsh | Where-Object { $allowed -ccontains $_.Choice.Name })
        if ($allowed.Count -ne $zsh.Count) { return Stop-Ssc 'Not every recorded WSL target can be resolved; pending work was preserved.' }
    }
    # PowerShell first: it stays usable whatever happens with WSL.
    $selected = @($targets) + @($zsh)
    if (-not $selected.Count) { return Stop-Ssc 'No environment is ready for SSC (see above). Nothing was changed.' }

    if ($DryRun) {
        Say 'Dry run: nothing is changed. For each environment, SSC would:' Yellow
        foreach ($target in $selected) {
            Say "$($target.Label):"
            switch ($target.Kind) {
                'powershell' { [void](Install-PowerShellTarget $null $architecture) }
                'wsl' { Show-WslPlan $target.Choice }
                'wsl-platform' { Install-WslPlatform $wsl $Distribution }
            }
        }
        if (-not (Test-FontsPresent)) { Say '  ask to install the MesloLGS NF fonts for your Windows account' }
        if (Test-WindowsTerminal) { Say '  ask to add a Windows Terminal profile with that font for each environment' }
        Say "  keep a copy of this release's get.ps1 in $(Get-InstallerFolder), so that -Restore also works without the network"
        $global:LASTEXITCODE = 0
        return
    }
    # Recommended or Custom (#115): asked once, after what to set up, and
    # kept for a continuation; a missing or unknown saved mode asks again.
    $setupMode = if ($pending -and $pending.PSObject.Properties['mode'] -and "$($pending.mode)" -in 'recommended', 'custom') { [string]$pending.mode } else { Read-SscSetupMode }
    if (-not $setupMode) { Say 'Canceled. Nothing was changed.'; $global:LASTEXITCODE = 0; return }
    if ($setupMode -eq 'recommended') {
        Say 'Recommended setup: SSC adds the fonts and a Windows Terminal profile for each environment, and in WSL' DarkGray
        Say 'installs curl and Python if missing, uses Nano unless you have an editor and imports your aliases. It still asks before' DarkGray
        Say 'installing Windows packages (their licenses) or WSL, restarting, and changing your default Terminal profile.' DarkGray
    }
    Say "Configuring: $(Join-Done @($selected | ForEach-Object { $_.Label }))" Cyan

    # Each environment on its own: a failure is reported and the next one
    # still runs. The WSL installation comes last, because it ends with a restart.
    try { $record = Read-SscRecord } catch {
        return Stop-Ssc "SSC cannot read its record $recordPath ($($_.Exception.Message)). Fix or move it, then run SSC again. Nothing was changed."
    }
    $runCache = @{ Archive = $null; Temp = $null }
    $outcomes = @()
    $ready = @()
    # The names of the Windows Terminal profiles added in this run, and the
    # one made the default for new tabs.
    $added = @()
    $defaultProfile = ''
    # Windows Terminal's own profiles used for a distribution (#109): the
    # name the Terminal shows and the GUID, by distribution.
    $profileLabels = @{}
    $profileGuids = @{}
    try {
        # Stage first so that even an interrupted first install has recovery;
        # the previous active copy stays until deployment has completed.
        try { Save-SscInstallerCopy $record } catch {
            return Stop-Ssc "SSC could not keep a local copy of its installer ($($_.Exception.Message)). No new target was started. The previous recovery copy, if any, stays."
        }
        try { Save-SscPendingTargets $record $selected } catch { return Stop-Ssc "SSC could not preserve this installation for recovery ($($_.Exception.Message)). No new target was started." }
        foreach ($target in @($selected | Where-Object { $_.Kind -ne 'wsl-platform' })) {
            if ($target.Kind -eq 'powershell') {
                try {
                    $result = Install-PowerShellTarget $record $architecture
                } catch {
                    $result = [pscustomobject]@{ Ok = $false; Configured = $false; Problems = @("$($_.Exception.Message)"); Notes = @() }
                }
                foreach ($problem in @($result.Problems) + @($result.Notes)) { Say "  $problem" Yellow }
                $outcomes += [pscustomobject]@{ Label = $target.Label; Ok = $result.Ok; Code = $(if ($result.Ok) { 0 } else { 1 }); Open = 'PowerShell 7 (pwsh)'; Profile = 'PowerShell 7' }
                if ($result.Ok -and $result.Configured) { Complete-SscPendingTarget 'powershell' '' }
                if ($result.Configured) { $ready += [pscustomobject]@{ Name = 'PowerShell 7'; CommandLine = (Get-PwshCommandLine $result); File = 'powershell-7.json'; Zsh = $false } }
            } else {
                # Its own boundary too (#108): an unexpected error in one
                # distribution is reported as that target's failure, and
                # the other targets still run. Ctrl+C is not an error here:
                # it stops PowerShell's pipeline and ends the whole run.
                try {
                    $result = Install-WslTarget $wsl $target.Choice
                } catch {
                    Say "  $($target.Label): $($_.Exception.Message)" Yellow
                    $result = [pscustomobject]@{ Ok = $false; Code = 1; Installed = $false; Status = ''; LoginShell = '' }
                }
                $open = if ($result.Installed) { $target.Choice.Name } else { '' }
                $outcomes += [pscustomobject]@{ Label = $target.Label; Ok = $result.Ok; Code = $result.Code; Open = $open; Profile = $open; Status = $result.Status; LoginShell = $result.LoginShell }
                if ($result.Ok -and $result.Installed) { Complete-SscPendingTarget 'wsl' $target.Choice.Name }
                elseif ($result.Ok -and $result.Status -in 'canceled', 'restored') { Complete-SscPendingTarget 'wsl' $target.Choice.Name -Discard }
                if ($result.Installed) { $ready += [pscustomobject]@{ Name = $target.Choice.Name; CommandLine = ''; File = ''; Zsh = $true } }
            }
        }

        if (-not @($selected | Where-Object { $_.Kind -eq 'powershell' }).Count -and
                -not @($outcomes | Where-Object { -not $_.Ok }).Count) {
            Complete-SscInstallerCopy $record
        }

        # Optional Windows parts, each with its own question. A failure here
        # leaves the environments as they are.
        if ($ready.Count) {
            try {
                if (-not (Test-FontsPresent) -and
                        (Read-SscRoutine 'Install the MesloLGS NF fonts for your Windows account (for the prompt icons)?' $true 'Installing the MesloLGS NF fonts for your Windows account.')) {
                    Install-SscFonts $record
                    Say 'Fonts installed. Restart Windows Terminal to use them.' Green
                }
                if (Test-WindowsTerminal) {
                    $zshProfiles = @()
                    foreach ($item in $ready) {
                        # Windows Terminal's own profile for a distribution
                        # when it opens SSC's Zsh (#109, #93): SSC adds only
                        # its font, not a second entry.
                        $reuse = if ($item.Zsh) { Get-WslTerminalReuse $wsl $item.Name } else { @{ Native = $null; Why = '' } }
                        if ($reuse.Native) {
                            $label = $reuse.Native.Label
                            if (Read-SscRoutine "Use the MesloLGS NF font in Windows Terminal's own profile '$label'?" $true '') {
                                $reused = Install-TerminalNativeProfile $item.Name $record $reuse.Native
                                if ($reused.Path) {
                                    Say "Windows Terminal profile '$label' uses the MesloLGS NF font now and opens SSC's Zsh." Green
                                    foreach ($note in $reused.Notes) { Say $note DarkGray }
                                    $added += $item.Name
                                    $profileLabels[$item.Name] = $label
                                    $profileGuids[$item.Name] = $reuse.Native.Guid
                                    $zshProfiles += $item.Name
                                } else {
                                    Say "A different file is already in $(Get-TerminalFolder) for $($item.Name); SSC leaves it and changes no profile." Yellow
                                }
                            }
                            continue
                        }
                        if ($reuse.Why) { Say "$($reuse.Why) SSC adds its own profile for $($item.Name)." DarkGray }
                        if ($item.Zsh) { Remove-TerminalNativeFragment $item.Name $record }
                        if (Read-SscRoutine "Add a Windows Terminal profile '$(Get-TerminalProfileName $item.Name)' with that font?" $true '') {
                            if (Install-TerminalProfile $item.Name $record $item.CommandLine $item.File) {
                                Say "Windows Terminal profile added: '$(Get-TerminalProfileName $item.Name)'." Green
                                $added += $item.Name
                                # Only a Zsh profile whose installation was verified (#6).
                                if ($item.Zsh) { $zshProfiles += $item.Name }
                            } else {
                                $file = if ($item.File) { $item.File } else { "$($item.Name.ToLowerInvariant()).json" }
                                Say "A different file is already at $(Join-Path (Get-TerminalFolder) $file); SSC leaves it and adds no profile." Yellow
                            }
                        }
                    }
                    # A separate question, never implied by the setup chosen:
                    # SSC's Zsh as the default for new windows and tabs, or
                    # PowerShell, last before keeping the current one (#108).
                    if ($zshProfiles.Count) {
                        $choices = @($zshProfiles)
                        # Not $powershell: that is the -PowerShell switch.
                        $pwshChoice = Get-TerminalPowerShellChoice $record $added
                        if ($pwshChoice) {
                            $choices += $pwshChoice.Name
                            $profileLabels[$pwshChoice.Name] = $pwshChoice.Label
                            $profileGuids[$pwshChoice.Name] = $pwshChoice.Guid
                        }
                        # Recommended skips a choice made already (#115):
                        # new tabs open one of these Zsh profiles now.
                        $current = Get-TerminalDefaultGuid
                        $kept = ''
                        if ($current -and (Test-SscRecommended)) {
                            foreach ($name in $zshProfiles) {
                                $guid = if ($profileGuids.ContainsKey($name)) { $profileGuids[$name] } else { Get-TerminalProfileGuid $name }
                                if ("$guid".ToLowerInvariant() -ceq $current) { $kept = $name }
                            }
                        }
                        if ($kept) {
                            $shown = if ($profileLabels.ContainsKey($kept)) { $profileLabels[$kept] } else { Get-TerminalProfileName $kept }
                            Say "  Recommended setup: new Windows Terminal tabs keep opening '$shown' (ssc default-shell changes it)." DarkGray
                            $default = ''
                        } else {
                            $default = Read-TerminalDefaultChoice $choices $profileLabels (Get-TerminalCurrentDefault)
                        }
                        if ($default) {
                            $guid = if ($profileGuids.ContainsKey($default)) { $profileGuids[$default] } else { Get-TerminalProfileGuid $default }
                            $label = if ($profileLabels.ContainsKey($default)) { $profileLabels[$default] } else { Get-TerminalProfileName $default }
                            $problem = Set-TerminalDefaultProfile $record $default $guid $label
                            if ($problem) { Say $problem Yellow }
                            else {
                                $defaultProfile = $default
                                Say "Default profile: $label. To set the earlier one back: ssc default-shell restore" Green
                            }
                        } else {
                            Say 'Windows Terminal keeps its default profile.' DarkGray
                        }
                    }
                }
            } catch {
                Say "A Windows step did not finish: $($_.Exception.Message)" Yellow
            }
        }
    } finally {
        if ($runCache.Temp) { Remove-Item -LiteralPath $runCache.Temp -Recurse -Force -ErrorAction SilentlyContinue }
    }

    if (@($selected | Where-Object { $_.Kind -eq 'wsl-platform' }).Count) {
        Install-WslPlatform $wsl $Distribution
        $status = if ($firmware.Restarting) { 'continues after the restart into UEFI' } else { '' }
        $outcomes += [pscustomobject]@{ Label = 'Zsh (WSL2)'; Ok = ($LASTEXITCODE -eq 0); Code = $LASTEXITCODE; Open = ''; Status = $status }
    }

    $loginShells = @($outcomes | Where-Object { $_.PSObject.Properties['LoginShell'] -and $_.LoginShell })
    # The summary (#108): one aligned line per environment, each in the
    # color of its own result, so what worked reads as success also when
    # another environment failed; not finished is said once, there.
    $summary = $outcomes.Count -gt 1 -or $loginShells.Count
    if ($summary) {
        Say ''
        Say "Summary: $(@($outcomes | Where-Object { $_.Ok }).Count) of $($outcomes.Count) environments ready" Magenta
        $width = ($outcomes | ForEach-Object { $_.Label.Length } | Measure-Object -Maximum).Maximum
        for ($i = 0; $i -lt $outcomes.Count; $i++) {
            $outcome = $outcomes[$i]
            # Rows start at the heading's margin, statuses in one column (#108).
            $label = "$($outcome.Label.PadRight($width))  "
            if ($outcome.Ok) { Say "$label$(if ($outcome.Status) { $outcome.Status } else { 'done' })" Green }
            else { Say "${label}not finished: fix what is shown above, then run SSC again" Yellow }
            # What SSC did with the login shell (#93): only ever the account
            # created in SSC's first run of a distribution. Plain, to stay
            # readable under the status (#108).
            if ($outcome.PSObject.Properties['LoginShell'] -and $outcome.LoginShell) { Say "$(' ' * ($width + 2))$($outcome.LoginShell)" }
        }
        Say ''
    }
    # What works now, what did not, and how to undo it (#108): also after a
    # failure, since what worked stays.
    $failed = @($outcomes | Where-Object { -not $_.Ok })
    $open = @($outcomes | Where-Object { $_.Ok -and $_.Open })
    if ($failed.Count -and -not $summary) { Say "Not finished: $(Join-Done @($failed | ForEach-Object { $_.Label })). Fix what is shown above, then run SSC again." Yellow }
    # Optional tools that exist already (#108): one line, nothing asked.
    if (-not $WithTools -and @($open | Where-Object { $_.Profile -eq 'PowerShell 7' }).Count) {
        Say 'Optional command-line tools for PowerShell 7 (jq, ripgrep, fd, bat, lazygit; not the Zsh extras): run SSC again with -WithTools to install them with WinGet.' DarkGray
    }
    # How to undo it (#108): SSC's own commands. The checksum-verified
    # offline command is kept in a file, not printed, after a success; after
    # a failure it is shown in full, since that is when it is needed.
    if ($open.Count -or $failed.Count) {
        $note = if (-not $failed.Count) { Write-SscRecoveryNote } else { '' }
        Say ''
        if ($note) {
            Say 'To undo later: ssc restore in an SSC shell. Only the default profile: ssc default-shell restore.' DarkGray
            Say "Without SSC or offline: the command in $note" DarkGray
        } else {
            Say 'To undo later: ssc restore in an SSC shell removes SSC from that shell. Everything SSC changed on Windows, also offline:' DarkGray
            Say "  $(Get-SscCommand '-Restore')" Cyan
        }
    }
    # Where to start, last (#108): also after a failure, since what worked stays.
    if ($open.Count) {
        Say ''
        Say (Get-DoneText $open $added -Partly:($failed.Count -gt 0) -Default $defaultProfile -Labels $profileLabels) Green
        # Run from a PowerShell that has SSC loaded already (an update):
        # that window gets the new settings with SSC's own reload (#108).
        if (@($open | Where-Object { $_.Profile -eq 'PowerShell 7' }).Count -and (Get-Command -Name Invoke-SscReload -CommandType Function -ErrorAction Ignore)) {
            Say-Parts @(@('In this window: ', 'DarkGray'), @('ssc reload', 'Cyan'), @(' loads the new settings.', 'DarkGray'))
        }
    }
    if ($failed.Count) {
        $global:LASTEXITCODE = $(if ($failed[0].Code) { $failed[0].Code } else { 1 })
        return
    }
    if (-not @($selected | Where-Object { $_.Kind -eq 'wsl-platform' }).Count) {
        $left = Read-SscPending
        if ($left -and -not @($left.remaining).Count) { Clear-ResumeAfterReboot }
    }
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
