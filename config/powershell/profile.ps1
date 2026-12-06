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

# Settings shared with SSC's Zsh on the same system (status off, logo color off).
$SscData = if ($IsWindows) { Join-Path $env:LOCALAPPDATA 'Sexy Shell Config' }
    elseif ($env:XDG_DATA_HOME) { Join-Path $env:XDG_DATA_HOME 'ssc' }
    else { Join-Path $HOME '.local/share/ssc' }

function Get-SscTool([string]$Name) {
    # A program on PATH, never a function or alias of the same name.
    Get-Command -Name $Name -CommandType Application -ErrorAction Ignore | Select-Object -First 1
}

function Test-SscPlainStart([string[]]$Arguments = @([Environment]::GetCommandLineArgs() | Select-Object -Skip 1)) {
    # True for pwsh started without a command or script, only with switches
    # such as -NoLogo or -Login. pwsh -Command and scripts get no overview.
    foreach ($argument in $Arguments) {
        if ($argument -notmatch '^(?:--?|/)(?:nol|nologo|l|login|noe|noexit|mta|sta)$') { return $false }
    }
    return $true
}

function Test-SscNoColor {
    # NO_COLOR with any value but an empty one (no-color.org).
    -not [string]::IsNullOrEmpty($env:NO_COLOR)
}

function Test-SscMonochrome {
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

# The prompt: Oh My Posh with SSC's theme, matching the Zsh prompt.
$SscTheme = Join-Path $PSScriptRoot 'ssc.omp.json'
if ((Get-SscTool 'oh-my-posh') -and (Test-Path -LiteralPath $SscTheme)) {
    if (Test-SscMonochrome) { $env:SSC_LOGO_MONO = '1' } else { Remove-Item Env:SSC_LOGO_MONO -ErrorAction Ignore }
    try { & (Get-SscTool 'oh-my-posh').Source init pwsh --config $SscTheme | Invoke-Expression }
    catch { Write-Warning "SSC: Oh My Posh did not start: $_" }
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
$SscEza = Get-SscTool 'eza'
if (-not $SscEza -and -not [Console]::IsOutputRedirected) { Import-Module Terminal-Icons -ErrorAction Ignore }

function Show-SscStatus {
    # The system overview, with the layouts SSC's Zsh uses.
    param([switch]$Greeting)
    $fastfetch = Get-SscTool 'fastfetch'
    if (-not $fastfetch) {
        Write-Error 'status: Fastfetch is not installed.'
        return
    }
    $options = @()
    $linux = Join-Path $HOME '.config/fastfetch/linux.jsonc'
    $compact = Join-Path $HOME '.config/fastfetch/compact.jsonc'
    if ($IsMacOS) {
        if ($Greeting -and $Host.UI.RawUI.WindowSize.Width -lt 100 -and (Test-Path -LiteralPath $compact)) {
            $options = @('--config', $compact)
        } elseif ($Greeting) {
            $options = @('--logo', 'macos')
        }
    } elseif ($IsLinux -and (Test-Path -LiteralPath $linux)) {
        $options = @('--config', $linux)
    } else {
        $options = @('--config', 'none', '--logo-type', 'small',
            '--structure', 'title:separator:os:kernel:uptime:shell:cpu:gpu:memory:disk')
    }
    # --pipe false forces colors for the greeting; with NO_COLOR, --pipe true.
    if ($Greeting) { $options += @('--pipe', 'false') }
    if (Test-SscNoColor) { $options += @('--pipe', 'true') }
    & $fastfetch.Source @options
}

function Set-SscMarker([string]$Name, [bool]$Present) {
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

function Invoke-SscStatus {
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

function Invoke-SscLogo {
    # logo color off / on: the prompt's logo in its system's color or monochrome.
    param([string]$What, [string]$Choice)
    if ($What -ne 'color' -or $Choice -notin @('on', 'off')) {
        Write-Error 'Usage: logo color off or logo color on'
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

# SSC's shortcuts, each defined only where its name is free: no alias,
# function, cmdlet or program has it, and $SscSkipShortcuts does not list it.
# What the rest of the profile defines or brings in later keeps its name too
# (Remove-SscHidingShortcut below).
# Commands SSC's Zsh has that need the installer (update, restore) come with it.
$SscShortcuts = [ordered]@{
    ssc = {
        $command = $args | Select-Object -First 1
        $rest = @($args | Select-Object -Skip 1)
        switch ($command) {
            'status' { Invoke-SscStatus @rest }
            'logo' { Invoke-SscLogo @rest }
            default {
                'Sexy Shell Config for PowerShell 7'
                '  ssc status [off|on]       Show the system overview, or turn it off or on for new shells'
                '  ssc logo color [off|on]   The prompt''s logo in its system''s color or monochrome'
            }
        }
    }
    status = { Invoke-SscStatus @args }
    logo = { Invoke-SscLogo @args }
    # Listings: eza with icons where installed, else Get-ChildItem's objects.
    ll = { if ($SscEza) { & $SscEza.Source -l --icons=auto @args } else { Get-ChildItem @args } }
    la = { if ($SscEza) { & $SscEza.Source -la --icons=auto @args } else { Get-ChildItem -Force @args } }
    l = { if ($SscEza) { & $SscEza.Source -la --icons=auto @args } else { Get-ChildItem -Force @args } }
    docs = {
        if ($IsWindows) { Set-Location ([Environment]::GetFolderPath('MyDocuments')) }
        else { Set-Location (Join-Path $HOME 'Documents') }
    }
    o = { if ($args.Count) { Invoke-Item @args } else { Invoke-Item . } }
}

$SscLocal = Join-Path $PSScriptRoot 'profile.local.ps1'
if (Test-Path -LiteralPath $SscLocal) { . $SscLocal }

$SscSkip = if (Test-Path Variable:SscSkipShortcuts) { @($SscSkipShortcuts) } else { @() }
$SscDefined = @{}
foreach ($SscName in $SscShortcuts.Keys) {
    if ($SscSkip -contains $SscName -or (Get-Command -Name $SscName -ErrorAction Ignore)) { continue }
    Set-Item -Path "Function:global:$SscName" -Value $SscShortcuts[$SscName]
    $SscDefined[$SscName] = $SscShortcuts[$SscName].ToString()
}

function Remove-SscHidingShortcut([hashtable]$Defined) {
    # Aliases, functions and imported modules' functions that the rest of the
    # profile defines later replace SSC's shortcuts anyway (an alias even
    # comes first). A function hides cmdlets and programs, though: where the
    # rest of the profile brought one in (a module, a folder added to PATH),
    # SSC's shortcut of that name goes, if it is still SSC's.
    foreach ($name in @($Defined.Keys)) {
        $function = Get-Item -LiteralPath "Function:$name" -ErrorAction Ignore
        if (-not $function -or $function.ScriptBlock.ToString() -ne $Defined[$name]) { continue }
        $hidden = Get-Command -Name $name -All -ErrorAction Ignore |
            Where-Object { $_.CommandType -in 'Cmdlet', 'Application', 'ExternalScript' }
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
# MessageData does not reach the action.
if ($SscDefined.Count -and (Get-Module -Name PSReadLine)) {
    $global:SscIdleShortcuts = $SscDefined
    try {
        $null = Register-EngineEvent -SourceIdentifier PowerShell.OnIdle -MaxTriggerCount 1 -Action {
            try { Remove-SscHidingShortcut $global:SscIdleShortcuts }
            finally { Remove-Variable -Name SscIdleShortcuts -Scope Global -ErrorAction Ignore }
        }
    } catch { Remove-Variable -Name SscIdleShortcuts -Scope Global -ErrorAction Ignore }
}
Remove-Variable -Name SscName, SscSkip, SscShortcuts, SscLocal, SscDefined -ErrorAction Ignore

if ((Test-SscPlainStart) -and -not ([Console]::IsOutputRedirected -or [Console]::IsInputRedirected) -and
    -not (Test-Path -LiteralPath (Join-Path $SscData 'status-off')) -and (Get-SscTool 'fastfetch')) {
    Show-SscStatus -Greeting
}
