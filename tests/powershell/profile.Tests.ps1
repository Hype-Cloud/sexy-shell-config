# Tests for SSC's PowerShell 7 profile (config/powershell, issue #38).
# Each case loads the profile in a new pwsh with its own PATH, data folders and
# fake tools, the way a shell loads it, under Set-StrictMode -Version Latest.
#
#   Invoke-Pester -Path tests/powershell

BeforeAll {
    $script:Source = (Resolve-Path (Join-Path $PSScriptRoot '../../config/powershell')).Path
    $script:Pwsh = (Get-Process -Id $PID).Path

    function New-TestSetup {
        $base = Join-Path ([IO.Path]::GetTempPath()) ('ssc-pwsh-' + [guid]::NewGuid())
        $setup = @{
            Base = $base
            Profile = Join-Path $base 'profile'
            Bin = Join-Path $base 'bin'
            Home = Join-Path $base 'home'
            XdgData = Join-Path $base 'data'
            LocalAppData = Join-Path $base 'local'
        }
        foreach ($folder in 'Profile', 'Bin', 'Home', 'XdgData', 'LocalAppData') {
            New-Item -ItemType Directory -Force -Path $setup[$folder] | Out-Null
        }
        Copy-Item -LiteralPath (Join-Path $Source 'profile.ps1'), (Join-Path $Source 'ssc.omp.json') -Destination $setup.Profile
        # SSC's settings folder, as the profile computes it.
        $setup.Data = if ($IsWindows) { Join-Path $setup.LocalAppData 'Sexy Shell Config' } else { Join-Path $setup.XdgData 'ssc' }
        return $setup
    }

    function New-FakeTool([hashtable]$Setup, [string]$Name, [string[]]$Output = @()) {
        # A program that records its arguments in NAME.log and prints Output.
        $log = Join-Path $Setup.Base "$Name.log"
        if ($IsWindows) {
            $lines = @('@echo off', "echo.%*>>""$log""") + @($Output | ForEach-Object { "echo $_" })
            Set-Content -LiteralPath (Join-Path $Setup.Bin "$Name.cmd") -Value $lines
        } else {
            $lines = @('#!/bin/sh', "echo ""`$*"" >> '$log'") +
                @($Output | ForEach-Object { "printf '%s\n' '" + ($_ -replace "'", "'\''") + "'" })
            $path = Join-Path $Setup.Bin $Name
            Set-Content -LiteralPath $path -Value $lines
            & chmod +x $path
        }
        return $log
    }

    function Set-TestVariable([string]$Name, $Value) {
        # Not [Environment]::SetEnvironmentVariable: PowerShell passes $null to
        # it as an empty string, which leaves the variable set.
        if ($null -eq $Value) { Remove-Item -LiteralPath "Env:$Name" -ErrorAction Ignore }
        else { Set-Item -LiteralPath "Env:$Name" -Value $Value }
    }

    function Invoke-Profile([hashtable]$Setup, [string]$Before = '', [string]$After = '', [hashtable]$Environment = @{}) {
        # Loads the profile in a new pwsh, as a shell would (global scope), then
        # runs After, which fills $SscTestResult. Returns the exit code, the
        # output, the errors and the result.
        $childScript = Join-Path $Setup.Base 'child.ps1'
        $out = Join-Path $Setup.Base 'result.json'
        $errors = Join-Path $Setup.Base 'stderr.txt'
        Remove-Item -LiteralPath $out, $errors -ErrorAction Ignore
        Set-Content -LiteralPath $childScript -Value @(
            'Set-StrictMode -Version Latest'
            '$ErrorActionPreference = ''Stop'''
            $Before
            '. $env:SSC_TEST_PROFILE'
            '$SscTestResult = [ordered]@{}'
            $After
            '$SscTestResult | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $env:SSC_TEST_OUT'
        )
        $variables = [ordered]@{
            HOME = $Setup.Home; XDG_DATA_HOME = $Setup.XdgData; LOCALAPPDATA = $Setup.LocalAppData
            PATH = $Setup.Bin; NO_COLOR = $null; SSC_LOGO_MONO = $null
            SSC_TEST_PROFILE = Join-Path $Setup.Profile 'profile.ps1'; SSC_TEST_SCRIPT = $childScript; SSC_TEST_OUT = $out
        }
        foreach ($name in $Environment.Keys) { $variables[$name] = $Environment[$name] }
        $saved = @{}
        foreach ($name in $variables.Keys) {
            $saved[$name] = [Environment]::GetEnvironmentVariable($name)
            Set-TestVariable $name $variables[$name]
        }
        try {
            $output = & $Pwsh -NoProfile -NonInteractive -Command '. $env:SSC_TEST_SCRIPT' 2> $errors
            $code = $LASTEXITCODE
        } finally {
            foreach ($name in $saved.Keys) { Set-TestVariable $name $saved[$name] }
        }
        [pscustomobject]@{
            Code = $code
            Output = @($output)
            Errors = if (Test-Path -LiteralPath $errors) { (Get-Content -Raw -LiteralPath $errors) + '' } else { '' }
            Result = if (Test-Path -LiteralPath $out) { Get-Content -Raw -LiteralPath $out | ConvertFrom-Json } else { $null }
        }
    }

    # gp is not among them: PowerShell's own alias gp (Get-ItemProperty) keeps its name.
    $script:Shortcuts = @('ssc', 'tips', 'reload', 'status', 'logo', 'll', 'la', 'l', 'docs', 'o', 'sexy-shell-config', 'ec', 'myip') +
        @(if ($IsWindows) { 'admin' })
    $script:ListShortcuts = '$SscTestResult.Functions = @(Get-Command -CommandType Function -Name ' +
        ($Shortcuts -join ',') + ' -ErrorAction Ignore | ForEach-Object Name)'
    # Raises PSReadLine's idle event as the prompt would (tests have no
    # console), waits for SSC's check and records whether it ran without an
    # error and left no variable behind. An event action's errors reach only
    # its job, so they are read from there.
    $script:RaiseIdle = @'
$null = New-Event -SourceIdentifier PowerShell.OnIdle
for ($i = 0; $i -lt 10 -and @(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -ErrorAction Ignore).Count; $i++) {
    $null = Wait-Event -Timeout 1
}
$SscTestResult.Pending = @(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -ErrorAction Ignore).Count
$actionErrors = $null
$null = Get-Job -Name PowerShell.OnIdle -ErrorAction Ignore | Receive-Job -ErrorVariable actionErrors -ErrorAction SilentlyContinue
$SscTestResult.ActionErrors = @($actionErrors | ForEach-Object { "$_" })
$SscTestResult.Leftover = $null -ne (Get-Variable -Name SscIdleShortcuts -Scope Global -ErrorAction Ignore)
'@
}

AfterAll {
    Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Filter 'ssc-pwsh-*' -ErrorAction Ignore |
        Remove-Item -Recurse -Force -ErrorAction Ignore
}

Describe 'Files' {
    It 'are ASCII only, and the profile parses' {
        foreach ($file in 'profile.ps1', 'ssc.omp.json') {
            $bytes = [IO.File]::ReadAllBytes((Join-Path $Source $file))
            @($bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0 -Because $file
        }
        $tokens = $null; $errors = $null
        [Management.Automation.Language.Parser]::ParseFile((Join-Path $Source 'profile.ps1'), [ref]$tokens, [ref]$errors) | Out-Null
        $errors.Count | Should -Be 0
    }

    It 'has a theme that never checks for or installs updates' {
        $theme = Get-Content -Raw -LiteralPath (Join-Path $Source 'ssc.omp.json') | ConvertFrom-Json
        $theme.version | Should -Be 4
        $theme.upgrade.auto | Should -BeFalse
        $theme.upgrade.notice | Should -BeFalse
        @($theme.blocks[0].segments.type) | Should -Be @('os', 'text', 'root', 'path', 'git')
        # PS marks a PowerShell prompt, in letters, so also without colors (#88).
        $theme.blocks[0].segments[1].template | Should -Be ' PS '
        $theme.blocks[0].segments[1].foreground_templates[0] | Should -Match 'SSC_LOGO_MONO'
        @($theme.blocks[1].segments.type) | Should -Be @('status', 'executiontime')
        # The logo in its system's color, monochrome with NO_COLOR or logo color off.
        $os = $theme.blocks[0].segments[0]
        foreach ($word in 'SSC_LOGO_MONO', 'ubuntu', 'debian', 'windows') {
            $os.background_templates[0] | Should -Match $word
        }
    }
}

Describe 'Loading the profile' {
    It 'works without any of the tools, prints nothing and leaves the prompt alone' {
        $setup = New-TestSetup
        New-Item -ItemType File -Path (Join-Path $setup.Home 'a.txt') | Out-Null
        $run = Invoke-Profile $setup -After ($ListShortcuts + @'

$SscTestResult.Prompt = "$(prompt)"
$SscTestResult.Zoxide = [bool](Get-Command z -ErrorAction Ignore)
Set-Location -LiteralPath $env:HOME
$SscTestResult.List = @(ll | ForEach-Object { $_.GetType().Name })
'@)
        $run.Errors | Should -BeNullOrEmpty
        $run.Code | Should -Be 0
        $run.Output | Should -BeNullOrEmpty
        @($run.Result.Functions | Sort-Object) | Should -Be @($Shortcuts | Sort-Object)
        $run.Result.Prompt | Should -Not -Be 'SSC-OMP'
        $run.Result.Zoxide | Should -BeFalse
        # Without eza, ll is Get-ChildItem: objects, not text.
        @($run.Result.List) | Should -Be @('FileInfo')
    }

    It 'leaves names that are already taken, and the user decides first' {
        $setup = New-TestSetup
        New-FakeTool $setup 'o' | Out-Null
        Set-Content -LiteralPath (Join-Path $setup.Profile 'profile.local.ps1') -Value @(
            'function ll { ''mine'' }'
            '$SscSkipShortcuts = @(''la'')'
        )
        $run = Invoke-Profile $setup -Before 'function global:status { ''theirs'' }' -After ($ListShortcuts + @'

$SscTestResult.Status = status
$SscTestResult.List = ll
$SscTestResult.O = (Get-Command o).CommandType.ToString()
'@)
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Status | Should -Be 'theirs'
        $run.Result.List | Should -Be 'mine'
        $run.Result.O | Should -Be 'Application'
        @($run.Result.Functions) | Should -Not -Contain 'la'
        @($run.Result.Functions) | Should -Contain 'l'
    }

    It 'gives way to what the rest of the profile brings in, at the first idle moment (issue #65)' {
        $setup = New-TestSetup
        # A program in a folder and a module in a module folder that the
        # profile adds and imports after SSC's block, so they are not there
        # at load time.
        $later = $setup.Clone()
        $later.Bin = Join-Path $setup.Base 'later'
        New-Item -ItemType Directory -Path $later.Bin | Out-Null
        New-FakeTool $later 'l' | Out-Null
        $modules = Join-Path $setup.Base 'modules'
        New-Item -ItemType Directory -Path (Join-Path $modules 'SscLater') | Out-Null
        Set-Content -LiteralPath (Join-Path $modules 'SscLater/SscLater.psm1') -Value "function docs { 'module docs' }"
        # PSReadLine registers SSC's check; a stand-in, since tests have no console.
        $run = Invoke-Profile $setup -Before 'New-Module -Name PSReadLine -ScriptBlock { } | Import-Module' `
            -Environment @{ SSC_TEST_LATER = $later.Bin; SSC_TEST_MODULES = $modules } -After ($ListShortcuts + @'

$env:PATH += [IO.Path]::PathSeparator + $env:SSC_TEST_LATER
$env:PSModulePath += [IO.Path]::PathSeparator + $env:SSC_TEST_MODULES
function global:ll { 'mine' }
Set-Alias -Name o -Value Get-Location -Scope Global
Import-Module SscLater
$SscTestResult.Loaded = $SscTestResult.Functions
'@ + "`n" + $RaiseIdle + "`n" + @'
$SscTestResult.L = (Get-Command l).CommandType.ToString()
$SscTestResult.Docs = try { docs } catch { "SSC docs: $_" }
$SscTestResult.List = ll
$SscTestResult.O = (Get-Command o).CommandType.ToString()
$SscTestResult.Left = @(Get-Command -CommandType Function -Name ssc, status, logo, la, o -ErrorAction Ignore | ForEach-Object Name)
'@)
        $run.Errors | Should -BeNullOrEmpty
        $run.Output | Should -BeNullOrEmpty
        @($run.Result.Loaded | Sort-Object) | Should -Be @($Shortcuts | Sort-Object)
        $run.Result.Pending | Should -Be 0
        @($run.Result.ActionErrors) | Should -BeNullOrEmpty
        $run.Result.Leftover | Should -BeFalse
        $run.Result.L | Should -Be 'Application'
        # An imported module's function replaces SSC's by itself.
        $run.Result.Docs | Should -Be 'module docs'
        # Later functions and aliases win by themselves; SSC leaves them alone.
        $run.Result.List | Should -Be 'mine'
        $run.Result.O | Should -Be 'Alias'
        @($run.Result.Left | Sort-Object) | Should -Be @('la', 'logo', 'o', 'ssc', 'status')
    }

    It 'keeps every shortcut when nothing came in later, also when the profile loads twice' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -Before 'New-Module -Name PSReadLine -ScriptBlock { } | Import-Module' `
            -After ('. $env:SSC_TEST_PROFILE' + "`n" + $RaiseIdle + "`n" + $ListShortcuts)
        $run.Errors | Should -BeNullOrEmpty
        $run.Output | Should -BeNullOrEmpty
        $run.Result.Pending | Should -Be 0
        @($run.Result.ActionErrors) | Should -BeNullOrEmpty
        $run.Result.Leftover | Should -BeFalse
        @($run.Result.Functions | Sort-Object) | Should -Be @($Shortcuts | Sort-Object)
    }

    It 'uses Oh My Posh with the theme next to it, zoxide and eza, and shows no overview in a script' {
        $setup = New-TestSetup
        $omp = New-FakeTool $setup 'oh-my-posh' -Output "function global:prompt { 'SSC-OMP' }"
        New-FakeTool $setup 'zoxide' -Output "function global:z { 'zoxide-z' }" | Out-Null
        $eza = New-FakeTool $setup 'eza' -Output 'eza-out'
        $fastfetch = New-FakeTool $setup 'fastfetch'
        $run = Invoke-Profile $setup -After @'
$SscTestResult.Prompt = prompt
$SscTestResult.Z = z
$SscTestResult.List = ll
$SscTestResult.Mono = [bool]$env:SSC_LOGO_MONO
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Output | Should -BeNullOrEmpty
        $run.Result.Prompt | Should -Be 'SSC-OMP'
        $run.Result.Z | Should -Be 'zoxide-z'
        $run.Result.List | Should -Be 'eza-out'
        $run.Result.Mono | Should -BeFalse
        (Get-Content -Raw -LiteralPath $omp) | Should -BeLike "*init pwsh --config*$(Join-Path $setup.Profile 'ssc.omp.json')*"
        (Get-Content -Raw -LiteralPath $eza).Trim() | Should -Be '-l --icons=auto'
        Test-Path -LiteralPath $fastfetch | Should -BeFalse
    }

    It 'makes the logo monochrome with NO_COLOR and with logo color off' {
        $setup = New-TestSetup
        New-FakeTool $setup 'oh-my-posh' | Out-Null
        $run = Invoke-Profile $setup -Environment @{ NO_COLOR = '1' } -After '$SscTestResult.Mono = $env:SSC_LOGO_MONO'
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Mono | Should -Be '1'

        $run = Invoke-Profile $setup -After @'
$SscTestResult.Off = logo color off
$SscTestResult.MonoOff = $env:SSC_LOGO_MONO
$SscTestResult.On = logo color on
$SscTestResult.MonoOn = [bool]$env:SSC_LOGO_MONO
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Off | Should -Match 'monochrome'
        $run.Result.MonoOff | Should -Be '1'
        $run.Result.On | Should -Match 'in color'
        $run.Result.MonoOn | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $setup.Data 'logo-color-off') | Should -BeFalse
    }
}

Describe 'ssc commands (#88)' {
    It 'lists in help and tips only what works here' {
        $setup = New-TestSetup
        Set-Content -LiteralPath (Join-Path $setup.Profile 'profile.local.ps1') -Value @(
            'function ll { ''mine'' }'
            '$SscSkipShortcuts = @(''la'', ''reload'')'
        )
        $run = Invoke-Profile $setup -After @'
$SscTestResult.Help = @(ssc help)
$SscTestResult.Bare = @(ssc)
$SscTestResult.Tips = @(ssc tips)
$SscTestResult.Aliases = @(ssc aliases)
'@
        $run.Errors | Should -BeNullOrEmpty
        $help = $run.Result.Help -join "`n"
        $help | Should -Match 'ssc reload +Load SSC'
        $help | Should -Match 'ssc tips .*Shortcut: tips\.'
        $help | Should -Not -Match 'Shortcut: reload'
        $help | Should -Not -Match '(?m)^  ll '
        $help | Should -Not -Match '(?m)^  la '
        $help | Should -Match '(?m)^  docs +Go to Documents'
        ($run.Result.Bare -join "`n") | Should -Be $help
        if ($IsWindows) {
            # Without SSC in WSL: no ssc shell zsh (#94).
            $help | Should -Not -Match 'ssc shell|touch-id'
            $help | Should -Match 'ssc default-shell'
            $help | Should -Match 'ssc update +Update SSC''s PowerShell 7 setup'
            $help | Should -Match 'ssc restore +Remove SSC''s PowerShell 7 setup; WSL and Zsh stay'
        } else {
            $help | Should -Match 'ssc default-shell'
            $help | Should -Match 'ssc update'
        }
        $tips = $run.Result.Tips -join "`n"
        # No PSReadLine in a test: none of its keys.
        $tips | Should -Not -Match 'Up / Down|Ctrl\+R|Right arrow'
        $tips | Should -Match 'Ctrl\+L'
        $tips | Should -Not -Match '(?m)^  reload '
        @($run.Result.Aliases | ForEach-Object { ($_.Trim() -split ' ')[0] }) | Should -Not -Contain 'll'
    }

    It 'names unknown and reserved commands' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
$SscTestResult.Unknown = try { ssc frobnicate; 'no error' } catch { "$_" }
$SscTestResult.Install = try { ssc install; 'no error' } catch { "$_" }
$SscTestResult.Shell = try { @(ssc shell pwsh) -join ' ' } catch { "$_" }
$SscTestResult.Usage = try { ssc shell fish; 'no error' } catch { "$_" }
'@
        $run.Result.Unknown | Should -Match 'Unknown SSC command: frobnicate'
        $run.Result.Install | Should -Match 'not an SSC command'
        $run.Result.Shell | Should -Match 'already in PowerShell 7'
        $run.Result.Usage | Should -Match 'Usage: ssc shell'
    }

    It 'reloads in the same process, keeps your commands and prompt, and adds no second check' {
        $setup = New-TestSetup
        $local = Join-Path $setup.Profile 'profile.local.ps1'
        Set-Content -LiteralPath $local -Value 'function mine { ''one'' }'
        $run = Invoke-Profile $setup -Before 'New-Module -Name PSReadLine -ScriptBlock { } | Import-Module' `
            -Environment @{ SSC_TEST_LOCAL = $local } -After ($ListShortcuts + @'

$before = $PID
function global:typed { 'typed' }
Set-Alias -Name tt -Value Get-Date -Scope Global
function global:prompt { 'MY> ' }
Set-Content -LiteralPath $env:SSC_TEST_LOCAL -Value @('function mine { ''two'' }', '$SscSkipShortcuts = @(''docs'')')
$SscTestResult.Reload = @(ssc reload) + @(ssc reload) + @(reload)
$SscTestResult.SamePid = $PID -eq $before
$SscTestResult.Typed = typed
$SscTestResult.Alias = [bool](Get-Alias -Name tt -ErrorAction Ignore)
$SscTestResult.Prompt = prompt
$SscTestResult.Mine = mine
$SscTestResult.Docs = [bool](Get-Command -Name docs -CommandType Function -ErrorAction Ignore)
$SscTestResult.Checks = @(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -ErrorAction Ignore).Count
'@)
        $run.Errors | Should -BeNullOrEmpty
        @($run.Result.Reload) | Should -Be (@('SSC reloaded in this PowerShell.') * 3)
        $run.Result.SamePid | Should -BeTrue
        $run.Result.Typed | Should -Be 'typed'
        $run.Result.Alias | Should -BeTrue
        $run.Result.Prompt | Should -Be 'MY> '
        # profile.local.ps1 runs again, and its functions reach the session.
        $run.Result.Mine | Should -Be 'two'
        # A shortcut skipped since the last load goes.
        $run.Result.Docs | Should -BeFalse
        $run.Result.Checks | Should -Be 1
    }

    It 'starts no program for help, tips or the prompt label at startup' {
        $setup = New-TestSetup
        $logs = foreach ($name in 'zsh', 'ps', 'sh', 'curl', 'python3') { New-FakeTool $setup $name }
        $run = Invoke-Profile $setup -After '$SscTestResult.Done = $true'
        $run.Errors | Should -BeNullOrEmpty
        foreach ($log in $logs) { Test-Path -LiteralPath $log | Should -BeFalse -Because $log }
    }

    It 'compares release versions as config/zshrc does' -Skip:$IsWindows {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
$SscTestResult.Cases = @(
    (Test-SscNewer 'v1.2.0' 'v1.2.0-rc.3'), (Test-SscNewer 'v1.2.0-rc.1' 'v1.2.0-beta.9'),
    (Test-SscNewer 'v1.2.0-beta.10' 'v1.2.0-beta.9'), (Test-SscNewer 'v1.10.0' 'v1.9.9'),
    (Test-SscNewer 'v1.1.0' 'v1.2.0-beta.1'), (Test-SscNewer 'v1.2.0' 'v1.2.0'), (Test-SscNewer 'v1.2' 'v1.1.0'))
'@
        @($run.Result.Cases) | Should -Be @($true, $true, $true, $true, $false, $false, $false)
    }
}

Describe 'status' {
    It 'shows the overview with the layout for this system and turns the greeting off and on' {
        $setup = New-TestSetup
        $fastfetch = New-FakeTool $setup 'fastfetch'
        $linux = Join-Path $setup.Home '.config/fastfetch/linux.jsonc'
        New-Item -ItemType Directory -Force -Path (Split-Path $linux) | Out-Null
        Set-Content -LiteralPath $linux -Value '{}'
        $run = Invoke-Profile $setup -After @'
status
$SscTestResult.Off = ssc status off
$SscTestResult.Marker = Test-Path -LiteralPath (Join-Path $SscData 'status-off')
$SscTestResult.On = status on
'@
        $run.Errors | Should -BeNullOrEmpty
        $call = (Get-Content -Raw -LiteralPath $fastfetch).Trim()
        if ($IsLinux) { $call | Should -Be "--config $linux" }
        elseif ($IsWindows) { $call | Should -BeLike '--config none --logo-type small --structure *' }
        else { $call | Should -Be '' }
        $run.Result.Off | Should -Match 'no longer shows'
        $run.Result.Marker | Should -BeTrue
        $run.Result.On | Should -Match 'shows again'
        Test-Path -LiteralPath (Join-Path $setup.Data 'status-off') | Should -BeFalse
    }

    It 'says when Fastfetch is missing' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After 'try { status } catch { $SscTestResult.Error = "$_" }'
        $run.Result.Error | Should -Match 'Fastfetch is not installed'
    }
}

Describe 'Saving status and logo color' {
    # Output and errors of each command, as an interactive shell shows them.
    BeforeAll {
        $script:Off = @'
$ErrorActionPreference = 'Continue'
$SscTestResult.Status = @(status off 2>&1 | ForEach-Object { "$_" }) -join "`n"
$SscTestResult.Logo = @(logo color off 2>&1 | ForEach-Object { "$_" }) -join "`n"
$SscTestResult.Mono = [bool]$env:SSC_LOGO_MONO
'@
        $script:On = $Off -replace ' off 2>&1', ' on 2>&1'
    }

    It 'says so and keeps the setting when the settings folder cannot be made' {
        $setup = New-TestSetup
        New-FakeTool $setup 'oh-my-posh' | Out-Null
        Set-Content -LiteralPath $setup.Data -Value 'not a folder'
        $run = Invoke-Profile $setup -After $Off
        $because = $run | ConvertTo-Json -Depth 5
        $run.Errors | Should -BeNullOrEmpty -Because $because
        $run.Result.Status | Should -Match 'could not change .*status-off.* The setting is as it was' -Because $because
        $run.Result.Status | Should -Not -Match 'no longer shows'
        $run.Result.Logo | Should -Match 'could not change .*logo-color-off' -Because $because
        $run.Result.Logo | Should -Not -Match 'Saved'
        $run.Result.Mono | Should -BeFalse
        (Get-Content -Raw -LiteralPath $setup.Data).Trim() | Should -Be 'not a folder'
    }

    It 'says so and keeps the setting when the files cannot be removed' {
        if (-not $IsWindows -and (& id -u) -eq '0') {
            Set-ItResult -Skipped -Because 'root can remove files from a read-only folder'
            return
        }
        $setup = New-TestSetup
        New-FakeTool $setup 'oh-my-posh' | Out-Null
        New-Item -ItemType Directory -Force -Path $setup.Data | Out-Null
        $markers = @('status-off', 'logo-color-off' | ForEach-Object { Join-Path $setup.Data $_ })
        foreach ($marker in $markers) { Set-Content -LiteralPath $marker -Value '' }
        # Windows does not remove a read-only file; Linux and macOS, nothing from a read-only folder.
        if ($IsWindows) { foreach ($marker in $markers) { (Get-Item -LiteralPath $marker).Attributes = 'ReadOnly' } }
        else { & chmod 555 $setup.Data }
        try {
            $run = Invoke-Profile $setup -After $On
        } finally {
            if ($IsWindows) { foreach ($marker in $markers) { (Get-Item -LiteralPath $marker).Attributes = 'Normal' } }
            else { & chmod 755 $setup.Data }
        }
        $because = $run | ConvertTo-Json -Depth 5
        $run.Errors | Should -BeNullOrEmpty -Because $because
        $run.Result.Status | Should -Match 'could not change .*status-off \(.+\)\. The setting is as it was' -Because $because
        $run.Result.Status | Should -Not -Match 'shows again'
        $run.Result.Logo | Should -Match 'could not change .*logo-color-off \(.+\)' -Because $because
        $run.Result.Logo | Should -Not -Match 'Saved'
        $run.Result.Mono | Should -BeTrue
        foreach ($marker in $markers) { Test-Path -LiteralPath $marker | Should -BeTrue }
    }
}

Describe 'Test-SscPlainStart' {
    It 'is true only without a command or script' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
$SscTestResult.Plain = @(@(), @('-NoLogo'), @('-l', '-nologo'), @('-NoExit'), @('--login')) |
    ForEach-Object { Test-SscPlainStart -Arguments $_ }
$SscTestResult.Command = @(@('-Command', 'x'), @('-c', 'x'), @('script.ps1'), @('-File', 'a.ps1'),
    @('-NoExit', '-Command', 'x'), @('-NonInteractive')) | ForEach-Object { Test-SscPlainStart -Arguments $_ }
'@
        $run.Errors | Should -BeNullOrEmpty
        @($run.Result.Plain) | Should -Not -Contain $false
        @($run.Result.Command) | Should -Not -Contain $true
    }
}

Describe 'Windows PowerShell 5.1' -Skip:(-not $IsWindows) {
    It 'ignores the profile' {
        $count = & powershell.exe -NoProfile -NonInteractive -Command ". '$(Join-Path $Source 'profile.ps1')'; @(Get-Command ssc, ll -ErrorAction SilentlyContinue).Count"
        $LASTEXITCODE | Should -Be 0
        $count | Should -Be '0'
    }
}

Describe 'Native Windows ssc update, restore, default-shell and shell zsh (#94)' {
    It 'runs an installer only with the SHA-256 that SHA256SUMS lists for it' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
$bytes = [Text.Encoding]::UTF8.GetBytes('Write-Host hi')
$sha = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
$other = 'a' * 64
$SscTestResult.Good = Test-SscReleaseSum $bytes "$other  get.sh`n$sha  get.ps1`n" 'get.ps1'
$SscTestResult.Star = Test-SscReleaseSum $bytes "$sha *get.ps1`r`n" 'get.ps1'
$SscTestResult.Wrong = Test-SscReleaseSum $bytes "$other  get.ps1`n" 'get.ps1'
$SscTestResult.Missing = Test-SscReleaseSum $bytes "$sha  get.sh`n" 'get.ps1'
$SscTestResult.Upper = Test-SscReleaseSum $bytes "$($sha.ToUpperInvariant())  get.ps1`n" 'get.ps1'
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Good | Should -BeTrue
        $run.Result.Star | Should -BeTrue
        $run.Result.Wrong | Should -BeFalse
        $run.Result.Missing | Should -BeFalse
        $run.Result.Upper | Should -BeFalse
    }

    It 'runs the release''s get.ps1: the latest to update, the installed one to restore and for default-shell' -Skip:(-not $IsWindows) {
        $setup = New-TestSetup
        New-Item -ItemType Directory -Force $setup.Data | Out-Null
        Set-Content -LiteralPath (Join-Path $setup.Data 'version') 'v1.2.0'
        $run = Invoke-Profile $setup -After @'
$global:SscCalls = @()
function global:Get-SscWindowsInstaller([string]$Version) {
    $global:SscCalls += "get $Version"
    @{ Version = 'v1.3.0'; Text = 'param([switch]$PowerShell, [switch]$Restore, [string]$DefaultShell, [string]$Distribution) $global:SscCalls += "run $PowerShell $Restore [$DefaultShell] [$Distribution]"; $global:LASTEXITCODE = 0' }
}
function global:Read-Host { 'y' }
$null = ssc update
$null = ssc restore
ssc default-shell zsh Debian
ssc default-shell
$SscTestResult.Calls = $global:SscCalls
Set-Content -LiteralPath (Join-Path $SscData 'version') 'v9.0.0'
$global:SscCalls = @()
$SscTestResult.Newer = @(ssc update) -join ' '
$SscTestResult.NewerCalls = $global:SscCalls
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Calls | Should -Be @(
            'get ', 'run True False [] []',
            'get v1.2.0', 'run True True [] []',
            'get v1.2.0', 'run False False [zsh] [Debian]',
            'get v1.2.0', 'run False False [show] []')
        $run.Result.Newer | Should -Match 'SSC v9\.0\.0 is newer than the latest release, v1\.3\.0\. Nothing was changed\.'
        $run.Result.NewerCalls | Should -Be @('get ')
    }

    It 'ssc shell zsh opens SSC''s Zsh in the WSL distribution that has it' -Skip:(-not $IsWindows) {
        $setup = New-TestSetup
        $fragment = Join-Path $setup.Data 'debian.json'
        New-Item -ItemType Directory -Force $setup.Data | Out-Null
        Set-Content -LiteralPath $fragment '{ "profiles": [ { "name": "Sexy Shell Config - Debian", "commandline": "wsl.exe --distribution Debian --cd ~ --exec /usr/bin/zsh -l" } ] }'
        @{ profiles = @(@{ file = $fragment; sha256 = '' }) } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $setup.Data 'windows.json')
        $log = Join-Path $setup.Data 'wsl.log'
        $fake = Join-Path $setup.Data 'wsl.ps1'
        Set-Content -LiteralPath $fake "Add-Content -LiteralPath '$log' (`$args -join ' '); `$global:LASTEXITCODE = 0"
        $run = Invoke-Profile $setup -After @"
function global:Get-SscTool([string]`$Name) { if (`$Name -eq 'wsl') { [pscustomobject]@{ Source = '$fake' } } }
`$SscTestResult.Help = @(ssc help) -join "``n"
`$SscTestResult.Out = @(ssc shell zsh) -join ' '
try { ssc shell zsh Ubuntu } catch { `$SscTestResult.Wrong = "`$_" }
"@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Help | Should -Match 'ssc shell zsh \[distribution\]'
        $run.Result.Wrong | Should -Match 'SSC is not installed in Ubuntu\. It is in: Debian\.'
        $run.Result.Out | Should -Match 'Zsh in Debian\. Type exit to come back to PowerShell\.'
        $calls = @(Get-Content -LiteralPath $log)
        $calls.Count | Should -Be 2
        $calls[0] | Should -Match '^--distribution Debian --exec /bin/sh -c test -x /usr/bin/zsh'
        $calls[1] | Should -Be '--distribution Debian --cd ~ --exec /usr/bin/zsh -l'
    }

    It 'drives this repository''s get.ps1: default-shell, and a restore that keeps Zsh in WSL' -Skip:(-not $IsWindows) {
        # The profile's commands against the real installer, not a stand-in:
        # get.ps1 pinned as the release workflow renders it, with only the
        # download left out. Everything it reads or removes is in the test's
        # LOCALAPPDATA; the record holds two Terminal profiles, nothing else.
        $setup = New-TestSetup
        New-Item -ItemType Directory -Force $setup.Data | Out-Null
        Set-Content -LiteralPath (Join-Path $setup.Data 'version') 'v1.2.0'
        $installer = Join-Path $setup.Base 'get.ps1'
        $text = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '../../get.ps1'))
        [IO.File]::WriteAllText($installer, $text.Replace('@SSC_VERSION@', 'v1.2.0').Replace('@SSC_GET_SHA256@', '0' * 64).Replace('@SSC_SHA256@', '0' * 64))
        $fragments = Join-Path $setup.LocalAppData 'Microsoft\Windows Terminal\Fragments\Sexy Shell Config'
        New-Item -ItemType Directory -Force $fragments | Out-Null
        $debian = Join-Path $fragments 'debian.json'
        $pwsh7 = Join-Path $fragments 'powershell-7.json'
        Set-Content -LiteralPath $debian '{ "profiles": [ { "name": "Sexy Shell Config - Debian", "commandline": "wsl.exe --distribution Debian --cd ~ --exec /usr/bin/zsh -l" } ] }'
        Set-Content -LiteralPath $pwsh7 '{ "profiles": [ { "name": "Sexy Shell Config - PowerShell 7", "commandline": "pwsh.exe -NoLogo" } ] }'
        $sha = { param($Path) [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($Path))).ToLowerInvariant() }
        $record = @{ profiles = @(@{ file = $debian; sha256 = (& $sha $debian) }, @{ file = $pwsh7; sha256 = (& $sha $pwsh7) }) }
        $run = Invoke-Profile $setup -After @"
`$global:SscAsked = @()
function global:Get-SscWindowsInstaller([string]`$Version) {
    `$global:SscAsked += `$Version
    @{ Text = [IO.File]::ReadAllText('$installer'); Version = 'v1.2.0' }
}
function global:Read-Host { 'y' }
# irm | iex runs get.ps1 without strict mode; this test is about the options.
Set-StrictMode -Off
`$SscTestResult.Zsh = @(ssc default-shell zsh Ubuntu 6>&1) -join ' '
`$SscTestResult.ZshCode = `$LASTEXITCODE
`$SscTestResult.Show = @(ssc default-shell 6>&1) -join ' '
`$SscTestResult.Back = @(ssc default-shell restore 6>&1) -join ' '
`$SscTestResult.BackCode = `$LASTEXITCODE
'$($record | ConvertTo-Json -Depth 4 -Compress)' | Set-Content -LiteralPath (Join-Path `$SscData 'windows.json')
`$SscTestResult.Pwsh = @(ssc default-shell pwsh 6>&1) -join ' '
`$SscTestResult.PwshCode = `$LASTEXITCODE
`$SscTestResult.Restore = @(ssc restore 6>&1) -join ' '
`$SscTestResult.RestoreCode = `$LASTEXITCODE
`$SscTestResult.Kept = @(Get-SscWslDistributions)
`$SscTestResult.Asked = `$global:SscAsked
"@
        $run.Errors | Should -BeNullOrEmpty
        # -DefaultShell zsh with -Distribution, before SSC has any Zsh profile.
        $run.Result.Zsh | Should -Match 'SSC has no Windows Terminal profile for Zsh in Ubuntu\.'
        $run.Result.ZshCode | Should -Be 1
        $run.Result.Show | Should -Match 'SSC finds no single Windows Terminal settings file'
        $run.Result.Back | Should -Match 'SSC has not changed Windows Terminal''s default profile'
        $run.Result.BackCode | Should -Be 0
        # With SSC's PowerShell 7 profile recorded, pwsh gets past the profile
        # check and stops only at the missing Terminal settings file.
        $run.Result.Pwsh | Should -Match 'Windows Terminal has no settings file yet'
        $run.Result.PwshCode | Should -Be 1
        # -Restore -PowerShell: only the PowerShell 7 part goes.
        $run.Result.Restore | Should -Match 'Kept for Zsh in WSL'
        $run.Result.Restore | Should -Match 'SSC''s PowerShell 7 changes on Windows are removed\.'
        $run.Result.RestoreCode | Should -Be 0
        Test-Path -LiteralPath $pwsh7 | Should -BeFalse
        Test-Path -LiteralPath $debian | Should -BeTrue
        @($run.Result.Kept) | Should -Be @('Debian')
        @($run.Result.Asked) | Should -Be @('v1.2.0', 'v1.2.0', 'v1.2.0', 'v1.2.0', 'v1.2.0')
    }
}

Describe 'Everyday shortcuts, myip, admin and live tips (#94)' {
    BeforeAll {
        # A stand-in for PSReadLine with these key bindings and prediction source.
        function New-FakeReadLine([string[]]$Bindings, [string]$Prediction = 'None') {
            $handlers = ($Bindings | ForEach-Object {
                $key, $function = $_ -split '='
                "[pscustomobject]@{ Key = '$key'; Function = '$function'; Description = '' }"
            }) -join ', '
            "New-Module -Name PSReadLine -ScriptBlock { function Get-PSReadLineKeyHandler { [CmdletBinding()] param([switch]`$Bound) @($handlers) }; " +
                "function Get-PSReadLineOption { [pscustomobject]@{ PredictionSource = '$Prediction' } } } | Import-Module"
        }
    }

    It 'keeps PowerShell''s own gp, and pushes with git where the name is free' {
        $setup = New-TestSetup
        $log = New-FakeTool $setup 'git'
        $run = Invoke-Profile $setup -After '$SscTestResult.Gp = (Get-Command gp).CommandType.ToString()'
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Gp | Should -Be 'Alias'
        $run = Invoke-Profile $setup -Before 'Remove-Item -LiteralPath Alias:gp -Force' -After 'gp origin main; $SscTestResult.Done = $true'
        $run.Errors | Should -BeNullOrEmpty
        Get-Content -LiteralPath $log | Should -Be 'push origin main'
    }

    It 'has ec for ssc edit and the full name sexy-shell-config, both only where free' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
$SscTestResult.Help = @(ssc help) -join "`n"
$SscTestResult.Full = @(sexy-shell-config help) -join "`n"
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Help | Should -Match 'ssc edit .*Shortcut: ec\.'
        $run.Result.Full | Should -Be $run.Result.Help
        $run = Invoke-Profile $setup -Before 'function global:ec { ''mine'' }' -After '$SscTestResult.Ec = ec'
        $run.Result.Ec | Should -Be 'mine'
    }

    It 'myip shows the local addresses and the public one, and says when the lookup fails' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
function global:Get-SscLocalIPv4 { [pscustomobject]@{ Interface = 'eth0'; Address = '192.0.2.10' } }
function global:Get-SscPublicIPv4 { '203.0.113.7' }
$SscTestResult.Found = @(myip) -join "`n"
function global:Get-SscPublicIPv4 { $null }
function global:Get-SscLocalIPv4 { }
$SscTestResult.Missing = @(myip) -join "`n"
$SscTestResult.Parsed = @('203.0.113.7', " 198.51.100.1`n", '999.1.1.1', '<html>blocked</html>', '::1', '1.2.3', '') | ForEach-Object { "$(ConvertTo-SscIPv4 $_)" }
$SscTestResult.Real = @(Get-SscLocalIPv4 | Where-Object { $_.Address -like '127.*' }).Count
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Found | Should -Match 'Local IPv4 +192\.0\.2\.10  \(eth0\)'
        $run.Result.Found | Should -Match 'Public IPv4 +203\.0\.113\.7'
        $run.Result.Missing | Should -Match 'Local IPv4 +Unavailable'
        $run.Result.Missing | Should -Match 'Public IPv4 +Unavailable \(api\.ipify\.org did not answer\)'
        @($run.Result.Parsed) | Should -Be @('203.0.113.7', '198.51.100.1', '', '', '', '', '')
        $run.Result.Real | Should -Be 0
    }

    It 'contacts nothing and starts nothing for myip at startup' {
        $setup = New-TestSetup
        $logs = foreach ($name in 'curl', 'git') { New-FakeTool $setup $name }
        $run = Invoke-Profile $setup -After '$SscTestResult.Myip = [bool](Get-Command myip -CommandType Function)'
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Myip | Should -BeTrue
        foreach ($log in $logs) { Test-Path -LiteralPath $log | Should -BeFalse -Because $log }
    }

    It 'tips show the keys as PSReadLine binds them now, a remapped one included' {
        $setup = New-TestSetup
        $readLine = New-FakeReadLine @('UpArrow=HistorySearchBackward', 'DownArrow=HistorySearchForward', 'Tab=MenuComplete', 'Ctrl+k=ClearScreen', 'Ctrl+c=CopyOrCancelLine')
        $run = Invoke-Profile $setup -Before $readLine -After '$SscTestResult.Tips = @(ssc tips) -join "`n"'
        $run.Errors | Should -BeNullOrEmpty
        $tips = $run.Result.Tips
        $tips | Should -Match 'UpArrow / DownArrow +Search your history'
        $tips | Should -Match 'Tab +Complete commands, file names and options from a menu'
        $tips | Should -Match 'Ctrl\+k +Clear the screen'
        $tips | Should -Not -Match 'Ctrl\+L'
        $tips | Should -Match 'Ctrl\+c +Cancel the running command or the line'
        $tips | Should -Not -Match 'faded suggestion|fzf|exit PowerShell'
        $readLine = New-FakeReadLine @('RightArrow=ForwardChar', 'Ctrl+d=DeleteCharOrExit') 'History'
        $run = Invoke-Profile $setup -Before $readLine -After '$SscTestResult.Tips = @(ssc tips) -join "`n"'
        $run.Result.Tips | Should -Match 'RightArrow +Accept the faded suggestion'
        $run.Result.Tips | Should -Match 'Ctrl\+d +On an empty line: exit PowerShell'
        $run.Result.Tips | Should -Match 'Ctrl\+C +Cancel the running command'
        $run.Result.Tips | Should -Not -Match 'Search your history'
    }

    It 'tips have native PowerShell examples, and administrator ones only on Windows' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After '$SscTestResult.Tips = @(ssc tips) -join "`n"'
        $run.Errors | Should -BeNullOrEmpty
        $tips = $run.Result.Tips
        $tips | Should -Match 'Get-Help Get-ChildItem -Examples'
        $tips | Should -Match 'Get-Process \| Sort-Object CPU -Descending \| Select-Object -First 5'
        if ($IsWindows) {
            $tips | Should -Match 'sfc /verifyonly +Check the protected system files \(only reads\)'
            $tips | Should -Match 'DISM /Online /Cleanup-Image /CheckHealth'
            $tips | Should -Match '(?m)^  admin +Open PowerShell 7 as administrator|runs as administrator'
        } else {
            $tips | Should -Not -Match 'sfc|DISM|Administrator|admin'
        }
    }

    It 'admin is only for Windows' -Skip:$IsWindows {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
$SscTestResult.Defined = [bool](Get-Command admin -ErrorAction Ignore)
$SscTestResult.Direct = try { Start-SscAdmin; 'no error' } catch { "$_" }
'@
        $run.Result.Defined | Should -BeFalse
        $run.Result.Direct | Should -Match 'admin is for Windows'
    }

    It 'admin opens an elevated PowerShell 7 in this folder, and says when it was declined' -Skip:(-not $IsWindows) {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
function global:Test-SscElevated { $false }
function global:Start-Process { [CmdletBinding()] param($FilePath, $Verb, $ArgumentList) $global:SscStarted = @{ FilePath = $FilePath; Verb = $Verb; Arguments = @($ArgumentList) } }
Set-Location -LiteralPath $env:HOME
$SscTestResult.Opened = @(admin) -join ' '
$SscTestResult.Started = $global:SscStarted
function global:Start-Process { throw 'The operation was canceled by the user.' }
$SscTestResult.Declined = @(admin) -join ' '
function global:Test-SscElevated { $true }
$SscTestResult.Already = @(admin) -join ' '
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Opened | Should -Match 'opened in a new window'
        $run.Result.Started.Verb | Should -Be 'RunAs'
        $run.Result.Started.FilePath | Should -BeLike '*pwsh*'
        @($run.Result.Started.Arguments) | Should -Be @('-NoLogo', '-WorkingDirectory', ('"' + $setup.Home.TrimEnd('\') + '\."'))
        $run.Result.Declined | Should -Match '^Canceled'
        $run.Result.Already | Should -Match 'already runs as administrator'
    }

    It 'labels an elevated prompt in the theme, in color and monochrome' {
        $theme = Get-Content -Raw -LiteralPath (Join-Path $Source 'ssc.omp.json') | ConvertFrom-Json
        $root = @($theme.blocks[0].segments | Where-Object type -eq 'root')
        $root.Count | Should -Be 1
        $root[0].template | Should -Match 'ADMIN'
        ($root[0].background_templates -join ' ') | Should -Match 'SSC_LOGO_MONO'
    }
}
