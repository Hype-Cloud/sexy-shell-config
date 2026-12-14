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
            & /bin/chmod +x $path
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

    # A stand-in for PSReadLine with these key bindings (KEY=FUNCTION) and
    # prediction source, loaded before the profile (Invoke-Profile -Before).
    function New-FakeReadLine([string[]]$Bindings, [string]$Prediction = 'None') {
        $handlers = ($Bindings | ForEach-Object {
            $key, $function = $_ -split '='
            "[pscustomobject]@{ Key = '$key'; Function = '$function'; Description = '' }"
        }) -join ', '
        "New-Module -Name PSReadLine -ScriptBlock { function Get-PSReadLineKeyHandler { [CmdletBinding()] param([switch]`$Bound) @($handlers) }; " +
            "function Get-PSReadLineOption { [pscustomobject]@{ PredictionSource = '$Prediction' } } } | Import-Module"
    }

    # Text without SSC's color sequences.
    function Remove-Escape([string]$Text) { $Text -replace "$([char]27)\[[0-9;]*m", '' }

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
        @($theme.blocks[0].segments.type) | Should -Be @('os', 'text', 'root', 'path', 'git', 'text')
        # PS marks a PowerShell prompt, in letters, so also without colors (#88).
        # Hidden only after logo label off (#109).
        $theme.blocks[0].segments[1].template | Should -BeLike '{{ if not .Env.SSC_SHELL_LABEL_OFF }}* PS {{ end }}'
        $theme.blocks[0].segments[1].foreground | Should -Be '232'
        $theme.blocks[0].segments[1].background | Should -Be '7'
        $theme.blocks[0].segments[1].PSObject.Properties.Name | Should -Not -Contain 'background_templates'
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
        # Without Oh My Posh, an elevated PowerShell (GitHub's Windows runners
        # are) still shows ADMIN; a standard one keeps PowerShell's prompt (#94).
        $elevated = $IsWindows -and ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        if ($elevated) { $run.Result.Prompt | Should -Match "^$([char]27)\[1;31mADMIN$([char]27)\[0m PS .+> $" }
        else { $run.Result.Prompt | Should -Match '^PS .+> $' }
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

    It 'on Windows counts a program on PATH by its PATHEXT extension only (#72)' -Skip:(-not $IsWindows) {
        $setup = New-TestSetup
        New-Item -ItemType Directory -Force $setup.Bin | Out-Null
        foreach ($file in 'la.CMD', 'll.txt', 'docs.backup.exe') { Set-Content -LiteralPath (Join-Path $setup.Bin $file) -Value '@echo off' }
        $run = Invoke-Profile $setup -Environment @{ PATHEXT = '.COM;.EXE;.BAT;.CMD' } -After ($ListShortcuts + @'

$SscTestResult.OnPath = @('la', 'll', 'docs', 'myip' | Where-Object { Test-SscOnPath $_ })
'@)
        $run.Errors | Should -BeNullOrEmpty
        @($run.Result.OnPath) | Should -Be @('la')
        @($run.Result.Functions) | Should -Not -Contain 'la'
        @($run.Result.Functions) | Should -Contain 'll'
        @($run.Result.Functions) | Should -Contain 'docs'
    }

    It 'finds tools as Get-Command -CommandType Application does, without it (#72)' {
        $setup = New-TestSetup
        $first = Join-Path $setup.Base 'first'
        New-Item -ItemType Directory -Force $setup.Bin, $first, (Join-Path $first 'fzf') | Out-Null
        if ($IsWindows) {
            # PATHEXT's order inside a folder, the first folder before a later
            # one; a script or another extension is no program.
            foreach ($file in 'zoxide.cmd', 'zoxide.exe', 'eza.ps1', 'fastfetch.txt') { Set-Content -LiteralPath (Join-Path $first $file) -Value '@echo off' }
            foreach ($file in 'zoxide.exe', 'eza.exe', 'fastfetch.exe', 'fzf.exe') { Set-Content -LiteralPath (Join-Path $setup.Bin $file) -Value '@echo off' }
            $environment = @{ PATHEXT = '.COM;.EXE;.BAT;.CMD'; SSC_TEST_FIRST = $first }
        } else {
            # A file that nobody may run is no program; a folder neither.
            foreach ($file in 'zoxide', 'eza', 'fastfetch') { Set-Content -LiteralPath (Join-Path $first $file) -Value '#!/bin/sh' }
            foreach ($file in 'zoxide', 'eza', 'fastfetch', 'fzf') { Set-Content -LiteralPath (Join-Path $setup.Bin $file) -Value '#!/bin/sh' }
            & chmod 755 (Join-Path $first 'zoxide') (Join-Path $setup.Bin 'zoxide') (Join-Path $setup.Bin 'eza') (Join-Path $setup.Bin 'fastfetch') (Join-Path $setup.Bin 'fzf')
            & chmod 644 (Join-Path $first 'eza') (Join-Path $first 'fastfetch')
            $environment = @{ SSC_TEST_FIRST = $first }
        }
        $run = Invoke-Profile $setup -Environment $environment -Before '$env:PATH = $env:SSC_TEST_FIRST + [IO.Path]::PathSeparator + $env:PATH' -After @'
$SscTestResult.Found = [ordered]@{}
foreach ($name in 'zoxide', 'eza', 'fastfetch', 'fzf', 'nothing-here', 'a/b') {
    $mine = Find-SscProgram $name
    $theirs = Get-Command -Name $name -CommandType Application -ErrorAction Ignore | Select-Object -First 1
    $SscTestResult.Found[$name] = @("$(if ($mine) { $mine.Source })", "$(if ($theirs) { $theirs.Source })")
}
'@
        $run.Errors | Should -BeNullOrEmpty
        # Get-Command also returns a file nobody may run (eza and fastfetch in
        # the first folder elsewhere than Windows); a shell skips it, so SSC does.
        $same = if ($IsWindows) { 'zoxide', 'eza', 'fastfetch', 'fzf', 'nothing-here', 'a/b' } else { 'zoxide', 'fzf', 'nothing-here', 'a/b' }
        foreach ($name in $same) {
            $pair = @($run.Result.Found.$name)
            $pair[0] | Should -Be $pair[1] -Because $name
        }
        $expected = if ($IsWindows) { Join-Path $first 'zoxide.exe' } else { Join-Path $first 'zoxide' }
        @($run.Result.Found.zoxide)[0] | Should -Be $expected
        @($run.Result.Found.eza)[0] | Should -Be (Join-Path $setup.Bin $(if ($IsWindows) { 'eza.exe' } else { 'eza' }))
        @($run.Result.Found.'nothing-here')[0] | Should -BeNullOrEmpty
    }

    It 'searches installed modules only for Verb-Noun names at load, not for short ones (#72)' {
        $setup = New-TestSetup
        # Installed, not imported: its short function name no longer costs a
        # search of every module at startup; its hyphenated one still wins.
        $modules = Join-Path $setup.Base 'installed'
        # Two modules: finding the hyphenated name imports its module.
        foreach ($pair in @(@('SscShort', 'docs'), @('SscLong', 'sexy-shell-config'))) {
            New-Item -ItemType Directory -Path (Join-Path $modules $pair[0]) | Out-Null
            Set-Content -LiteralPath (Join-Path $modules "$($pair[0])/$($pair[0]).psd1") -Value "@{ RootModule = '$($pair[0]).psm1'; ModuleVersion = '1.0'; FunctionsToExport = @('$($pair[1])') }"
            Set-Content -LiteralPath (Join-Path $modules "$($pair[0])/$($pair[0]).psm1") -Value "function $($pair[1]) { 'module' }"
        }
        $run = Invoke-Profile $setup -Environment @{ SSC_TEST_MODULES = $modules } -Before '$env:PSModulePath += [IO.Path]::PathSeparator + $env:SSC_TEST_MODULES' -After @'
$SscTestResult.Docs = "$((Get-Item -LiteralPath Function:docs -ErrorAction Ignore).ScriptBlock)"
$SscTestResult.Full = "$((Get-Item -LiteralPath Function:sexy-shell-config -ErrorAction Ignore).ScriptBlock)"
$SscTestResult.Preference = [bool](Get-Variable -Name PSModuleAutoLoadingPreference -Scope Global -ErrorAction Ignore)
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Docs | Should -Match 'MyDocuments|Documents'
        $run.Result.Full | Should -Not -Match 'Invoke-SscCommand'
        # The session's own auto-loading setting is left as it was (unset).
        $run.Result.Preference | Should -BeFalse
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
        # One Oh My Posh process: the --print step its own init would start (#72).
        $calls = @(Get-Content -LiteralPath $omp | Where-Object { $_ })
        $calls.Count | Should -Be 1
        $calls[0] | Should -BeLike "*init pwsh --config=*$(Join-Path $setup.Profile 'ssc.omp.json')*--print*"
        (Get-Content -Raw -LiteralPath $eza).Trim() | Should -Be '-l --icons=auto'
        Test-Path -LiteralPath $fastfetch | Should -BeFalse
    }

    It 'finds a program installed after startup on ssc reload, with PATH unchanged (#94)' -Skip:(-not $IsWindows) {
        # Beta.7: Fastfetch installed into a folder already on PATH, in the
        # same session; the PATH listing from startup did not have it.
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -Environment @{ SSC_TEST_BIN = $setup.Bin } -After @'
$SscTestResult.Before = [bool](Get-SscTool 'fastfetch')
Set-Content -LiteralPath (Join-Path $env:SSC_TEST_BIN 'fastfetch.cmd') -Value '@echo off'
$SscTestResult.Stale = [bool](Find-SscProgram 'fastfetch')
$path = $env:PATH
$null = ssc reload
$SscTestResult.After = (Get-SscTool 'fastfetch').Source
$SscTestResult.Kept = $env:PATH.StartsWith($path.TrimEnd(';'))
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Before | Should -BeFalse
        # Startup lists PATH once: a new file is seen only after a reload.
        $run.Result.Stale | Should -BeFalse
        $run.Result.After | Should -Be (Join-Path $setup.Bin 'fastfetch.cmd')
        # This session's own PATH entries stay first, as they were.
        $run.Result.Kept | Should -BeTrue
    }

    It 'keeps a pasted block as one input through Enter, only where Enter is PSReadLine''s own (#110): <Case>' -Skip:(-not $IsWindows) -ForEach @(
        @{ Case = 'AcceptLine'; Enter = 'AcceptLine'; Off = $false; Expected = 'SscPasteEnter' }
        @{ Case = 'a binding of your own'; Enter = 'ValidateAndAcceptLine'; Off = $false; Expected = 'ValidateAndAcceptLine' }
        @{ Case = 'ssc shell paste off'; Enter = 'AcceptLine'; Off = $true; Expected = 'AcceptLine' }
    ) {
        $setup = New-TestSetup
        if ($Off) { New-Item -ItemType Directory -Force $setup.Data | Out-Null; New-Item -ItemType File (Join-Path $setup.Data 'shell-paste-off') | Out-Null }
        $fake = @'
New-Module -Name PSReadLine -ScriptBlock {
    $global:SscFakeEnter = $env:SSC_TEST_ENTER
    function Get-PSReadLineKeyHandler { param([string[]]$Chord, [switch]$Bound) if ($Chord) { [pscustomobject]@{ Key = 'Enter'; Function = $global:SscFakeEnter } } }
    function Set-PSReadLineKeyHandler { param([string[]]$Chord, $Key, $Function, $ScriptBlock, $BriefDescription, $Description)
        if ("$Chord" -eq 'Enter') { $global:SscFakeEnter = if ($BriefDescription) { $BriefDescription } else { $Function } } }
    function Set-PSReadLineOption { }
    Export-ModuleMember -Function *
} | Import-Module
'@
        $run = Invoke-Profile $setup -Before $fake -Environment @{ SSC_TEST_ENTER = $Enter } -After @'
# Nothing at startup (#72): the binding waits for the first idle moment.
$SscTestResult.Startup = $global:SscFakeEnter
$SscTestResult.Idle = @(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -ErrorAction Ignore).Count
$null = Set-SscPasteEnter
$SscTestResult.Loaded = $global:SscFakeEnter
$null = ssc reload
$null = Set-SscPasteEnter
$SscTestResult.Reloaded = $global:SscFakeEnter
$SscTestResult.Off = @(ssc shell paste off) -join ' '
$SscTestResult.AfterOff = $global:SscFakeEnter
$SscTestResult.Show = @(ssc shell paste) -join ' '
$SscTestResult.On = @(ssc shell paste on) -join ' '
$SscTestResult.AfterOn = $global:SscFakeEnter
try { ssc shell paste maybe } catch { $SscTestResult.Bad = "$_" }
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Startup | Should -Be $Enter
        $run.Result.Idle | Should -Be 1
        $run.Result.Loaded | Should -Be $Expected
        $run.Result.Reloaded | Should -Be $Expected
        $run.Result.Off | Should -Match 'runs line by line again'
        $run.Result.Show | Should -Match 'runs line by line, as in stock PowerShell'
        $run.Result.On | Should -Match 'stays one input'
        if ($Enter -eq 'AcceptLine') {
            $run.Result.AfterOff | Should -Be 'AcceptLine'
            $run.Result.AfterOn | Should -Be 'SscPasteEnter'
        } else {
            $run.Result.AfterOff | Should -Be $Enter
            $run.Result.AfterOn | Should -Be $Enter
            $run.Result.On | Should -Match 'binding of your own'
        }
        $run.Result.Bad | Should -Match 'Usage: ssc shell paste \[on\|off\]'
    }

    It 'adds only the saved PATH entries a session lacks, keeping its own (#94)' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -Environment @{ SSC_TEST_EXTRA = 'C:\extra' } -After @'
$SscTestResult.Same = Join-SscPath 'C:\a;C:\b\' 'c:\A' 'C:\b'
$SscTestResult.New = Join-SscPath 'C:\a;' 'C:\a;%SSC_TEST_EXTRA%' 'C:\u;;C:\U\'
$SscTestResult.Empty = Join-SscPath '' 'C:\m' ''
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Same | Should -BeExactly 'C:\a;C:\b\'
        $run.Result.New | Should -BeExactly 'C:\a;C:\extra;C:\u'
        $run.Result.Empty | Should -BeExactly 'C:\m'
    }

    It 'falls back to the usual Oh My Posh init where --print is unknown (#72)' -Skip:$IsWindows {
        $setup = New-TestSetup
        $log = Join-Path $setup.Base 'omp.log'
        $path = Join-Path $setup.Bin 'oh-my-posh'
        Set-Content -LiteralPath $path -Value @('#!/bin/sh', "echo `"`$*`" >> '$log'", 'case "$*" in *--print*) echo unknown flag >&2; exit 1 ;; esac', "echo `"function global:prompt { 'OLD-OMP' }`"")
        & /bin/chmod +x $path
        $run = Invoke-Profile $setup -After '$SscTestResult.Prompt = prompt'
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Prompt | Should -Be 'OLD-OMP'
        @(Get-Content -LiteralPath $log).Count | Should -Be 2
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

Describe 'Logo background preference (#109)' {
    It 'persists independently of color and keeps the PS segment neutral' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
logo background on | Out-Null
logo color off | Out-Null
logo color on | Out-Null
$SscTestResult.Background = $env:SSC_LOGO_BACKGROUND
$theme = Get-Content -Raw $SscTheme | ConvertFrom-Json
$SscTestResult.PS = $theme.blocks[0].segments[1].background
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Background | Should -Be '1'
        $run.Result.PS | Should -Be '7'
        Test-Path -LiteralPath (Join-Path $setup.Data 'logo-background-on') | Should -BeTrue
        $again = Invoke-Profile $setup -After '$SscTestResult.Background = $env:SSC_LOGO_BACKGROUND'
        $again.Result.Background | Should -Be '1'
    }
    It 'bare logo and logo color show the settings; a wrong word gets the usage line only (#109)' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
$SscTestResult.Bare = @(ssc logo) -join "`n"
$SscTestResult.Color = @(ssc logo color) -join "`n"
$SscTestResult.Background = @(ssc logo background) -join "`n"
$SscTestResult.Wrong = @(ssc logo colour on 2>&1 | ForEach-Object { "$_" }) -join "`n"
$SscTestResult.Code = $LASTEXITCODE
'@
        $run.Result.Bare | Should -Match 'Logo color: on'
        $run.Result.Bare | Should -Match 'Logo background: off \(the colored glyph on gray\)'
        $run.Result.Bare | Should -Match 'PS label: on'
        $run.Result.Color | Should -Not -Match 'background'
        $run.Result.Background | Should -Not -Match 'Logo color'
        $run.Result.Code | Should -Be 2
        $run.Errors | Should -Match 'Usage: logo color\|background\|label \[on\|off\]'
        $run.Errors | Should -Not -Match 'Invoke-SscLogo|line:|CategoryInfo'
    }
}

Describe 'PS label preference (#109)' {
    It 'hides the PS label only while logo label is off, and keeps the choice' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
$SscTestResult.Default = [bool]$env:SSC_SHELL_LABEL_OFF
$SscTestResult.Off = logo label off
$SscTestResult.EnvOff = $env:SSC_SHELL_LABEL_OFF
$SscTestResult.Show = @(ssc logo label) -join "`n"
$theme = Get-Content -Raw $SscTheme | ConvertFrom-Json
$SscTestResult.Template = $theme.blocks[0].segments[1].template
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Default | Should -BeFalse
        $run.Result.Off | Should -Match 'hidden'
        $run.Result.EnvOff | Should -Be '1'
        $run.Result.Show | Should -Match '^PS label: off\.'
        $run.Result.Show | Should -Not -Match 'Logo (color|background)'
        # The theme shows the label unless that variable is set.
        $run.Result.Template | Should -Match '^\{\{ if not \.Env\.SSC_SHELL_LABEL_OFF \}\}.* PS \{\{ end \}\}$'
        Test-Path -LiteralPath (Join-Path $setup.Data 'logo-label-off') | Should -BeTrue
        $again = Invoke-Profile $setup -After '$SscTestResult.Env = $env:SSC_SHELL_LABEL_OFF; $SscTestResult.On = logo label on; $SscTestResult.After = [bool]$env:SSC_SHELL_LABEL_OFF'
        $again.Result.Env | Should -Be '1'
        $again.Result.On | Should -Match 'shown'
        $again.Result.After | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $setup.Data 'logo-label-off') | Should -BeFalse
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
            $help | Should -Not -Match 'ssc shell zsh|touch-id'
            $help | Should -Match 'ssc default-shell'
            $help | Should -Match 'ssc update +Update SSC: PowerShell 7 and Zsh in WSL, all or the ones you choose'
            $help | Should -Match 'ssc restore \[--all\] \[--offline\] +Remove SSC''s PowerShell 7 setup \(--all: everything on Windows\); WSL stays'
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

    It 'gives help for one command in three equal forms, and runs nothing for it (#94)' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
$global:SscRan = @()
function global:Invoke-SscReload { $global:SscRan += 'reload' }
function global:Edit-SscLocal { $global:SscRan += 'edit' }
function global:Invoke-SscUpdate { $global:SscRan += 'update' }
function global:Invoke-SscDefaultShell { $global:SscRan += 'default-shell' }
function global:Show-SscStatus { $global:SscRan += 'status' }
foreach ($topic in 'tips', 'aliases', 'status', 'logo', 'edit', 'reload', 'shell', 'default-shell', 'update', 'restore', 'help') {
    $SscTestResult["$topic-a"] = @(ssc help $topic) -join "`n"
    $SscTestResult["$topic-b"] = @(ssc $topic help) -join "`n"
    $SscTestResult["$topic-c"] = @(ssc $topic --help) -join "`n"
}
$SscTestResult.Ec = @(ec help) -join "`n"
$SscTestResult.Reload = @(reload --help) -join "`n"
$SscTestResult.Status = @(status help) -join "`n"
$SscTestResult.Ran = $global:SscRan
$ErrorActionPreference = 'Continue'
$Error.Clear()
$null = ssc help nosuch 2>$null
$SscTestResult.Unknown = @($Error | ForEach-Object { "$_" }) -join ' '
'@
        $run.Errors | Should -BeNullOrEmpty
        $plain = { param($Text) $Text -replace "$([char]27)\[[0-9;]*m", '' }
        foreach ($topic in 'tips', 'aliases', 'status', 'logo', 'edit', 'reload', 'shell', 'default-shell', 'update', 'restore', 'help') {
            $a = $run.Result."$topic-a"
            $a | Should -Not -BeNullOrEmpty
            (& $plain $a) | Should -Match "(?m)^  ssc $([regex]::Escape($topic))  "
            $run.Result."$topic-b" | Should -BeExactly $a
            $run.Result."$topic-c" | Should -BeExactly $a
        }
        (& $plain $run.Result.'restore-a') | Should -Match '--offline'
        (& $plain $run.Result.'update-a') | Should -Match 'ssc update notify \[on\|off\]'
        (& $plain $run.Result.Ec) | Should -Match '(?m)^  ssc edit  '
        (& $plain $run.Result.Reload) | Should -Match '(?m)^  ssc reload  '
        (& $plain $run.Result.Status) | Should -Match '(?m)^  ssc status  '
        @($run.Result.Ran).Count | Should -Be 0
        $run.Result.Unknown | Should -Match 'No help for nosuch\. Commands: tips, status'
    }
    It 'runs another shell through Invoke-SscKeepTitle and changes no title when output is redirected (#109)' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
$target = 'inner'
$SscTestResult.Ran = Invoke-SscKeepTitle { "ran $target" }
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Ran | Should -Be 'ran inner'
    }
    It 'keeps this session''s startup time and shows it only on request or when turned on (#72, #109)' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
$SscTestResult.Load = $global:SscLoadMs
$SscTestResult.Ready = $global:SscReadyMs
$SscTestResult.Text = @(ssc shell speed) -join ' '
$SscTestResult.On = @(ssc shell speed on) -join ' '
$SscTestResult.Marker = Test-Path (Join-Path $SscData 'shell-speed-pwsh')
$SscTestResult.Off = @(ssc shell speed off) -join ' '
$SscTestResult.Gone = -not (Test-Path (Join-Path $SscData 'shell-speed-pwsh'))
$ErrorActionPreference = 'Continue'
$Error.Clear()
$null = ssc shell speed fast 2>$null
$SscTestResult.Usage = @($Error | ForEach-Object { "$_" }) -join ' '
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Load | Should -BeGreaterOrEqual 0
        $run.Result.Ready | Should -BeGreaterOrEqual $run.Result.Load
        $run.Result.Text | Should -Match "^SSC's profile loaded in [0-9]+ ms; PowerShell was ready [0-9]+ ms after it started\.$"
        $run.Result.On | Should -Match 'ssc shell speed off'
        $run.Result.Marker | Should -BeTrue
        $run.Result.Gone | Should -BeTrue
        $run.Result.Usage | Should -Match 'Usage: ssc shell speed \[on\|off\]'
        # Not interactive here: no startup line, even when on.
        @($run.Output) -join ' ' | Should -Not -Match "SSC's profile loaded"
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
function global:Get-SscColumns { 120 }
status
$SscTestResult.Off = ssc status off
$SscTestResult.Marker = Test-Path -LiteralPath (Join-Path $SscData 'status-off')
$SscTestResult.On = status on
'@
        $run.Errors | Should -BeNullOrEmpty
        $call = (Get-Content -Raw -LiteralPath $fastfetch).Trim()
        if ($IsLinux) { $call | Should -Be "--config $linux" }
        elseif ($IsWindows) { $call | Should -Be '--config none --structure title:separator:os:kernel:uptime:shell:cpu:gpu:memory:disk --logo-type small' }
        else { $call | Should -Be '--logo macos' }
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
        else { & /bin/chmod 555 $setup.Data }
        try {
            $run = Invoke-Profile $setup -After $On
        } finally {
            if ($IsWindows) { foreach ($marker in $markers) { (Get-Item -LiteralPath $marker).Attributes = 'Normal' } }
            else { & /bin/chmod 755 $setup.Data }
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
function global:Get-SscLocalInstaller([string]$Version) {
    $global:SscCalls += "local $Version"
    @{ Version = $Version; Text = 'param([switch]$PowerShell, [switch]$Restore, [string]$DefaultShell, [string]$Distribution) $global:SscCalls += "run $PowerShell $Restore [$DefaultShell] [$Distribution]"; $global:LASTEXITCODE = 0' }
}
function global:Read-Host { 'y' }
$null = ssc update
$null = ssc restore
ssc default-shell zsh Debian
ssc default-shell Ubuntu-24.04
ssc default-shell
# #94: restore undoes the most recent change, --original goes to the one
# from before SSC; ssc default shell is the same command.
ssc default-shell restore
ssc default shell restore --original
try { ssc default-shell restore --original extra } catch { }
try { ssc default-shell --original } catch { }
$SscTestResult.Calls = $global:SscCalls
Set-Content -LiteralPath (Join-Path $SscData 'version') 'v9.0.0'
$global:SscCalls = @()
$SscTestResult.Newer = @(ssc update 6>&1 | ForEach-Object { "$_" }) -join ' '
$SscTestResult.NewerCalls = $global:SscCalls
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Calls | Should -Be @(
            'get ', 'run True False [] []',
            'local v1.2.0', 'run True True [] []',
            'local v1.2.0', 'run False False [zsh] [Debian]',
            'local v1.2.0', 'run False False [zsh] [Ubuntu-24.04]',
            'local v1.2.0', 'run False False [show] []',
            'local v1.2.0', 'run False False [restore] []',
            'local v1.2.0', 'run False False [original] []')
        $run.Result.Newer | Should -Match 'SSC v9\.0\.0 is newer than the latest release, v1\.3\.0\. Nothing was changed\.'
        $run.Result.NewerCalls | Should -Be @('get ')
    }

    It 'ssc explorer runs the installed get.ps1 with -Explorer (#94)' -Skip:(-not $IsWindows) {
        $setup = New-TestSetup
        New-Item -ItemType Directory -Force $setup.Data | Out-Null
        Set-Content -LiteralPath (Join-Path $setup.Data 'version') 'v1.2.0'
        $run = Invoke-Profile $setup -After @'
$global:SscCalls = @()
function global:Get-SscLocalInstaller([string]$Version) {
    @{ Version = $Version; Text = 'param([string]$Explorer) $global:SscCalls += "explorer [$Explorer]"; $global:LASTEXITCODE = 0' }
}
ssc explorer
ssc explorer show
ssc explorer off
ssc explorer on
ssc explorer noexit off
ssc explorer noexit on
foreach ($bad in @(@('noexit'), @('On'), @('on', 'off'), @('noexit', 'maybe'))) { try { ssc explorer @bad 2>$null } catch { } }
$SscTestResult.Calls = $global:SscCalls
$SscTestResult.Help = @(ssc help explorer 6>&1 | ForEach-Object { "$_" }) -join ' '
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Calls | Should -Be @('explorer [show]', 'explorer [show]', 'explorer [off]', 'explorer [on]', 'explorer [noexit-off]', 'explorer [noexit-on]')
        $run.Result.Help | Should -Match 'ssc explorer noexit on\|off'
    }

    It 'ssc vscode runs get.ps1 -VsCode on Windows, the installer copy''s vscode_font.py elsewhere (#109)' {
        $setup = New-TestSetup
        New-Item -ItemType Directory -Force $setup.Data | Out-Null
        Set-Content -LiteralPath (Join-Path $setup.Data 'version') 'v1.2.0'
        if (-not $IsWindows) {
            $installer = Join-Path $setup.Data 'installer'
            New-Item -ItemType Directory -Force $installer | Out-Null
            Set-Content -LiteralPath (Join-Path $installer 'vscode_font.py') -Value 'import sys; print("vscode_font", *sys.argv[1:])'
            # The test's PATH has only its own folder: python3 is the real one.
            $python = (Get-Command python3 -CommandType Application | Select-Object -First 1).Source
            $shim = Join-Path $setup.Bin 'python3'
            Set-Content -LiteralPath $shim -Value "#!/bin/sh`nexec '$python' `"`$@`""
            & chmod +x $shim
        }
        $run = Invoke-Profile $setup -After @'
$global:SscCalls = @()
function global:Get-SscLocalInstaller([string]$Version) {
    @{ Version = $Version; Text = 'param([string]$VsCode) $global:SscCalls += "vscode [$VsCode]"; $global:LASTEXITCODE = 0' }
}
# Output first, then added: on Windows the fake get.ps1 adds to the list itself.
foreach ($choice in @(@(), @('show'), @('on'), @('off'))) { $out = @(ssc vscode @choice | ForEach-Object { "$_" }); $global:SscCalls += $out }
foreach ($bad in @(@('On'), @('on', 'off'), @('maybe'))) { try { ssc vscode @bad 2>$null } catch { } }
$SscTestResult.Calls = $global:SscCalls
$SscTestResult.Help = @(ssc help vscode 6>&1 | ForEach-Object { "$_" }) -join ' '
'@
        $run.Errors | Should -BeNullOrEmpty
        $expected = if ($IsWindows) { @('vscode [show]', 'vscode [show]', 'vscode [on]', 'vscode [off]') }
        else { @('vscode_font show', 'vscode_font show', 'vscode_font on', 'vscode_font off') }
        $run.Result.Calls | Should -Be $expected
        $run.Result.Help | Should -Match 'ssc vscode on\|off'
    }

    It 'asks [Y/n] for the restore asked for and [y/N] for more; Enter is yes only when typed (#107)' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
$global:SscAnswers = [Collections.Queue]::new()
function global:Read-Host([string]$Prompt) { $global:SscPrompts += $Prompt; if ($global:SscAnswers.Count) { $global:SscAnswers.Dequeue() } else { $null } }
function Ask([string[]]$Answers, [switch]$Yes, [bool]$Typed = $true) {
    $global:SscAnswers = [Collections.Queue]::new([object[]]$Answers)
    $global:SscPrompts = @()
    $global:SscTyped = $Typed
    $result = Read-SscConfirm 'Go?' -DefaultYes:$Yes 6>$null
    "$result $($global:SscPrompts.Count)"
}
function global:Test-SscTypedInput { $global:SscTyped }
$SscTestResult.EnterYes = Ask @('') -Yes
$SscTestResult.EnterPiped = Ask @('') -Yes -Typed $false
$SscTestResult.No = Ask @('No') -Yes
$SscTestResult.Again = Ask @('maybe', ' Y ') -Yes
$SscTestResult.End = Ask @() -Yes
$SscTestResult.EnterNo = Ask @('')
$SscTestResult.YesNo = Ask @('yes')
$global:SscPrompts = @()
$global:SscAnswers = [Collections.Queue]::new()
Read-SscConfirm 'Go?' -DefaultYes | Out-Null
$SscTestResult.Hint = $global:SscPrompts[0]
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.EnterYes | Should -Be 'True 1'
        $run.Result.EnterPiped | Should -Be 'False 2'
        $run.Result.No | Should -Be 'False 1'
        $run.Result.Again | Should -Be 'True 2'
        $run.Result.End | Should -Be 'False 1'
        $run.Result.EnterNo | Should -Be 'False 1'
        $run.Result.YesNo | Should -Be 'True 1'
        $run.Result.Hint | Should -Be 'Go? [Y/n]'
    }

    It 'ssc restore reads --all and --offline strictly; --offline never downloads (#107)' -Skip:(-not $IsWindows) {
        $setup = New-TestSetup
        New-Item -ItemType Directory -Force $setup.Data | Out-Null
        Set-Content -LiteralPath (Join-Path $setup.Data 'version') 'v1.2.0'
        $run = Invoke-Profile $setup -After @'
$global:SscCalls = @()
function global:Get-SscWindowsInstaller([string]$Version) { $global:SscCalls += "download $Version"; @{ Version = $Version; Text = 'param([switch]$Restore, [switch]$PowerShell) $global:SscCalls += "run $Restore $PowerShell"' } }
function global:Read-Host { $global:SscCalls += 'asked'; 'y' }
$ErrorActionPreference = 'Continue'
# No local copy: --offline refuses, without a download and before running anything.
$Error.Clear()
$null = ssc restore --offline 2>$null
$SscTestResult.Offline = @($Error | ForEach-Object { "$_" }) -join ' '
$SscTestResult.OfflineCode = $LASTEXITCODE
$SscTestResult.OfflineCalls = $global:SscCalls
# A typo is refused before any question.
$global:SscCalls = @()
$Error.Clear()
$null = ssc restore --ofline 2>$null
$SscTestResult.Typo = @($Error | ForEach-Object { "$_" }) -join ' '
$SscTestResult.TypoCode = $LASTEXITCODE
$SscTestResult.TypoCalls = $global:SscCalls
# Help is read-only.
$SscTestResult.Help = @(ssc restore help) -join "`n"
$SscTestResult.HelpCalls = $global:SscCalls
# Without --offline the same release may be downloaded; --all is the full restore.
$null = ssc restore 3>$null
$null = ssc restore --all 3>$null
$SscTestResult.Calls = $global:SscCalls
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Offline | Should -Match 'SSC restore --offline: .*Nothing was downloaded and nothing was changed'
        $run.Result.OfflineCode | Should -Be 1
        $run.Result.OfflineCalls | Should -Be @('asked')
        $run.Result.Typo | Should -Match 'Usage: ssc restore \[--all\] \[--offline\] \(--ofline is not an option'
        $run.Result.TypoCode | Should -Be 2
        @($run.Result.TypoCalls).Count | Should -Be 0
        $run.Result.Help | Should -Match 'ssc restore --all'
        $run.Result.Help | Should -Match 'RECOVERY\.txt'
        @($run.Result.HelpCalls).Count | Should -Be 0
        $run.Result.Calls | Should -Be @('asked', 'download v1.2.0', 'run True True', 'asked', 'download v1.2.0', 'run True False')
    }

    It 'default-shell refuses a missing local copy without a network fallback' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
function global:Get-SscWindowsInstaller { throw 'Unexpected network fallback' }
try { Invoke-SscWindowsInstaller 'v1.2.0' @{ DefaultShell = 'show' } }
catch { $SscTestResult.Refused = "$_" }
$SscTestResult.Code = $LASTEXITCODE
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Refused | Should -Match 'No installer was downloaded and no Terminal setting was changed'
        $run.Result.Code | Should -Be 1
    }

    It 'restore and default-shell run SSC''s verified local copy of the installed release, without the network (#107)' {
        $setup = New-TestSetup
        $folder = Join-Path $setup.Data 'installer'
        New-Item -ItemType Directory -Force $folder | Out-Null
        $copy = Join-Path $folder 'get-v1.2.0.ps1'
        # A stand-in get.ps1 with the pinned version line the real one has.
        [IO.File]::WriteAllText($copy, "param([switch]`$Restore, [switch]`$PowerShell, [string]`$DefaultShell)`n& {`n    `$version = 'v1.2.0'`n    `$global:SscRan += ""local `$version `$Restore `$PowerShell [`$DefaultShell]""`n    `$global:LASTEXITCODE = 0`n}`n")
        $sha = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($copy))).ToLowerInvariant()
        @{ installer = @{ file = 'get-v1.2.0.ps1'; version = 'v1.2.0'; sha256 = $sha } } | ConvertTo-Json -Depth 4 |
            Set-Content -LiteralPath (Join-Path $setup.Data 'windows.json')
        $run = Invoke-Profile $setup -After @'
$global:SscRan = @()
$global:SscAsked = @()
# No network: every download fails, and is counted.
function global:Get-SscReleaseFiles([string]$Base) { $global:SscAsked += $Base; @{ Error = 'No such host is known.' } }
Invoke-SscWindowsInstaller 'v1.2.0' @{ Restore = $true; PowerShell = $true }
Invoke-SscWindowsInstaller 'v1.2.0' @{ DefaultShell = 'show' }
$SscTestResult.Ran = $global:SscRan
$SscTestResult.Asked = @($global:SscAsked).Count
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Ran | Should -Be @('local v1.2.0 True True []', 'local v1.2.0 False False [show]')
        $run.Result.Asked | Should -Be 0
    }

    It 'runs no local copy that is changed, missing or of another release, and downloads only the installed release instead (#107)' {
        $setup = New-TestSetup
        $folder = Join-Path $setup.Data 'installer'
        New-Item -ItemType Directory -Force $folder | Out-Null
        $before = "`$global:TestCopy = '$(Join-Path $folder 'get-v1.2.0.ps1')'; `$global:TestRecord = '$(Join-Path $setup.Data 'windows.json')'"
        $run = Invoke-Profile $setup -Before $before -After @'
$good = "param([switch]`$Restore)`n    `$version = 'v1.2.0'`n`$global:SscRan += 'local'`n"
function Write-Copy([string]$Text) { [IO.File]::WriteAllText($TestCopy, $Text) }
function Get-Sum { [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($TestCopy))).ToLowerInvariant() }
function Write-Record([string]$Version, [string]$Sha) {
    @{ installer = @{ file = 'get-v1.2.0.ps1'; version = $Version; sha256 = $Sha } } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $TestRecord
}
function global:Get-SscWindowsInstaller([string]$Version) {
    $global:SscAsked += $Version
    @{ Version = $Version; Text = 'param([switch]$Restore) $global:SscRan += "downloaded"' }
}
function Test-Case([string]$Name) {
    $global:SscRan = @()
    $global:SscAsked = @()
    $warning = @(Invoke-SscWindowsInstaller 'v1.2.0' @{ Restore = $true } 3>&1 | ForEach-Object { "$_" }) -join ' '
    $SscTestResult[$Name] = "$($global:SscRan -join ',') from $($global:SscAsked -join ',')"
    $SscTestResult["$Name-warning"] = $warning
}
Write-Copy $good
$sum = Get-Sum
Write-Record 'v1.2.0' $sum
Test-Case 'Good'
Add-Content -LiteralPath $TestCopy '$global:SscRan += "tampered"'
Test-Case 'Changed'
Write-Copy $good
Write-Record 'v1.3.0' $sum
Test-Case 'Other'
Write-Record 'v1.2.0' $sum
Remove-Item -LiteralPath $TestCopy
Test-Case 'Missing'
Remove-Item -LiteralPath $TestRecord
Test-Case 'None'
@{ installer = @{ file = 'get-v1.2.0.ps1' } } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $TestRecord
Test-Case 'Incomplete'
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Good | Should -Be 'local from '
        $run.Result.'Good-warning' | Should -BeNullOrEmpty
        foreach ($case in 'Changed', 'Other', 'Missing', 'None', 'Incomplete') { $run.Result.$case | Should -Be 'downloaded from v1.2.0' }
        $run.Result.'Changed-warning' | Should -Match 'SSC: SSC''s local copy of its installer \(.*get-v1\.2\.0\.ps1\) is not the file SSC wrote, so it does not run\. Downloading the installer of SSC v1\.2\.0 from GitHub instead\.'
        $run.Result.'Other-warning' | Should -Match 'is for SSC v1\.3\.0, not the installed v1\.2\.0 \(an update did not finish\)\.'
        $run.Result.'Missing-warning' | Should -Match 'SSC''s local copy of its installer is missing'
        $run.Result.'None-warning' | Should -Match 'SSC has no local copy of its installer'
    }

    It 'recovers the installed predecessor offline before and after interrupted promotion, including same-version test builds' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
$folder = Join-Path $SscData 'installer'
New-Item -ItemType Directory -Force $folder | Out-Null
function New-Copy([string]$Name, [string]$Version, [string]$Label) {
    $path = Join-Path $folder $Name
    $text = "param([switch]`$Restore)`n    `$version = '$Version'`n`$global:SscRecoveryRan = '$Label'`n"
    [IO.File]::WriteAllText($path, $text)
    @{ file = $Name; version = $Version; sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($path))).ToLowerInvariant() }
}
$old = New-Copy 'get-v1.2.0-old.ps1' 'v1.2.0' 'old'
$new = New-Copy 'get-v1.3.0-new.ps1' 'v1.3.0' 'new'
function Save-Record($Record) { $Record | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $SscData 'windows.json') }
function global:Get-SscWindowsInstaller { throw 'No network allowed in this test' }
# Before promotion, then after record promotion but before the version changes.
Save-Record @{ installer = $old; installerPending = $new }
Invoke-SscWindowsInstaller 'v1.2.0' @{ Restore = $true }
$SscTestResult.Staged = $global:SscRecoveryRan
Save-Record @{ installer = $new; installerPrevious = $old }
Invoke-SscWindowsInstaller 'v1.2.0' @{ Restore = $true }
$SscTestResult.Interrupted = $global:SscRecoveryRan
Invoke-SscWindowsInstaller 'v1.3.0' @{ Restore = $true }
$SscTestResult.Completed = $global:SscRecoveryRan
$same = New-Copy 'get-v1.2.0-other.ps1' 'v1.2.0' 'other'
Save-Record @{ installer = $old; installerPending = $same }
Invoke-SscWindowsInstaller 'v1.2.0' @{ Restore = $true }
$SscTestResult.SameVersion = $global:SscRecoveryRan
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Staged | Should -Be 'old'
        $run.Result.Interrupted | Should -Be 'old'
        $run.Result.Completed | Should -Be 'new'
        $run.Result.SameVersion | Should -Be 'old'
    }

    It 'without a known installed release, runs and downloads nothing (#107)' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
$global:SscAsked = 0
function global:Get-SscReleaseFiles([string]$Base) { $global:SscAsked++; @{ Error = 'missing' } }
$ErrorActionPreference = 'Continue'
$Error.Clear()
Invoke-SscWindowsInstaller '' @{ Restore = $true } 2>$null
$SscTestResult.Errors = @($Error | ForEach-Object { "$_" })
$SscTestResult.Code = $LASTEXITCODE
$SscTestResult.Asked = $global:SscAsked
'@
        $run.Result.Errors -join ' ' | Should -Match 'SSC cannot tell which release is installed'
        $run.Result.Code | Should -Be 1
        $run.Result.Asked | Should -Be 0
    }

    It 'tells a release that is not published from no network and from a wrong checksum (#107)' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
$ErrorActionPreference = 'Continue'
foreach ($case in 'missing', 'No such host is known.', 'sum') {
    $global:SscCase = $case
    function global:Get-SscReleaseFiles([string]$Base) {
        if ($global:SscCase -eq 'sum') { return @{ Bytes = [byte[]](1, 2, 3); Sums = ('0' * 64) + '  get.ps1' } }
        @{ Error = $global:SscCase }
    }
    $Error.Clear()
    Invoke-SscWindowsInstaller 'v0.0.0' @{ Restore = $true } 2>$null 3>$null
    $SscTestResult[$case] = @($Error | ForEach-Object { "$_" }) -join ' | '
}
'@
        $run.Result.missing | Should -Match 'GitHub has no installer for SSC v0\.0\.0 \(HTTP 404 Not Found\): that release is not published'
        $run.Result.missing | Should -Match 'Without the network or a published release, run ssc update'
        $run.Result.'No such host is known.' | Should -Match 'Could not download the SSC installer \(No such host is known\.\)\. Check your internet connection'
        $run.Result.sum | Should -Match 'does not match the release''s SHA256SUMS, so it does not run'
    }

    It 'reads HTTP 404 as a release that is not there, and a refused connection as a network problem' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
# A one-request web server on this computer that answers 404.
$listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
$listener.Start()
$port = $listener.LocalEndpoint.Port
$job = Start-ThreadJob -ArgumentList $listener -ScriptBlock {
    param($Listener)
    $client = $Listener.AcceptTcpClient()
    $stream = $client.GetStream()
    $buffer = [byte[]]::new(8192)
    [void]$stream.Read($buffer, 0, $buffer.Length)
    $reply = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 404 Not Found`r`nContent-Length: 0`r`nConnection: close`r`n`r`n")
    $stream.Write($reply, 0, $reply.Length)
    $client.Close()
}
try {
    $SscTestResult.NotFound = (Get-SscReleaseFiles "http://127.0.0.1:$port").Error
} finally {
    $null = Wait-Job $job -Timeout 10
    $listener.Stop()
}
# Nothing listens there any more: the connection is refused.
$SscTestResult.Refused = (Get-SscReleaseFiles "http://127.0.0.1:$port").Error
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.NotFound | Should -Be 'missing'
        $run.Result.Refused | Should -Not -BeNullOrEmpty
        $run.Result.Refused | Should -Not -Be 'missing'
    }

    It 'ssc shell zsh opens SSC''s Zsh in the WSL distribution that has it' -Skip:(-not $IsWindows) {
        $setup = New-TestSetup
        $fragment = Join-Path $setup.Data 'debian.json'
        New-Item -ItemType Directory -Force $setup.Data | Out-Null
        Set-Content -LiteralPath $fragment '{ "profiles": [ { "name": "Sexy Shell Config - Debian", "commandline": "wsl.exe --distribution Debian --cd ~ --exec /usr/bin/zsh -l" } ] }'
        @{ profiles = @(@{ file = $fragment; sha256 = '' }) } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $setup.Data 'windows.json')
        $log = Join-Path $setup.Data 'wsl.log'
        $fake = Join-Path $setup.Data 'wsl.ps1'
        # SSC's Zsh is set up only in Debian.
        Set-Content -LiteralPath $fake "Add-Content -LiteralPath '$log' ((`$args -join ' ') -replace '[\r\n]+', ' '); `$global:LASTEXITCODE = if ((`$args -join ' ') -match '--distribution (\S+) --exec /bin/sh' -and `$Matches[1] -ne 'Debian') { 1 } else { 0 }"
        $run = Invoke-Profile $setup -After @"
function global:Get-SscTool([string]`$Name) { if (`$Name -eq 'wsl') { [pscustomobject]@{ Source = '$fake' } } }
function global:Get-SscWslRegistrations {
    [pscustomobject]@{ Name = 'Debian'; Default = `$false; HasUser = `$true; Version = 2 }
    [pscustomobject]@{ Name = 'Ubuntu'; Default = `$false; HasUser = `$true; Version = 2 }
}
function global:Invoke-SscProbe([string]`$File, [string[]]`$Arguments) { & `$File @Arguments; `$LASTEXITCODE -eq 0 }
`$SscTestResult.Help = @(ssc help) -join "``n"
`$SscTestResult.Out = @(ssc shell zsh) -join ' '
try { ssc shell zsh Ubuntu } catch { `$SscTestResult.Wrong = "`$_" }
"@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Help | Should -Match 'ssc shell zsh \[distribution\]'
        $run.Result.Help | Should -Match 'ssc shell zsh --list'
        $run.Result.Wrong | Should -Match 'SSC''s Zsh is not set up in Ubuntu\. To install it, run get\.ps1 -Distribution Ubuntu\.'
        $run.Result.Out | Should -Match 'Zsh in Debian\. Type exit \(or ssc pwsh\) to come back to PowerShell\.'
        $calls = @(Get-Content -LiteralPath $log)
        # Every initialized WSL2 registration is checked, not only those with
        # an SSC Terminal profile: SSC may be installed there independently.
        $calls.Count | Should -Be 4
        $calls[0] | Should -Match '^--distribution Debian --exec /bin/sh -c test -x /usr/bin/zsh'
        $calls[1] | Should -Match '^--distribution Ubuntu --exec /bin/sh'
        $calls[2] | Should -Be '--distribution Debian --cd ~ --exec /usr/bin/zsh -l'
        $calls[3] | Should -Match '^--distribution Ubuntu --exec /bin/sh'
    }

    It 'ssc shell zsh: a named, then a chosen, then WSL''s default distribution, never a silent switch (#94)' -Skip:(-not $IsWindows) {
        $setup = New-TestSetup
        New-Item -ItemType Directory -Force $setup.Data | Out-Null
        $log = Join-Path $setup.Data 'wsl.log'
        $fake = Join-Path $setup.Data 'wsl.ps1'
        # Registered: Ubuntu (WSL's default), Debian, and Arch whose first run has not happened.
        # SSC's Zsh is set up in the names listed in ready.txt.
        $ready = Join-Path $setup.Data 'ready.txt'
        Set-Content -LiteralPath $ready 'Debian'
        Set-Content -LiteralPath $fake "Add-Content -LiteralPath '$log' ((`$args -join ' ') -replace '[\r\n]+', ' '); `$global:LASTEXITCODE = if ((`$args -join ' ') -match '--distribution (\S+) --exec /bin/sh' -and @(Get-Content -LiteralPath '$ready') -notcontains `$Matches[1]) { 1 } else { 0 }"
        $run = Invoke-Profile $setup -After @"
function global:Get-SscTool([string]`$Name) { if (`$Name -eq 'wsl') { [pscustomobject]@{ Source = '$fake' } } }
function global:Get-SscWslRegistrations {
    [pscustomobject]@{ Name = 'Ubuntu'; Default = `$true; HasUser = `$true; Version = 2 }
    [pscustomobject]@{ Name = 'Debian'; Default = `$false; HasUser = `$true; Version = 2 }
    [pscustomobject]@{ Name = 'Arch'; Default = `$false; HasUser = `$false; Version = 2 }
}
function global:Invoke-SscProbe([string]`$File, [string[]]`$Arguments) { & `$File @Arguments; `$LASTEXITCODE -eq 0 }
function Capture([scriptblock]`$Block) { try { (@(& `$Block 2>&1) | ForEach-Object { "`$_" }) -join ' | ' } catch { "error: `$_" } }
# Not set up in WSL's default, one other has it, no terminal to ask in: fails and says how.
`$SscTestResult.Ambiguous = Capture { ssc shell zsh }
`$SscTestResult.Shown = Capture { ssc shell zsh --default }
`$SscTestResult.Unknown = Capture { ssc shell zsh --default Fedora }
`$SscTestResult.Chosen = Capture { ssc shell zsh --default Debian }
`$SscTestResult.File = (Get-Content -LiteralPath (Join-Path `$SscData 'zsh-distribution')).Trim()
`$SscTestResult.Preferred = Capture { ssc shell zsh }
# The chosen one stops working: no fallback to another distribution.
Set-Content -LiteralPath '$ready' 'Ubuntu'
`$SscTestResult.Broken = Capture { ssc shell zsh }
`$SscTestResult.Named = Capture { ssc shell zsh Ubuntu }
`$SscTestResult.Reset = Capture { ssc shell zsh --reset-default }
`$SscTestResult.Gone = Test-Path -LiteralPath (Join-Path `$SscData 'zsh-distribution')
`$SscTestResult.Automatic = Capture { ssc shell zsh }
`$SscTestResult.List = Capture { ssc shell zsh --list }
`$SscTestResult.Bad = Capture { ssc shell zsh --lst }
"@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Ambiguous | Should -Match "error: .*not set up in WSL's default distribution, Ubuntu\. It is set up in: Debian\. .*ssc shell zsh --default Debian"
        $run.Result.Shown | Should -Match "opens WSL's default distribution"
        $run.Result.Unknown | Should -Match 'error: .*Fedora is not registered in WSL'
        $run.Result.Chosen | Should -Match 'opens Debian from now on'
        $run.Result.File | Should -Be 'Debian'
        $run.Result.Preferred | Should -Match 'Zsh in Debian\.'
        $run.Result.Broken | Should -Match "error: .*not set up in Debian\..*--reset-default"
        $run.Result.Broken | Should -Not -Match 'Zsh in Ubuntu'
        $run.Result.Named | Should -Match 'Zsh in Ubuntu\.'
        $run.Result.Reset | Should -Match "WSL's default distribution again"
        $run.Result.Gone | Should -BeFalse
        $run.Result.Automatic | Should -Match 'Zsh in Ubuntu\.'
        $run.Result.List | Should -Match "Ubuntu +SSC's Zsh \(WSL default\)"
        $run.Result.List | Should -Match 'Debian +no SSC'
        $run.Result.List | Should -Match 'Arch +not set up yet'
        $run.Result.Bad | Should -Match 'error: .*Usage: ssc shell zsh'
        # Arch, whose first run has not happened, is never started.
        @(Get-Content -LiteralPath $log) -match 'Arch' | Should -BeNullOrEmpty
    }

    It 'short commands: zsh, a distribution''s name and ssc NAME open the same switch; zsh follows the Terminal default (#94)' -Skip:(-not $IsWindows) {
        $setup = New-TestSetup
        New-Item -ItemType Directory -Force $setup.Data | Out-Null
        $log = Join-Path $setup.Data 'wsl.log'
        $fake = Join-Path $setup.Data 'wsl.ps1'
        # The fake records the arguments and what SSC passes into WSL.
        Set-Content -LiteralPath $fake "Add-Content -LiteralPath '$log' (((`$args -join ' ') -replace '[\r\n]+', ' ') + ' |' + `$env:SSC_SHELL_PARENT + '|' + `$env:WSLENV); `$global:LASTEXITCODE = 0"
        # SSC's Debian profile is the Terminal default; Ubuntu is WSL's default.
        $profileGuid = { param($Name)
            $sha256 = [Security.Cryptography.SHA256]::Create()
            try { $bytes = $sha256.ComputeHash([Text.Encoding]::UTF8.GetBytes("sexy-shell-config:$Name")) }
            finally { $sha256.Dispose() }
            '{' + ([guid]::new([byte[]]$bytes[0..15])).ToString() + '}'
        }
        $guid = & $profileGuid 'Debian'
        $fragment = Join-Path $setup.Base 'debian.json'
        $line = 'wsl.exe --distribution Debian --cd ~ --exec /usr/bin/zsh -l'
        @{ profiles = @(@{ guid = $guid; name = 'SSC - Debian'; commandline = $line }) } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $fragment
        @{ profiles = @(@{ file = $fragment; sha256 = ''; target = 'Debian'; guid = $guid; kind = 'wsl'; commandline = $line }) } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $setup.Data 'windows.json')
        $settings = Join-Path $setup.LocalAppData 'Microsoft\Windows Terminal\settings.json'
        New-Item -ItemType Directory -Force (Split-Path $settings) | Out-Null
        Set-Content -LiteralPath $settings "// mine`n{ `"defaultProfile`": `"$guid`", `"profiles`": { `"list`": [] } }"
        $run = Invoke-Profile $setup -Environment @{ WSLENV = 'WT_SESSION' } -After @"
function global:Get-SscTool([string]`$Name) { if (`$Name -eq 'wsl') { [pscustomobject]@{ Source = '$fake' } } }
function global:Get-SscWslRegistrations {
    [pscustomobject]@{ Name = 'Ubuntu'; Default = `$true; HasUser = `$true; Version = 2 }
    [pscustomobject]@{ Name = 'Debian'; Default = `$false; HasUser = `$true; Version = 2 }
    [pscustomobject]@{ Name = 'Ubuntu-24.04'; Default = `$false; HasUser = `$true; Version = 2 }
    [pscustomobject]@{ Name = 'Help'; Default = `$false; HasUser = `$true; Version = 2 }
    [pscustomobject]@{ Name = 'Fresh'; Default = `$false; HasUser = `$false; Version = 2 }
}
function global:Test-SscWslZsh([string]`$Name) { `$Name -in 'Ubuntu', 'Debian', 'Ubuntu-24.04' }
function Capture([scriptblock]`$Block) { try { (@(& `$Block 2>&1) | ForEach-Object { "`$_" }) -join ' | ' } catch { "error: `$_" } }
`$SscTestResult.Names = @((Get-SscWslShortcuts).Keys)
`$SscTestResult.Zsh = Test-SscOwned 'zsh'
`$SscTestResult.Generic = Capture { zsh }
`$SscTestResult.Namespaced = Capture { ssc zsh }
`$SscTestResult.ByName = Capture { ssc ubuntu-24.04 }
`$SscTestResult.Block = Capture { & (Get-SscWslShortcuts)['debian'].Block }
`$SscTestResult.Unknown = Capture { ssc fedora }
`$SscTestResult.Pwsh = Capture { ssc pwsh }
`$SscTestResult.Env = "`$env:SSC_SHELL_PARENT|`$env:WSLENV"
"@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Names | Should -Be @('ubuntu', 'debian', 'ubuntu-24.04')
        $run.Result.Zsh | Should -BeTrue
        # The Terminal's default SSC profile wins over WSL's default.
        $run.Result.Generic | Should -Match 'Zsh in Debian\.'
        $run.Result.Namespaced | Should -Match 'Zsh in Debian\.'
        $run.Result.ByName | Should -Match 'Zsh in Ubuntu-24\.04\.'
        $run.Result.Block | Should -Match 'Zsh in Debian\.'
        $run.Result.Unknown | Should -Match 'Unknown SSC command: fedora'
        $run.Result.Pwsh | Should -Match 'already in PowerShell 7'
        # Put back after each switch.
        $run.Result.Env | Should -Be '|WT_SESSION'
        $calls = @(Get-Content -LiteralPath $log)
        $calls.Count | Should -Be 4
        foreach ($call in $calls) { $call | Should -Match "--cd ~ --exec /usr/bin/zsh -l \|win:[0-9]+\|WT_SESSION:SSC_SHELL_PARENT/u$" }
        $calls[2] | Should -Match '^--distribution Ubuntu-24\.04 '
    }

    It 'ssc zsh goes back to the Zsh in WSL that started this PowerShell, and only to it (#94)' -Skip:(-not $IsWindows) {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -Environment @{ SSC_SHELL_PARENT = 'wsl:Debian' } -After @"
`$SscTestResult.Kept = "`$env:SSC_SHELL_PARENT"
`$SscTestResult.Parent = `$SscShellWsl
"@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Kept | Should -Be ''
        $run.Result.Parent | Should -Be 'Debian'
        $run = Invoke-Profile $setup -Environment @{ SSC_SHELL_PARENT = 'wsl:Debian' } -After @"
ssc zsh
`$SscTestResult.NotReached = `$true
"@
        $run.Code | Should -Be 0
        $run.Result | Should -BeNullOrEmpty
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
        # Real legacy fragments always carried their deterministic identity.
        # A display label alone must never pass the ownership check.
        $profileGuid = { param($Name)
            $sha256 = [Security.Cryptography.SHA256]::Create()
            try { $bytes = $sha256.ComputeHash([Text.Encoding]::UTF8.GetBytes("sexy-shell-config:$Name")) }
            finally { $sha256.Dispose() }
            '{' + ([guid]::new([byte[]]$bytes[0..15])).ToString() + '}'
        }
        @{ profiles = @(@{ name = 'Sexy Shell Config - Debian'; guid = (& $profileGuid 'Debian'); commandline = 'wsl.exe --distribution Debian --cd ~ --exec /usr/bin/zsh -l' }) } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $debian
        @{ profiles = @(@{ name = 'Sexy Shell Config - PowerShell 7'; guid = (& $profileGuid 'PowerShell 7'); commandline = 'pwsh.exe -NoLogo' }) } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $pwsh7
        $sha = { param($Path) [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($Path))).ToLowerInvariant() }
        $record = @{ profiles = @(@{ file = $debian; sha256 = (& $sha $debian) }, @{ file = $pwsh7; sha256 = (& $sha $pwsh7) }) }
        $run = Invoke-Profile $setup -After @"
`$global:SscAsked = @()
function global:Get-SscLocalInstaller([string]`$Version) {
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
        $run.Result.Zsh | Should -Match 'SSC has no Windows Terminal profile for Zsh in Ubuntu, and SSC''s Zsh was not found set up there\.'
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
        @($run.Result.Started.Arguments) | Should -Be @('-NoLogo', '-NoProfileLoadTime', '-WorkingDirectory', ('"' + $setup.Home.TrimEnd('\') + '\."'))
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
    It 'shows only the status and a duration from 3 seconds on the right, no clock (#109)' {
        # The clock (always there, with a background) stretched into gray
        # bars on earlier prompts when Windows Terminal was resized; the
        # maintainer chose the earlier right prompt over clock parity.
        $theme = Get-Content -Raw -LiteralPath (Join-Path $Source 'ssc.omp.json') | ConvertFrom-Json
        $right = @($theme.blocks | Where-Object type -eq 'rprompt')
        $right.Count | Should -Be 1
        @($right[0].segments.type) | Should -Be @('status', 'executiontime')
        $right[0].segments[1].options.threshold | Should -Be 3000
    }
}

Describe 'The overview adapts to the window (status and the greeting)' {
    It 'shows the layout chosen for the window each time: full, side, top or none' {
        $setup = New-TestSetup
        $fastfetch = New-FakeTool $setup 'fastfetch'
        $folder = Join-Path $setup.Home '.config/fastfetch'
        New-Item -ItemType Directory -Force -Path $folder | Out-Null
        $linux = Join-Path $folder 'linux.jsonc'
        $compact = Join-Path $folder 'compact.jsonc'
        # SSC puts these files on macOS and Linux; Windows has none.
        if (-not $IsWindows) { Set-Content -LiteralPath $linux, $compact -Value '{}' }
        $run = Invoke-Profile $setup -After @'
# Here output goes to a pipe: without a terminal, the full layout at any size.
$global:SscTestLayout = 'none'
function global:Get-SscOverviewLayout { $global:SscTestLayout }
status
# On a terminal, the layout for the window each time.
function global:Test-SscTerminal { $true }
foreach ($layout in 'full', 'side', 'top', 'none') {
    $global:SscTestLayout = $layout
    status
}
Show-SscStatus -Greeting
$SscTestResult.Done = $true
'@
        $run.Errors | Should -BeNullOrEmpty
        $calls = @(Get-Content -LiteralPath $fastfetch | ForEach-Object { $_.Trim() })
        if ($IsWindows) {
            $full = '--config none --structure title:separator:os:kernel:uptime:shell:cpu:gpu:memory:disk --logo-type small'
            $small = '--config none --logo-type small --structure title:separator:os:kernel:uptime:shell:cpu:memory:battery'
        } elseif ($IsMacOS) {
            $full = '--logo macos'
            $small = "--config $compact --logo macos_small"
        } else {
            $full = "--config $linux"
            $small = "--config $compact"
        }
        $bare = ($small -replace ' --logo macos_small$', '') + ' --logo none'
        $calls | Should -Be @($full, $full, $small, "$small --logo-position top", $bare, "$bare --pipe false")
    }

    It 'keeps the large layout for spacious windows and the logo for half and three-quarter widths (#109)' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
$cpu = '13th Gen Intel(R) Core(TM) i7-13700H'
$SscTestResult.Layouts = @(
    (Get-SscOverviewLayout 213 50 $cpu),   # Full HD, maximized, 100% scaling
    (Get-SscOverviewLayout 142 38 $cpu),   # maximized, 150% scaling
    (Get-SscOverviewLayout 119 50 $cpu),   # three quarters, 125%
    (Get-SscOverviewLayout 160 29 $cpu),   # wide but short: not spacious
    (Get-SscOverviewLayout 106 38 $cpu),   # three quarters, 150%
    (Get-SscOverviewLayout 71 38 $cpu),    # half, 150%
    (Get-SscOverviewLayout 71 20 $cpu),    # half and short
    (Get-SscOverviewLayout 40 50 $cpu),    # narrower than the lines
    (Get-SscOverviewLayout 75 30 '')       # no CPU name: 46 columns of lines
)
'@
        $run.Errors | Should -BeNullOrEmpty
        # Debian's small logo is narrow enough to stay beside the lines at half width.
        $debian = $IsLinux -and (Test-Path /etc/os-release) -and (Get-Content /etc/os-release) -match '^ID="?debian"?$'
        $narrow, $short = if ($debian) { 'side', 'side' } else { 'top', 'none' }
        $run.Result.Layouts | Should -Be @('full', 'full', 'side', 'side', 'side', $narrow, $short, 'none', 'side')
    }

    It 'reads the window width without a console, as 80 columns' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After '$SscTestResult.Width = Get-SscColumns'
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Width | Should -BeGreaterThan 0
    }
}

Describe 'Startup tips in PowerShell (#94)' {
    It 'shows one tip, and remembers tips off and on apart from Zsh' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
function global:Get-SscColumns { 120 }
$global:SscTipList = @('|Type cd - to go back to the folder you were in before.')
$SscTestResult.Tip = @(Show-SscStartupTip)
$SscTestResult.Off = @(tips off)
$SscTestResult.Marker = Test-Path -LiteralPath (Join-Path $SscData 'powershell-tips-off')
$SscTestResult.ZshMarker = Test-Path -LiteralPath (Join-Path $SscData 'tips-off')
$SscTestResult.Hidden = @(Show-SscStartupTip).Count
$SscTestResult.TipsWhileOff = @(ssc tips) -join "`n"
$SscTestResult.On = @(ssc tips on)
$SscTestResult.Again = @(Show-SscStartupTip)
$SscTestResult.TipsWhileOn = @(ssc tips) -join "`n"
$SscTestResult.Usage = try { tips sometimes; 'no error' } catch { "$_" }
$SscTestResult.Help = @(ssc help) -join "`n"
'@
        $run.Errors | Should -BeNullOrEmpty
        @($run.Result.Tip)[0] | Should -Be 'SSC Tip: Type cd - to go back to the folder you were in before.'
        # No PSReadLine here: no key to clear the screen with, so the footer names none.
        @($run.Result.Tip)[-1] | Should -Be "   More: tips $([char]0xB7) Disable: tips off"
        $run.Result.Off | Should -Be 'Startup tips are off. Turn them back on with: tips on'
        $run.Result.Marker | Should -BeTrue
        $run.Result.ZshMarker | Should -BeFalse
        $run.Result.Hidden | Should -Be 0
        $run.Result.TipsWhileOff | Should -Match 'tips on +Show a short tip again when PowerShell starts'
        $run.Result.On | Should -Be 'Startup tips are on. A new PowerShell shows one tip.'
        @($run.Result.Again).Count | Should -Be 2
        $run.Result.TipsWhileOn | Should -Match 'tips off +Skip the short tip when PowerShell starts'
        $run.Result.TipsWhileOn | Should -Match 'status off +Skip the system overview'
        $run.Result.Usage | Should -Match 'Usage: tips, tips on, or tips off'
        $run.Result.Help | Should -Match 'ssc tips \[on\|off\] .*startup tip'
        # Zsh's choice is its own file: it does not turn PowerShell's tip off.
        New-Item -ItemType File -Force -Path (Join-Path $setup.Data 'tips-off') | Out-Null
        $run = Invoke-Profile $setup -After '$SscTestResult.Count = @(Show-SscStartupTip).Count'
        $run.Result.Count | Should -BeGreaterThan 0
    }

    It 'names only what works here: platform, integrations and SSC''s own shortcuts' {
        $setup = New-TestSetup
        Set-Content -LiteralPath (Join-Path $setup.Profile 'profile.local.ps1') -Value 'function status { ''mine'' }'
        $run = Invoke-Profile $setup -After @'
function global:Get-SscColumns { 400 }
$SscTestResult.Tips = @(foreach ($i in 1..80) { @(Show-SscStartupTip) -join ' ' }) | Sort-Object -Unique
$SscTestResult.Elevated = Test-SscElevated
$SscTestResult.Need = [ordered]@{}
foreach ($need in 'windows', 'macos', 'unix', 'standard', 'psfzf', 'prediction', 'zoxide', 'zi', 'wsl', 'cmd:status', 'cmd:docs', 'tool:winget', 'unknown') {
    $SscTestResult.Need[$need] = Test-SscTipNeed $need
}
function global:__zoxide_z { }
function global:__zoxide_zi { }
Set-Alias -Name z -Value __zoxide_z -Scope Global
Set-Alias -Name zi -Value __zoxide_zi -Scope Global
$SscTestResult.Zoxide = Test-SscTipNeed 'zoxide'
$SscTestResult.Zi = Test-SscTipNeed 'zi'
'@
        $run.Errors | Should -BeNullOrEmpty
        $tips = @($run.Result.Tips) -join "`n"
        $tips | Should -Match 'SSC Tip: '
        # No PSReadLine, PSFzf or zoxide here, and status is yours.
        $tips | Should -Not -Match 'Press |fzf|faded|z remembers|zi |status off'
        if ($IsWindows) { $tips | Should -Not -Match 'Finder|switch this tab to Zsh' }
        else { $tips | Should -Not -Match 'File Explorer|sfc|winget|admin|from WSL' }
        $need = $run.Result.Need
        $need.windows | Should -Be ([bool]$IsWindows)
        $need.macos | Should -Be ([bool]$IsMacOS)
        $need.unix | Should -Be (-not $IsWindows)
        # GitHub's Windows runners run as administrator.
        $need.standard | Should -Be (-not $run.Result.Elevated)
        foreach ($name in 'psfzf', 'prediction', 'zoxide', 'zi', 'wsl', 'cmd:status', 'tool:winget', 'unknown') { $need[$name] | Should -BeFalse -Because $name }
        $need.'cmd:docs' | Should -BeTrue
        $run.Result.Zoxide | Should -BeTrue
        # zi needs fzf as well.
        $run.Result.Zi | Should -BeFalse
    }

    It 'does not advertise overridden navigation, missing Git or a colliding ssc name' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
function global:__zoxide_z { }
function global:__zoxide_zi { }
function global:MyNavigation { }
Set-Alias -Name z -Value MyNavigation -Scope Global
Set-Alias -Name zi -Value MyNavigation -Scope Global
$SscTestResult.Z = Test-SscTipNeed 'zoxide'
$SscTestResult.Zi = Test-SscTipNeed 'zi'
$global:SscTipList = @('zoxide|BAD z', 'zi|BAD zi', 'cmd:gp+tool:git|BAD git')
$SscTestResult.Tips = @(Show-SscStartupTip)
function global:ssc { 'user command' }
$global:SscTipList = @('unix+tool:zsh+cmd:ssc|BAD switch', 'wsl+cmd:ssc|BAD WSL')
$SscTestResult.Switch = @(Show-SscStartupTip)
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Z | Should -BeFalse
        $run.Result.Zi | Should -BeFalse
        @($run.Result.Tips).Count | Should -Be 0
        @($run.Result.Switch).Count | Should -Be 0
    }

    It 'shows the keys PSReadLine binds now, remapped ones included, and skips unbound ones' {
        $setup = New-TestSetup
        $readLine = New-FakeReadLine @('Ctrl+k=ClearScreen', 'Tab=MenuComplete', 'UpArrow=HistorySearchBackward', 'RightArrow=ForwardChar') 'History'
        $run = Invoke-Profile $setup -Before $readLine -After @'
function global:Get-SscColumns { 120 }
$global:SscTipList = @('|Press {ClearScreen} to clear the screen.')
$SscTestResult.Clear = @(Show-SscStartupTip)
$global:SscTipList = @('|Press {Undo} to undo your last change to the line you are typing.')
$SscTestResult.Unbound = @(Show-SscStartupTip).Count
$global:SscTipList = @('prediction|Faded text after the cursor is a suggestion from your history. Press {ForwardChar} to accept it.')
$SscTestResult.Suggestion = @(Show-SscStartupTip)[0]
$global:SscTipList = @('|Press {MenuComplete} to pick a command, file name or option to complete from a menu.')
$SscTestResult.Wide = @(Show-SscStartupTip)
'@
        $run.Errors | Should -BeNullOrEmpty
        @($run.Result.Clear)[0] | Should -Be 'SSC Tip: Press Ctrl+K to clear the screen.'
        (@($run.Result.Clear) -join "`n") | Should -Match 'Clear screen: Ctrl\+K'
        $run.Result.Unbound | Should -Be 0
        $run.Result.Suggestion | Should -Match 'Press RightArrow to accept it'
        @($run.Result.Wide).Count | Should -Be 2
        @($run.Result.Wide)[0] | Should -Be 'SSC Tip: Press Tab to pick a command, file name or option to complete from a menu.'
        @($run.Result.Wide)[1] | Should -Be "   More: tips $([char]0xB7) Disable: tips off $([char]0xB7) Clear screen: Ctrl+K"
    }

    It 'names ssc tips where the name tips is yours' {
        $setup = New-TestSetup
        Set-Content -LiteralPath (Join-Path $setup.Profile 'profile.local.ps1') -Value 'function tips { ''mine'' }'
        $run = Invoke-Profile $setup -After @'
function global:Get-SscColumns { 120 }
$global:SscTipList = @('|Type cd - to go back to the folder you were in before.')
$SscTestResult.Footer = @(Show-SscStartupTip)[-1]
$SscTestResult.Off = @(ssc tips off)
$SscTestResult.Mine = tips
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Footer | Should -Be "   More: ssc tips $([char]0xB7) Disable: ssc tips off"
        $run.Result.Off | Should -Be 'Startup tips are off. Turn them back on with: ssc tips on'
        $run.Result.Mine | Should -Be 'mine'
    }

    It 'fits narrow windows' {
        $setup = New-TestSetup
        $readLine = New-FakeReadLine @('Ctrl+l=ClearScreen')
        $run = Invoke-Profile $setup -Before $readLine -After @'
$SscTestResult.Lines = @(foreach ($width in 30, 40, 60, 120) {
    $global:SscTestWidth = $width
    function global:Get-SscColumns { $global:SscTestWidth }
    foreach ($i in 1..15) { foreach ($line in @(Show-SscStartupTip)) { "$width $line" } }
})
'@
        $run.Errors | Should -BeNullOrEmpty
        @($run.Result.Lines).Count | Should -BeGreaterThan 60
        foreach ($entry in @($run.Result.Lines)) {
            $width, $line = $entry -split ' ', 2
            (Remove-Escape $line).Length | Should -BeLessOrEqual ([int]$width) -Because $line
        }
        $all = @($run.Result.Lines) -join "`n"
        $all | Should -Match '(?m)^30 SSC Tip: '
        # The footer as in Zsh: one line from 60 columns, two from 36, short below.
        $all | Should -Match "(?m)^120    More: tips $([char]0xB7) Disable: tips off $([char]0xB7) Clear screen: Ctrl\+L$"
        $all | Should -Match "(?m)^40    Clear screen: Ctrl\+L$"
        $all | Should -Match "(?m)^30    tips $([char]0xB7) tips off $([char]0xB7) Ctrl\+L$"
    }

    It 'uses SSC''s colors on a terminal, and none with NO_COLOR' {
        $setup = New-TestSetup
        $readLine = New-FakeReadLine @('Ctrl+l=ClearScreen')
        $after = @'
function global:Test-SscTerminal { $true }
function global:Get-SscColumns { 120 }
$global:SscTipList = @('|Type cd - to go back to the folder you were in before.')
$SscTestResult.Tip = @(Show-SscStartupTip) -join "`n"
$SscTestResult.Tips = @(ssc tips) -join "`n"
$SscTestResult.Help = @(ssc help) -join "`n"
'@
        $run = Invoke-Profile $setup -Before $readLine -After $after -Environment @{ TERM = 'xterm-256color' }
        $run.Errors | Should -BeNullOrEmpty
        $e = [char]27
        $run.Result.Tip | Should -BeLike "$e[[]1;38;5;163mSSC Tip:$e[[]0m Type cd -*"
        $run.Result.Tip | Should -BeLike "*$e[[]38;5;243mMore:$e[[]0m $e[[]38;5;30mtips$e[[]0m*"
        $run.Result.Tip | Should -BeLike "*$e[[]1;38;5;30mCtrl+L$e[[]0m*"
        $run.Result.Tips | Should -BeLike "*$e[[]1;38;5;163mSexy Shell Config for PowerShell 7$e[[]0m*"
        $run.Result.Tips | Should -BeLike "*$e[[]1;38;5;98mKeyboard shortcuts$e[[]0m*"
        $run.Result.Tips | Should -BeLike "*$e[[]1;38;5;30mCtrl+L*"
        $run.Result.Help | Should -BeLike "*$e[[]1;38;5;98mCommands$e[[]0m*"
        $run = Invoke-Profile $setup -Before $readLine -After $after -Environment @{ TERM = 'xterm-256color'; NO_COLOR = '1' }
        $run.Errors | Should -BeNullOrEmpty
        foreach ($text in $run.Result.Tip, $run.Result.Tips, $run.Result.Help) { $text | Should -Not -Match "$e" }
        $run.Result.Tip | Should -BeLike 'SSC Tip: Type cd -*'
    }

    It 'shows the overview, an empty line, the tip and an empty line, only once' {
        $setup = New-TestSetup
        New-FakeTool $setup 'fastfetch' @('GREETING') | Out-Null
        $run = Invoke-Profile $setup -After @'
$global:SscTipList = @('|Type cd - to go back to the folder you were in before.')
function global:Get-SscColumns { 120 }
$SscTestResult.Both = @(Show-SscStartup)
$null = status off
$SscTestResult.TipOnly = @(Show-SscStartup)
$null = tips off
$SscTestResult.Nothing = @(Show-SscStartup).Count
$null = status on
$SscTestResult.GreetingOnly = @(Show-SscStartup)
'@
        $run.Errors | Should -BeNullOrEmpty
        $tip = 'SSC Tip: Type cd - to go back to the folder you were in before.'
        $footer = "   More: tips $([char]0xB7) Disable: tips off"
        @($run.Result.Both) | Should -Be @('GREETING', '', $tip, $footer, '')
        @($run.Result.TipOnly) | Should -Be @($tip, $footer, '')
        $run.Result.Nothing | Should -Be 0
        @($run.Result.GreetingOnly) | Should -Be @('GREETING', '')
    }

    It 'shows nothing when the profile loads for a command or script, nor after reload' {
        $setup = New-TestSetup
        New-FakeTool $setup 'fastfetch' @('GREETING') | Out-Null
        $run = Invoke-Profile $setup -Before 'New-Module -Name PSReadLine -ScriptBlock { } | Import-Module' -After @'
$SscTestResult.Reload = @(ssc reload) + @(reload)
$SscTestResult.Checks = @(Get-EventSubscriber -ErrorAction Ignore).Count
$SscTestResult.Tips = $SscTipList.Count
$SscTestResult.Pwd = @($SscTipList | Where-Object { $_ -like '|Type pwd *' -and (Test-SscTipNeed '') }).Count
$SscTestResult.Plain = Test-SscPlainStart -Arguments @('-NoLogo', '-Command', 'exit')
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Output | Should -BeNullOrEmpty
        @($run.Result.Reload) | Should -Be (@('SSC reloaded in this PowerShell.') * 2)
        $run.Result.Checks | Should -Be 1
        $run.Result.Tips | Should -BeGreaterOrEqual 20
        $run.Result.Tips | Should -BeLessOrEqual 40
        $run.Result.Pwd | Should -Be 1  # #110: always eligible, for the full path the prompt shortens.
        $run.Result.Plain | Should -BeFalse
    }
}

Describe 'Prompt theme rendered by Oh My Posh' -Skip:(-not (Get-Command oh-my-posh -ErrorAction Ignore)) {
    AfterAll { Remove-Item -LiteralPath $LeftTheme -ErrorAction Ignore }
    BeforeAll {
        $script:Theme = Join-Path $Source 'ssc.omp.json'
        # The left prompt alone: Oh My Posh prints the right one on the same
        # line for pwsh.
        $script:LeftTheme = Join-Path ([IO.Path]::GetTempPath()) ('ssc-left-' + [guid]::NewGuid() + '.omp.json')
        $left = Get-Content -Raw -LiteralPath $Theme | ConvertFrom-Json
        $left.blocks = @($left.blocks | Where-Object type -ne 'rprompt')
        Set-Content -LiteralPath $LeftTheme -Value (ConvertTo-Json -InputObject $left -Depth 20) -Encoding utf8
        $script:Glyph = @{ Start = [char]0xE0B6; Join = [char]0xE0B4; End = [char]0xE0B0; Branch = [char]0xE0A0 }
        $script:Elevated = if ($IsWindows) {
            ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        } else { "$(& id -u)" -eq '0' }
        # The left prompt for FOLDER, as Oh My Posh prints it for pwsh.
        function Get-Prompt([string]$Folder, [int]$Width = 120, [switch]$Plain) {
            $saved = [Console]::OutputEncoding
            [Console]::OutputEncoding = [Text.Encoding]::UTF8
            try {
                $options = @('print', 'primary', '--config', $LeftTheme, '--shell', 'pwsh', '--pwd', $Folder, '--terminal-width', "$Width")
                if ($Plain) { $options += '--plain' }
                (@(& oh-my-posh @options) -join "`n") -replace "$([char]27)\]7777;[^$([char]7)]*$([char]7)", ''
            } finally { [Console]::OutputEncoding = $saved }
        }
    }

    It 'has a rounded start, rounded joins and a pointed end, as SSC''s Zsh prompt' {
        $prompt = Get-Prompt $HOME
        $prompt | Should -Match "^$([char]27)\[38;5;\d+m$($Glyph.Start)"
        # The logo, PS, ADMIN or ROOT where this runs elevated, and the path.
        @($prompt.ToCharArray() | Where-Object { $_ -eq $Glyph.Join }).Count | Should -Be (2 + [int]$Elevated)
        $prompt | Should -Match "$([char]27)\[38;5;4m$($Glyph.End)$([char]27)\[0m ?$"
        # In a Git repository the Git segment comes last, after a rounded join.
        $repo = Join-Path ([IO.Path]::GetTempPath()) ('ssc-pwsh-' + [guid]::NewGuid())
        & git init -q $repo
        $prompt = Get-Prompt $repo
        $prompt | Should -Match "$($Glyph.Join)$([char]27)\[38;5;0m $($Glyph.Branch)"
        $prompt | Should -Match "$([char]27)\[38;5;[23]m$($Glyph.End)$([char]27)\[0m ?$"
    }

    It 'shows a short path: ~ at home, the last folder, and the drive or root before it' {
        $sep = [IO.Path]::DirectorySeparatorChar
        $dots = [char]0x2026
        (Get-Prompt $HOME -Plain) | Should -Match ' ~ '
        (Get-Prompt (Join-Path $HOME 'Documents') -Plain) | Should -Match " ~$([regex]::Escape($sep))Documents "
        (Get-Prompt (Join-Path $HOME (Join-Path 'src' 'my-project')) -Plain) | Should -Match " ~$([regex]::Escape("$sep$dots$sep"))my-project "
        if ($IsWindows) {
            (Get-Prompt 'C:\Windows\System32' -Plain) | Should -Match ([regex]::Escape(" C:\$dots\System32 "))
            (Get-Prompt 'C:\Windows' -Plain) | Should -Match ([regex]::Escape(' C:\Windows '))
            (Get-Prompt 'C:\' -Plain) | Should -Match ' C:\\? '
            (Get-Prompt 'D:\Projects\Tools\app' -Plain) | Should -Match ([regex]::Escape(" D:\$dots\app "))
        } else {
            (Get-Prompt '/usr/lib/systemd' -Plain) | Should -Match " usr/$dots/systemd "
            (Get-Prompt '/' -Plain) | Should -Match ' / '
        }
    }

    It 'shows the exit code and the duration of a long command on the right, and nothing after a quick one (#109)' {
        $saved = [Console]::OutputEncoding
        [Console]::OutputEncoding = [Text.Encoding]::UTF8
        try {
            $right = (@(& oh-my-posh print right --config $Theme --shell pwsh --plain --status 1 --execution-time 5000) -join "`n")
            $quiet = (@(& oh-my-posh print right --config $Theme --shell pwsh --plain --status 0 --execution-time 100) -join "`n")
        } finally { [Console]::OutputEncoding = $saved }
        $right | Should -Match '\b1\b'
        $right | Should -Match '5s'
        $right | Should -Not -Match '[0-2][0-9]:[0-5][0-9]:[0-5][0-9]'
        $quiet | Should -Not -Match '[0-9]'
    }

    It 'stays short in a narrow window' {
        $folder = if ($IsWindows) { 'C:\Windows\System32\drivers\etc' } else { '/usr/share/doc' }
        $prompt = Get-Prompt $folder -Width 40 -Plain
        $prompt | Should -Match "$([char]0x2026)"
        $prompt.TrimEnd().Length | Should -BeLessOrEqual (22 + 8 * [int]$Elevated)
    }
}

Describe 'Update notices in PowerShell (#94, as in Zsh, #12)' {
    BeforeAll {
        # Run after the profile: a known installed release, GitHub answered by
        # a stand-in, and no process started (each is recorded instead).
        $script:Fake = @'
New-Item -ItemType Directory -Force -Path $SscData | Out-Null
Set-Content -LiteralPath (Join-Path $SscData 'version') -Value 'v1.2.0'
$global:SscAsked = 0
$global:SscAnswer = @{ Tag = 'v1.3.0' }
function global:Get-SscLatestRelease { $global:SscAsked++; $global:SscAnswer }
$global:SscStarted = @()
function global:Start-SscBackground([string]$Command) { $global:SscStarted += $Command }
function global:Get-SscColumns { 120 }
'@
    }

    It 'shows a newer stable release once, with the three commands, until dismissed' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After ($Fake + @'
$SscTestResult.None = @(Show-SscUpdateNotice).Count
New-Item -ItemType Directory -Force -Path $SscUpdates | Out-Null
if (-not $IsWindows) { & /bin/chmod 700 $SscUpdates }
Set-Content -LiteralPath (Join-Path $SscUpdates 'latest') -Value 'v1.3.0'
$SscTestResult.Notice = @(Show-SscUpdateNotice)
$SscTestResult.Shown = $SscUpdateShown
function global:Get-SscColumns { 70 }
$SscTestResult.Narrow = @(Show-SscUpdateNotice)
function global:Get-SscColumns { 30 }
$SscTestResult.Narrowest = @(Show-SscUpdateNotice)
# A check saves a newer release meanwhile: dismiss still means the one shown.
Set-Content -LiteralPath (Join-Path $SscUpdates 'latest') -Value 'v1.4.0'
$SscTestResult.Dismiss = @(ssc update dismiss)
$SscTestResult.Dismissed = Get-Content -LiteralPath (Join-Path $SscUpdates 'dismissed')
$SscTestResult.Newer = @(Show-SscUpdateNotice)[0]
Set-Content -LiteralPath (Join-Path $SscUpdates 'dismissed') -Value 'v1.4.0'
$SscTestResult.AfterDismiss = @(Show-SscUpdateNotice).Count
foreach ($latest in 'v1.2.0', 'v1.1.0', 'v1.5.0-beta.1', 'garbage') {
    Set-Content -LiteralPath (Join-Path $SscUpdates 'latest') -Value $latest
    $SscTestResult["Latest $latest"] = @(Show-SscUpdateNotice).Count
}
# A test build of a newer version is never offered an older stable release.
Set-Content -LiteralPath (Join-Path $SscData 'version') -Value 'v1.3.0-beta.2'
Set-Content -LiteralPath (Join-Path $SscUpdates 'latest') -Value 'v1.2.9'
$SscTestResult.Beta = @(Show-SscUpdateNotice).Count
Set-Content -LiteralPath (Join-Path $SscUpdates 'latest') -Value 'v1.3.0'
$SscTestResult.BetaRelease = @(Show-SscUpdateNotice)[0]
'@)
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.None | Should -Be 0
        $dot = [char]0x00B7
        @($run.Result.Notice) | Should -Be @("$([char]0x2191) SSC v1.3.0 is available",
            "   Update: ssc update $dot Skip this version: ssc update dismiss $dot Turn off: ssc update notify off")
        $run.Result.Shown | Should -Be 'v1.3.0'
        @($run.Result.Narrow)[1] | Should -Be "   ssc update $dot ssc update dismiss $dot ssc update notify off"
        @($run.Result.Narrowest) | Should -Be @("$([char]0x2191) SSC v1.3.0 is available", '   ssc update', '   ssc update dismiss', '   ssc update notify off')
        @($run.Result.Dismiss) | Should -Be @('SSC v1.3.0 is no longer shown at startup. A newer release will be. To update anyway, run: ssc update')
        $run.Result.Dismissed | Should -Be 'v1.3.0'
        $run.Result.Newer | Should -Be "$([char]0x2191) SSC v1.4.0 is available"
        $run.Result.AfterDismiss | Should -Be 0
        foreach ($latest in 'v1.2.0', 'v1.1.0', 'v1.5.0-beta.1', 'garbage') { $run.Result."Latest $latest" | Should -Be 0 }
        $run.Result.Beta | Should -Be 0
        $run.Result.BetaRelease | Should -Be "$([char]0x2191) SSC v1.3.0 is available"
    }

    It 'checks in the background at most once a day, backs off after failures and saves only stable releases' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After ($Fake + @'
$updates = $SscUpdates
Invoke-SscUpdateCheckAuto
$SscTestResult.Latest = Get-Content -LiteralPath (Join-Path $updates 'latest')
$SscTestResult.Checked = Get-Content -LiteralPath (Join-Path $updates 'checked')
$SscTestResult.Private = if ($IsWindows) { 'ok' } else { "$((Get-Item -LiteralPath $updates).UnixMode)" }
Invoke-SscUpdateCheckAuto
$SscTestResult.AskedOnce = $SscAsked
# Failures in a row: 1, then 2; each waits longer (48 hours after two).
$global:SscAnswer = @{ Error = 'Could not reach GitHub.' }
(Get-Item -LiteralPath (Join-Path $updates 'checked')).LastWriteTimeUtc = [DateTime]::UtcNow.AddHours(-25)
Invoke-SscUpdateCheckAuto
Invoke-SscUpdateCheckAuto
$SscTestResult.Failed = Get-Content -LiteralPath (Join-Path $updates 'checked')
(Get-Item -LiteralPath (Join-Path $updates 'checked')).LastWriteTimeUtc = [DateTime]::UtcNow.AddHours(-30)
$SscTestResult.DueAfterOneFailure = Test-SscUpdateStale
(Get-Item -LiteralPath (Join-Path $updates 'checked')).LastWriteTimeUtc = [DateTime]::UtcNow.AddHours(-49)
$SscTestResult.DueLater = Test-SscUpdateStale
# Another check holds the lock: none starts; a lock older than 10 minutes is taken over.
$asked = $SscAsked
New-Item -ItemType Directory -Path (Join-Path $updates 'lock') | Out-Null
Invoke-SscUpdateCheckAuto
$SscTestResult.Locked = $SscAsked - $asked
(Get-Item -LiteralPath (Join-Path $updates 'lock')).LastWriteTimeUtc = [DateTime]::UtcNow.AddMinutes(-11)
$global:SscAnswer = @{ Tag = 'v1.4.0'; Incompatible = $true }
Invoke-SscUpdateCheckAuto
$SscTestResult.Stale = $SscAsked - $asked
$SscTestResult.LockGone = -not (Test-Path -LiteralPath (Join-Path $updates 'lock'))
# A release without the Windows installer invalidates the cached offer.
$SscTestResult.Incompatible = Get-Content -LiteralPath (Join-Path $updates 'latest')
$SscTestResult.Reset = Get-Content -LiteralPath (Join-Path $updates 'checked')
$SscTestResult.Leftovers = @(Get-ChildItem -LiteralPath $updates -Force -Name | Where-Object { $_ -like '.*' }).Count
'@)
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Latest | Should -Be 'v1.3.0'
        $run.Result.Checked | Should -Be '0'
        $run.Result.Private | Should -BeIn @('ok', 'drwx------')
        $run.Result.AskedOnce | Should -Be 1
        $run.Result.Failed | Should -Be '1'
        $run.Result.DueAfterOneFailure | Should -BeFalse
        $run.Result.DueLater | Should -BeTrue
        $run.Result.Locked | Should -Be 0
        $run.Result.Stale | Should -Be 1
        $run.Result.LockGone | Should -BeTrue
        $run.Result.Incompatible | Should -BeNullOrEmpty
        $run.Result.Reset | Should -Be '0'
        $run.Result.Leftovers | Should -Be 0
    }

    It 'starts the check from an interactive start only, never with notices off, over SSH or without a known release' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After ($Fake + @'
function global:Test-SscTerminal { $true }
$SscTestResult.First = @(Show-SscStartup).Count
$SscTestResult.Started = $SscStarted.Count
# The command it runs parses, loads no profile and defines only the check.
$errors = $null
$ast = [Management.Automation.Language.Parser]::ParseInput($SscStarted[0], [ref]$null, [ref]$errors)
$SscTestResult.ParseErrors = @($errors).Count
$SscTestResult.Defined = @($ast.FindAll({ $args[0] -is [Management.Automation.Language.FunctionDefinitionAst] }, $false) | ForEach-Object Name)
$global:SscStarted = @()
$SscTestResult.Off = @(ssc update notify off)
Show-SscStartup | Out-Null
$SscTestResult.StartedOff = $SscStarted.Count
$SscTestResult.Status = @(ssc update notify)
$SscTestResult.On = @(ssc update notify on)
$env:SSH_CONNECTION = '192.0.2.1 22 192.0.2.2 22'
Show-SscStartup | Out-Null
$SscTestResult.StartedSsh = $SscStarted.Count
$env:SSH_CONNECTION = $null
Remove-Item -LiteralPath (Join-Path $SscData 'version')
Show-SscStartup | Out-Null
$SscTestResult.StartedUnknown = $SscStarted.Count
'@)
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Started | Should -Be 1
        $run.Result.ParseErrors | Should -Be 0
        @($run.Result.Defined) | Should -Be @('Test-SscPresent', 'Get-SscLine', 'Test-SscStableTag', 'Test-SscUpdateFolder', 'Get-SscUpdateFailures',
            'Test-SscUpdateStale', 'Write-SscUpdateFile', 'Get-SscLatestRelease', 'Invoke-SscUpdateCheckAuto')
        @($run.Result.Off) | Should -Be @('Update notices are off, and SSC no longer asks GitHub for new releases by itself. Check by hand with: ssc update check')
        $run.Result.StartedOff | Should -Be 0
        @($run.Result.Status) | Should -Be @('Update notices are off. Turn them on with: ssc update notify on')
        @($run.Result.On) | Should -Be @('Update notices are on. SSC asks GitHub for the latest release at most once a day.')
        $run.Result.StartedSsh | Should -Be 0
        $run.Result.StartedUnknown | Should -Be 0
    }

    It 'shows the notice below the tip at startup, and none over SSH' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After ($Fake + @'
function global:Test-SscTerminal { $true }
function global:Show-SscStartupTip { 'TIP' }
New-Item -ItemType Directory -Force -Path $SscUpdates | Out-Null
if (-not $IsWindows) { & /bin/chmod 700 $SscUpdates }
Set-Content -LiteralPath (Join-Path $SscUpdates 'latest') -Value 'v1.3.0'
Set-Content -LiteralPath (Join-Path $SscUpdates 'checked') -Value '0'
function global:Get-SscColors { @{ dim = ''; name = ''; tip = ''; reset = '' } }
$SscTestResult.Startup = @(Show-SscStartup)
$env:SSH_TTY = '/dev/pts/1'
$SscTestResult.Ssh = @(Show-SscStartup)
'@)
        $run.Errors | Should -BeNullOrEmpty
        @($run.Result.Startup)[0..1] | Should -Be @('TIP', "$([char]0x2191) SSC v1.3.0 is available")
        @($run.Result.Startup)[-1] | Should -Be ''
        @($run.Result.Ssh) | Should -Be @('TIP', '')
    }

    It 'ssc update check says what GitHub has, and saves it for the notice' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After ($Fake + @'
$SscTestResult.Newer = @(ssc update check)
$SscTestResult.Saved = Get-Content -LiteralPath (Join-Path $SscUpdates 'latest')
$global:SscAnswer = @{ Tag = 'v1.2.0' }
$SscTestResult.Same = @(ssc update check)
$global:SscAnswer = @{ Tag = 'v1.1.0' }
$SscTestResult.Older = @(ssc update check)
$global:SscAnswer = @{ Tag = 'v1.4.0'; Incompatible = $true }
$SscTestResult.Incompatible = @(ssc update check)
$SscTestResult.Kept = Get-Content -LiteralPath (Join-Path $SscUpdates 'latest')
$global:SscAnswer = @{ Error = 'GitHub is limiting requests from this network right now. Try again later.' }
$SscTestResult.Failed = try { ssc update check; 'no error' } catch { "$_" }
$SscTestResult.Usage = try { ssc update notify maybe; 'no error' } catch { "$_" }
'@)
        $run.Result.Newer | Should -Be 'SSC v1.3.0 is available; you have v1.2.0. To update, run: ssc update'
        $run.Result.Saved | Should -Be 'v1.3.0'
        $run.Result.Same | Should -Be 'SSC v1.2.0 is up to date.'
        $run.Result.Older | Should -Be 'SSC v1.2.0 is newer than the latest release, v1.1.0. There is nothing to update.'
        $run.Result.Incompatible | Should -Be 'The latest SSC release, v1.4.0, has no Windows installer (get.ps1), so there is no update for PowerShell on Windows.'
        $run.Result.Kept | Should -BeNullOrEmpty
        $run.Result.Failed | Should -Be 'SSC update check: GitHub is limiting requests from this network right now. Try again later.'
        $run.Result.Usage | Should -Be 'Usage: ssc update notify [on|off]'
    }

    It 'leaves a folder that others can change, or a link, alone (macOS and Linux)' -Skip:$IsWindows {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After ($Fake + @'
New-Item -ItemType Directory -Force -Path $SscUpdates | Out-Null
& /bin/chmod 777 $SscUpdates
$SscTestResult.Open = Test-SscUpdateFolder
Set-Content -LiteralPath (Join-Path $SscUpdates 'latest') -Value 'v1.3.0'
$SscTestResult.Notice = @(Show-SscUpdateNotice).Count
Invoke-SscUpdateCheckAuto
$SscTestResult.Asked = $SscAsked
Remove-Item -LiteralPath $SscUpdates -Recurse -Force
$target = Join-Path $HOME 'elsewhere'
New-Item -ItemType Directory -Path $target | Out-Null
& /bin/chmod 700 $target
New-Item -ItemType SymbolicLink -Path $SscUpdates -Target $target | Out-Null
$SscTestResult.Link = Test-SscUpdateFolder
Invoke-SscUpdateCheckAuto
$SscTestResult.AskedLink = $SscAsked
'@)
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Open | Should -BeFalse
        $run.Result.Notice | Should -Be 0
        $run.Result.Asked | Should -Be 0
        $run.Result.Link | Should -BeFalse
        $run.Result.AskedLink | Should -Be 0
    }
}

# ssc update on Windows across SSC's environments (#94, P2): which ones, and
# each on its own. The choice is the same code on every system, so it runs
# here everywhere; the updates themselves are stand-ins.
Describe 'ssc update across environments on Windows (#94)' {
    It 'chooses all, some or only this PowerShell, never more than a script names' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
$global:SscLooked = 0
$two = { $global:SscLooked++; @('Ubuntu', 'Debian') }
$none = { $global:SscLooked++; @() }
function global:Read-Host { $global:SscAnswers[0]; $global:SscAnswers = @($global:SscAnswers | Select-Object -Skip 1) }
function Pick([string[]]$Arguments, $Found, [bool]$Interactive, [string[]]$Answers = @()) {
    $global:SscAnswers = $Answers
    $answer = Select-SscUpdateTargets -Arguments $Arguments -Found $Found -Interactive $Interactive 6>$null
    if ($answer['Error']) { "error: $($answer['Error'])" } elseif ($answer['Canceled']) { 'canceled' } else { $answer['Targets'] -join ' ' }
}
$SscTestResult.Script = Pick @() $two $false
$SscTestResult.ScriptLooked = $global:SscLooked
$SscTestResult.Current = Pick @('--current') $two $true
$SscTestResult.All = Pick @('--all') $two $false
$SscTestResult.Enter = Pick @() $two $true @('')
$SscTestResult.Some = Pick @() $two $true @('9', 'x', '3, 1')
$SscTestResult.Cancel = Pick @() $two $true @('c')
$SscTestResult.Alone = Pick @() $none $true
$SscTestResult.Wsl = Pick @('--wsl', 'Debian') $two $false
$SscTestResult.NotThere = Pick @('--wsl', 'Fedora') $two $true
$SscTestResult.Case = Pick @('--wsl', 'debian') $two $true
$SscTestResult.Usage = Pick @('--everything') $two $true
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Script | Should -Be 'pwsh'
        $run.Result.ScriptLooked | Should -Be 0
        $run.Result.Current | Should -Be 'pwsh'
        $run.Result.All | Should -Be 'pwsh wsl:Ubuntu wsl:Debian'
        $run.Result.Enter | Should -Be 'pwsh wsl:Ubuntu wsl:Debian'
        $run.Result.Some | Should -Be 'pwsh wsl:Debian'
        $run.Result.Cancel | Should -Be 'canceled'
        $run.Result.Alone | Should -Be 'pwsh'
        $run.Result.Wsl | Should -Be 'wsl:Debian'
        $run.Result.NotThere | Should -Match "^error: ssc update: SSC's Zsh is not set up in Fedora .*never installs"
        $run.Result.Case | Should -Match '^error: '
        $run.Result.Usage | Should -Be 'error: Usage: ssc update [--all|--current|--wsl DISTRIBUTION], ssc update check, ssc update dismiss, or ssc update notify [on|off]'
    }

    It 'updates each chosen one, PowerShell last, and goes on after a failure' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
$global:SscCalls = @()
function global:Get-SscWslRegistrations { [pscustomobject]@{ Name = 'Ubuntu'; Default = $true; HasUser = $true }; [pscustomobject]@{ Name = 'Debian'; Default = $false; HasUser = $true }; [pscustomobject]@{ Name = 'New'; Default = $false; HasUser = $false } }
function global:Test-SscWslZsh([string]$Name) { $global:SscCalls += "test:$Name"; $true }
function global:Update-SscWindowsPowerShell { $global:SscCalls += 'pwsh'; $true }
function global:Update-SscWslZsh([string]$Name) { $global:SscCalls += "wsl:$Name"; $Name -ne 'Ubuntu' }
$SscTestResult.Output = @(Invoke-SscWindowsUpdate -Arguments @('--all') 6>$null)
$SscTestResult.Calls = $global:SscCalls
$SscTestResult.Code = $LASTEXITCODE
$global:SscCalls = @()
$SscTestResult.CurrentOutput = @(Invoke-SscWindowsUpdate -Arguments @('--current') 6>$null)
$SscTestResult.CurrentCalls = $global:SscCalls
$SscTestResult.CurrentCode = $LASTEXITCODE
'@
        $run.Errors | Should -BeNullOrEmpty
        # Never a distribution without its first-run account; PowerShell last.
        $run.Result.Calls | Should -Be @('test:Ubuntu', 'test:Debian', 'wsl:Ubuntu', 'wsl:Debian', 'pwsh')
        $run.Result.Output | Should -Contain '  Zsh in Ubuntu: not finished (see above)'
        $run.Result.Output | Should -Contain '  Zsh in Debian: done'
        $run.Result.Output | Should -Contain '  PowerShell 7: done'
        $run.Result.Code | Should -Be 1
        $run.Result.CurrentCalls | Should -Be @('pwsh')
        $run.Result.CurrentOutput | Should -Contain 'To update Zsh in WSL too: ssc update --all, or ssc update there.'
        $run.Result.CurrentCode | Should -Be 0
    }
}

Describe 'Bounded initialized WSL discovery (#94)' {
    It 'never probes unknown, root-only, WSL1, or ambiguous registrations' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
function global:Get-SscWslRegistrations {
    [pscustomobject]@{ Name = 'RootOnly'; HasUser = $false; Version = 2 }
    [pscustomobject]@{ Name = 'Legacy'; HasUser = $true; Version = 1 }
    [pscustomobject]@{ Name = 'Duplicate'; HasUser = $true; Version = 2 }
    [pscustomobject]@{ Name = 'Duplicate'; HasUser = $true; Version = 2 }
}
function global:Invoke-SscProbe { throw 'Uninitialized registration was probed' }
$SscTestResult.Eligible = @('Unknown', 'RootOnly', 'Legacy', 'Duplicate' | ForEach-Object { Test-SscWslZsh $_ })
'@
        $run.Errors | Should -BeNullOrEmpty
        @($run.Result.Eligible) | Should -Be @($false, $false, $false, $false)
    }
    It 'bounds actual probe children and rejects nonzero exits' {
        $setup = New-TestSetup
        $run = Invoke-Profile $setup -After @'
$engine = (Get-Process -Id $PID).Path
$SscTestResult.Ok = Invoke-SscProbe $engine @('-NoProfile', '-NonInteractive', '-Command', 'exit 0')
$SscTestResult.Bad = Invoke-SscProbe $engine @('-NoProfile', '-NonInteractive', '-Command', 'exit 3')
$SscTestResult.Timeout = Invoke-SscProbe $engine @('-NoProfile', '-NonInteractive', '-Command', 'Start-Sleep -Seconds 30') 100
'@
        $run.Errors | Should -BeNullOrEmpty
        $run.Result.Ok | Should -BeTrue
        $run.Result.Bad | Should -BeFalse
        $run.Result.Timeout | Should -BeFalse
    }
}

Describe 'The Zsh profile that new Terminal tabs open (#94, #109)' -Skip:(-not $IsWindows) {
    It 'finds <Case>' -ForEach @(
        @{ Case = 'Windows Terminal''s own profile with SSC''s font'; Kind = 'wsl-native'; Shape = 'updates'; Expected = 'Ubuntu' }
        @{ Case = 'nothing when the font fragment updates another profile'; Kind = 'wsl-native'; Shape = 'other'; Expected = '' }
        @{ Case = 'SSC''s own profile'; Kind = 'wsl'; Shape = 'own'; Expected = 'Ubuntu' }
    ) {
        $setup = New-TestSetup
        $native = '{2c4de342-38b7-51cf-b940-2309a097f518}'
        $settings = Join-Path $setup.LocalAppData 'Microsoft\Windows Terminal\settings.json'
        New-Item -ItemType Directory -Force (Split-Path $settings), $setup.Data | Out-Null
        $guid = if ($Kind -eq 'wsl') { '{11111111-2222-3333-4444-555555555555}' } else { $native }
        [IO.File]::WriteAllText($settings, "{ `"defaultProfile`": `"$guid`", `"profiles`": { `"list`": [] } }")
        $fragment = Join-Path $setup.Base 'fragment.json'
        $item = switch ($Shape) {
            'updates' { @{ updates = $native; font = @{ face = 'MesloLGS NF' } } }
            'other' { @{ updates = '{58ad8b0c-3ef8-5f4d-bc6f-13e4c00f2530}'; font = @{ face = 'MesloLGS NF' } } }
            'own' { @{ guid = $guid; name = 'SSC - Ubuntu'; commandline = 'wsl.exe --distribution Ubuntu --cd ~ --exec /usr/bin/zsh -l' } }
        }
        @{ profiles = @($item) } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $fragment
        @{ profiles = @(@{ file = $fragment; sha256 = ''; target = 'Ubuntu'; guid = $guid; kind = $Kind }) } |
            ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $setup.Data 'windows.json')
        $run = Invoke-Profile $setup -After '$SscTestResult.Target = Get-SscTerminalDefaultZsh'
        $run.Code | Should -Be 0
        "$($run.Result.Target)" | Should -BeExactly $Expected
    }
}
