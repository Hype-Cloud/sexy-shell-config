# Sexy Shell Config (SSC) for PowerShell 7 (issue #38).
#
# The canonical profile, the same on Windows, macOS and Linux (WSL included).
# On Windows, get.ps1 puts it in %LOCALAPPDATA%\Sexy Shell Config\powershell
# with ssc.omp.json; on macOS and Linux, install.py --powershell puts them in
# ~/.local/share/ssc/powershell. Both load it from a marked block at the top
# of $PROFILE.CurrentUserAllHosts.
#
# Starting a shell runs nothing from the network and changes nothing outside
# this session. Each tool is used only when it is installed; without it, that
# part stays as PowerShell made it. Your own settings go in profile.local.ps1
# next to this file. It loads before SSC's shortcuts, so your definitions win,
# and it can skip shortcuts by name: $SscSkipShortcuts = @('ll', 'o')

# Windows PowerShell 5.1 starts the Windows installer but is not managed.
if ($PSVersionTable.PSVersion.Major -lt 7) { return }

# When this load began, for ssc shell speed (#72, #109): one timestamp, no
# process and no file. A reload keeps the first load's numbers apart.
$global:SscLoadReload = [bool](Get-Variable -Name SscLoadMs -Scope Global -ErrorAction Ignore)
$global:SscLoadStarted = [Diagnostics.Stopwatch]::GetTimestamp()

# ssc reload runs this file again inside a function, so SSC's own functions
# and the variables its commands read later are global (function global:,
# $global:). A first load from $PROFILE is global anyway.
if (-not (Get-Variable -Name SscOwned -Scope Global -ErrorAction Ignore)) { $global:SscOwned = @{} }
$global:SscProfile = $PSCommandPath
$global:SscTools = @{}

# Settings shared with SSC's Zsh on the same system (status off, logo color off).
$global:SscData = if ($IsWindows) { Join-Path $env:LOCALAPPDATA 'Sexy Shell Config' }
    elseif ($env:XDG_DATA_HOME) { Join-Path $env:XDG_DATA_HOME 'ssc' }
    else { Join-Path $HOME '.local/share/ssc' }

# Started by SSC's Zsh in WSL with ssc pwsh (#94): which distribution this
# PowerShell goes back to with ssc zsh. Taken out of the environment, so a
# PowerShell or Zsh started from here does not think it is that one.
if ($IsWindows -and "$env:SSC_SHELL_PARENT" -match '^wsl:([A-Za-z0-9][A-Za-z0-9._-]*)$') {
    $global:SscShellWsl = $Matches[1]
    Remove-Item -LiteralPath Env:SSC_SHELL_PARENT -ErrorAction Ignore
    # A short tab title instead of pwsh.exe's full path (#109): only for this
    # switch SSC made, only on a console, and a Terminal profile that keeps
    # its own title (suppressApplicationTitle) still wins.
    if (-not [Console]::IsOutputRedirected) { try { $Host.UI.RawUI.WindowTitle = 'PowerShell 7 (Windows)' } catch { } }
}

function global:Invoke-SscKeepTitle([scriptblock]$Script) {
    # Runs SCRIPT (another shell in this tab) and gives the tab this
    # PowerShell's title back afterwards (#109): the other shell sets its own.
    $title = $null
    if (-not [Console]::IsOutputRedirected) { try { $title = $Host.UI.RawUI.WindowTitle } catch { } }
    try { & $Script }
    finally { if ($null -ne $title) { try { $Host.UI.RawUI.WindowTitle = $title } catch { } } }
}

function global:Get-SscTool([string]$Name) {
    # A program on PATH, never a function or alias of the same name. Looked up
    # once per load: the profile asks for some tools more than once.
    if (-not $global:SscTools.ContainsKey($Name)) { $global:SscTools[$Name] = Find-SscProgram $Name }
    $global:SscTools[$Name]
}

function global:Find-SscProgram([string]$Name) {
    # What Get-Command -CommandType Application finds first for NAME (its
    # Source), without Get-Command: that took about 10 ms a name, also for a
    # program that is there, and the profile looks up five or more (#72). On
    # Windows from the session's PATH listing (Get-SscPathIndex), with
    # PATHEXT's order inside a folder; elsewhere the first file someone may
    # run, as a shell picks it (Get-Command also returns one nobody may run).
    if (-not $Name -or $Name.IndexOfAny([char[]]'\/*?[]:') -ge 0) { return $null }
    if ($IsWindows) {
        # A name with a PATHEXT extension is looked for as it is; any other
        # name with each PATHEXT extension in turn.
        $extensions = (Get-SscPathIndex).Extensions
        $own = [IO.Path]::GetExtension($Name)
        $path = Find-SscPathFile $Name $(if ($own -and $extensions -contains $own) { @('') } else { $extensions })
        if ($path) { return [pscustomobject]@{ Name = [IO.Path]::GetFileName($path); Source = $path } }
        return $null
    }
    foreach ($folder in ($env:PATH -split [IO.Path]::PathSeparator)) {
        if (-not $folder) { continue }
        $path = [IO.Path]::Combine($folder, $Name)
        if (-not [IO.File]::Exists($path)) { continue }
        # .NET 7 and later read the mode directly; PowerShell 7.2 has no such
        # call, and takes the file as Get-Command does.
        $executable = try { ([int][IO.File]::GetUnixFileMode($path) -band 73) -ne 0 } catch { $true }
        if ($executable) { return [pscustomobject]@{ Name = $Name; Source = $path } }
    }
    return $null
}

function global:Get-SscPathIndex {
    # Windows: the file names of every PATH folder, listed once per PATH
    # value and kept for this session (#72). One directory query per name and
    # folder took about 180 ms for 15 names on a hosted runner, and the names
    # of WSL distributions add more (#94); a PowerShell loop over every file
    # took as long on the runner's long PATH. The names are collected by .NET
    # (Select, HashSet), so a lookup is a few set queries: All answers "not
    # on PATH", the usual case, and Folders, in PATH order, which one first.
    $known = Get-Variable -Name SscPathNames -Scope Global -ValueOnly -ErrorAction Ignore
    if ($known -and $known.Path -ceq $env:PATH) { return $known }
    $comparer = [StringComparer]::OrdinalIgnoreCase
    $all = [Collections.Generic.HashSet[string]]::new($comparer)
    $folders = [Collections.Generic.List[object]]::new()
    $leaf = [Func[string, string]][IO.Path]::GetFileName
    foreach ($folder in ($env:PATH -split [IO.Path]::PathSeparator)) {
        if (-not $folder) { continue }
        try { $names = [Collections.Generic.HashSet[string]]::new([Linq.Enumerable]::Select([IO.Directory]::EnumerateFiles($folder), $leaf), $comparer) }
        catch { continue }
        $all.UnionWith($names)
        $folders.Add([pscustomobject]@{ Folder = $folder; Names = $names })
    }
    $extensions = @($env:PATHEXT -split ';' | Where-Object { $_ } | Select-Object -Unique)
    $known = @{ Path = $env:PATH; All = $all; Folders = $folders; Extensions = $extensions }
    $global:SscPathNames = $known
    return $known
}

function global:Find-SscPathFile([string]$Name, [string[]]$Extensions) {
    # Windows: the first PATH file NAME+EXTENSION, by PATH order and then the
    # order of EXTENSIONS ('' for NAME itself), or $null.
    $known = Get-SscPathIndex
    $candidates = @(foreach ($extension in $Extensions) { if ($known.All.Contains($Name + $extension)) { $Name + $extension } })
    if (-not $candidates.Count) { return $null }
    foreach ($folder in $known.Folders) {
        foreach ($candidate in $candidates) {
            # The file's own spelling of the name, as Get-Command gives it.
            $actual = $null
            if ($folder.Names.TryGetValue($candidate, [ref]$actual)) { return [IO.Path]::Combine($folder.Folder, $actual) }
        }
    }
    return $null
}

function global:Test-SscOnPath([string]$Name) {
    # Whether a program or script NAME is on PATH. Get-Command looks for a
    # name that is not there slowly (about 15 ms on macOS), and the shortcuts
    # below are usually not there.
    if ($IsWindows) {
        $known = Get-SscPathIndex
        foreach ($extension in @('', '.ps1') + $known.Extensions) { if ($known.All.Contains($Name + $extension)) { return $true } }
        return $false
    }
    foreach ($folder in ($env:PATH -split [IO.Path]::PathSeparator)) {
        if (-not $folder) { continue }
        foreach ($extension in '', '.ps1') {
            if ([IO.File]::Exists([IO.Path]::Combine($folder, $Name + $extension))) { return $true }
        }
    }
    return $false
}

function global:Test-SscOwned([string]$Name) {
    # Whether NAME is still SSC's shortcut: defined by SSC and not replaced since.
    $function = Get-Item -LiteralPath "Function:$Name" -ErrorAction Ignore
    $owned = $global:SscOwned[$Name]
    [bool]($function -and $owned -and $function.ScriptBlock.ToString() -eq $owned)
}

function global:Test-SscNameTaken([string]$Name, [switch]$LoadedOnly) {
    # Whether an alias, function, cmdlet, script or program has NAME, apart
    # from SSC's own shortcut of an earlier load (ssc reload). A cmdlet's
    # name is always Verb-Noun, so a name without a hyphen is looked up
    # among the commands already loaded only: searching every installed
    # module for the missing names took about 720 ms of a 1.4 s profile load
    # on a hosted Windows runner, against 1 ms (#72). A module the profile
    # imports (profile.local.ps1 too) is loaded by then; one that is only
    # installed is not searched. Names with a hyphen keep the full search.
    # The preference is read where the session keeps it, so it is set there
    # for this one lookup and put back exactly as it was (or unset) after.
    # LoadedOnly: a WSL distribution's name (#94), such as Ubuntu-24.04, is
    # no Verb-Noun cmdlet name either, though it has a hyphen.
    if ($Name.Contains('-') -and -not $LoadedOnly) { $found = $ExecutionContext.InvokeCommand.GetCommand($Name, 'Alias, Function, Filter, Cmdlet') }
    else {
        $saved = Get-Variable -Name PSModuleAutoLoadingPreference -Scope Global -ErrorAction Ignore
        $global:PSModuleAutoLoadingPreference = 'None'
        try { $found = $ExecutionContext.InvokeCommand.GetCommand($Name, 'Alias, Function, Filter, Cmdlet') }
        finally {
            if ($saved) { $global:PSModuleAutoLoadingPreference = $saved.Value }
            else { Remove-Variable -Name PSModuleAutoLoadingPreference -Scope Global -ErrorAction Ignore }
        }
    }
    if ($found) { return -not ($found.CommandType -eq 'Function' -and (Test-SscOwned $Name)) }
    Test-SscOnPath $Name
}

function global:Test-SscPlainStart([string[]]$Arguments = @([Environment]::GetCommandLineArgs() | Select-Object -Skip 1)) {
    # True for pwsh started without a command or script, only with switches
    # such as -NoLogo or -Login. pwsh -Command and scripts get no overview.
    foreach ($argument in $Arguments) {
        if ($argument -notmatch '^(?:--?|/)(?:nol|nologo|l|login|noe|noexit|mta|sta)$') { return $false }
    }
    return $true
}

function global:Test-SscNoColor {
    # NO_COLOR with any value but an empty one (no-color.org).
    -not [string]::IsNullOrEmpty($env:NO_COLOR)
}

function global:Test-SscTerminal {
    # Whether this PowerShell reads from and writes to a terminal, not to a
    # script's pipe or file.
    -not ([Console]::IsOutputRedirected -or [Console]::IsInputRedirected)
}

function global:Get-SscColumns {
    # The window's width in columns now, or 80 without a console.
    $width = try { $Host.UI.RawUI.WindowSize.Width } catch { 0 }
    if ($width -gt 0) { $width } else { 80 }
}

function global:Get-SscRows {
    # The window's height in rows now, or 24 without a console.
    $height = try { $Host.UI.RawUI.WindowSize.Height } catch { 0 }
    if ($height -gt 0) { $height } else { 24 }
}

function global:Get-SscOverviewLayout([int]$Columns, [int]$Rows, [AllowNull()][string]$Cpu = $null) {
    # The overview's layout for a window of COLUMNS and ROWS (#109), the same
    # rule as _ssc_overview_layout in config/zshrc: full only in a spacious
    # window (120 columns and 30 rows); side, the small logo beside the
    # compact lines when they fit; top, the logo above them when only the
    # lines fit and there are rows for both; none as the last resort. The
    # longest line is at least 46 columns, or the CPU line estimated from
    # the CPU's name (the registry on Windows, /proc/cpuinfo on Linux), read
    # without starting a process. CPU, if given, is the name to use instead.
    $width = 46; $logoWidth = 22; $logoHeight = 11
    $name = ''
    $read = $PSBoundParameters.ContainsKey('Cpu')
    if ($read) { $name = $Cpu }
    if ($IsMacOS) {
        $logoWidth = 14; $logoHeight = 7
    } elseif ($IsLinux) {
        $id = ''
        try {
            foreach ($line in [IO.File]::ReadLines('/etc/os-release')) {
                if ($line -match '^ID=["'']?([^"'']*)') { $id = $Matches[1]; break }
            }
        } catch { }
        if ($id -eq 'debian') { $logoWidth = 9; $logoHeight = 6 }
        if (-not $read) { try {
            foreach ($line in [IO.File]::ReadLines('/proc/cpuinfo')) {
                if ($line -match '^model name\s*:\s*(.*)$') { $name = $Matches[1]; break }
            }
        } catch { } }
    } else {
        # Windows 11's small logo; Windows keeps it in every layout.
        $logoWidth = 16; $logoHeight = 7
        if (-not $read) { $name = try {
            [string](Get-ItemProperty -LiteralPath 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0' -Name ProcessorNameString -ErrorAction Stop).ProcessorNameString
        } catch { '' } }
    }
    $name = "$name".Trim()
    if ($name -and $name.Length + 22 -gt $width) { $width = $name.Length + 22 }
    if ($Columns -ge 120 -and $Rows -ge 30) { return 'full' }
    if ($Columns -ge $logoWidth + 3 + $width) { return 'side' }
    if ($Columns -ge $width -and $Rows -ge $logoHeight + 14) { return 'top' }
    'none'
}

function global:Get-SscColors {
    # The colors of SSC's tips in Zsh (config/tips.zsh): pink, purple and cyan
    # in 256-color shades readable on light and dark backgrounds; descriptions
    # keep the terminal's own color. None with NO_COLOR, without a terminal
    # or where PowerShell is set to plain text.
    $colors = @{}
    $style = Get-Variable -Name PSStyle -ValueOnly -ErrorAction Ignore
    $plain = (Test-SscNoColor) -or -not (Test-SscTerminal) -or $env:TERM -eq 'dumb' -or
        ($style -and "$($style.OutputRendering)" -eq 'PlainText')
    $codes = @{ reset = '0'; dim = '38;5;243'; title = '1;38;5;163'; head = '1;38;5;98'; name = '38;5;30'; key = '1;38;5;30'; tip = '1;38;5;163' }
    foreach ($name in $codes.Keys) { $colors[$name] = if ($plain) { '' } else { "$([char]27)[$($codes[$name])m" } }
    $colors
}

function global:Test-SscMonochrome {
    # NO_COLOR and logo color off keep the prompt's logo monochrome.
    (Test-SscNoColor) -or (Test-Path -LiteralPath (Join-Path $SscData 'logo-color-off'))
}

# Line editing: history search with the arrows, a menu for Tab and inline
# predictions from history, as with Zsh's autosuggestions. PSReadLine is
# already loaded in an interactive console; it is never imported here.
if (Get-Module -Name PSReadLine) {
    try {
        Set-PSReadLineOption -HistoryNoDuplicates -HistorySearchCursorMovesToEnd -BellStyle None
        Set-PSReadLineKeyHandler -Key UpArrow -Function HistorySearchBackward
        Set-PSReadLineKeyHandler -Key DownArrow -Function HistorySearchForward
        Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete
    } catch { }
    # Predictions can fail in hosts without a full console: on their own.
    try { Set-PSReadLineOption -PredictionSource History -PredictionViewStyle InlineView } catch { }
    if (-not (Test-SscNoColor)) {
        try { Set-PSReadLineOption -Colors @{ InlinePrediction = "$([char]27)[90m" } } catch { }
    }
}

if (Test-Path -LiteralPath (Join-Path $SscData 'logo-background-on')) { $env:SSC_LOGO_BACKGROUND = '1' } else { Remove-Item Env:SSC_LOGO_BACKGROUND -ErrorAction Ignore }
if (Test-Path -LiteralPath (Join-Path $SscData 'logo-label-off')) { $env:SSC_SHELL_LABEL_OFF = '1' } else { Remove-Item Env:SSC_SHELL_LABEL_OFF -ErrorAction Ignore }

# The prompt: Oh My Posh with SSC's theme, matching the Zsh prompt.
$SscTheme = Join-Path $PSScriptRoot 'ssc.omp.json'
if ((Get-SscTool 'oh-my-posh') -and (Test-Path -LiteralPath $SscTheme)) {
    if (Test-SscMonochrome) { $env:SSC_LOGO_MONO = '1' } else { Remove-Item Env:SSC_LOGO_MONO -ErrorAction Ignore }
    # In a scope of its own without strict mode: Oh My Posh's init script reads
    # variables it has not set yet when it runs a second time (ssc reload).
    # init pwsh only prints a command that starts oh-my-posh again with
    # --print and runs its output; SSC runs that second step directly, one
    # process fewer (#72). An Oh My Posh without --print gets the usual init.
    try {
        & {
            Set-StrictMode -Off
            $omp = (Get-SscTool 'oh-my-posh').Source
            $script = @(& $omp init pwsh --config=$SscTheme --print 2>$null)
            if ($LASTEXITCODE -eq 0 -and ($script -join '').Trim()) { ($script -join "`n") | Invoke-Expression }
            else { & $omp init pwsh --config $SscTheme | Invoke-Expression }
        }
    }
    catch { Write-Warning "SSC: Oh My Posh did not start: $_" }
}

# Without Oh My Posh (missing, or it did not start), an elevated PowerShell
# still says so (#94): ADMIN before PowerShell's own prompt, in the error red
# (docs/COLORS.md), or [ADMIN] without colors. Only while the prompt is
# PowerShell's built-in one: a prompt of your own stays as it is. Checked
# here, before Test-SscElevated is defined further down, so asked directly.
if ($IsWindows -and $(try { ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } catch { $false })) {
    $SscBuiltInPrompt = (Get-Item -LiteralPath Function:prompt -ErrorAction Ignore) | ForEach-Object { $_.ScriptBlock.ToString() }
    if ("$SscBuiltInPrompt" -match '^\s*"PS \$\(\$executionContext\.SessionState\.Path\.CurrentLocation\)') {
        function global:prompt {
            $label = if (Test-SscMonochrome) { '[ADMIN]' } else { "$([char]27)[1;31mADMIN$([char]27)[0m" }
            "$label PS $($executionContext.SessionState.Path.CurrentLocation)$('>' * ($nestedPromptLevel + 1)) "
        }
    }
    Remove-Variable -Name SscBuiltInPrompt -ErrorAction Ignore
}

# z and zi jump to folders by name. cd stays Set-Location.
if (Get-SscTool 'zoxide') {
    try { Invoke-Expression (& (Get-SscTool 'zoxide').Source init powershell | Out-String) }
    catch { Write-Warning "SSC: zoxide did not start: $_" }
}

# fzf for Ctrl+T and Ctrl+R, through the PSFzf module when it is installed.
if ((Get-SscTool 'fzf') -and (Get-Module -Name PSReadLine) -and (Import-Module PSFzf -PassThru -ErrorAction Ignore)) {
    try { Set-PsFzfOption -PSReadlineChordProvider 'Ctrl+t' -PSReadlineChordReverseHistory 'Ctrl+r' } catch { }
}

# Icons in Get-ChildItem's own output where eza is missing (Windows on ARM64).
$global:SscEza = Get-SscTool 'eza'
if (-not $SscEza -and -not [Console]::IsOutputRedirected) { Import-Module Terminal-Icons -ErrorAction Ignore }

# The prompt as SSC set it (Oh My Posh, with zoxide's hook around it), so that
# ssc reload can tell a prompt of your own from it.
$SscPromptFunction = Get-Item -LiteralPath Function:prompt -ErrorAction Ignore
$global:SscPromptText = if ($SscPromptFunction) { $SscPromptFunction.ScriptBlock.ToString() } else { '' }
Remove-Variable -Name SscPromptFunction -ErrorAction Ignore

function global:Show-SscStatus {
    # The system overview with the layout for the window's size now
    # (Get-SscOverviewLayout, as SSC's Zsh picks it): the full one in a
    # spacious window, otherwise the compact lines with the small logo
    # beside or above them, or alone. Windows has no layout files: the same
    # lines through options, and its small logo in every layout, so the logo
    # does not dominate the information block. Without a terminal there is
    # no window to fit: the full layout.
    param([switch]$Greeting)
    $fastfetch = Get-SscTool 'fastfetch'
    if (-not $fastfetch) {
        Write-Error 'status: Fastfetch is not installed.'
        return
    }
    $layout = if (Test-SscTerminal) { Get-SscOverviewLayout (Get-SscColumns) (Get-SscRows) } else { 'full' }
    $linux = Join-Path $HOME '.config/fastfetch/linux.jsonc'
    $compact = Join-Path $HOME '.config/fastfetch/compact.jsonc'
    if ($layout -ne 'full') {
        $options = if (Test-Path -LiteralPath $compact) { @('--config', $compact) } else {
            @('--config', 'none', '--logo-type', 'small', '--structure', 'title:separator:os:kernel:uptime:shell:cpu:memory:battery')
        }
        if ($layout -eq 'none') { $options += @('--logo', 'none') }
        else {
            if ($IsMacOS) { $options += @('--logo', 'macos_small') }
            if ($layout -eq 'top') { $options += @('--logo-position', 'top') }
        }
    } elseif ($IsMacOS) {
        $options = @('--logo', 'macos')
    } elseif ($IsLinux -and (Test-Path -LiteralPath $linux)) {
        $options = @('--config', $linux)
    } else {
        $options = @('--config', 'none', '--structure', 'title:separator:os:kernel:uptime:shell:cpu:gpu:memory:disk')
        $options += @('--logo-type', 'small')
    }
    # --pipe false forces colors for the greeting; with NO_COLOR, --pipe true.
    if ($Greeting) { $options += @('--pipe', 'false') }
    if (Test-SscNoColor) { $options += @('--pipe', 'true') }
    if ((Test-SscTerminal) -and (-not $Greeting -or (Get-Variable -Name SscReloading -Scope Global -ValueOnly -ErrorAction Ignore))) { '' }
    & $fastfetch.Source @options
}

function global:Set-SscMarker([string]$Name, [bool]$Present) {
    # Creates (Present) or removes the empty file NAME in SSC's settings folder,
    # then checks the result the way the profile reads it. On failure: an
    # error, the setting as it was, and $false.
    $path = Join-Path $SscData $Name
    $reason = ''
    try {
        if ($Present -and -not (Test-Path -LiteralPath $path)) {
            [void][IO.Directory]::CreateDirectory($SscData)
            [IO.File]::Open($path, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::Write).Dispose()
        } elseif (-not $Present -and [IO.File]::Exists($path)) {
            [IO.File]::Delete($path)
        }
    } catch {
        $reason = ' (' + $_.Exception.GetBaseException().Message.TrimEnd('.') + ')'
    }
    if ((Test-Path -LiteralPath $path) -eq $Present) { return $true }
    Write-Error "SSC could not change $path$reason. The setting is as it was."
    return $false
}

function global:Invoke-SscStatus {
    # status shows the overview; status off / on: whether a new shell shows it too.
    param([string]$Choice)
    switch ($Choice) {
        'off' {
            if (Set-SscMarker 'status-off' $true) {
                'The system overview no longer shows when a shell starts. Type status to see it.'
            }
        }
        'on' {
            if (Set-SscMarker 'status-off' $false) { 'The system overview shows again when a shell starts.' }
        }
        '' { Show-SscStatus }
        default { Write-Error 'Usage: status, status off or status on' }
    }
}

function global:Invoke-SscLogo {
    # logo [color|background|label] [on|off] (#109): without a choice, how the
    # logo looks now and how to change it; a wrong word gets the usage line,
    # not a PowerShell error record.
    param([string]$What, [string]$Choice, [Parameter(ValueFromRemainingArguments)][object[]]$Rest)
    $logo = Get-SscName 'logo' 'logo'
    $usage = "Usage: $logo color|background|label [on|off]"
    if ($Rest -or ($What -and $What -notin 'color', 'background', 'label') -or ($Choice -and $Choice -notin 'on', 'off')) {
        $Host.UI.WriteErrorLine($usage)
        $global:LASTEXITCODE = 2
        return
    }
    $background = Test-Path -LiteralPath (Join-Path $SscData 'logo-background-on')
    $colorOff = Test-Path -LiteralPath (Join-Path $SscData 'logo-color-off')
    if (-not $Choice) {
        if (-not $What -or $What -eq 'color') {
            if ($colorOff) { "Logo color: off (monochrome). To color it: $logo color on" }
            elseif (Test-SscNoColor) { 'Logo color: on, but monochrome while NO_COLOR is set.' }
            else { "Logo color: on (the system's color). To turn it off: $logo color off" }
        }
        if (-not $What -or $What -eq 'background') {
            if ($background) { "Logo background: on (a colored badge). For the colored glyph on gray: $logo background off" }
            else { "Logo background: off (the colored glyph on gray). For a colored badge: $logo background on" }
        }
        # label: PowerShell's PS label next to the logo (#109), shown unless off.
        if (-not $What -or $What -eq 'label') {
            if (Test-Path -LiteralPath (Join-Path $SscData 'logo-label-off')) { "PS label: off. To show it: $logo label on" }
            else { "PS label: on (tells PowerShell from Zsh). To hide it: $logo label off" }
        }
        return
    }
    if ($What -eq 'label') {
        if (-not (Set-SscMarker 'logo-label-off' ($Choice -eq 'off'))) { return }
        if ($Choice -eq 'off') { $env:SSC_SHELL_LABEL_OFF = '1' } else { Remove-Item Env:SSC_SHELL_LABEL_OFF -ErrorAction Ignore }
        'Saved. The PS label is ' + $(if ($Choice -eq 'on') { 'shown.' } else { 'hidden.' })
        return
    }
    if ($What -eq 'background') {
        if (-not (Set-SscMarker 'logo-background-on' ($Choice -eq 'on'))) { return }
        if ($Choice -eq 'on') { $env:SSC_LOGO_BACKGROUND = '1' } else { Remove-Item Env:SSC_LOGO_BACKGROUND -ErrorAction Ignore }
        'Saved. Logo background is ' + $Choice + '.'
        if ($colorOff -or (Test-SscNoColor)) { 'The logo stays monochrome while logo color is off or NO_COLOR is set.' }
        return
    }
    if (-not (Set-SscMarker 'logo-color-off' ($Choice -eq 'off'))) { return }
    if (Test-SscMonochrome) { $env:SSC_LOGO_MONO = '1' } else { Remove-Item Env:SSC_LOGO_MONO -ErrorAction Ignore }
    if ($Choice -eq 'on' -and (Test-SscNoColor)) {
        'Saved. The prompt''s logo stays monochrome while NO_COLOR is set.'
    } else {
        'Saved. The prompt''s logo is now ' + $(if ($Choice -eq 'on') { 'in color.' } else { 'monochrome.' })
    }
}

# The ssc command (issue #88): the same commands as in SSC's Zsh where
# PowerShell has a native way, shown in help only where they work here.
function global:Invoke-SscCommand {
    $command = if ($args.Count) { [string]$args[0] } else { 'help' }
    $rest = @($args | Select-Object -Skip 1)
    # Help for one command (#94), before the command sees anything: ssc help
    # TOPIC, ssc TOPIC help and ssc TOPIC --help only show text. A WSL
    # distribution's shortcut (debian help) is ssc shell zsh NAME help.
    $last = if ($rest.Count) { [string]$rest[-1] } else { '' }
    if ($command -cin 'help', '-h', '--help' -and $rest.Count -eq 1) { Show-SscHelpTopic $last; return }
    if ($last -cin 'help', '--help' -and ($rest.Count -eq 1 -or ($command -ceq 'shell' -and $rest.Count -le 3))) {
        Show-SscHelpTopic $command
        return
    }
    switch -CaseSensitive ($command) {
        { $_ -in 'help', '-h', '--help' } { Show-SscHelp; break }
        'tips' { Show-SscTips @rest; break }
        'aliases' { Show-SscShortcutList; break }
        'status' { Invoke-SscStatus @rest; break }
        'logo' { Invoke-SscLogo @rest; break }
        'edit' { Edit-SscLocal; break }
        'reload' { Invoke-SscReload; break }
        'shell' {
            if ($rest.Count -and "$($rest[0])" -ceq 'speed') { $more = @($rest | Select-Object -Skip 1); Invoke-SscSpeed @more }
            elseif ($rest.Count -and "$($rest[0])" -ceq 'paste') { $more = @($rest | Select-Object -Skip 1); Invoke-SscPaste @more }
            else { Switch-SscShell @rest }
            break
        }
        'default-shell' { Invoke-SscDefaultShell @rest; break }
        'default' {
            # ssc default shell is ssc default-shell (#94).
            if ($rest.Count -and "$($rest[0])" -ceq 'shell') { $more = @($rest | Select-Object -Skip 1); Invoke-SscCommand default-shell @more }
            else { Write-Error 'Usage: ssc default shell [pwsh|zsh|restore [--original]] (the same as ssc default-shell)' }
            break
        }
        'explorer' { Invoke-SscExplorer @rest; break }
        'update' { Invoke-SscUpdate @rest; break }
        'restore' { Invoke-SscRestore @rest; break }
        'touch-id' { Invoke-SscTouchId @rest; break }
        'vscode' { Invoke-SscVsCode @rest; break }
        'install' {
            # Reserved: Stata users know `ssc install` for something else.
            Write-Error 'ssc install is not an SSC command. SSC is already installed; to update it, run: ssc update'
            break
        }
        # #94: the short forms of ssc shell, the fallback where the bare
        # shortcut's name belongs to something else.
        'zsh' { Switch-SscShell zsh @rest; break }
        { $_ -in 'pwsh', 'ps' } { Switch-SscShell pwsh @rest; break }
        default {
            $target = Get-SscShellTarget $command
            if ($target -and -not $rest.Count) { Switch-SscShell zsh $target; break }
            Write-Error "Unknown SSC command: $command. To see the commands, run: ssc help"
        }
    }
}

# The names SSC's own commands and shortcuts use: a WSL distribution of that
# name is opened with ssc shell zsh NAME only (#94).
$global:SscReservedNames = @('help', 'tips', 'aliases', 'status', 'logo', 'edit', 'reload', 'shell', 'default-shell', 'default',
    'explorer', 'update', 'restore', 'touch-id', 'vscode', 'install', 'zsh', 'pwsh', 'ps', 'ssc', 'sexy-shell-config', 'admin', 'll', 'la', 'l',
    'docs', 'o', 'ec', 'gp', 'myip', 'wsl', 'bash', 'sh', 'cmd', 'powershell')

function global:Get-SscWslShortcuts {
    # The shortcuts named after WSL distributions (#94): for each set-up
    # WSL2 registration whose name is a plain word and no SSC command, its
    # name in lower case -> @{ Block; Text }. Two registrations whose names
    # differ only in case get none. Read from the registry; nothing starts.
    $count = @{}
    $wsl = @(Get-SscWslRegistrations | Where-Object {
            $_.Version -eq 2 -and $_.HasUser -and $_.Name -match '^[A-Za-z][A-Za-z0-9._-]*$' -and $SscReservedNames -notcontains $_.Name.ToLowerInvariant() })
    foreach ($item in $wsl) { $count[$item.Name.ToLowerInvariant()] += 1 }
    $result = [ordered]@{}
    foreach ($item in $wsl) {
        $name = $item.Name.ToLowerInvariant()
        if ($count[$name] -ne 1) { continue }
        $result[$name] = @{
            Block = [scriptblock]::Create("Invoke-SscCommand shell zsh '$($item.Name)' @args")
            Text = "SSC's Zsh in $($item.Name) (WSL) in this tab; exit comes back"
        }
    }
    $result
}

function global:Get-SscShellTarget([string]$Name) {
    # The WSL distribution NAME stands for in ssc NAME and the bare shortcut
    # (#94): a registered, set-up WSL2 distribution of exactly that name,
    # whatever its case. Its registered name, or ''. Nothing is started.
    if (-not $IsWindows -or $Name -notmatch '^[A-Za-z][A-Za-z0-9._-]*$' -or $SscReservedNames -contains $Name.ToLowerInvariant()) { return '' }
    $found = @(Get-SscWslRegistrations | Where-Object { $_.Name -eq $Name -and $_.Version -eq 2 -and $_.HasUser })
    if ($found.Count -eq 1) { return $found[0].Name }
    ''
}

# The shortcuts named after WSL distributions (#94), set where they are defined.
$global:SscWslShortcutNames = @()
# What each shortcut does, for help and tips.
$global:SscShortcutText = [ordered]@{
    ssc = 'SSC''s commands: ssc help lists them'
    tips = 'Show the tips'
    reload = 'Load SSC''s settings again in this PowerShell'
    status = 'Show the system overview'
    logo = 'The prompt logo in color or monochrome: logo color on|off; logo background on|off; logo label on|off'
    ll = 'List files with details'
    la = 'List all files, hidden ones too'
    l = 'List all files, hidden ones too'
    docs = 'Go to Documents'
    o = 'Open a file or folder (o . opens this one)'
    ec = 'Edit your own PowerShell settings (profile.local.ps1)'
    gp = 'Push commits to your Git remote (git push)'
    myip = 'Show your local and public IPv4 address (asks api.ipify.org)'
    admin = 'Open PowerShell 7 as administrator in a new window; exit closes it'
    zsh = 'SSC''s Zsh in WSL in this tab; exit or pwsh there comes back'
    'sexy-shell-config' = 'SSC''s commands under their full name, where ssc is taken'
}

function global:Test-SscUnix { -not $IsWindows }

function global:Get-SscInstaller {
    # The installer copy SSC keeps (macOS, Linux); an update stopped halfway
    # can leave only the previous copy.
    $installer = Join-Path $SscData 'installer'
    $previous = Join-Path $SscData 'installer.previous'
    if (-not (Test-Path -LiteralPath (Join-Path $installer 'install.py')) -and
        (Test-Path -LiteralPath (Join-Path $previous 'install.py'))) { return $previous }
    $installer
}

function global:Format-SscRows([object[]]$Rows, [string]$Color = '') {
    # Two columns, the second aligned; the first in COLOR (an escape sequence).
    if (-not $Rows) { return }
    $width = ($Rows | ForEach-Object { $_[0].Length } | Measure-Object -Maximum).Maximum
    $reset = if ($Color) { "$([char]27)[0m" } else { '' }
    foreach ($row in $Rows) { '  ' + $Color + $row[0].PadRight($width) + $reset + '  ' + $row[1] }
}

function global:Format-SscWrap([string]$Text, [int]$Width, [int]$Indent) {
    # TEXT in lines of at most WIDTH characters; lines after the first start
    # with INDENT spaces (_ssc_wrap in config/tips.zsh).
    $line = ''
    foreach ($word in @($Text -split ' ' | Where-Object { $_ })) {
        if ($line -and $line.Length + 1 + $word.Length -gt $Width) {
            $line
            $line = (' ' * $Indent) + $word
        } else {
            $line = if ($line) { "$line $word" } else { $word }
        }
    }
    if ($line) { $line }
}

function global:Get-SscName([string]$Command, [string]$Shortcut) {
    # How to type an SSC command here: its shortcut where it is SSC's, else ssc COMMAND.
    if (Test-SscOwned $Shortcut) { $Shortcut } else { "ssc $Command" }
}

function global:Get-SscCommandRows {
    # ssc's commands that work here: [command, description, shortcut].
    $unix = Test-SscUnix
    $rows = @(
        , @('ssc help', 'Show this list', '')
        , @('ssc tips [on|off]', 'Show the commands, shortcuts and keys that work here, or turn the startup tip on or off', 'tips')
        , @('ssc status [off|on]', 'Show the system overview, or turn it off or on at startup', 'status')
        , @('ssc logo color [off|on]', 'The prompt logo in its system''s color or monochrome', 'logo')
        , @('ssc aliases', 'List SSC''s shortcuts in PowerShell', '')
        , @('ssc edit', 'Edit your own PowerShell settings (profile.local.ps1)', 'ec')
        , @('ssc reload', 'Load SSC''s settings again in this PowerShell', 'reload')
    )
    if ($unix -and (Get-SscTool 'zsh')) {
        $rows += , @('ssc shell zsh', 'Switch this tab to Zsh, back to the one it came from', '')
    }
    if ($unix) {
        $rows += , @('ssc default-shell [pwsh|zsh|restore]', 'Show or choose the shell new terminal tabs start in', '')
        $rows += , @('ssc update [options]', 'Update SSC, or change a setting such as --no-powershell', '')
        $rows += , @('ssc restore', 'Restore your shell configuration from before SSC', '')
    } elseif ($IsWindows) {
        if (@(Get-SscWslDistributions).Count) {
            $rows += , @('ssc zsh, ssc DISTRIBUTION', 'SSC''s Zsh in WSL in this tab (ssc debian, say); exit or ssc pwsh comes back', 'zsh')
            $rows += , @('ssc shell zsh [distribution]', 'Zsh in WSL in this tab; exit comes back here', '')
            $rows += , @('ssc shell zsh --list', 'Where SSC''s Zsh is set up, and which one opens', '')
            $rows += , @('ssc shell zsh --default [name]', 'Show or choose the distribution it opens; --reset-default', '')
        }
        $rows += , @('ssc default-shell [pwsh|zsh|NAME|restore [--original]]', 'Show or choose the profile new Windows Terminal tabs open; NAME is a WSL distribution', '')
        $rows += , @('ssc explorer [on|off|noexit on|off]', 'Run with PowerShell 7 for .ps1 files in Explorer, and whether its window stays open', '')
        $rows += , @('ssc update', 'Update SSC: PowerShell 7 and Zsh in WSL, all or the ones you choose', '')
        $rows += , @('ssc update --current|--all', 'Update only this PowerShell, or all without asking', '')
        $rows += , @('ssc update --wsl NAME', 'Update only SSC''s Zsh in that distribution', '')
        $rows += , @('ssc restore [--all] [--offline]', 'Remove SSC''s PowerShell 7 setup (--all: everything on Windows); WSL stays', '')
    }
    $rows += , @('ssc shell speed [on|off]', 'How long this PowerShell took to start, or show it at each start', '')
    if ($IsWindows) { $rows += , @('ssc shell paste [on|off]', 'Keep a pasted block of several lines as one input (on by default)', '') }
    if ($unix -or $IsWindows) {
        $rows += , @('ssc update check', 'Ask GitHub now whether a newer SSC release is out', '')
        $rows += , @('ssc update notify [on|off]', 'Show or turn off the notice of a new release at startup', '')
    }
    if ($IsMacOS) { $rows += , @('ssc touch-id [on|off]', 'Use Touch ID for sudo, or stop using it', '') }
    if ($unix -or $IsWindows) { $rows += , @('ssc vscode [on|off]', 'MesloLGS NF in VS Code''s terminal, for the prompt''s icons', '') }
    $rows
}

function global:Get-SscShortcutRows {
    # SSC's shortcuts in this PowerShell: [name, description]. Names your own
    # commands have are not SSC's here, and neither are skipped ones.
    # zsh only where WSL has a distribution (help is asked for: no startup cost).
    $zsh = if ($IsWindows -and -not @(Get-SscWslDistributions).Count) { @() } else { @('zsh') }
    foreach ($name in @('ll', 'la', 'l', 'docs', 'o', 'ec', 'gp', 'myip', 'admin') + $zsh + @($SscWslShortcutNames)) {
        if (Test-SscOwned $name) {
            $text = $SscShortcutText[$name]
            if ($name -in 'll', 'la', 'l') { $text += $(if ($SscEza) { ' (eza)' } else { ' (Get-ChildItem)' }) }
            , @($name, $text)
        }
    }
    if (Get-Command -Name __zoxide_z -CommandType Function -ErrorAction Ignore) {
        if (Get-Alias -Name z -ErrorAction Ignore) { , @('z NAME', 'Jump to a folder you visited before, by part of its name (zoxide)') }
        if (Get-Alias -Name zi -ErrorAction Ignore) { , @('zi', 'Pick one of your recent folders from a list (zoxide)') }
    }
}

function global:Show-SscHelp {
    $rows = @(foreach ($row in Get-SscCommandRows) {
        $note = ''
        if ($row[2]) {
            if (Test-SscOwned $row[2]) { $note = " Shortcut: $($row[2])." }
            elseif (Get-Command -Name $row[2] -ErrorAction Ignore) { $note = " $($row[2]): the name belongs to something else here." }
        }
        , @($row[0], ($row[1] + '.' + $note))
    })
    $c = Get-SscColors
    ''
    "  $($c.title)Sexy Shell Config for PowerShell 7$($c.reset)  $($c.dim)help$($c.reset)"
    ''
    "$($c.head)Commands$($c.reset)"
    Format-SscRows $rows $c.name
    $shortcuts = @(Get-SscShortcutRows)
    if ($shortcuts) {
        ''
        "$($c.head)Shortcuts$($c.reset)"
        Format-SscRows $shortcuts $c.name
    }
    ''
}

function global:Show-SscHelpTopic([string]$Topic) {
    # ssc help TOPIC (#94): one command family, with its forms here. Read
    # only: nothing runs, asks or writes. A shortcut gives its command's help.
    $win = [bool]$IsWindows
    $unix = Test-SscUnix
    $name = switch -CaseSensitive ($Topic) {
        { $_ -in 'ec', 'zshconfig' } { 'edit'; break }
        { $_ -in 'zsh', 'pwsh', 'ps' } { 'shell'; break }
        { $_ -in '-h', '--help' } { 'help'; break }
        default { if ($Topic -and (Get-SscShellTarget $Topic)) { 'shell' } else { $Topic } }
    }
    $rows = @()
    switch -CaseSensitive ($name) {
        'tips' {
            $purpose = 'Tips for SSC: shortcuts, keys and commands'
            $rows = @(, @('ssc tips', 'Show the commands, shortcuts and keys that work here.')
                , @('ssc tips on|off', 'Show a tip when PowerShell starts, or stop it. Kept for new shells.'))
        }
        'aliases' { $purpose = 'The list of SSC''s shortcuts'; $rows = @(, @('ssc aliases', 'Show each shortcut SSC set up here, with what it does.')) }
        'status' {
            $purpose = 'The system overview (Fastfetch)'
            $rows = @(, @('ssc status', 'Show the overview now.')
                , @('ssc status on|off', 'Show it when PowerShell starts, or stop it. Kept for new shells.'))
        }
        'logo' {
            $purpose = 'The logo in the prompt'
            $rows = @(, @('ssc logo', 'Show both settings.')
                , @('ssc logo color on|off', 'The logo in color, or monochrome.')
                , @('ssc logo background on|off', 'A colored badge, or the colored glyph on gray.')
                , @('ssc logo label on|off', 'Show (the default) or hide the PS label that tells PowerShell from Zsh.'))
        }
        'edit' {
            $purpose = 'Your own PowerShell settings'
            $rows = @(, @('ssc edit', 'Open profile.local.ps1 in your editor. It is read after SSC''s settings and is never replaced.')
                , @('Shortcut', 'ec, where the name is free.'))
        }
        'reload' { $purpose = 'Load changed settings'; $rows = @(, @('ssc reload', 'Load SSC''s settings again in this PowerShell.')) }
        'shell' {
            if ($win) {
                $purpose = 'SSC''s Zsh in WSL, in this tab'
                $rows = @(, @('ssc shell zsh [distribution]', 'SSC''s Zsh in WSL in this tab; exit (or ssc pwsh there) comes back here.')
                    , @('zsh, ssc zsh, ssc NAME', 'The same; NAME is a WSL distribution (debian, ubuntu...). A bare name works where it is free.')
                    , @('ssc shell zsh --list', 'Where SSC''s Zsh is set up, and which one opens. Checking can start a stopped distribution.')
                    , @('ssc shell zsh --default [name]', 'Show or choose the distribution it opens; --reset-default goes back to WSL''s default.'))
            } elseif ($unix) {
                $purpose = 'Switch this tab between PowerShell 7 and Zsh'
                $rows = @(, @('ssc shell zsh', 'Zsh in this tab; its ssc shell pwsh (or exit) comes back.')
                , @('ssc shell pwsh', 'Back to the PowerShell this tab came from.'))
            } else { $purpose = 'Not available here'; $rows = @(, @('ssc shell', 'Switching shells needs Windows, macOS or Linux.')) }
            $rows += @(, @('ssc shell speed', 'How long this PowerShell took to start: SSC''s profile, and since PowerShell started.')
                , @('ssc shell speed on|off', 'Show that line when a new PowerShell starts (off by default).'))
            if ($win) {
                $rows += @(, @('ssc shell paste', 'Whether a pasted block of several lines stays one input that Enter runs.')
                    , @('ssc shell paste on|off', 'On (the default) or off: off runs each pasted line on its own, as stock PowerShell does.'))
            }
        }
        'default-shell' {
            if ($win) {
                $purpose = 'The profile new Windows Terminal tabs open'
                $rows = @(, @('ssc default-shell [show]', 'Show it, with the name Windows Terminal shows.')
                    , @('ssc default-shell pwsh', 'SSC''s PowerShell 7 profile.')
                    , @('ssc default-shell zsh [distribution]', 'SSC''s Zsh in WSL (also: ssc default-shell NAME).')
                    , @('ssc default-shell restore', 'Undo SSC''s most recent change of it, unless you changed it since.')
                    , @('ssc default-shell restore --original', 'Set back the one from before SSC.')
                    , @('Without SSC', 'The default-profile command in %LOCALAPPDATA%\Sexy Shell Config\installer\RECOVERY.txt.')
                    , @('ssc default shell', 'The same as ssc default-shell.'))
            } else {
                $purpose = 'The shell new terminal tabs start in'
                $rows = @(, @('ssc default-shell [show]', 'Show it.')
                , @('ssc default-shell pwsh|zsh', 'Choose PowerShell 7 or Zsh. Add --login for your account''s login shell.')
                    , @('ssc default-shell restore', 'Set back what was there before SSC, unless you changed it since.'))
            }
        }
        'update' {
            $purpose = 'Update SSC, check for a release'
            if ($win) {
                $rows = @(, @('ssc update', 'Update SSC: PowerShell 7 and Zsh in WSL, all or the ones you choose.')
                    , @('ssc update --current|--all', 'Only this PowerShell, or all without asking.')
                    , @('ssc update --wsl NAME', 'Only SSC''s Zsh in that distribution.'))
            } else {
                $rows = @(, @('ssc update', 'Update SSC, or change a setting such as --no-powershell.'))
            }
            $rows += @(, @('ssc update check', 'Ask GitHub now whether a newer release is out.')
                , @('ssc update dismiss', 'Stop showing the notice for the release it names.')
                , @('ssc update notify [on|off]', 'Show, or turn on or off, the daily check and its notice.'))
        }
        'restore' {
            if ($win) {
                $purpose = 'Undo SSC on Windows'
                $rows = @(, @('ssc restore', 'After a yes, remove SSC''s PowerShell 7 setup. WSL, Zsh and the fonts stay.')
                    , @('ssc restore --all', 'After a yes, remove everything SSC changed on Windows: also its Terminal profiles, the default profile and the fonts. WSL distributions stay unless you choose otherwise.')
                    , @('--offline', 'Use only SSC''s verified local copy of its installer, never a download.')
                    , @('ssc default-shell restore', 'Only the Windows Terminal default profile.')
                    , @('Without SSC', 'The command in %LOCALAPPDATA%\Sexy Shell Config\installer\RECOVERY.txt (no network needed).'))
            } else {
                $purpose = 'Your shell from before SSC'
                $rows = @(, @('ssc restore [--offline]', 'After a yes, put back your shell configuration from before SSC, with the installer copy SSC keeps (never a download).'))
            }
        }
        'explorer' {
            if (-not $win) { Write-Error 'ssc explorer is for Windows.'; return }
            $purpose = 'Run with PowerShell 7 for .ps1 files in Explorer'
            $rows = @(, @('ssc explorer [show]', 'Whether it is on, and whether the window stays open after the script.')
                , @('ssc explorer on|off', 'Add it (the default with SSC''s PowerShell 7) or remove it, also for later updates.')
                , @('ssc explorer noexit on|off', 'Keep the window open after the script (the default), or let it close.')
                , @('Where', 'Right-click a .ps1 file; on Windows 11 under Show more options. Double-click and Windows PowerShell stay as they are.'))
        }
        'touch-id' {
            if (-not $IsMacOS) { Write-Error 'ssc touch-id is for macOS.'; return }
            $purpose = 'Touch ID for sudo'
            $rows = @(, @('ssc touch-id [status]', 'Whether sudo accepts Touch ID.')
                , @('ssc touch-id on|off', 'Use Touch ID for sudo, or stop using it.'))
        }
        'vscode' {
            $purpose = 'VS Code''s terminal font'
            $rows = @(, @('ssc vscode [show]', 'Which font VS Code''s integrated terminal uses.')
                , @('ssc vscode on|off', 'Set MesloLGS NF there, only where no font is set (a font of your own stays), or remove what SSC set.'))
        }
        'help' { $purpose = 'SSC''s commands'; $rows = @(, @('ssc help', 'The list of commands.')
                , @('ssc help COMMAND', 'Help for one command (also: ssc COMMAND help, or --help).')) }
        default {
            $topics = 'tips, status, logo, aliases, edit, reload, shell, default-shell, ' + $(if ($IsWindows) { 'explorer, ' } else { '' }) + 'update, restore' + $(if ($IsMacOS) { ', touch-id' } else { '' }) + ', vscode'
            Write-Error "No help for $Topic. Commands: $topics. All: ssc help"
            return
        }
    }
    $c = Get-SscColors
    ''
    "  $($c.title)ssc $name$($c.reset)  $($c.dim)$purpose$($c.reset)"
    ''
    Format-SscRows $rows $c.name
    ''
}

function global:Show-SscShortcutList {
    # ssc aliases: SSC's shortcuts in this PowerShell, with what each does.
    $rows = @(foreach ($name in $SscShortcutText.Keys) {
        if (Test-SscOwned $name) { , @($name, $SscShortcutText[$name]) }
    })
    Format-SscRows $rows (Get-SscColors).name
}

function global:Format-SscKey([string]$Key) {
    # A key as PSReadLine names it, written as keyboards label it: Ctrl+l is
    # Ctrl+L, and Ctrl+L (with Shift) is Ctrl+Shift+L.
    if ($Key -cmatch '^(.+\+)?([a-z])$') { return $Matches[1] + $Matches[2].ToUpperInvariant() }
    if ($Key -cmatch '^(.+\+)?([A-Z])$') { return $Matches[1] + 'Shift+' + $Matches[2] }
    $Key
}

function global:Get-SscKeyMap {
    # The keys PSReadLine binds now, your own remappings included, read once:
    # function name -> keys. PSFzf's own handlers are FzfHistory and FzfFile.
    # Empty without PSReadLine.
    $map = @{}
    if (-not (Get-Module -Name PSReadLine)) { return $map }
    try { $handlers = @(Get-PSReadLineKeyHandler -Bound -ErrorAction Stop) } catch { return $map }
    foreach ($handler in $handlers) {
        $name = "$($handler.Function)"
        if ((Get-Module -Name PSFzf) -and "$($handler.Description)$name" -match 'fzf') {
            $name = if ($handler.Key -match '(?i)ctrl\+r$') { 'FzfHistory' } else { 'FzfFile' }
        }
        if (-not $map.ContainsKey($name)) { $map[$name] = [Collections.Generic.List[string]]::new() }
        $key = Format-SscKey "$($handler.Key)"
        if (-not $map[$name].Contains($key)) { $map[$name].Add($key) }
    }
    $map
}

function global:Get-SscKeyRows([hashtable]$Keys = (Get-SscKeyMap)) {
    # The keyboard rows for tips (#94): with PSReadLine, from its live key
    # bindings and options, so a key you remapped shows as it is and an
    # unbound one is left out; without it, the console's own keys.
    if (-not (Get-Module -Name PSReadLine)) {
        , @('Ctrl+L', 'Clear the screen')
        , @('Ctrl+C', 'Cancel the running command or clear the line')
        return
    }
    $bound = { param([string[]]$Names) @(foreach ($name in $Names) { if ($Keys[$name]) { $Keys[$name] } }) }
    $rows = [ordered]@{
        'Search your history for lines that start with what you typed' = @(& $bound 'HistorySearchBackward', 'HistorySearchForward')
        'Complete commands, file names and options from a menu' = @(& $bound 'MenuComplete')
        'Complete commands, file names and options' = @(& $bound 'TabCompleteNext', 'Complete')
        'Search your command history' = @(& $bound 'ReverseSearchHistory')
        'Clear the screen' = @(& $bound 'ClearScreen')
        'Cancel the running command or the line you are typing' = @(& $bound 'CopyOrCancelLine', 'CancelLine')
        'On an empty line: exit PowerShell' = @(& $bound 'DeleteCharOrExit')
    }
    if ($rows['Complete commands, file names and options from a menu'].Count) { $rows.Remove('Complete commands, file names and options') }
    if (Test-SscTipNeed 'prediction') {
        $rows['Accept the faded suggestion from your history'] = @(& $bound 'AcceptSuggestion', 'ForwardChar')
    }
    # PSFzf's keys are its own handlers: shown only where it bound them.
    if ($Keys['FzfHistory']) { $rows['Search your command history (fzf)'] = @($Keys['FzfHistory']) }
    if ($Keys['FzfFile']) { $rows['Search for a file and insert its path (fzf)'] = @($Keys['FzfFile']) }
    if (-not $rows['Cancel the running command or the line you are typing'].Count) { $rows['Cancel the running command'] = @('Ctrl+C') }
    foreach ($text in $rows.Keys) {
        if ($rows[$text].Count) { , @(($rows[$text] -join ' / '), $text) }
    }
}

function global:Test-SscElevated {
    # Windows: whether this PowerShell runs as administrator (elevated), not
    # only whether the account may become one.
    if (-not $IsWindows) { return $false }
    try {
        ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { $false }
}

function global:Show-SscTips {
    # tips: the commands, shortcuts and keys that work in this PowerShell,
    # read at the time you ask. tips on / tips off: whether a new PowerShell
    # shows one short tip, a choice of its own, apart from Zsh's (#94).
    $tips = Get-SscName 'tips' 'tips'
    if ($args.Count -eq 1 -and $args[0] -ceq 'on') {
        if (Set-SscMarker $SscTipsOff $false) { 'Startup tips are on. A new PowerShell shows one tip.' }
        return
    }
    if ($args.Count -eq 1 -and $args[0] -ceq 'off') {
        if (Set-SscMarker $SscTipsOff $true) { "Startup tips are off. Turn them back on with: $tips on" }
        return
    }
    if ($args.Count) {
        Write-Error "Usage: $tips, $tips on, or $tips off"
        return
    }
    $c = Get-SscColors
    $keys = Get-SscKeyMap
    ''
    "  $($c.title)Sexy Shell Config for PowerShell 7$($c.reset)  $($c.dim)tips$($c.reset)"
    ''
    "$($c.head)Commands$($c.reset)"
    $commands = @(foreach ($name in 'ssc', 'tips', 'reload', 'status', 'logo') {
        if (Test-SscOwned $name) { , @($name, $SscShortcutText[$name]) }
    })
    Format-SscRows ($commands + @(Get-SscShortcutRows)) $c.name
    ''
    "$($c.head)Keyboard shortcuts$($c.reset)"
    Format-SscRows @(Get-SscKeyRows $keys) $c.key
    ''
    "$($c.head)Folders$($c.reset)"
    Format-SscRows @(, @('cd -', 'Go back to the previous folder')) $c.name
    ''
    "$($c.head)PowerShell$($c.reset)"
    Format-SscRows -Color $c.name @(
        , @('Get-Help Get-ChildItem -Examples', 'How a command is used, with examples')
        , @('Get-Command *process*', 'Find commands by part of their name')
        , @('Get-Process | Sort-Object CPU -Descending | Select-Object -First 5', 'Objects through a pipeline: the five busiest processes')
    )
    ''
    "$($c.head)Startup screen$($c.reset)"
    $status = Get-SscName 'status' 'status'
    Format-SscRows -Color $c.name @(
        if (Test-Path -LiteralPath (Join-Path $SscData 'status-off')) {
            , @("$status on", 'Show the system overview again when PowerShell starts')
        } else {
            , @("$status off", "Skip the system overview when PowerShell starts ($status still shows it)")
        }
        if (Test-Path -LiteralPath (Join-Path $SscData $SscTipsOff)) {
            , @("$tips on", 'Show a short tip again when PowerShell starts')
        } else {
            , @("$tips off", 'Skip the short tip when PowerShell starts')
        }
    )
    ''
    if ($IsWindows) {
        # Windows only (#94): an administrator PowerShell is a separate
        # window; SSC never elevates by itself.
        "$($c.head)Administrator$($c.reset)"
        if (Test-SscElevated) {
            '  This PowerShell runs as administrator. Use it only for what needs it, then exit.'
        } else {
            $open = if (Test-SscOwned 'admin') { 'admin' } else { 'Start-Process pwsh -Verb RunAs' }
            Format-SscRows -Color $c.name @(
                , @($open, 'Open PowerShell 7 as administrator in a new window (Windows asks first); exit closes it')
                , @('Run as administrator', 'Or right-click Windows Terminal or PowerShell 7 in the Start menu')
            )
            '  This window stays as it is. Everyday work needs no administrator rights.'
        }
        ''
        '  These need an administrator PowerShell:'
        Format-SscRows -Color $c.name @(
            , @('sfc /verifyonly', 'Check the protected system files (only reads)')
            , @('sfc /scannow', 'Check the protected system files and repair them')
            , @('DISM /Online /Cleanup-Image /CheckHealth', 'Check the Windows image for damage (only reads)')
            , @('DISM /Online /Get-Features', 'List the optional Windows features (only reads)')
        )
        '  Turning Windows features or services on or off may need it too.'
        ''
    }
    if ((Test-SscUnix) -and (Get-SscTool 'zsh')) {
        'Zsh and PowerShell: ssc shell zsh switches this tab to Zsh; its ssc shell pwsh comes back here.'
        ''
    }
}

# Startup tips (#94) as 'requirements|text', as in config/tips.zsh. The
# requirements, joined with +, are checked with Test-SscTipNeed; a {Function}
# in the text is the key PSReadLine binds to that function now, and a tip
# whose key is not bound is skipped. So a tip only names what works here.
$global:SscTipList = @(
    '|Press {MenuComplete} to pick a command, file name or option to complete from a menu.'
    '|Press {TabCompleteNext} to complete commands, file names and options.'
    '|Type the start of a command you ran before, then press {HistorySearchBackward} to find it in your history.'
    '|Press {ReverseSearchHistory} and type a few letters to search your command history.'
    'psfzf|Press {FzfHistory} to search your command history with fzf. Type a few letters, then press Enter.'
    'psfzf|Press {FzfFile} to search for a file and insert its path into your command.'
    'prediction|Faded text after the cursor is a suggestion from your history. Press {ForwardChar} to accept it.'
    'prediction|Press {SwitchPredictionView} to switch the suggestions between one faded line and a list.'
    '|Press {Undo} to undo your last change to the line you are typing.'
    '|Press {ClearScreen} to clear the screen.'
    '|Press {CopyOrCancelLine} to stop a running command or clear the line you are typing.'
    '|Press {DeleteCharOrExit} on an empty line to exit PowerShell.'
    'zoxide|z remembers the folders you visit. After visiting a project once, type z and part of its name to jump back from anywhere.'
    'zi|Type zi to pick one of your recent folders from a list.'
    '|Type cd - to go back to the folder you were in before.'
    '|Type pwd to see your full current path, even when the prompt shortens it.'
    '|Get-History lists the commands you ran in this window. Invoke-History 12 runs number 12 again.'
    '|Type Get-Help and a command name to see how it is used, for example: Get-Help Get-ChildItem -Examples'
    '|Not sure of a command''s name? Get-Command *service* lists every command with service in its name.'
    '|Commands pass objects, not text: Get-Process | Sort-Object CPU -Descending | Select-Object -First 5 shows the five busiest processes.'
    '|Add | Format-List * to a command to see every property of what it returns, for example: Get-Item . | Format-List *'
    '|Select-String TODO *.ps1 searches files for text, like grep.'
    'cmd:status|Type status off to skip the system overview when PowerShell starts. status on brings it back.'
    'cmd:reload|Type reload to load SSC''s settings again after you change them.'
    'cmd:ec|Type ec to add your own functions and aliases in profile.local.ps1. SSC updates never change that file.'
    'cmd:ll+cmd:la|Type ll to list files with details, and la to include hidden ones.'
    'cmd:docs|Type docs to go to your Documents folder.'
    'windows+cmd:o|Type o . to open this folder in File Explorer.'
    'macos+cmd:o|Type o . to open this folder in Finder.'
    'cmd:myip|Type myip to see your local and public IP address. It asks api.ipify.org for the public one.'
    'cmd:gp+tool:git|Type gp to push your commits to your Git remote. It is short for git push.'
    'cmd:admin+standard|Type admin to open PowerShell 7 as administrator in a new window. This window stays as it is.'
    'windows+tool:sfc|sfc /verifyonly in an administrator PowerShell checks the protected Windows system files without changing them.'
    'windows+tool:winget|winget upgrade lists the apps that have updates. winget upgrade --all installs them.'
    'wsl+cmd:ssc|Type ssc shell zsh to open SSC''s Zsh from WSL in this tab. exit comes back here.'
    'unix+tool:zsh+cmd:ssc|Type ssc shell zsh to switch this tab to Zsh. ssc shell pwsh there comes back.'
    'cmd:ssc|Type ssc update check to see whether a newer SSC release is out. ssc update notify off stops the daily check.'
    'cmd:tips|Type tips to see every SSC shortcut and the keys that work in this PowerShell.'
    'cmd:ssc|Every SSC command also works as ssc COMMAND. Type ssc help to see them all.'
)
$global:SscTipsOff = 'powershell-tips-off'  # tips off / tips on; Zsh's tips-off is its own.

function global:Test-SscTipNeed([string]$Need) {
    # Whether a startup tip's requirement holds here, now.
    switch -Regex ($Need) {
        '^$' { return $true }
        '^cmd:(.+)$' { return Test-SscOwned $Matches[1] }
        '^tool:(.+)$' { return [bool](Get-SscTool $Matches[1]) }
        '^windows$' { return [bool]$IsWindows }
        '^macos$' { return [bool]$IsMacOS }
        '^unix$' { return Test-SscUnix }
        '^standard$' { return -not (Test-SscElevated) }
        '^psfzf$' { return [bool](Get-Module -Name PSFzf) }
        '^prediction$' {
            if (-not (Get-Module -Name PSReadLine)) { return $false }
            $source = try { "$((Get-PSReadLineOption).PredictionSource)" } catch { 'None' }
            return $source -and $source -ne 'None'
        }
        '^zoxide$' { return [bool]((Get-Command -Name __zoxide_z -CommandType Function -ErrorAction Ignore) -and (@(Get-Alias -Name z -ErrorAction Ignore | Where-Object Definition -eq '__zoxide_z').Count -gt 0)) }
        '^zi$' { return [bool]((Get-Command -Name __zoxide_zi -CommandType Function -ErrorAction Ignore) -and (@(Get-Alias -Name zi -ErrorAction Ignore | Where-Object Definition -eq '__zoxide_zi').Count -gt 0) -and (Get-SscTool 'fzf')) }
        '^wsl$' { return $IsWindows -and @(Get-SscWslDistributions).Count -gt 0 }
    }
    $false
}

function global:Show-SscStartupTip {
    # One short tip that works here, drawn at random, with SSC Tip: and the
    # footer in the colors SSC's Zsh uses (_ssc_startup_tip in config/tips.zsh).
    # Only the tips drawn until one fits are checked, and PSReadLine's keys
    # are read at most once.
    if ((Test-Path -LiteralPath (Join-Path $SscData $SscTipsOff)) -or -not @($SscTipList).Count) { return }
    $keys = $null
    $text = ''
    # In random order until one fits: the rest are never checked, and a tip's
    # requirements only until one fails (a program that is not there is the
    # slowest to look up).
    foreach ($entry in @(Get-Random -InputObject $SscTipList -Count $SscTipList.Count)) {
        $need, $tip = $entry -split '\|', 2
        $fits = $true
        foreach ($part in $need -split '\+') {
            if (-not (Test-SscTipNeed $part)) { $fits = $false; break }
        }
        if (-not $fits) { continue }
        foreach ($match in [regex]::Matches($tip, '\{(\w+)\}')) {
            if ($null -eq $keys) { $keys = Get-SscKeyMap }
            $name = $match.Groups[1].Value
            if (-not $keys[$name]) { $tip = ''; break }
            $tip = $tip.Replace($match.Value, $keys[$name][0])
        }
        $text = $tip
        if ($text) { break }
    }
    if (-not $text) { return }
    if ($null -eq $keys) { $keys = Get-SscKeyMap }
    $c = Get-SscColors
    $width = Get-SscColumns
    $lines = @(Format-SscWrap "SSC Tip: $text" ($width - 2) 3)
    if ($lines[0].StartsWith('SSC Tip:')) { $lines[0] = $c.tip + 'SSC Tip:' + $c.reset + $lines[0].Substring(8) }
    $lines
    # Commands in the shortcut color, keys in the key color, the rest dimmed,
    # with the same breakpoints as in Zsh. Clear screen only where a key does it.
    $tips = Get-SscName 'tips' 'tips'
    $dot = [char]0x00B7
    $d, $n, $k, $r = $c.dim, $c.name, $c.key, $c.reset
    $clear = if ($keys['ClearScreen']) { $keys['ClearScreen'][0] } else { '' }
    $more = "${d}More:$r $n$tips$r $d$dot Disable:$r $n$tips off$r"
    $short = "   $n$tips$r $d$dot$r $n$tips off$r"
    if (-not $clear) {
        if ($width -ge $tips.Length * 2 + 28) { "   $more" } else { $short }
    } elseif ($width -ge $tips.Length * 2 + 52) {
        "   $more $d$dot$r ${d}Clear screen:$r $k$clear$r"
    } elseif ($width -ge $tips.Length * 2 + 28) {
        "   $more"
        "   ${d}Clear screen:$r $k$clear$r"
    } else {
        "$short $d$dot$r $k$clear$r"
    }
}

function global:Get-SscSpeedText([switch]$Line) {
    # The startup time of this PowerShell, as measured when its profile loaded
    # (#72, #109): SSC's profile, and since the process started (which
    # includes PowerShell's own start; not on a reload). Secondary text.
    $c = Get-SscColors
    $text = "SSC's profile loaded in $global:SscLoadMs ms"
    if ($null -ne $global:SscReadyMs) { $text += "; PowerShell was ready $global:SscReadyMs ms after it started" }
    elseif ($global:SscLoadReload) { $text += ' (ssc reload)' }
    if ($Line) { "$($c.dim)$text.$($c.reset)" } else { "$text." }
}

function global:Invoke-SscSpeed {
    # ssc shell speed [on|off] (#109): show this session's startup time, or
    # show it at each new interactive PowerShell (off by default).
    $choice = if ($args.Count) { [string]$args[0] } else { '' }
    if ($args.Count -gt 1 -or $choice -notin '', 'on', 'off') { Write-Error 'Usage: ssc shell speed [on|off]'; return }
    if (-not $choice) { Get-SscSpeedText; return }
    if (Set-SscMarker 'shell-speed-pwsh' ($choice -eq 'on')) {
        if ($choice -eq 'on') { 'New PowerShell windows show how long they took to start. Turn it off with: ssc shell speed off' }
        else { 'New PowerShell windows no longer show their startup time. ssc shell speed still shows it.' }
    }
}

function global:Test-SscKeysWaiting {
    # Whether keys are already waiting behind the one PSReadLine handles now:
    # its own read-ahead queue (a private field, read only; without it, as
    # in other PSReadLine versions, the console's own buffer only).
    $type = [Microsoft.PowerShell.PSConsoleReadLine]
    if (-not (Get-Variable -Name SscReadAhead -Scope Global -ErrorAction Ignore)) {
        $global:SscReadAhead = @($type.GetField('_singleton', [Reflection.BindingFlags]'NonPublic,Static'),
            $type.GetField('_queuedKeys', [Reflection.BindingFlags]'NonPublic,Instance'))
    }
    try {
        if ($SscReadAhead[0] -and $SscReadAhead[1]) {
            $queue = $SscReadAhead[1].GetValue($SscReadAhead[0].GetValue($null))
            if ($queue -and $queue.Count) { return $true }
        }
    } catch { }
    try { return [Console]::KeyAvailable } catch { return $false }
}

function global:Invoke-SscEnter {
    # SSC's Enter (#110): a new line while pasted keys are waiting, else
    # PSReadLine's own AcceptLine.
    if (Test-SscKeysWaiting) { [Microsoft.PowerShell.PSConsoleReadLine]::AddLine() }
    else { [Microsoft.PowerShell.PSConsoleReadLine]::AcceptLine() }
}

function global:Set-SscPasteEnter {
    # Multiline paste (#110): Windows Terminal pastes as typed keys, and
    # PSReadLine runs each complete line at its Enter (PowerShell/PSReadLine
    # #1471: no bracketed paste). SSC's Enter adds a line instead while more
    # pasted keys are already waiting, so the block stays one input that the
    # last Enter (or yours) runs. Only on Windows, where a real console
    # showed it working, and only while Enter is still PSReadLine's
    # AcceptLine (or SSC's own); ssc shell paste off keeps PSReadLine's
    # Enter. Run at the first idle moment, not during startup (#72).
    if (-not $IsWindows -or -not (Get-Module -Name PSReadLine)) { return }
    try {
        $current = @(Get-PSReadLineKeyHandler -Chord Enter -ErrorAction Stop)
        $ours = $current.Count -eq 1 -and "$($current[0].Function)" -eq 'SscPasteEnter'
        if (Test-Path -LiteralPath (Join-Path $SscData 'shell-paste-off')) {
            if ($ours) { Set-PSReadLineKeyHandler -Chord Enter -Function AcceptLine }
        } elseif ($ours -or ($current.Count -eq 1 -and "$($current[0].Function)" -eq 'AcceptLine')) {
            Set-PSReadLineKeyHandler -Chord Enter -BriefDescription SscPasteEnter -Description 'Run the input; a pasted block stays one input (SSC, ssc shell paste off)' -ScriptBlock { Invoke-SscEnter }
        } else { return 'Enter has a binding of your own, so SSC leaves it.' }
    } catch { }
}

function global:Invoke-SscPaste {
    # ssc shell paste [on|off] (#110): whether a multiline paste stays one
    # input (on, the default on Windows) or runs line by line, as in stock
    # PowerShell. Takes effect now and in new windows.
    $choice = if ($args.Count) { [string]$args[0] } else { '' }
    if ($args.Count -gt 1 -or $choice -notin '', 'on', 'off') { Write-Error 'Usage: ssc shell paste [on|off]'; return }
    $off = Test-Path -LiteralPath (Join-Path $SscData 'shell-paste-off')
    if (-not $choice) {
        if (-not $IsWindows) { 'Pasting keeps PowerShell''s own behavior here; SSC changes it only on Windows.'; return }
        if ($off) { 'A pasted block runs line by line, as in stock PowerShell. Turn it back on with: ssc shell paste on' }
        else { 'A pasted block of several lines stays one input; Enter runs it. Turn it off with: ssc shell paste off' }
        return
    }
    if (Set-SscMarker 'shell-paste-off' ($choice -eq 'off')) {
        if (-not $IsWindows) { 'Saved. SSC changes pasting only on Windows.'; return }
        Set-SscPasteEnter
        if ($choice -eq 'on') { 'A pasted block of several lines stays one input; Enter runs it.' }
        else { 'A pasted block runs line by line again, as in stock PowerShell.' }
    }
}

function global:Show-SscStartup {
    # What a new interactive PowerShell shows: the overview, an empty line,
    # one tip, and an empty line before the first prompt, as SSC's Zsh does
    # (Oh My Posh adds that line itself only from the second prompt on).
    $greeting = -not (Test-Path -LiteralPath (Join-Path $SscData 'status-off')) -and [bool](Get-SscTool 'fastfetch')
    if ($greeting) { Show-SscStatus -Greeting }
    $tip = @(Show-SscStartupTip)
    if ($greeting -and $tip.Count) { '' }
    $tip
    # The update notice right below the tip, as in Zsh, and the check for the
    # next shells; neither in an SSH session (ssc update check still works).
    $notice = @()
    if (-not ($env:SSH_CONNECTION -or $env:SSH_CLIENT -or $env:SSH_TTY)) {
        $notice = @(Show-SscUpdateNotice)
        if ($notice.Count -and $greeting -and -not $tip.Count) { '' }
        $notice
        Start-SscUpdateCheck
    }
    if ($greeting -or $tip.Count -or $notice.Count) { '' }
}

# myip (#94). The local addresses come from .NET's own interface list, as in
# Jon LaBelle's Get-IPAddress (pwsh-profile, b6ffa2b, Functions/NetworkAndDns/
# Get-IPAddress.ps1; used as a reference, no code copied). The public address
# is asked of api.ipify.org only when you run myip, within 5 seconds in all.
function global:Get-SscLocalIPv4 {
    try {
        foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            if ($nic.OperationalStatus -ne 'Up' -or "$($nic.NetworkInterfaceType)" -in 'Loopback', 'Tunnel') { continue }
            foreach ($unicast in $nic.GetIPProperties().UnicastAddresses) {
                $address = $unicast.Address
                if ($address.AddressFamily -ne 'InterNetwork' -or [Net.IPAddress]::IsLoopback($address)) { continue }
                [pscustomobject]@{ Interface = $nic.Name; Address = $address.ToString() }
            }
        }
    } catch { }
}

function global:ConvertTo-SscIPv4([string]$Text) {
    # A dotted IPv4 address, or $null for anything else (an error page, say).
    $text = "$Text".Trim()
    $address = $null
    if ($text -match '^\d{1,3}(\.\d{1,3}){3}$' -and [Net.IPAddress]::TryParse($text, [ref]$address)) { return $address.ToString() }
    $null
}

function global:Get-SscPublicIPv4([int]$Seconds = 5) {
    $client = [Net.Http.HttpClient]::new()
    $client.Timeout = [TimeSpan]::FromSeconds($Seconds)
    try { ConvertTo-SscIPv4 $client.GetStringAsync('https://api.ipify.org').GetAwaiter().GetResult() }
    catch { $null }
    finally { $client.Dispose() }
}

function global:Show-SscIp {
    if ($args.Count) { Write-Error 'Usage: myip'; return }
    $local = @(Get-SscLocalIPv4)
    $public = Get-SscPublicIPv4
    ''
    'Network'
    if ($local.Count) {
        foreach ($item in $local) { 'Local IPv4     {0}  ({1})' -f $item.Address, $item.Interface }
    } else {
        'Local IPv4     Unavailable (no network connection is up)'
    }
    if ($public) { "Public IPv4    $public" } else { 'Public IPv4    Unavailable (api.ipify.org did not answer)' }
    ''
}

function global:Start-SscAdmin {
    # admin (#94, Windows): PowerShell 7 as administrator in a new window,
    # through Windows' own prompt (UAC). This PowerShell stays as it was;
    # nothing is elevated in it. The new window starts in this folder when it
    # is a local folder, else in your home folder.
    if (-not $IsWindows) { Write-Error 'admin is for Windows. On macOS and Linux, use sudo.'; return }
    if ($args.Count) { Write-Error 'Usage: admin'; return }
    if (Test-SscElevated) { 'This PowerShell already runs as administrator.'; return }
    $folder = $HOME
    $location = Get-Location
    if ($location.Provider.Name -eq 'FileSystem' -and $location.ProviderPath -match '^[A-Za-z]:\\') {
        try {
            if ([IO.DriveInfo]::new($location.ProviderPath.Substring(0, 1)).DriveType -ne 'Network') { $folder = $location.ProviderPath }
        } catch { }
    }
    # -WorkingDirectory of pwsh itself: Windows starts an elevated program
    # in System32 whatever Start-Process asks.
    $folder = $folder.TrimEnd('\') + '\.'
    try {
        # The same pwsh as this one, so -NoProfileLoadTime (7.3+) is known to work (#109).
        $quiet = if ($PSVersionTable.PSVersion -ge [version]'7.3') { @('-NoProfileLoadTime') } else { @() }
        Start-Process -FilePath (Get-Process -Id $PID).Path -Verb RunAs -ArgumentList (@('-NoLogo') + $quiet + @('-WorkingDirectory', ('"' + $folder + '"'))) -ErrorAction Stop
    } catch {
        'Canceled: no administrator PowerShell was started (Windows asked and it was declined, or it failed).'
        return
    }
    'PowerShell 7 as administrator opened in a new window. exit closes it; this one stays as it was.'
}

function global:Join-SscPath([string]$Current, [string]$Machine, [string]$User) {
    # Windows PATH for this session: CURRENT as it is, then the entries of the
    # saved MACHINE and USER PATH it lacks (as the installer adds them after
    # installing). Nothing is removed or reordered.
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in "$Current" -split ';') { [void]$seen.Add([Environment]::ExpandEnvironmentVariables($entry.Trim()).TrimEnd('\')) }
    $new = [Collections.Generic.List[string]]::new()
    foreach ($entry in @("$Machine" -split ';') + @("$User" -split ';')) {
        $value = [Environment]::ExpandEnvironmentVariables($entry.Trim())
        if ($value -and $seen.Add($value.TrimEnd('\'))) { $new.Add($value) }
    }
    if (-not $new.Count) { return "$Current" }
    ("$Current".TrimEnd(';') + ';' + ($new -join ';')).TrimStart(';')
}

function global:Invoke-SscReload {
    # SSC's profile again in this same PowerShell: the process, your history,
    # variables and commands stay, and your main profile does not run again.
    # profile.local.ps1 does run again; its functions and aliases are kept.
    if (-not (Test-Path -LiteralPath $SscProfile)) {
        Write-Error "SSC reload: $SscProfile is missing. Run ssc update to repair it."
        return
    }
    # (Names without Ssc: the profile removes its own Ssc* helper variables.)
    # The script block itself: a redefined function changes its FunctionInfo in place.
    # Programs installed since this PowerShell started (#94): only here, on
    # an explicit reload, never at startup. The PATH listing is built again,
    # and on Windows the saved user and machine PATH entries this session
    # lacks are added after its own, as a new tab would have them; nothing
    # is removed or saved.
    Remove-Variable -Name SscPathNames -Scope Global -ErrorAction Ignore
    if ($IsWindows) {
        $env:PATH = Join-SscPath $env:PATH ([Environment]::GetEnvironmentVariable('Path', 'Machine')) ([Environment]::GetEnvironmentVariable('Path', 'User'))
    }
    $promptBefore = (Get-Item -LiteralPath Function:prompt -ErrorAction Ignore) | ForEach-Object ScriptBlock
    $ourPromptBefore = $SscPromptText
    $global:SscReloading = $true
    try { . $SscProfile }
    finally { $global:SscReloading = $false }
    # A prompt of your own, set after SSC's, stays. (After the first prompt,
    # Oh My Posh and zoxide leave the prompt as it is anyway.)
    if ($promptBefore -and $promptBefore.ToString() -ne $ourPromptBefore) {
        Set-Item -LiteralPath Function:global:prompt -Value $promptBefore
    }
    'SSC reloaded in this PowerShell.'
}

function global:Edit-SscLocal {
    # ssc edit: your own settings, which SSC loads and never changes.
    $file = Join-Path $PSScriptRoot 'profile.local.ps1'
    if (-not (Test-Path -LiteralPath $file)) {
        Set-Content -LiteralPath $file -Encoding utf8 -Value @(
            '# Your own PowerShell settings. SSC loads this file before its shortcuts and never changes it.'
            '# Your functions and aliases win over SSC''s. To skip SSC shortcuts by name:'
            '# $SscSkipShortcuts = @(''ll'', ''o'')'
        )
    }
    $editor = if ($env:VISUAL) { $env:VISUAL } elseif ($env:EDITOR) { $env:EDITOR } else { '' }
    if ($editor -and -not $IsWindows) { & /bin/sh -c "$editor `"`$1`"" ssc-edit $file }
    elseif ($editor) { & cmd.exe /c "$editor `"$file`"" }
    elseif (-not $IsWindows -and (Get-SscTool 'nano')) { & (Get-SscTool 'nano').Source $file }
    elseif ($IsWindows) { & notepad.exe $file }
    else { Write-Error "No editor found. Set EDITOR, or edit $file yourself."; return }
    'Type ssc reload to use your changes.'
}

function global:Get-SscInstalledVersion {
    # The release get.ps1 installed on Windows (a vX.Y.Z version), or ''.
    $file = Join-Path $SscData 'version'
    $version = if (Test-Path -LiteralPath $file) { "$(Get-Content -LiteralPath $file -TotalCount 1)".Trim() } else { '' }
    if (-not (Test-Path -LiteralPath $file)) {
        # A first installation can stop after its profile block but before
        # its version marker. Its staged recovery entry is still verifiable.
        try {
            $record = Get-Content -Raw -LiteralPath (Join-Path $SscData 'windows.json') -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            foreach ($key in 'installer', 'installerPending') {
                if ($record.PSObject.Properties[$key] -and $record.$key) { $version = "$($record.$key.version)"; break }
            }
        } catch { }
    }
    if (ConvertTo-SscVersionKey $version) { $version } else { '' }
}

function global:Test-SscReleaseSum([byte[]]$Bytes, [string]$Sums, [string]$Name) {
    # Whether BYTES have the SHA-256 that the release's SHA256SUMS lists for NAME.
    $sha = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant()
    $line = "(?m)^([0-9a-f]{64}) [ *]$([regex]::Escape($Name))\r?$"
    [bool]($Sums -match $line -and $Matches[1] -ceq $sha)
}

function global:Get-SscReleaseFiles([string]$Base) {
    # get.ps1 and SHA256SUMS from the release at BASE, over HTTPS. Returns
    # @{ Bytes; Sums }, or @{ Error } that tells a release without them
    # (HTTP 404) from a network problem.
    $client = [Net.Http.HttpClient]::new()
    $client.Timeout = [TimeSpan]::FromSeconds(60)
    try {
        $bytes = $client.GetByteArrayAsync("$Base/get.ps1").GetAwaiter().GetResult()
        $sums = $client.GetStringAsync("$Base/SHA256SUMS").GetAwaiter().GetResult()
        @{ Bytes = $bytes; Sums = $sums }
    } catch {
        $problem = $_.Exception
        while ($problem.InnerException -and $problem -isnot [Net.Http.HttpRequestException]) { $problem = $problem.InnerException }
        if ($problem -is [Net.Http.HttpRequestException] -and $problem.StatusCode -eq [Net.HttpStatusCode]::NotFound) {
            @{ Error = 'missing' }
        } else {
            @{ Error = "$($problem.Message)" }
        }
    } finally { $client.Dispose() }
}

function global:Get-SscWindowsInstaller([string]$Version) {
    # The release's get.ps1 (VERSION, else the latest release) for ssc update
    # on Windows, and for restore and default-shell without SSC's local copy:
    # the file the documented install runs, from GitHub over HTTPS, and run
    # only if it matches the release's SHA256SUMS. Returns @{ Text; Version },
    # or nothing after an error.
    $base = 'https://github.com/Hype-Cloud/sexy-shell-config/releases/' + $(if ($Version) { "download/$Version" } else { 'latest/download' })
    $files = Get-SscReleaseFiles $base
    if ($files.ContainsKey('Error') -and $files.Error -eq 'missing') {
        $which = if ($Version) { "SSC $Version" } else { 'the latest SSC release' }
        Write-Error "SSC: GitHub has no installer for $which (HTTP 404 Not Found): that release is not published (a test build, say) or was removed."
        return
    }
    if ($files.ContainsKey('Error')) {
        Write-Error "SSC: Could not download the SSC installer ($($files.Error)). Check your internet connection and try again."
        return
    }
    if (-not (Test-SscReleaseSum $files.Bytes $files.Sums 'get.ps1')) {
        Write-Error 'SSC: The downloaded installer does not match the release''s SHA256SUMS, so it does not run.'
        return
    }
    $text = [Text.Encoding]::UTF8.GetString($files.Bytes).TrimStart([char]0xFEFF)
    $release = if ($text -match "(?m)^\s*\`$version = '(v[^']+)'") { $Matches[1] } else { '' }
    if (-not (ConvertTo-SscVersionKey $release) -or ($Version -and $release -cne $Version)) {
        Write-Error 'SSC: The verified installer does not identify the requested release, so it does not run.'
        return
    }
    @{ Text = $text; Version = $release }
}

function global:Get-SscLocalInstaller([string]$Version) {
    # SSC's local copy of the installed release's get.ps1, which get.ps1
    # keeps (#107): ssc restore and default-shell work with it offline and for
    # a release that is not published. Used only while the record names it
    # for VERSION and it has the SHA-256 that the record has. Returns
    # @{ Text; Version; Path }, or @{ Problem } with what is wrong.
    $entries = @()
    try {
        $record = Get-Content -Raw -LiteralPath (Join-Path $SscData 'windows.json') -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        foreach ($key in 'installer', 'installerPrevious', 'installerPending') {
            if ($record.PSObject.Properties[$key] -and $record.$key) { $entries += $record.$key }
        }
    } catch { }
    $problem = 'SSC has no local copy of its installer (it was set up before SSC kept one).'
    foreach ($entry in $entries) {
        if (-not $entry.PSObject.Properties['file'] -or -not $entry.PSObject.Properties['version'] -or -not $entry.PSObject.Properties['sha256']) {
            $problem = 'SSC has an incomplete local recovery record; no unverified copy was run.'
            continue
        }
        $file = "$($entry.file)"; $recorded = "$($entry.version)"; $sum = "$($entry.sha256)"
        if ($file -notmatch '^get-v[0-9A-Za-z.-]+\.ps1$') { continue }
        $path = Join-Path (Join-Path $SscData 'installer') $file
        if ($recorded -cne $Version) {
            $problem = "SSC's local copy of its installer is for SSC $recorded, not the installed $Version (an update did not finish)."
            continue
        }
        try { $bytes = [IO.File]::ReadAllBytes($path) } catch {
            $problem = "SSC's local copy of its installer is missing ($path)."
            continue
        }
        $sha = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
        $text = [Text.Encoding]::UTF8.GetString($bytes)
        if ($sha -cne $sum -or $text -notmatch "(?m)^    \`$version = '$([regex]::Escape($Version))'\r?$") {
            $problem = "SSC's local copy of its installer ($path) is not the file SSC wrote, so it does not run."
            continue
        }
        return @{ Text = $text; Version = $Version; Path = $path }
    }
    @{ Problem = $problem }
}

function global:Invoke-SscWindowsInstaller([string]$Version, [hashtable]$Options, [switch]$Offline) {
    # Runs the installed release's get.ps1 with OPTIONS in this PowerShell,
    # as irm | iex does: SSC's local copy, else the same release from GitHub.
    # Never another release (#107): without a known version, nothing runs.
    # OFFLINE (ssc restore --offline): only the local copy, never a download.
    if (-not $Version) {
        Write-Error "SSC: SSC cannot tell which release is installed ($(Join-Path $SscData 'version') is missing). Run get.ps1 as INSTALLATION.md (Windows) describes."
        $global:LASTEXITCODE = 1
        return
    }
    $installer = Get-SscLocalInstaller $Version
    if (-not $installer.ContainsKey('Text')) {
        if ($Options.ContainsKey('DefaultShell')) {
            $global:LASTEXITCODE = 1
            Write-Error "SSC default-shell: $($installer.Problem) Repair the installed local recovery copy with the matching verified build. No installer was downloaded and no Terminal setting was changed."
            return
        }
        if ($Offline) {
            $global:LASTEXITCODE = 1
            Write-Error "SSC restore --offline: $($installer.Problem) Nothing was downloaded and nothing was changed. Run ssc restore without --offline to download the same release, or run the get.ps1 of SSC $Version (the same build) with -Restore."
            return
        }
        Write-Warning "SSC: $($installer.Problem) Downloading the installer of SSC $Version from GitHub instead."
        $installer = Get-SscWindowsInstaller $Version
        if (-not $installer) {
            Write-Error 'SSC: Without the network or a published release, run ssc update (or get.ps1 again) once you can: SSC then keeps a local copy of its installer.'
            $global:LASTEXITCODE = 1
            return
        }
    }
    & ([scriptblock]::Create($installer.Text)) @Options
}

function global:Get-SscWslDistributions {
    # The WSL distributions with SSC's Windows Terminal profile, from the
    # record get.ps1 keeps: SSC installed Zsh there.
    $record = Join-Path $SscData 'windows.json'
    if (-not (Test-Path -LiteralPath $record)) { return }
    try { $saved = Get-Content -Raw -LiteralPath $record | ConvertFrom-Json } catch { return }
    foreach ($entry in @($saved.profiles)) {
        try { $item = @((Get-Content -Raw -LiteralPath "$($entry.file)" | ConvertFrom-Json).profiles)[0] } catch { continue }
        if ("$($item.commandline)" -match '^wsl\.exe --distribution ([A-Za-z0-9._-]+) ') { $Matches[1] }
    }
}

function global:Get-SscWslRegistrations {
    # The WSL distributions registered for this account, from its registry:
    # name, whether it is WSL's default, and whether its first-run account
    # exists (DefaultUid is not root). No wsl.exe and nothing started (#94).
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss'
    $values = Get-ItemProperty -LiteralPath $key -ErrorAction Ignore
    $default = if ($values -and $values.PSObject.Properties['DefaultDistribution']) { [string]$values.DefaultDistribution } else { '' }
    foreach ($item in @(Get-ChildItem -LiteralPath $key -ErrorAction Ignore)) {
        $entry = Get-ItemProperty -LiteralPath $item.PSPath -ErrorAction Ignore
        if (-not $entry -or -not $entry.PSObject.Properties['DistributionName']) { continue }
        [pscustomobject]@{
            Name = [string]$entry.DistributionName
            Guid = [string]$item.PSChildName
            Version = $(if ($entry.PSObject.Properties['Version']) { [int]$entry.Version } else { 0 })
            Default = ($item.PSChildName -eq $default)
            HasUser = [bool]($entry.PSObject.Properties['DefaultUid'] -and [int64]$entry.DefaultUid -ne 0 -and (-not $entry.PSObject.Properties['RunOOBE'] -or -not $entry.RunOOBE))
        }
    }
}

function global:Get-SscZshPreference {
    # The distribution ssc shell zsh opens when none is named, if the user
    # chose one (ssc shell zsh --default NAME); otherwise WSL's default.
    $file = Join-Path $SscData 'zsh-distribution'
    $name = try { ([IO.File]::ReadAllText($file)).Trim() } catch { '' }
    if ($name -match '^[A-Za-z0-9][A-Za-z0-9._-]*$') { $name } else { '' }
}

function global:Invoke-SscProbe([string]$File, [string[]]$Arguments, [int]$Milliseconds = 15000) {
    # Explicit read-only discovery only. No output/profile, bounded process
    # and pipe waits; a timeout or nonzero exit never means an eligible target.
    $process = $null
    try {
        $start = [Diagnostics.ProcessStartInfo]::new($File)
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $start.RedirectStandardInput = $true
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        foreach ($argument in $Arguments) { $start.ArgumentList.Add($argument) }
        $process = [Diagnostics.Process]::Start($start)
        $process.StandardInput.Close()
        $out = $process.StandardOutput.ReadToEndAsync()
        $err = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($Milliseconds)) { $process.Kill($true); return $false }
        if (-not [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($out, $err), 1000)) { return $false }
        return $process.ExitCode -eq 0
    } catch { return $false }
    finally { if ($process) { $process.Dispose() } }
}

function global:Test-SscWslZsh([string]$Name) {
    # Never start an unknown, root-only, WSL1 or uninitialized registration.
    # All probes run as its ordinary default user and read configuration only.
    $registered = @(Get-SscWslRegistrations | Where-Object { $_.Name -ceq $Name })
    if ($registered.Count -ne 1 -or -not $registered[0].HasUser -or $registered[0].Version -ne 2) { return $false }
    $wsl = Get-SscTool 'wsl'
    if (-not $wsl) { return $false }
    $check = @'
test -x /usr/bin/zsh && test "$(id -u)" -ne 0 && test -r "$HOME/.zshrc" && test -r "$HOME/.ssc-brew.zsh" || exit 1
. /etc/os-release
case "$ID" in ubuntu|debian) ;; *) exit 1 ;; esac
python3 -c 'import json, os, pathlib, re; h=pathlib.Path.home(); d=pathlib.Path(os.environ.get("XDG_DATA_HOME") or h/".local/share"); s=json.loads((d/"ssc/state.json").read_text()); assert d.is_absolute() and isinstance(s, dict) and isinstance(s.get(".zshrc"), dict) and re.fullmatch("[0-9a-f]{64}", s[".zshrc"].get("sha256", "")); assert "_ssc_data=" in (h/".zshrc").read_text()'
'@
    Invoke-SscProbe $wsl.Source @('--distribution', $Name, '--exec', '/bin/sh', '-c', $check)
}

function global:Show-SscZshTargets {
    # ssc shell zsh --list: the registered distributions, which one WSL and
    # SSC would open, and where SSC's Zsh is set up (checking can start them).
    $registered = @(Get-SscWslRegistrations)
    $preferred = Get-SscZshPreference
    if (-not $registered.Count) { 'No WSL distribution is registered for your account.'; return }
    'Checking each distribution for SSC (this can start a stopped one)...'
    foreach ($item in $registered) {
        $notes = @()
        if ($item.Default) { $notes += 'WSL default' }
        if ($item.Name -eq $preferred) { $notes += 'ssc shell zsh default' }
        $state = if ($item.Version -ne 2) { 'not eligible (WSL2 required)' } elseif (-not $item.HasUser) { 'not set up yet' } elseif (Test-SscWslZsh $item.Name) { "SSC's Zsh" } else { 'no SSC' }
        '  {0,-24} {1}{2}' -f $item.Name, $state, $(if ($notes) { " ($($notes -join ', '))" } else { '' })
    }
    if (-not $preferred) { 'ssc shell zsh opens the WSL default when SSC is set up there. ssc shell zsh --default NAME chooses another.' }
}

function global:Set-SscZshPreference([string]$Name) {
    # ssc shell zsh --default [NAME] / --reset-default: only SSC's own
    # preference; WSL's default, Windows Terminal and login shells stay.
    $file = Join-Path $SscData 'zsh-distribution'
    if (-not $Name) {
        $preferred = Get-SscZshPreference
        if ($preferred) { "ssc shell zsh opens $preferred. ssc shell zsh --reset-default goes back to WSL's default." }
        else { "ssc shell zsh opens WSL's default distribution when SSC is set up there (no distribution chosen)." }
        return
    }
    if ($Name -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') { Write-Error "ssc shell zsh: $Name is not a WSL distribution name."; return }
    $registered = @(Get-SscWslRegistrations)
    if ($registered.Count -and @($registered | Where-Object { $_.Name -eq $Name }).Count -eq 0) {
        Write-Error "ssc shell zsh: $Name is not registered in WSL. ssc shell zsh --list shows the distributions."
        return
    }
    New-Item -ItemType Directory -Force -Path $SscData | Out-Null
    [IO.File]::WriteAllText($file, "$Name`n")
    "ssc shell zsh opens $Name from now on. ssc shell zsh --reset-default goes back to WSL's default."
}

function global:Get-SscTerminalDefaultZsh {
    # The distribution of SSC's Zsh profile that new Windows Terminal tabs
    # open (#94), read only: the one settings file's top-level defaultProfile,
    # matched by GUID to a WSL profile in SSC's ownership record whose
    # fragment is still SSC's. '' when the default is something else, or
    # SSC cannot tell (two settings files, two defaultProfile keys).
    $files = @(foreach ($relative in 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json',
            'Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json',
            'Microsoft\Windows Terminal\settings.json') {
        $path = Join-Path $env:LOCALAPPDATA $relative
        if (Test-Path -LiteralPath $path -PathType Leaf) { $path }
    })
    if ($files.Count -ne 1) { return '' }
    try { $text = [IO.File]::ReadAllText($files[0]) } catch { return '' }
    $found = @([regex]::Matches($text, '"defaultProfile"\s*:\s*"(\{[0-9A-Fa-f-]{36}\})"'))
    if ($found.Count -ne 1) { return '' }
    $guid = $found[0].Groups[1].Value
    try { $record = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $SscData 'windows.json'))) } catch { return '' }
    foreach ($entry in @($record.profiles)) {
        if (-not $entry.PSObject.Properties['guid'] -or "$($entry.guid)" -ne $guid) { continue }
        $kind = if ($entry.PSObject.Properties['kind']) { "$($entry.kind)" } else { '' }
        if (-not $entry.PSObject.Properties['target'] -or ($kind -and $kind -cne 'wsl' -and $kind -cne 'wsl-native')) { return '' }
        try {
            $item = @((ConvertFrom-Json -InputObject ([IO.File]::ReadAllText("$($entry.file)"))).profiles)[0]
            if ($kind -ceq 'wsl-native') {
                # Windows Terminal's own profile, with SSC's font (#109).
                if ("$($item.updates)" -ne $guid) { return '' }
            } elseif ("$($item.guid)" -ne $guid -or "$($item.commandline)" -cne "wsl.exe --distribution $($entry.target) --cd ~ --exec /usr/bin/zsh -l") { return '' }
        } catch { return '' }
        return [string]$entry.target
    }
    ''
}

function global:Enter-SscWslZsh([string]$Name) {
    # ssc shell zsh on Windows: SSC's Zsh in WSL in this tab, as SSC's
    # Terminal profile starts it; exit comes back to this PowerShell. Which
    # distribution (#94): the one named; else the one chosen with --default;
    # else WSL's default when SSC's Zsh is set up there; else a choice among
    # those that have it. A named or chosen one that does not work is never
    # replaced by another.
    $wsl = Get-SscTool 'wsl'
    if (-not $wsl) { Write-Error 'ssc shell zsh: WSL is not available.'; return }
    $registered = @(Get-SscWslRegistrations)
    $target = $Name
    $why = ''
    if (-not $target) {
        $target = Get-SscZshPreference
        if ($target) { $why = " It is the distribution chosen with ssc shell zsh --default; ssc shell zsh --reset-default goes back to WSL's default." }
    }
    if ($target) {
        if (@($registered | Where-Object { $_.Name -ceq $target }).Count -ne 1) {
            Write-Error "ssc shell zsh: $target is not registered in WSL.$why ssc shell zsh --list shows the distributions."
            return
        }
        if (-not (Test-SscWslZsh $target)) {
            Write-Error "ssc shell zsh: SSC's Zsh is not set up in $target. To install it, run get.ps1 -Distribution $target.$why"
            return
        }
    } else {
        $default = $registered | Where-Object { $_.Default } | Select-Object -First 1
        # #94 order: SSC's Zsh profile that new Terminal tabs open, then WSL's default.
        $terminal = Get-SscTerminalDefaultZsh
        if ($terminal -and @($registered | Where-Object { $_.Name -ceq $terminal -and $_.HasUser -and $_.Version -eq 2 }).Count -eq 1 -and (Test-SscWslZsh $terminal)) {
            $target = $terminal
        } elseif ($default -and $default.HasUser -and (Test-SscWslZsh $default.Name)) {
            $target = $default.Name
        } else {
            # SSC's Terminal profiles and the other set-up distributions, checked now.
            $names = @(@($registered | Where-Object { $_.HasUser -and $_.Version -eq 2 } | ForEach-Object { $_.Name }) |
                Where-Object { $_ -and (-not $default -or $_ -ne $default.Name) } | Select-Object -Unique)
            $found = @($names | Where-Object { Test-SscWslZsh $_ })
            $lead = if ($default) { "SSC's Zsh is not set up in WSL's default distribution, $($default.Name). " } else { '' }
            if (-not $found.Count) {
                $where = if ($default) { " -Distribution $($default.Name)" } else { '' }
                Write-Error "ssc shell zsh: $($lead)SSC's Zsh is not set up in WSL. To install it, run get.ps1$where (see INSTALLATION.md, Windows)."
                return
            }
            if (-not $default -and $found.Count -eq 1) {
                $target = $found[0]
            } elseif (-not (Test-SscTerminal)) {
                Write-Error "ssc shell zsh: $($lead)It is set up in: $($found -join ', '). Name one (ssc shell zsh $($found[0])) or choose it for good: ssc shell zsh --default $($found[0])"
                return
            } else {
                if ($lead) { $lead.Trim() }
                for ($i = 0; $i -lt $found.Count; $i++) { "  $($i + 1)) $($found[$i])" }
                $answer = "$(Read-Host "Open which one? [1-$($found.Count), Enter to cancel]")".Trim()
                if ($answer -notmatch '^[0-9]+$' -or [int]$answer -lt 1 -or [int]$answer -gt $found.Count) { 'Canceled.'; return }
                $target = $found[[int]$answer - 1]
                "To open it without asking: ssc shell zsh --default $target"
            }
        }
    }
    "Zsh in $target. Type exit (or ssc pwsh) to come back to PowerShell."
    # The Zsh knows it was started from this PowerShell, so its ssc pwsh
    # ends it instead of starting another PowerShell (WSLENV passes the
    # variable into WSL; both are put back afterwards).
    $savedParent = $env:SSC_SHELL_PARENT
    $savedWslEnv = $env:WSLENV
    $env:SSC_SHELL_PARENT = "win:$PID"
    $env:WSLENV = (@(@("$savedWslEnv" -split ':') | Where-Object { $_ -and $_ -notmatch '^SSC_SHELL_PARENT(/|$)' }) + 'SSC_SHELL_PARENT/u') -join ':'
    try { Invoke-SscKeepTitle { & $wsl.Source --distribution $target --cd '~' --exec /usr/bin/zsh -l } }
    finally {
        if ($null -eq $savedParent) { Remove-Item -LiteralPath Env:SSC_SHELL_PARENT -ErrorAction Ignore } else { $env:SSC_SHELL_PARENT = $savedParent }
        if ($null -eq $savedWslEnv) { Remove-Item -LiteralPath Env:WSLENV -ErrorAction Ignore } else { $env:WSLENV = $savedWslEnv }
    }
}

function global:Switch-SscShell {
    # ssc shell zsh|pwsh: this tab in Zsh or back in PowerShell 7, without
    # stacking shells. SSC returns only to a parent that it started this shell
    # from (SSC_SHELL_PARENT names it); otherwise it starts the other shell
    # from here, and its ssc shell pwsh comes back to this PowerShell.
    $most = if ($IsWindows -and $args.Count -and $args[0] -eq 'zsh') { if ($args.Count -gt 1 -and "$($args[1])" -eq '--default') { 3 } else { 2 } } else { 1 }
    $usage = if ($IsWindows) { 'Usage: ssc shell zsh [distribution|--list|--default [distribution]|--reset-default] or ssc shell pwsh' } else { 'Usage: ssc shell zsh or ssc shell pwsh' }
    if ($args.Count -lt 1 -or $args.Count -gt $most -or $args[0] -notin 'pwsh', 'ps', 'zsh') {
        Write-Error $usage
        return
    }
    if ($args[0] -in 'pwsh', 'ps') { 'This tab is already in PowerShell 7.'; return }
    if ($IsWindows) {
        $option = if ($args.Count -gt 1) { [string]$args[1] } else { '' }
        # Started from SSC's Zsh in WSL with its ssc pwsh (#94): ssc shell
        # zsh, without a name or with that distribution's, goes back to it.
        $parentWsl = Get-Variable -Name SscShellWsl -Scope Global -ValueOnly -ErrorAction Ignore
        if ($parentWsl -and -not $option.StartsWith('-') -and (-not $option -or $option -eq $parentWsl)) { exit 0 }
        switch -CaseSensitive ($option) {
            '--list' { Show-SscZshTargets; return }
            '--default' { Set-SscZshPreference $(if ($args.Count -eq 3) { [string]$args[2] }); return }
            '--reset-default' {
                Remove-Item -LiteralPath (Join-Path $SscData 'zsh-distribution') -ErrorAction Ignore
                "ssc shell zsh opens WSL's default distribution again when SSC is set up there."
                return
            }
        }
        if ($option.StartsWith('-')) { Write-Error $usage; return }
        Enter-SscWslZsh $option
        return
    }
    $parent = (Get-Process -Id $PID).Parent
    $parentName = if ($parent) { $parent.ProcessName -replace '^-', '' } else { '' }
    if ($parentName -eq 'zsh' -and $env:SSC_SHELL_PARENT -eq "$($parent.Id)") { exit 0 }
    if ($parentName -eq 'zsh') {
        'This PowerShell was started from Zsh without SSC. Type exit to go back to it.'
        return
    }
    $zsh = Get-SscTool 'zsh'
    if (-not $zsh) {
        Write-Error 'Zsh is not installed.'
        return
    }
    $saved = $env:SSC_SHELL_PARENT
    $env:SSC_SHELL_PARENT = "$PID"
    try { Invoke-SscKeepTitle { & $zsh.Source -l } }
    finally {
        if ($null -eq $saved) { Remove-Item -LiteralPath Env:SSC_SHELL_PARENT -ErrorAction Ignore }
        else { $env:SSC_SHELL_PARENT = $saved }
    }
}

function global:Invoke-SscDefaultShell {
    # ssc default-shell: the same script as in Zsh, so both share one record.
    if ($IsWindows) {
        # get.ps1 -DefaultShell of the installed release: one record with the setup.
        $names = @($args | ForEach-Object { [string]$_ })
        # restore --original: the default from before SSC; restore alone
        # undoes SSC's most recent change (#94).
        $original = $names.Count -eq 2 -and $names[0] -ceq 'restore' -and $names[1] -ceq '--original'
        if ($original) { $names = @('restore') }
        $choice = if ($names.Count) { $names[0] } else { 'show' }
        # ssc default-shell Debian is ssc default-shell zsh Debian (#94): a
        # WSL distribution's exact name; the subcommands keep their meaning.
        if ($names.Count -eq 1 -and $choice -notin 'show', 'pwsh', 'zsh', 'restore' -and $choice -match '^[A-Za-z0-9][A-Za-z0-9._-]*$') {
            $names = @('zsh', $choice)
            $choice = 'zsh'
        }
        if ($choice -notin 'show', 'pwsh', 'zsh', 'restore' -or $names.Count -gt 2 -or ($names.Count -eq 2 -and $choice -ne 'zsh')) {
            Write-Error 'Usage: ssc default-shell [pwsh|zsh [distribution]|DISTRIBUTION|restore [--original]]'
            return
        }
        $options = @{ DefaultShell = $(if ($original) { 'original' } else { $choice }) }
        if ($names.Count -eq 2) { $options.Distribution = $names[1] }
        Invoke-SscWindowsInstaller (Get-SscInstalledVersion) $options
        return
    }
    $script = Join-Path $HOME '.ssc-default-shell.sh'
    if (-not (Test-Path -LiteralPath $script)) {
        Write-Error "SSC default-shell: $script is missing. Run ssc update to repair it."
        return
    }
    & /bin/sh $script @args
}

function global:Invoke-SscExplorer {
    # ssc explorer (#94): Explorer's Run with PowerShell 7 for .ps1 files,
    # through get.ps1 -Explorer of the installed release (one record).
    if (-not $IsWindows) { Write-Error 'ssc explorer is for Windows.'; return }
    $choice = switch -CaseSensitive (@($args | ForEach-Object { [string]$_ }) -join ' ') {
        { $_ -cin '', 'show' } { 'show'; break }
        { $_ -cin 'on', 'off' } { $_; break }
        'noexit on' { 'noexit-on'; break }
        'noexit off' { 'noexit-off'; break }
        default { '' }
    }
    if (-not $choice) { Write-Error 'Usage: ssc explorer [show|on|off] or ssc explorer noexit on|off'; return }
    Invoke-SscWindowsInstaller (Get-SscInstalledVersion) @{ Explorer = $choice }
}

function global:ConvertTo-SscVersionKey([string]$Version) {
    # vX.Y.Z or vX.Y.Z-beta.N / -rc.N as numbers to compare, as config/zshrc does.
    if ($Version -notmatch '^v(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})(?:-(beta|rc)\.([1-9][0-9]{0,3}))?$') {
        return $null
    }
    $rank = if ($Matches[4] -eq 'beta') { 1 } elseif ($Matches[4] -eq 'rc') { 2 } else { 3 }
    , @([long]$Matches[1], [long]$Matches[2], [long]$Matches[3], $rank, [long]('0' + $Matches[5]))
}

function global:Test-SscNewer([string]$A, [string]$B) {
    # Whether release A is newer than release B.
    # (Not $a and $b: PowerShell's names ignore case, so they are $A and $B.)
    $first = ConvertTo-SscVersionKey $A
    $second = ConvertTo-SscVersionKey $B
    if (-not $first -or -not $second) { return $false }
    for ($i = 0; $i -lt 5; $i++) { if ($first[$i] -ne $second[$i]) { return $first[$i] -gt $second[$i] } }
    $false
}

# Update notices (#94), as SSC's Zsh shows them (#12, config/zshrc). At most
# once a day an interactive PowerShell asks GitHub, in a separate process
# that prints nothing, which stable release is the latest; later shells show
# a short notice while it is newer than this installation. Nothing about this
# computer is sent, nothing is downloaded or installed, and ssc update notify
# off stops the requests themselves. Startup only reads small files. On macOS
# and Linux the files are the ones SSC's Zsh uses (one installation); on
# Windows a release counts only if it has the Windows installer (get.ps1).
$global:SscUpdates = Join-Path $SscData 'updates'  # latest, checked, dismissed, notify-off
$global:SscReleases = 'https://github.com/Hype-Cloud/sexy-shell-config/releases'

function global:Test-SscPresent([string]$Path) {
    # Whether PATH exists, also as a link to nothing.
    [IO.File]::Exists($Path) -or [IO.Directory]::Exists($Path) -or [bool][IO.FileInfo]::new($Path).LinkTarget
}

function global:Get-SscLine([string]$Path) {
    # A plain file's first line, trimmed, or ''. Never through a link.
    try {
        $info = [IO.FileInfo]::new($Path)
        if (-not $info.Exists -or ($info.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return '' }
        $reader = [IO.StreamReader]::new($Path)
        try { "$($reader.ReadLine())".Trim() } finally { $reader.Dispose() }
    } catch { '' }
}

function global:Test-SscStableTag([string]$Version) {
    # A stable release tag, vMAJOR.MINOR.PATCH: the only kind a check accepts.
    $Version -cmatch '^v(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$'
}

function global:Test-SscUpdateFolder([switch]$Create) {
    # Whether the updates folder is safe to read and write: a real folder,
    # not a link, and on macOS and Linux yours and changeable by nobody else.
    # With -Create, a missing one is made private first.
    if ($Create -and -not (Test-SscPresent $SscUpdates)) {
        try {
            if ($IsWindows) { [void][IO.Directory]::CreateDirectory($SscUpdates) }
            else {
                try { [void][IO.Directory]::CreateDirectory($SscUpdates, [IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite -bor [IO.UnixFileMode]::UserExecute) }
                catch [Management.Automation.RuntimeException] { [void][IO.Directory]::CreateDirectory($SscUpdates); & chmod 700 $SscUpdates }
            }
        } catch { }
    }
    $item = Get-Item -LiteralPath $SscUpdates -Force -ErrorAction Ignore
    if (-not $item -or -not $item.PSIsContainer -or $item.LinkType -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    if ($IsWindows) { return $true }
    $mode = "$($item.UnixMode)"
    $mode.Length -eq 10 -and $mode[5] -ne 'w' -and $mode[8] -ne 'w' -and "$($item.User)" -eq [Environment]::UserName
}

function global:Get-SscUpdateFailures {
    # Failed checks in a row: 0 to 99, and 0 for anything unreadable.
    $text = Get-SscLine (Join-Path $SscUpdates 'checked')
    if ($text -match '^[0-9]{1,2}$') { [int]$text } else { 0 }
}

function global:Test-SscUpdateStale {
    # Whether notices are on and the last check is 24 hours old, or older
    # after failures (48, 96, then 168 hours). Anything in the way of the
    # record (a folder or a link) stops automatic checks.
    if (Test-SscPresent (Join-Path $SscUpdates 'notify-off')) { return $false }
    $stamp = [IO.FileInfo]::new((Join-Path $SscUpdates 'checked'))
    if ($stamp.LinkTarget -or [IO.Directory]::Exists($stamp.FullName)) { return $false }
    if (-not $stamp.Exists) { return $true }
    $failures = Get-SscUpdateFailures
    $hours = if ($failures -lt 1) { 24 } elseif ($failures -ge 3) { 168 } else { 24 -shl $failures }
    $stamp.LastWriteTimeUtc -lt [DateTime]::UtcNow.AddHours(-$hours)
}

function global:Write-SscUpdateFile([string]$Name, [string]$Text) {
    # One small file of the updates folder, replaced in one step: a reader
    # sees the old or the new text. The text goes into a new file with a
    # unique name (never through an existing file or link) that then
    # replaces the old one; a folder in the way stays.
    $path = Join-Path $SscUpdates $Name
    if ([IO.Directory]::Exists($path)) { return $false }
    $temp = Join-Path $SscUpdates ".$Name.$([IO.Path]::GetRandomFileName())"
    try {
        $stream = [IO.FileStream]::new($temp, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
        try { $bytes = [Text.Encoding]::UTF8.GetBytes("$Text`n"); $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Dispose() }
        [IO.File]::Move($temp, $path, $true)
        $true
    } catch {
        Remove-Item -LiteralPath $temp -Force -ErrorAction Ignore
        $false
    }
}

function global:Get-SscLatestRelease {
    # Asks GitHub for the latest stable release: @{ Tag } (with Incompatible
    # on Windows when it has no get.ps1), or @{ Error } with why not.
    # GitHub's latest-release address leaves out drafts and pre-releases and
    # redirects to the release's tag; redirects are not followed, nothing
    # else is sent or downloaded, and only a valid stable tag is accepted.
    $handler = [Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect = $false
    $client = [Net.Http.HttpClient]::new($handler)
    $client.Timeout = [TimeSpan]::FromSeconds(10)
    $ask = {
        param([string]$Url)
        $response = $client.GetAsync($Url, [Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
        try {
            $location = $response.Headers.Location
            if ($location -and -not $location.IsAbsoluteUri) { $location = [Uri]::new([Uri]$Url, $location) }
            @{ Code = [int]$response.StatusCode; Location = "$location" }
        } finally { $response.Dispose() }
    }
    try {
        $answer = & $ask "$SscReleases/latest"
        $tag = if ($answer.Location.StartsWith("$SscReleases/tag/", [StringComparison]::Ordinal)) { $answer.Location.Substring("$SscReleases/tag/".Length) } else { '' }
        if ($answer.Code -ge 300 -and $answer.Code -lt 400 -and (Test-SscStableTag $tag)) {
            if ($IsWindows) {
                # An older release may have only get.sh: no update for Windows.
                $asset = & $ask "$SscReleases/download/$tag/get.ps1"
                if ($asset.Code -eq 404) { return @{ Tag = $tag; Incompatible = $true } }
                if ($asset.Code -ge 400) { return @{ Error = "GitHub did not answer as expected (HTTP $($asset.Code))." } }
            }
            return @{ Tag = $tag }
        }
        switch ($answer.Code) {
            { $_ -in 403, 429 } { return @{ Error = 'GitHub is limiting requests from this network right now. Try again later.' } }
            404 { return @{ Error = 'GitHub lists no SSC release.' } }
            default { return @{ Error = "GitHub's answer did not name a valid SSC release (HTTP $($answer.Code))." } }
        }
    } catch {
        @{ Error = 'Could not reach GitHub. Check your internet connection and try again.' }
    } finally { $client.Dispose() }
}

function global:Invoke-SscUpdateCheckAuto {
    # The automatic check: quiet, at most one at a time (a lock left by a
    # check that ended early expires after 10 minutes). Runs in its own
    # process (Start-SscUpdateCheck).
    if (-not (Test-SscUpdateFolder -Create)) { return }
    $lock = Join-Path $SscUpdates 'lock'
    try { [void](New-Item -ItemType Directory -Path $lock -ErrorAction Stop) } catch {
        $old = [IO.DirectoryInfo]::new($lock)
        if (-not $old.Exists -or $old.LinkTarget -or $old.LastWriteTimeUtc -gt [DateTime]::UtcNow.AddMinutes(-10)) { return }
        try { $old.Delete(); [void](New-Item -ItemType Directory -Path $lock -ErrorAction Stop) } catch { return }
    }
    try {
        # Checked by another shell, or notices turned off, in the meantime.
        if (-not (Test-SscUpdateStale)) { return }
        $failures = Get-SscUpdateFailures
        $latest = Get-SscLatestRelease
        if ($latest['Tag']) {
            [void](Write-SscUpdateFile 'latest' $(if ($latest['Incompatible']) { '' } else { $latest['Tag'] }))
            [void](Write-SscUpdateFile 'checked' 0)
        } else {
            [void](Write-SscUpdateFile 'checked' ([Math]::Min($failures + 1, 99)))
        }
    } finally { Remove-Item -LiteralPath $lock -Force -ErrorAction Ignore }
}

function global:Start-SscBackground([string]$Command) {
    # Runs COMMAND in a separate PowerShell without a profile, without a
    # window and with nothing shown: this one does not wait for it.
    try {
        $path = [Environment]::ProcessPath
        if (-not $path -or [IO.Path]::GetFileNameWithoutExtension($path) -ne 'pwsh') { $path = (Get-Process -Id $PID).Path }
        $start = [Diagnostics.ProcessStartInfo]::new($path)
        foreach ($argument in '-NoLogo', '-NoProfile', '-NonInteractive', '-Command', $Command) { $start.ArgumentList.Add($argument) }
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $start.RedirectStandardInput = $true
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $process = [Diagnostics.Process]::Start($start)
        $process.StandardInput.Close()
        $process.Dispose()
    } catch { }
}

function global:Start-SscUpdateCheck {
    # The check for the next shells, when one is due and the installed
    # release is known (an installation from a checkout has nothing to compare).
    if (-not (Get-SscInstalledVersion) -or -not (Test-SscUpdateStale)) { return }
    if ((Test-SscPresent $SscUpdates) -and -not (Test-SscUpdateFolder)) { return }
    $text = "`$ErrorActionPreference = 'SilentlyContinue'`n`$SscUpdates = '$($SscUpdates.Replace("'", "''"))'`n`$SscReleases = '$SscReleases'`n"
    foreach ($name in 'Test-SscPresent', 'Get-SscLine', 'Test-SscStableTag', 'Test-SscUpdateFolder', 'Get-SscUpdateFailures',
        'Test-SscUpdateStale', 'Write-SscUpdateFile', 'Get-SscLatestRelease', 'Invoke-SscUpdateCheckAuto') {
        $text += "function $name {`n$((Get-Item -LiteralPath "Function:$name").ScriptBlock)`n}`n"
    }
    Start-SscBackground ($text + 'try { Invoke-SscUpdateCheckAuto } catch { }')
}

function global:Get-SscUpdateAvailable {
    # The release a notice is for, or '' when there is none.
    if (-not (Test-SscUpdateFolder)) { return '' }
    $installed = Get-SscInstalledVersion
    $latest = Get-SscLine (Join-Path $SscUpdates 'latest')
    if ($installed -and (Test-SscStableTag $latest) -and (Test-SscNewer $latest $installed)) { $latest } else { '' }
}

function global:Show-SscUpdateNotice {
    # The startup notice: one line, the commands below it, as in Zsh.
    $global:SscUpdateShown = ''
    if (Test-SscPresent (Join-Path $SscUpdates 'notify-off')) { return }
    $latest = Get-SscUpdateAvailable
    if (-not $latest -or (Get-SscLine (Join-Path $SscUpdates 'dismissed')) -ceq $latest) { return }
    $global:SscUpdateShown = $latest  # What ssc update dismiss dismisses in this shell.
    $c = Get-SscColors
    $d, $n, $t, $r = $c.dim, $c.name, $c.tip, $c.reset
    $dot = [char]0x00B7
    "$t$([char]0x2191) SSC $latest is available$r"
    $actions = 'ssc update', 'ssc update dismiss', 'ssc update notify off'
    $labeled = "Update: $($actions[0]) $dot Skip this version: $($actions[1]) $dot Turn off: $($actions[2])"
    $width = Get-SscColumns
    if ($width -ge $labeled.Length + 3) {
        "   ${d}Update:$r $n$($actions[0])$r $d$dot Skip this version:$r $n$($actions[1])$r $d$dot Turn off:$r $n$($actions[2])$r"
    } elseif ($width -ge ($actions -join " $dot ").Length + 3) {
        "   $n$($actions[0])$r $d$dot$r $n$($actions[1])$r $d$dot$r $n$($actions[2])$r"
    } else {
        foreach ($action in $actions) { "   $n$action$r" }
    }
}

function global:Invoke-SscUpdateCommand([string[]]$Arguments) {
    # ssc update check | dismiss | notify [on|off]
    $folder = $SscUpdates.Replace($HOME, '~')
    $global:LASTEXITCODE = 0
    switch -CaseSensitive ("$($Arguments[0])/$($Arguments.Count)") {
        'check/1' {
            $installed = Get-SscInstalledVersion
            $latest = Get-SscLatestRelease
            if ($latest['Error']) {
                Write-Error "SSC update check: $($latest['Error'])"
                $global:LASTEXITCODE = 1
                return
            }
            # Saved for the notice like an automatic check; files are replaced
            # whole, so this and a background check at the same time cannot mix.
            $saved = (Test-SscUpdateFolder -Create) -and (Write-SscUpdateFile 'latest' $(if ($latest['Incompatible']) { '' } else { $latest['Tag'] })) -and (Write-SscUpdateFile 'checked' 0)
            $tag = $latest['Tag']
            if ($latest['Incompatible']) {
                "The latest SSC release, $tag, has no Windows installer (get.ps1), so there is no update for PowerShell on Windows."
            } elseif (-not $installed) {
                "The latest SSC release is $tag. This installation's version is unknown (installed from a folder, not a release)."
            } elseif (Test-SscNewer $tag $installed) {
                "SSC $tag is available; you have $installed. To update, run: ssc update"
            } elseif (Test-SscNewer $installed $tag) {
                "SSC $installed is newer than the latest release, $tag. There is nothing to update."
            } else {
                "SSC $installed is up to date."
            }
            if (-not $saved) { Write-Warning "SSC could not save this in ${folder}: it must be a folder of yours that nobody else can change." }
        }
        'dismiss/1' {
            # The release this shell's notice showed, even if a check has
            # saved a newer one since; otherwise the one a notice would show now.
            $latest = Get-Variable -Name SscUpdateShown -Scope Global -ValueOnly -ErrorAction Ignore
            if (-not $latest) { $latest = Get-SscUpdateAvailable }
            if (-not $latest) { 'There is no SSC update to dismiss.'; return }
            if (-not ((Test-SscUpdateFolder -Create) -and (Write-SscUpdateFile 'dismissed' $latest))) {
                Write-Error "SSC could not save this in ${folder}: it must be a folder of yours that nobody else can change."
                $global:LASTEXITCODE = 1
                return
            }
            "SSC $latest is no longer shown at startup. A newer release will be. To update anyway, run: ssc update"
        }
        'notify/1' {
            if (Test-SscPresent (Join-Path $SscUpdates 'notify-off')) { 'Update notices are off. Turn them on with: ssc update notify on' }
            else { 'Update notices are on: SSC asks GitHub for the latest release at most once a day. Turn them off with: ssc update notify off' }
        }
        'notify/2' {
            $off = Join-Path $SscUpdates 'notify-off'
            if ($Arguments[1] -ceq 'off') {
                if (-not ((Test-SscUpdateFolder -Create) -and (Write-SscUpdateFile 'notify-off' 'off'))) {
                    Write-Error "SSC could not save this in ${folder}: it must be a folder of yours that nobody else can change."
                    $global:LASTEXITCODE = 1
                    return
                }
                'Update notices are off, and SSC no longer asks GitHub for new releases by itself. Check by hand with: ssc update check'
            } elseif ($Arguments[1] -ceq 'on') {
                Remove-Item -LiteralPath $off -Force -ErrorAction Ignore
                if (Test-SscPresent $off) {
                    Write-Error "SSC could not turn update notices on: remove $($off.Replace($HOME, '~')) yourself."
                    $global:LASTEXITCODE = 1
                    return
                }
                'Update notices are on. SSC asks GitHub for the latest release at most once a day.'
            } else {
                Write-Error 'Usage: ssc update notify [on|off]'
                $global:LASTEXITCODE = 2
            }
        }
        default {
            Write-Error 'Usage: ssc update, ssc update check, ssc update dismiss, or ssc update notify [on|off]'
            $global:LASTEXITCODE = 2
        }
    }
}

function global:Select-SscUpdateTargets {
    # Which of SSC's environments on Windows ssc update updates (#94): the
    # PowerShell 7 setup ('pwsh') and each WSL distribution where SSC's Zsh is
    # set up ('wsl:NAME'). --current: this PowerShell only; --wsl NAME: that
    # distribution only; --all: every one; no option: every one or a choice
    # of them when a person is at the keyboard, else this PowerShell only, so
    # a script never updates more than it names. FOUND lists the set-up
    # distributions (only looked for when needed: it can start them). Returns
    # @{ Targets } or @{ Error } or @{ Canceled }.
    param([string[]]$Arguments, [scriptblock]$Found, [bool]$Interactive)
    $usage = 'Usage: ssc update [--all|--current|--wsl DISTRIBUTION], ssc update check, ssc update dismiss, or ssc update notify [on|off]'
    $mode = if (-not $Arguments.Count) { '' } elseif ($Arguments.Count -eq 1 -and $Arguments[0] -cin '--all', '--current') { $Arguments[0] } elseif ($Arguments.Count -eq 2 -and $Arguments[0] -ceq '--wsl') { '--wsl' } else { return @{ Error = $usage } }
    if ($mode -eq '--current' -or (-not $mode -and -not $Interactive)) { return @{ Targets = @('pwsh') } }
    $names = @(& $Found)
    if ($mode -eq '--wsl') {
        if ($names -cnotcontains $Arguments[1]) {
            return @{ Error = "ssc update: SSC's Zsh is not set up in $($Arguments[1]) (ssc shell zsh --list shows where it is). SSC never installs into a distribution on update: to install it there, run get.ps1 -Distribution $($Arguments[1])." }
        }
        return @{ Targets = @("wsl:$($Arguments[1])") }
    }
    $all = @('pwsh') + @($names | ForEach-Object { "wsl:$_" })
    if ($mode -eq '--all' -or $all.Count -eq 1) { return @{ Targets = $all } }
    $labels = @($all | ForEach-Object { if ($_ -eq 'pwsh') { 'PowerShell 7 (this shell)' } else { "Zsh in $($_.Substring(4))" } })
    # On the screen at once: this function returns only its answer.
    Write-Host 'SSC is set up in:'
    for ($i = 0; $i -lt $all.Count; $i++) { Write-Host "  $($i + 1)) $($labels[$i])" }
    while ($true) {
        $answer = "$(Read-Host "Update which? [Enter for all, numbers such as 1 3, c to cancel]")".Trim()
        if (-not $answer) { return @{ Targets = $all } }
        if ($answer -match '^(c|cancel)$') { return @{ Canceled = $true } }
        $picked = @($answer -split '[\s,]+' | Where-Object { $_ })
        if (@($picked | Where-Object { $_ -notmatch '^[0-9]{1,3}$' -or [int]$_ -lt 1 -or [int]$_ -gt $all.Count }).Count) {
            Write-Host "  Enter numbers from 1 to $($all.Count), or c to cancel."
            continue
        }
        return @{ Targets = @($picked | ForEach-Object { [int]$_ } | Sort-Object -Unique | ForEach-Object { $all[$_ - 1] }) }
    }
}

function global:Update-SscWindowsPowerShell {
    # The latest release's get.ps1 for the PowerShell 7 part, as before (#94).
    $installer = Get-SscWindowsInstaller ''
    if (-not $installer) { return $false }
    $installed = Get-SscInstalledVersion
    if ($installed -and (Test-SscNewer $installed $installer.Version)) {
        Write-Host "SSC $installed is newer than the latest release, $($installer.Version). Nothing was changed."
        return $true
    }
    $null = & ([scriptblock]::Create($installer.Text)) -PowerShell
    $LASTEXITCODE -eq 0
}

function global:Update-SscWslZsh([string]$Name) {
    # Zsh in NAME updates itself, as when you type ssc update there: its own
    # verified update, with its own questions, in this console.
    $wsl = Get-SscTool 'wsl'
    if (-not $wsl) { Write-Error 'ssc update: WSL is not available.'; return $false }
    & $wsl.Source --distribution $Name --cd '~' --exec /usr/bin/zsh -lic 'ssc update'
    $LASTEXITCODE -eq 0
}

function global:Invoke-SscWindowsUpdate {
    # ssc update on Windows (#94): the chosen environments one by one; a
    # failure in one is reported and the others still run. The PowerShell 7
    # part comes last, so this shell keeps its loaded profile meanwhile.
    param([string[]]$Arguments)
    $found = {
        'Looking for SSC''s Zsh in WSL (this can start a stopped distribution)...' | Write-Host
        @(Get-SscWslRegistrations | Where-Object { $_.HasUser -and (Test-SscWslZsh $_.Name) } | ForEach-Object { $_.Name })
    }
    $choice = Select-SscUpdateTargets -Arguments $Arguments -Found $found -Interactive (Test-SscTerminal)
    if ($choice['Error']) { Write-Error $choice['Error']; $global:LASTEXITCODE = 2; return }
    if ($choice['Canceled']) { 'Canceled. Nothing was changed.'; $global:LASTEXITCODE = 0; return }
    $targets = @(@($choice['Targets'] | Where-Object { $_ -ne 'pwsh' }) + @($choice['Targets'] | Where-Object { $_ -eq 'pwsh' }))
    $results = @()
    foreach ($target in $targets) {
        $label = if ($target -eq 'pwsh') { 'PowerShell 7' } else { "Zsh in $($target.Substring(4))" }
        if ($targets.Count -gt 1) { "Updating $label..." | Write-Host }
        $ok = try { if ($target -eq 'pwsh') { Update-SscWindowsPowerShell } else { Update-SscWslZsh $target.Substring(4) } } catch { Write-Warning "$label`: $_"; $false }
        $results += [pscustomobject]@{ Label = $label; Ok = $ok; Target = $target }
    }
    if ($results.Count -gt 1) {
        'Summary:'
        foreach ($result in $results) { "  $($result.Label): $(if ($result.Ok) { 'done' } else { 'not finished (see above)' })" }
    }
    if (@($results | Where-Object { $_.Target -eq 'pwsh' -and $_.Ok }).Count) { 'Open a new tab or type ssc reload to load the update.' }
    if (-not @($choice['Targets'] | Where-Object { $_ -ne 'pwsh' }).Count) { 'To update Zsh in WSL too: ssc update --all, or ssc update there.' }
    $global:LASTEXITCODE = $(if (@($results | Where-Object { -not $_.Ok }).Count) { 1 } else { 0 })
}

function global:Invoke-SscUpdate {
    # ssc update: the latest release's get.sh, as in Zsh; with options, the
    # installer copy changes only those settings.
    # The update notice's commands, here as in Zsh (#94).
    if ($args.Count -and $args[0] -cin 'check', 'dismiss', 'notify') {
        Invoke-SscUpdateCommand -Arguments ([string[]]$args)
        return
    }
    if ($IsWindows) {
        Invoke-SscWindowsUpdate -Arguments ([string[]]$args)
        return
    }
    $installer = Get-SscInstaller
    if ($args.Count) {
        if (-not (Test-Path -LiteralPath (Join-Path $installer 'install.py'))) {
            Write-Error 'SSC update: The SSC installer copy is missing. Run the SSC installer again.'
            return
        }
        $env:SSC_USAGE = 'Usage: ssc update [--extras|--no-extras] [--import-aliases|--no-import-aliases] [--force-nano|--no-force-nano] [--powershell|--no-powershell]'
        try { & python3 -B -E -s (Join-Path $installer 'install.py') update --yes @args }
        finally { Remove-Item -LiteralPath Env:SSC_USAGE -ErrorAction Ignore }
        if ($LASTEXITCODE -eq 0) { 'Type ssc reload to load the change.' }
        return
    }
    $script = & curl -fsSL --proto '=https' --proto-redir '=https' `
        https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.sh
    if ($LASTEXITCODE -ne 0 -or -not $script) {
        Write-Error 'SSC update: Could not download the SSC installer. Check your internet connection and try again.'
        return
    }
    $script = $script -join "`n"
    $target = if ($script -match "(?m)^SSC_VERSION='([^']*)'") { $Matches[1] } else { '' }
    $versionFile = Join-Path $SscData 'version'
    $installed = if (Test-Path -LiteralPath $versionFile) { (Get-Content -LiteralPath $versionFile -TotalCount 1) } else { '' }
    # A pre-release for testing is newer than the latest release, and an older
    # release's installer would take it back without asking, so it does not run.
    if ($installed -and $target -and (Test-SscNewer $installed $target)) {
        "SSC $installed is newer than the latest release, $target. Nothing was changed."
        return
    }
    & bash -c $script ssc-update --update
}

function global:Invoke-SscRestore {
    # ssc restore: the installer's own restore, as in Zsh.
    # --offline (#107): only SSC's verified local copy of its installer runs,
    # never a download. Restore is local already outside Windows. Options
    # are read strictly, so a typo never runs a restore of another scope.
    $offline = $false; $all = $false; $rest = @()
    foreach ($argument in $args) {
        $text = "$argument"
        if ($text -ceq '--offline') { $offline = $true }
        elseif ($text -ceq '--all' -and $IsWindows) { $all = $true }
        elseif ($text -in 'help', '--help') { Show-SscHelpTopic restore; return }
        elseif ($IsWindows) {
            Write-Error "Usage: ssc restore [--all] [--offline] ($text is not an option; nothing was changed)"
            $global:LASTEXITCODE = 2
            return
        } else { $rest += $argument }
    }
    if ($IsWindows) {
        # get.ps1 -Restore -PowerShell of the installed release: only what SSC
        # changed for PowerShell 7; WSL, Zsh, the fonts and your own settings stay.
        # --all: get.ps1 -Restore, everything SSC changed on Windows.
        # The restore you asked for is yes on Enter (#107); --all, which
        # removes more than this shell's setup, needs an explicit yes.
        $yes = if ($all) { Read-SscConfirm 'Remove everything SSC changed on Windows (PowerShell 7 setup, Terminal profiles, default profile, fonts)? WSL distributions stay unless you choose otherwise.' }
        else { Read-SscConfirm 'Remove SSC''s PowerShell 7 setup on Windows? WSL, Zsh and profile.local.ps1 stay.' -DefaultYes }
        if (-not $yes) { 'Canceled.'; return }
        $options = if ($all) { @{ Restore = $true } } else { @{ Restore = $true; PowerShell = $true } }
        Invoke-SscWindowsInstaller (Get-SscInstalledVersion) $options -Offline:$offline
        return
    }
    $installer = Get-SscInstaller
    if (-not (Test-Path -LiteralPath (Join-Path $installer 'install.sh'))) {
        Write-Error 'SSC restore: The SSC installer copy is missing. Run ./install.sh restore in your SSC folder.'
        return
    }
    if (-not (Read-SscConfirm 'Restore your shell configuration from before SSC?' -DefaultYes)) { 'Canceled.'; return }
    $options = @('restore', '--yes')
    if ($IsMacOS) { $options += '--macos-terminal' }
    & /bin/bash (Join-Path $installer 'install.sh') @options @rest
}

function global:Test-SscTypedInput {
    # Whether answers come from a person at a console, not a pipe or file.
    -not [Console]::IsInputRedirected
}

function global:Read-SscConfirm([string]$Question, [switch]$DefaultYes) {
    # QUESTION [Y/n] or [y/N]: y/yes or n/no in any case; Enter takes the
    # default, but a yes by default only from a person typing (#107), never
    # from a pipe or file. Anything else asks again; the end of input is no.
    $hint = if ($DefaultYes) { '[Y/n]' } else { '[y/N]' }
    while ($true) {
        $answer = Read-Host "$Question $hint"
        if ($null -eq $answer) { return $false }
        $answer = "$answer".Trim()
        if ($answer -in 'y', 'yes') { return $true }
        if ($answer -in 'n', 'no') { return $false }
        if (-not $answer -and -not $DefaultYes) { return $false }
        if (-not $answer -and (Test-SscTypedInput)) { return $true }
        Write-Host "Enter y or n$(if ($DefaultYes) { ' (Enter for yes)' })."
    }
}

function global:Invoke-SscTouchId {
    # ssc touch-id [status|on|off]: macOS only, through the installer copy's touch_id.sh.
    if (-not $IsMacOS) { Write-Error 'ssc touch-id is for macOS.'; return }
    $choice = if ($args.Count) { [string]$args[0] } else { 'status' }
    if ($args.Count -gt 1 -or $choice -notin 'status', 'on', 'off') {
        Write-Error 'Usage: ssc touch-id [status|on|off]'
        return
    }
    $script = Join-Path (Get-SscInstaller) 'touch_id.sh'
    if (-not (Test-Path -LiteralPath $script)) {
        Write-Error 'SSC touch-id: The SSC installer copy is missing. Run ssc update to repair it.'
        return
    }
    & /bin/sh $script $choice
}

function global:Invoke-SscVsCode {
    # ssc vscode [show|on|off] (#109): MesloLGS NF in VS Code's integrated
    # terminal, on request only, where no font is set. Windows: get.ps1
    # -VsCode of the installed release (one record); macOS and Linux: the
    # installer copy's vscode_font.py, as Zsh's ssc vscode.
    $choice = if ($args.Count) { [string]$args[0] } else { 'show' }
    if ($args.Count -gt 1 -or $choice -cnotin 'show', 'on', 'off') { Write-Error 'Usage: ssc vscode [show|on|off]'; return }
    if ($IsWindows) { Invoke-SscWindowsInstaller (Get-SscInstalledVersion) @{ VsCode = $choice }; return }
    $script = Join-Path (Get-SscInstaller) 'vscode_font.py'
    if (-not (Test-Path -LiteralPath $script)) {
        Write-Error 'SSC vscode: The SSC installer copy is missing. Run ssc update to repair it.'
        return
    }
    & python3 -B -E -s $script $choice
}

# SSC's shortcuts, each defined only where its name is free: no alias,
# function, cmdlet or program has it, and $SscSkipShortcuts does not list it.
# What the rest of the profile defines or brings in later keeps its name too
# (Remove-SscHidingShortcut below).
$SscShortcuts = [ordered]@{
    ssc = { Invoke-SscCommand @args }
    tips = { Invoke-SscCommand tips @args }
    reload = { Invoke-SscCommand reload @args }
    status = { Invoke-SscCommand status @args }
    logo = { Invoke-SscCommand logo @args }
    # Listings: eza with icons where installed, else Get-ChildItem's objects.
    ll = { if ($SscEza) { & $SscEza.Source -l --icons=auto @args } else { Get-ChildItem @args } }
    la = { if ($SscEza) { & $SscEza.Source -la --icons=auto @args } else { Get-ChildItem -Force @args } }
    l = { if ($SscEza) { & $SscEza.Source -la --icons=auto @args } else { Get-ChildItem -Force @args } }
    docs = {
        if ($IsWindows) { Set-Location ([Environment]::GetFolderPath('MyDocuments')) }
        else { Set-Location (Join-Path $HOME 'Documents') }
    }
    o = { if ($args.Count) { Invoke-Item @args } else { Invoke-Item . } }
    # #94: the full name of ssc (where ssc is taken), and Zsh's ec, gp and
    # myip. PowerShell's own gp (Get-ItemProperty) keeps its name, as any
    # taken name does.
    'sexy-shell-config' = { Invoke-SscCommand @args }
    ec = { Invoke-SscCommand edit @args }
    gp = { & git push @args }
    myip = { Show-SscIp @args }
}
if ($IsWindows) {
    $SscShortcuts['admin'] = { Start-SscAdmin @args }
    # #94: zsh opens SSC's Zsh in WSL as ssc shell zsh does, and each set-up
    # WSL2 distribution's name (debian, ubuntu-24.04...) opens that one. Read
    # from the registry; nothing is started. Where a name is taken (a native
    # debian.exe, say), ssc NAME does the same.
    $SscShortcuts['zsh'] = { Invoke-SscCommand zsh @args }
    $SscWsl = Get-SscWslShortcuts
    foreach ($SscName in $SscWsl.Keys) {
        $SscShortcuts[$SscName] = $SscWsl[$SscName].Block
        $global:SscShortcutText[$SscName] = $SscWsl[$SscName].Text
        $global:SscWslShortcutNames += @($SscName)
    }
}

$SscLocal = Join-Path $PSScriptRoot 'profile.local.ps1'
if ((Test-Path -LiteralPath $SscLocal) -and (Get-Variable -Name SscReloading -Scope Global -ValueOnly -ErrorAction Ignore)) {
    # ssc reload runs this inside a function, where what the file defines
    # would end with it: its new or changed functions and aliases go global.
    $SscBefore = @{}
    foreach ($SscItem in @(Get-ChildItem -Path Function:) + @(Get-ChildItem -Path Alias:)) {
        $SscBefore["$($SscItem.CommandType):$($SscItem.Name)"] = $SscItem.Definition
    }
    . $SscLocal
    foreach ($SscItem in @(Get-ChildItem -Path Function:) + @(Get-ChildItem -Path Alias:)) {
        if ($SscBefore["$($SscItem.CommandType):$($SscItem.Name)"] -ceq $SscItem.Definition) { continue }
        if ($SscItem.CommandType -eq 'Alias') {
            Set-Alias -Name $SscItem.Name -Value $SscItem.Definition -Scope Global -Force
        } else {
            Set-Item -LiteralPath "Function:global:$($SscItem.Name)" -Value $SscItem.ScriptBlock
        }
    }
} elseif (Test-Path -LiteralPath $SscLocal) {
    . $SscLocal
}

$SscSkip = if (Test-Path Variable:SscSkipShortcuts) { @($SscSkipShortcuts) } else { @() }
$SscDefined = @{}
foreach ($SscName in $SscShortcuts.Keys) {
    if ($SscSkip -contains $SscName -or (Test-SscNameTaken $SscName -LoadedOnly:($SscWslShortcutNames -contains $SscName))) { continue }
    Set-Item -Path "Function:global:$SscName" -Value $SscShortcuts[$SscName]
    $SscDefined[$SscName] = $SscShortcuts[$SscName].ToString()
}
# A reload: a shortcut of SSC's from before that is now skipped goes.
foreach ($SscName in @($SscOwned.Keys)) {
    if (-not $SscDefined.ContainsKey($SscName) -and (Test-SscOwned $SscName)) {
        Remove-Item -LiteralPath "Function:$SscName"
    }
}
$global:SscOwned = $SscDefined

function global:Remove-SscHidingShortcut([hashtable]$Defined) {
    # Aliases, functions and imported modules' functions that the rest of the
    # profile defines later replace SSC's shortcuts anyway (an alias even
    # comes first). A function hides cmdlets and programs, though: where the
    # rest of the profile brought one in (a module, a folder added to PATH),
    # SSC's shortcut of that name goes, if it is still SSC's.
    foreach ($name in @($Defined.Keys)) {
        $function = Get-Item -LiteralPath "Function:$name" -ErrorAction Ignore
        if (-not $function -or $function.ScriptBlock.ToString() -ne $Defined[$name]) { continue }
        # Only a Verb-Noun name can be a cmdlet; the search is skipped for others.
        $hidden = ($name.Contains('-') -and $SscWslShortcutNames -notcontains $name -and $ExecutionContext.InvokeCommand.GetCommand($name, 'Cmdlet')) -or (Test-SscOnPath $name)
        # Not "Function:global:$name": Remove-Item finds a function by a
        # scope-qualified path but then removes nothing, without an error.
        # The plain name is the function found above.
        if ($hidden) { Remove-Item -LiteralPath "Function:$name" }
    }
}

# That check runs once, at the first idle moment at the prompt, after the
# whole profile (PSReadLine raises PowerShell.OnIdle). Without PSReadLine,
# or if it cannot be registered, the shortcuts simply stay as they are. The
# names go through a global variable that the check removes: the event's
# MessageData does not reach the action. A reload replaces SSC's earlier
# check if it has not run yet, so there is never more than one.
$SscOldIdle = Get-Variable -Name SscIdleJob -Scope Global -ValueOnly -ErrorAction Ignore
if ($SscOldIdle) {
    Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -ErrorAction Ignore |
        Where-Object { $_.Action -eq $SscOldIdle } | Unregister-Event -ErrorAction Ignore
    Remove-Variable -Name SscIdleJob -Scope Global -ErrorAction Ignore
}
# SSC's Enter for a multiline paste (#110) is bound at the same moment.
if (($SscDefined.Count -or $IsWindows) -and (Get-Module -Name PSReadLine)) {
    $global:SscIdleShortcuts = $SscDefined
    try {
        $global:SscIdleJob = Register-EngineEvent -SourceIdentifier PowerShell.OnIdle -MaxTriggerCount 1 -Action {
            try { $null = Set-SscPasteEnter; Remove-SscHidingShortcut $global:SscIdleShortcuts }
            finally { Remove-Variable -Name SscIdleShortcuts, SscIdleJob -Scope Global -ErrorAction Ignore }
        }
    } catch { Remove-Variable -Name SscIdleShortcuts -Scope Global -ErrorAction Ignore }
}
Remove-Variable -Name SscName, SscSkip, SscShortcuts, SscLocal, SscDefined, SscBefore, SscItem, SscOldIdle, SscWsl -ErrorAction Ignore

# How long this load took (#72): SSC's profile from its first line to here,
# and, on a first load, since this PowerShell process started.
$global:SscLoadMs = [int](([Diagnostics.Stopwatch]::GetTimestamp() - $global:SscLoadStarted) * 1000 / [Diagnostics.Stopwatch]::Frequency)
$global:SscReadyMs = if ($global:SscLoadReload) { $null } else {
    try { [int]([datetime]::Now - [Diagnostics.Process]::GetCurrentProcess().StartTime).TotalMilliseconds } catch { $null }
}

# The overview and a tip only in an interactive PowerShell: not for a command
# or script, and not when its input or output is a pipe or file.
if ((Test-SscPlainStart) -and (Test-SscTerminal)) {
    Show-SscStartup
    # ssc shell speed on (#109): one line, off by default, nothing written.
    if (Test-Path -LiteralPath (Join-Path $SscData 'shell-speed-pwsh')) { Get-SscSpeedText -Line; '' }
}
