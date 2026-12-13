# Simulated tests (Pester 5) for get.ps1's PowerShell 7 target on Windows and
# its list of environments (issue #38): the answers the list accepts, WinGet's
# commands, native architectures, PATH, the block in PowerShell's profile and
# -Restore. Nothing is installed: WinGet, pwsh and the release archive are
# mocks. The real installation on x64 and ARM64 runners is in
# Test-NativePowerShell.ps1.
#
#   Invoke-Pester -Path tests/windows/native.Tests.ps1 -Output Detailed

BeforeDiscovery {
    $cases = @((Get-Content -Raw (Join-Path $PSScriptRoot '..\selection_cases.json') | ConvertFrom-Json).cases | ForEach-Object {
        @{ Count = [int]$_.count; Answer = [string]$_.answer; Expected = $_.expected }
    })
}

BeforeAll {
    # get.ps1's Invoke-NativeConsole stops when a test reaches it without a mock (no WinGet or WSL changes).
    $env:SSC_TEST_SANDBOX = '1'
    $path = Join-Path $PSScriptRoot '..\..\get.ps1'
    $tokens = $null; $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile((Resolve-Path $path), [ref]$tokens, [ref]$errors)
    if ($errors) { throw "get.ps1 does not parse: $($errors[0].Message)" }
    $functions = $ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] }, $true)
    foreach ($function in $functions) { . ([scriptblock]::Create($function.Extent.Text)) }

    # The values get.ps1 sets before its functions run.
    $script:version = 'v9.9.9'
    $script:releaseUrl = 'https://github.com/Hype-Cloud/sexy-shell-config/releases/download/v9.9.9'
    $script:resumeName = 'SexyShellConfigResume'
    $script:runOnce = 'HKCU:\Software\SSC-Pester-Native\RunOnce'
    $script:DryRun = $false
    $script:installerCopy = @{ Name = '' }

    function New-FakeProgram([string]$Path, [int]$Machine) {
        $bytes = New-Object byte[] 256
        $bytes[0] = 0x4D; $bytes[1] = 0x5A
        [BitConverter]::GetBytes([int]128).CopyTo($bytes, 0x3C)
        $bytes[128] = 0x50; $bytes[129] = 0x45
        [BitConverter]::GetBytes([uint16]$Machine).CopyTo($bytes, 132)
        [IO.File]::WriteAllBytes($Path, $bytes)
    }
    # The plan with these commands missing, and these optional tools (-WithTools) missing too.
    function New-Plan([string[]]$Missing, [string[]]$Extra = @()) {
        foreach ($package in Get-SscPackageList) {
            $state = if ($Missing -contains $package.Command) { 'missing' } else { 'present' }
            [pscustomobject]@{ Package = $package; State = $state; Path = "C:\tools\$($package.Command).exe"; Architecture = 'arm64'; Extra = $false }
        }
        foreach ($package in @(Get-SscExtraPackageList | Where-Object { $Extra -contains $_.Command })) {
            [pscustomobject]@{ Package = $package; State = 'missing'; Path = $null; Architecture = $null; Extra = $true }
        }
    }
}

AfterAll { Remove-Item 'HKCU:\Software\SSC-Pester-Native' -Recurse -Force -ErrorAction SilentlyContinue }

Describe 'The list of environments' {
    It '<Answer> with <Count> entries selects <Expected>' -ForEach $cases {
        $result = ConvertFrom-SscSelection $Answer $Count
        if ($Expected -is [string] -and $Expected -eq 'invalid') {
            $null -eq $result | Should -BeTrue
        } elseif ($Expected -is [string] -and $Expected -eq 'cancel') {
            $null -eq $result | Should -BeFalse
            @($result).Count | Should -Be 0
        } else {
            $null -eq $result | Should -BeFalse
            @($result) | Should -Be @($Expected | ForEach-Object { [int]$_ })
        }
    }
    # The WSL menu (#93) reads its answer with ConvertFrom-SscSelection.
    BeforeAll {
        function New-MenuChoices([int]$Count) {
            for ($i = 1; $i -le $Count; $i++) { [pscustomobject]@{ Name = "d$i"; Default = $false; Note = ''; Action = 'check' } }
        }
    }
    It 'asks again after an invalid answer and runs nothing typed' {
        Mock Write-Host { }
        Mock Reset-TerminalInputMode { }
        $script:answers = [Collections.Queue]::new(@('$(Set-Variable pwned 1 -Scope Global)', '9', '3,1'))
        Mock Read-Host { $script:answers.Dequeue() }
        # Collected as get.ps1 collects them: a flat list of indexes.
        $indexes = @(Read-SscWslSelection @(New-MenuChoices 3))
        $indexes.Count | Should -Be 2
        $indexes[0] | Should -Be 0
        $indexes[1] | Should -Be 2
        Should -Invoke Read-Host -Times 3 -Exactly
        Should -Invoke Write-Host -Times 2 -Exactly -ParameterFilter { "$Object" -match 'Enter numbers from the list' }
        Get-Variable pwned -Scope Global -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }
    It 'cancels at the end of input' {
        Mock Write-Host { }
        Mock Reset-TerminalInputMode { }
        Mock Read-Host { $null }
        @(Read-SscWslSelection @(New-MenuChoices 2)).Count | Should -Be 0
    }
    It 'cancels with X' {
        Mock Write-Host { }
        Mock Reset-TerminalInputMode { }
        Mock Read-Host { 'x' }
        @(Read-SscWslSelection @(New-MenuChoices 2)).Count | Should -Be 0
    }
    It 'selects one entry as a list of one index' {
        Mock Write-Host { }
        Mock Reset-TerminalInputMode { }
        Mock Read-Host { '2' }
        $indexes = @(Read-SscWslSelection @(New-MenuChoices 2))
        $indexes.Count | Should -Be 1
        $indexes[0] | Should -Be 1
    }
    It 'explains the rule for ten or more entries' {
        Mock Write-Host { }
        Mock Reset-TerminalInputMode { }
        Mock Read-Host { '12' }
        $indexes = @(Read-SscWslSelection @(New-MenuChoices 12))
        $indexes.Count | Should -Be 1
        $indexes[0] | Should -Be 11
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match '12 means entry 12' }
    }
}

Describe 'Native architecture' {
    It 'maps <Native> to <Expected>' -ForEach @(
        @{ Native = 'AMD64'; Expected = 'x64' }, @{ Native = 'ARM64'; Expected = 'arm64' },
        @{ Native = 'x86'; Expected = $null }, @{ Native = 'IA64'; Expected = $null }
    ) {
        ConvertTo-PackageArchitecture $Native | Should -Be $Expected
    }
    It 'reads <Expected> from a program header' -ForEach @(
        @{ Machine = 0x8664; Expected = 'x64' }, @{ Machine = 0xAA64; Expected = 'arm64' },
        @{ Machine = 0x014C; Expected = 'x86' }, @{ Machine = 0x01C4; Expected = 'arm' }, @{ Machine = 0x0200; Expected = 'other' }
    ) {
        $file = Join-Path $TestDrive "program-$Machine.exe"
        New-FakeProgram $file $Machine
        Get-PeArchitecture $file | Should -Be $Expected
    }
    It 'reads no architecture from a file that is not a program' {
        $text = Join-Path $TestDrive 'text.exe'
        Set-Content $text 'MZ but not really a program'
        $short = Join-Path $TestDrive 'short.exe'
        [IO.File]::WriteAllBytes($short, [byte[]](0x4D, 0x5A, 0))
        Get-PeArchitecture $text | Should -BeNullOrEmpty
        Get-PeArchitecture $short | Should -BeNullOrEmpty
        Get-PeArchitecture (Join-Path $TestDrive 'missing.exe') | Should -BeNullOrEmpty
    }
    It "finds this Windows's own PowerShell native" {
        $windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        Get-PeArchitecture $windowsPowerShell | Should -Be (ConvertTo-PackageArchitecture (Get-NativeArchitecture))
    }
}

Describe 'The packages and their plan' {
    It 'names exact WinGet IDs with native x64 builds, and ARM64 except for eza' {
        foreach ($package in Get-SscPackageList) {
            $package.Id | Should -Match '^[A-Za-z0-9-]+\.[A-Za-z0-9.-]+$'
            $package.Architectures | Should -Contain 'x64'
            if ($package.Id -ne 'eza-community.eza') { $package.Architectures | Should -Contain 'arm64' }
        }
        (Get-SscPackageList | Where-Object Id -eq 'eza-community.eza').Architectures | Should -Not -Contain 'arm64'
    }
    It 'sorts tools into present, foreign, missing and unavailable on ARM64' {
        Mock Find-SscTool {
            switch ($Package.Command) {
                'git' { [pscustomobject]@{ Path = 'C:\git.exe'; Architecture = 'arm64' } }
                'fzf' { [pscustomobject]@{ Path = 'C:\fzf.exe'; Architecture = 'x64' } }
                'zoxide' { [pscustomobject]@{ Path = 'C:\zoxide.cmd'; Architecture = $null } }
                default { $null }
            }
        }
        $plan = @{}
        foreach ($item in Get-SscToolPlan 'arm64') { $plan[$item.Package.Command] = $item.State }
        $plan.git | Should -Be 'present'
        $plan.fzf | Should -Be 'foreign'
        $plan.zoxide | Should -Be 'present'
        $plan.pwsh | Should -Be 'missing'
        $plan.eza | Should -Be 'unavailable'
        (@(Get-SscToolPlan 'x64') | Where-Object { $_.Package.Command -eq 'eza' }).State | Should -Be 'missing'
    }
    It 'adds the optional tools only with -WithTools: exact IDs, native x64 and ARM64, no options' {
        foreach ($package in Get-SscExtraPackageList) {
            $package.Id | Should -Match '^[A-Za-z0-9-]+\.[A-Za-z0-9.-]+$'
            ($package.Architectures -join ',') | Should -Be 'x64,arm64'
            @($package.Options).Count | Should -Be 0
            (Get-SscPackageList).Command | Should -Not -Contain $package.Command
        }
        Mock Find-SscTool { $null }
        $script:WithTools = $false
        @(Get-SscToolPlan 'arm64' | Where-Object { $_.Extra }).Count | Should -Be 0
        $script:WithTools = $true
        try { $plan = @(Get-SscToolPlan 'arm64') } finally { $script:WithTools = $false }
        @($plan | Where-Object { $_.Extra } | ForEach-Object { $_.Package.Command }) -join ',' | Should -Be 'jq,rg,fd,bat,lazygit'
        @($plan | Where-Object { $_.Extra -and $_.State -ne 'missing' }).Count | Should -Be 0
        @($plan | Where-Object { -not $_.Extra }).Count | Should -Be @(Get-SscPackageList).Count
    }
    It 'installs one package unattended and never upgrades it: exact ID, winget source, native architecture, its own options' {
        Mock Invoke-NativeConsole { 0 }
        $fzf = Get-SscPackageList | Where-Object Id -eq 'junegunn.fzf'
        Install-WinGetPackage 'winget.exe' $fzf 'arm64' | Should -Be 0
        Should -Invoke Invoke-NativeConsole -Times 1 -ParameterFilter {
            $FilePath -eq 'winget.exe' -and ($ArgumentList -join ' ') -eq
                'install --id junegunn.fzf --exact --source winget --architecture arm64 --installer-type portable --no-upgrade --silent --disable-interactivity --accept-package-agreements --accept-source-agreements --retro'
        }
        $git = Get-SscPackageList | Where-Object Id -eq 'Git.Git'
        Install-WinGetPackage 'winget.exe' $git 'x64' | Out-Null
        Should -Invoke Invoke-NativeConsole -Times 1 -ParameterFilter { ($ArgumentList -join ' ') -match '--architecture x64 --scope user --no-upgrade --silent' }
    }
}

Describe 'PATH after installations' {
    It 'keeps the session entries and their order and adds only new saved ones' {
        $accented = "C:\Users\Zo$([char]0xEB) N$([char]0x161)\bin"
        $result = Merge-SscPath 'C:\session;C:\Program Files\Git\cmd;C:\a' 'C:\a\;C:\machine new' "%SystemRoot%\x;$accented;;C:\SESSION"
        $result | Should -Be ("C:\session;C:\Program Files\Git\cmd;C:\a;C:\machine new;$($env:SystemRoot)\x;$accented")
    }
}

Describe 'Install-PowerShellTarget (simulated WinGet and pwsh)' {
    BeforeEach {
        $script:savedAppData = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory $env:LOCALAPPDATA | Out-Null
        $script:stateFolder = Join-Path $env:LOCALAPPDATA 'Sexy Shell Config'
        $script:recordPath = Join-Path $stateFolder 'windows.json'
        $script:archive = Join-Path $env:LOCALAPPDATA 'archive'
        New-Item -ItemType Directory (Join-Path $archive 'config\powershell') -Force | Out-Null
        Set-Content (Join-Path $archive 'config\powershell\profile.ps1') '# SSC profile'
        Set-Content (Join-Path $archive 'config\powershell\ssc.omp.json') '{}'
        $script:profilePath = Join-Path $env:LOCALAPPDATA 'Documents\PowerShell\profile.ps1'
        $script:record = @{ fonts = @(); profiles = @(); packages = @(); powershell = $null }
        $script:DryRun = $false
        Mock Write-Host { }
        Mock Get-SscArchive { $script:archive }
        Mock Update-SscPath { }
        Mock Get-WinGetPath { 'C:\winget.exe' }
        Mock Register-WinGet { $null }
        Mock Read-YesNo { $true }
        Mock Install-WinGetPackage { 0 }
        Mock Find-SscTool { [pscustomobject]@{ Path = "C:\tools\$($Package.Command).exe"; Architecture = 'arm64' } }
        Mock Get-PwshDetails { @{ Architecture = 'arm64'; Profile = $script:profilePath; Policy = 'RemoteSigned'; Version = '7.5.4' } }
        # Explorer's Run with PowerShell 7 has its own tests in get.Tests.ps1;
        # here it never reaches the registry.
        Mock Set-SscExplorerVerb { '' }
    }
    AfterEach { $env:LOCALAPPDATA = $script:savedAppData }

    It 'installs only what is missing, records it and loads SSC from the profile' {
        Mock Get-SscToolPlan { New-Plan @('oh-my-posh', 'fzf') }
        $result = Install-PowerShellTarget $record 'arm64'
        $result.Ok | Should -BeTrue
        $result.Configured | Should -BeTrue
        Should -Invoke Set-SscExplorerVerb -Times 1 -Exactly -ParameterFilter { $Path -eq 'C:\tools\pwsh.exe' }
        Should -Invoke Install-WinGetPackage -Times 2 -Exactly
        Should -Invoke Install-WinGetPackage -Times 1 -ParameterFilter { $Package.Id -eq 'junegunn.fzf' -and $Architecture -eq 'arm64' }
        Should -Invoke Update-SscPath -Times 1 -Exactly
        @($record.packages) | Should -Be @('JanDeDobbeleer.OhMyPosh', 'junegunn.fzf')
        $record.powershell.profile | Should -Be $profilePath
        $record.powershell.created | Should -BeTrue
        Get-Content -Raw $profilePath | Should -Match ([regex]::Escape((Get-SscProfileBlock)[2]))
        Test-Path (Join-Path $stateFolder 'powershell\profile.ps1') | Should -BeTrue
        Test-Path (Join-Path $stateFolder 'powershell\ssc.omp.json') | Should -BeTrue
        (Get-Content -Raw $recordPath | ConvertFrom-Json).packages | Should -Be @('JanDeDobbeleer.OhMyPosh', 'junegunn.fzf')
    }
    It 'asks nothing and installs nothing when every tool is there' {
        Mock Get-SscToolPlan { New-Plan @() }
        $result = Install-PowerShellTarget $record 'arm64'
        $result.Ok | Should -BeTrue
        Should -Invoke Get-WinGetPath -Times 0
        Should -Invoke Read-YesNo -Times 0
        Should -Invoke Install-WinGetPackage -Times 0
    }
    It 'installs nothing when the list is declined' {
        Mock Get-SscToolPlan { New-Plan @('pwsh') }
        Mock Read-YesNo { $false }
        $result = Install-PowerShellTarget $record 'arm64'
        $result.Ok | Should -BeFalse
        $result.Configured | Should -BeFalse
        $result.Problems -join ' ' | Should -Match 'declined'
        Should -Invoke Install-WinGetPackage -Times 0
        Test-Path $profilePath | Should -BeFalse
    }
    It 'offers to register WinGet and stops with guidance when it stays unavailable' {
        Mock Get-SscToolPlan { New-Plan @('pwsh') }
        Mock Get-WinGetPath { $null }
        $result = Install-PowerShellTarget $record 'x64'
        Should -Invoke Register-WinGet -Times 1 -Exactly
        $result.Problems -join ' ' | Should -Match 'learn\.microsoft\.com/windows/package-manager/winget'
        Should -Invoke Install-WinGetPackage -Times 0
        $result.Ok | Should -BeFalse
    }
    It 'does not register WinGet without a yes' {
        Mock Get-SscToolPlan { New-Plan @('pwsh') }
        Mock Get-WinGetPath { $null }
        Mock Read-YesNo { $false }
        Install-PowerShellTarget $record 'x64' | Out-Null
        Should -Invoke Register-WinGet -Times 0
    }
    It 'reports a failed package, records the others and still sets up the profile' {
        Mock Get-SscToolPlan { New-Plan @('oh-my-posh', 'fzf', 'zoxide') }
        Mock Install-WinGetPackage { if ($Package.Id -eq 'junegunn.fzf') { 1603 } elseif ($Package.Id -eq 'ajeetdsouza.zoxide') { -1978335135 } else { 0 } }
        Mock Find-SscTool { if ($Package.Command -eq 'fzf') { $null } else { [pscustomobject]@{ Path = "C:\tools\$($Package.Command).exe"; Architecture = 'arm64' } } }
        $result = Install-PowerShellTarget $record 'arm64'
        $result.Ok | Should -BeFalse
        $result.Configured | Should -BeTrue
        @($result.Problems).Count | Should -Be 1
        $result.Problems[0] | Should -Match 'fzf could not be installed \(WinGet exit code 1603\)'
        @($record.packages) | Should -Be @('JanDeDobbeleer.OhMyPosh')
    }
    It 'says that WinGet only lists PowerShell 7 when pwsh is missing, suggests a repair and installs nothing else (#108)' {
        # An uninstall entry without its program: WinGet answers "already installed".
        Mock Get-SscToolPlan { New-Plan @('pwsh', 'oh-my-posh', 'fzf') }
        Mock Install-WinGetPackage { if ($Package.Id -eq 'Microsoft.PowerShell') { -1978335189 } else { 0 } }
        Mock Find-SscTool { if ($Package.Command -eq 'pwsh') { $null } else { [pscustomobject]@{ Path = "C:\tools\$($Package.Command).exe"; Architecture = 'arm64' } } }
        $result = Install-PowerShellTarget $record 'arm64'
        $result.Ok | Should -BeFalse
        $result.Configured | Should -BeFalse
        $text = $result.Problems -join ' '
        $text | Should -Match 'WinGet lists PowerShell 7 \(Microsoft\.PowerShell\) as already installed, but SSC finds no pwsh command, so SSC did not install it again\.'
        $text | Should -Match 'Repair PowerShell 7 in Settings, Apps, Installed apps .*then run SSC again\.'
        $text | Should -Match 'SSC finds no PowerShell 7 \(pwsh\), so it did not set up its profile\.'
        # No uninstall advice, no "installed" claim, nothing installed after it.
        $text | Should -Not -Match 'uninstall|was installed|does not start'
        $result.Notes -join ' ' | Should -Match 'SSC did not install Oh My Posh and fzf, because PowerShell 7 is not there to use them\.'
        Should -Invoke Install-WinGetPackage -Times 1 -Exactly
        @($record.packages).Count | Should -Be 0
        Test-Path $profilePath | Should -BeFalse
    }
    It 'installs the other tools when PowerShell 7 is there after a WinGet failure' {
        Mock Get-SscToolPlan { New-Plan @('pwsh', 'fzf') }
        Mock Install-WinGetPackage { if ($Package.Id -eq 'Microsoft.PowerShell') { 1603 } else { 0 } }
        $result = Install-PowerShellTarget $record 'arm64'
        Should -Invoke Install-WinGetPackage -Times 2 -Exactly
        @($record.packages) | Should -Be @('junegunn.fzf')
        $result.Configured | Should -BeTrue
    }
    It 'sets up nothing for a pwsh that is not PowerShell 7 (#108)' {
        Mock Get-SscToolPlan { New-Plan @() }
        Mock Get-PwshDetails { @{ Architecture = 'arm64'; Profile = $script:profilePath; Policy = 'RemoteSigned'; Version = '6.2.7' } }
        $result = Install-PowerShellTarget $record 'arm64'
        $result.Configured | Should -BeFalse
        $result.Problems -join ' ' | Should -Match 'is PowerShell 6\.2\.7, and SSC''s profile needs PowerShell 7 or later'
        Test-Path $profilePath | Should -BeFalse
    }
    It 'preserves Preview and stops before optional installs when only Preview is usable' {
        Mock Get-SscToolPlan { New-Plan @('fzf') }
        Mock Get-PwshDetails { @{ Architecture = 'arm64'; Profile = $script:profilePath; Policy = 'RemoteSigned'; Version = '7.7.0-preview.4' } }
        $result = Install-PowerShellTarget $record 'arm64'
        $result.Configured | Should -BeFalse
        $result.Problems -join ' ' | Should -Match 'Preview.*not stable'
        Should -Invoke Install-WinGetPackage -Times 0
        Test-Path $profilePath | Should -BeFalse
    }
    It 'stops after successful registration if the prerequisite does not launch' {
        Mock Get-SscToolPlan { New-Plan @('pwsh', 'fzf') }
        Mock Get-PwshDetails { $null }
        $result = Install-PowerShellTarget $record 'arm64'
        $result.Configured | Should -BeFalse
        Should -Invoke Install-WinGetPackage -Times 1 -Exactly
        $result.Problems -join ' ' | Should -Match 'does not start'
        Test-Path $profilePath | Should -BeFalse
    }
    It 'does not configure a non-native PowerShell or install optional tools for it' {
        Mock Get-SscToolPlan { New-Plan @('fzf') }
        Mock Get-PwshDetails { @{ Architecture = 'x64'; Profile = $script:profilePath; Policy = 'RemoteSigned'; Version = '7.5.4' } }
        $result = Install-PowerShellTarget $record 'arm64'
        $result.Configured | Should -BeFalse
        $result.Problems -join ' ' | Should -Match 'not native arm64'
        Should -Invoke Install-WinGetPackage -Times 0
        Test-Path $profilePath | Should -BeFalse
    }
    It 'says what to do when WinGet installed a package whose command is not found yet' {
        Mock Get-SscToolPlan { New-Plan @('fzf') }
        Mock Find-SscTool { if ($Package.Command -eq 'fzf') { $null } else { [pscustomobject]@{ Path = "C:\tools\$($Package.Command).exe"; Architecture = 'arm64' } } }
        $result = Install-PowerShellTarget $record 'arm64'
        $result.Problems -join ' ' | Should -BeExactly 'WinGet installed fzf, but SSC finds no fzf command. Open a new PowerShell window and run SSC again.'
    }
    It 'reports what goes wrong with an optional tool as a note and still finishes the target' {
        Mock Get-SscToolPlan { New-Plan @('fzf') @('jq', 'bat') }
        Mock Install-WinGetPackage { if ($Package.Id -eq 'jqlang.jq') { 1603 } else { 0 } }
        Mock Find-SscTool {
            switch ($Package.Command) {
                'jq' { $null }
                'bat' { [pscustomobject]@{ Path = 'C:\tools\bat.exe'; Architecture = 'x64' } }
                default { [pscustomobject]@{ Path = "C:\tools\$($Package.Command).exe"; Architecture = 'arm64' } }
            }
        }
        $result = Install-PowerShellTarget $record 'arm64'
        $result.Ok | Should -BeTrue
        $result.Configured | Should -BeTrue
        @($result.Problems).Count | Should -Be 0
        @($result.Notes).Count | Should -Be 2
        $result.Notes[0] | Should -Match 'jq could not be installed \(WinGet exit code 1603\)'
        $result.Notes[1] | Should -Match 'bat at .* is built for x64, not arm64'
        @($record.packages) | Should -Be @('junegunn.fzf', 'sharkdp.bat')
    }
    It 'sets up the profile when only optional tools are missing and the list is declined' {
        Mock Get-SscToolPlan { New-Plan @() @('rg') }
        Mock Read-YesNo { $false }
        $result = Install-PowerShellTarget $record 'arm64'
        $result.Ok | Should -BeTrue
        $result.Configured | Should -BeTrue
        $result.Notes -join ' ' | Should -Match 'declined the installation, so the optional tools were not installed'
        Should -Invoke Install-WinGetPackage -Times 0
    }
    It 'sets up the profile without WinGet when only optional tools are missing' {
        Mock Get-SscToolPlan { New-Plan @() @('lazygit') }
        Mock Get-WinGetPath { $null }
        Mock Read-YesNo { $false }
        $result = Install-PowerShellTarget $record 'arm64'
        $result.Ok | Should -BeTrue
        $result.Configured | Should -BeTrue
        $result.Notes -join ' ' | Should -Match 'WinGet is not available, so the optional tools were not installed'
        Should -Invoke Register-WinGet -Times 0
        Should -Invoke Install-WinGetPackage -Times 0
    }
    It 'reports an installed tool that is not native' {
        Mock Get-SscToolPlan { New-Plan @('fastfetch') }
        Mock Find-SscTool { [pscustomobject]@{ Path = "C:\tools\$($Package.Command).exe"; Architecture = $(if ($Package.Command -eq 'fastfetch') { 'x64' } else { 'arm64' }) } }
        $result = Install-PowerShellTarget $record 'arm64'
        $result.Ok | Should -BeFalse
        $result.Problems -join ' ' | Should -Match 'Fastfetch at .* is built for x64, not arm64'
    }
    It 'does not touch the profile when PowerShell 7 does not start' {
        Mock Get-SscToolPlan { New-Plan @() }
        Mock Get-PwshDetails { $null }
        $result = Install-PowerShellTarget $record 'x64'
        $result.Configured | Should -BeFalse
        $result.Problems -join ' ' | Should -Match 'PowerShell 7 \(C:\\tools\\pwsh\.exe\) does not start'
        Test-Path $profilePath | Should -BeFalse
    }
    It 'reports an execution policy that blocks the profile, without changing it' {
        Mock Get-SscToolPlan { New-Plan @() }
        Mock Get-PwshDetails { @{ Architecture = 'x64'; Profile = $script:profilePath; Policy = 'AllSigned'; Version = '7.4.6' } }
        $result = Install-PowerShellTarget $record 'x64'
        $result.Configured | Should -BeTrue
        $result.Ok | Should -BeFalse
        $result.Problems -join ' ' | Should -Match 'execution policy is AllSigned'
    }
    It 'records its profile files and leaves one that is not what it wrote' {
        Mock Get-SscToolPlan { New-Plan @() }
        $folder = Join-Path $stateFolder 'powershell'
        New-Item -ItemType Directory $folder -Force | Out-Null
        Set-Content (Join-Path $folder 'ssc.omp.json') '{"mine": true}'
        $result = Install-PowerShellTarget $record 'arm64'
        $result.Problems -join ' ' | Should -Match 'ssc\.omp\.json is not what SSC wrote'
        Get-Content -Raw (Join-Path $folder 'ssc.omp.json') | Should -Match 'mine'
        $saved = Get-Content -Raw $recordPath | ConvertFrom-Json
        $saved.powershell.files.'profile.ps1' | Should -Be (Get-Sha256 (Join-Path $folder 'profile.ps1'))
        $saved.powershell.files.'ssc.omp.json' | Should -BeNullOrEmpty
        # A later version replaces SSC's own file, and only that one.
        Set-Content (Join-Path $archive 'config\powershell\profile.ps1') '# SSC profile, newer'
        Install-PowerShellTarget $record 'arm64' | Out-Null
        Get-Content -Raw (Join-Path $folder 'profile.ps1') | Should -Match 'newer'
        Get-Content -Raw (Join-Path $folder 'ssc.omp.json') | Should -Match 'mine'
        @(Get-ChildItem $folder -Filter '*.ssc-new').Count | Should -Be 0
    }
    It 'takes its block out of the old profile when PowerShell reads another one now' {
        Mock Get-SscToolPlan { New-Plan @() }
        Install-PowerShellTarget $record 'arm64' | Out-Null
        $old = $profilePath
        Add-Content -LiteralPath $old 'Set-Alias mine Get-Date'
        $script:profilePath = Join-Path $env:LOCALAPPDATA 'OneDrive\Documents\PowerShell\profile.ps1'
        $result = Install-PowerShellTarget $record 'arm64'
        $result.Ok | Should -BeTrue
        Get-Content -Raw $old | Should -Not -Match ([regex]::Escape((Get-SscProfileBlock)[0]))
        Get-Content -Raw $old | Should -Match 'Set-Alias mine'
        Get-Content -Raw $profilePath | Should -Match ([regex]::Escape((Get-SscProfileBlock)[2]))
        (Get-Content -Raw $recordPath | ConvertFrom-Json).powershell.profile | Should -Be $profilePath
    }
    It 'keeps the old profile recorded when its block was changed' {
        Mock Get-SscToolPlan { New-Plan @() }
        Install-PowerShellTarget $record 'arm64' | Out-Null
        $old = $profilePath
        (Get-Content -Raw $old).Replace('Test-Path', 'Test-Path -PathType Leaf') | Set-Content -LiteralPath $old -NoNewline
        $script:profilePath = Join-Path $env:LOCALAPPDATA 'OneDrive\Documents\PowerShell\profile.ps1'
        $result = Install-PowerShellTarget $record 'arm64'
        $result.Ok | Should -BeFalse
        $result.Problems -join ' ' | Should -Match 'was changed after SSC added it'
        Test-Path $profilePath | Should -BeFalse
        (Get-Content -Raw $recordPath | ConvertFrom-Json).powershell.profile | Should -Be $old
    }
    It 'changes nothing in a dry run' {
        Mock Get-SscToolPlan { New-Plan @('pwsh') }
        $script:DryRun = $true
        $result = Install-PowerShellTarget $null 'arm64'
        $script:DryRun = $false
        Should -Invoke Get-WinGetPath -Times 0
        Should -Invoke Install-WinGetPackage -Times 0
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'would run: winget install --id Microsoft.PowerShell --exact --source winget --architecture arm64' }
        Test-Path $stateFolder | Should -BeFalse
    }
}

Describe "SSC's local copy of get.ps1 (#107, simulated archive)" {
    BeforeAll {
        # What sed does in release.yml: on each line, the first of each placeholder.
        function Invoke-ReleaseSed([string]$Text, $Pairs) {
            $lines = foreach ($line in ($Text -split "`n")) {
                foreach ($key in $Pairs.Keys) {
                    $at = $line.IndexOf($key)
                    if ($at -ge 0) { $line = $line.Substring(0, $at) + $Pairs[$key] + $line.Substring($at + $key.Length) }
                }
                $line
            }
            return $lines -join "`n"
        }
    }
    BeforeEach {
        $script:savedAppData = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory $env:LOCALAPPDATA | Out-Null
        $script:stateFolder = Join-Path $env:LOCALAPPDATA 'Sexy Shell Config'
        $script:recordPath = Join-Path $stateFolder 'windows.json'
        $script:getSha256 = 'a' * 64
        $script:archiveSha256 = 'b' * 64
        $script:installerCopy = @{ Name = '' }
        # The archive holds this repository's get.ps1, before the release fills it in.
        $script:archive = Join-Path $env:LOCALAPPDATA 'archive'
        New-Item -ItemType Directory $archive | Out-Null
        Copy-Item (Join-Path $PSScriptRoot '..\..\get.ps1') (Join-Path $archive 'get.ps1')
        Mock Get-SscArchive { $script:archive }
        Mock Write-Host { }
        $script:record = Read-SscRecord
    }
    AfterEach {
        $env:LOCALAPPDATA = $script:savedAppData
        $script:installerCopy = @{ Name = '' }
        $script:version = 'v9.9.9'
    }

    It 'is the get.ps1 the release workflow makes, recorded with its version and SHA-256' {
        Save-SscInstallerCopy $record
        Complete-SscInstallerCopy $record
        $copy = Join-Path (Get-InstallerFolder) $record.installer.file
        $template = [IO.File]::ReadAllText((Join-Path $archive 'get.ps1'))
        $expected = Invoke-ReleaseSed $template ([ordered]@{ '@SSC_VERSION@' = 'v9.9.9'; '@SSC_GET_SHA256@' = $getSha256; '@SSC_SHA256@' = $archiveSha256 })
        [IO.File]::ReadAllText($copy) | Should -BeExactly $expected
        $saved = Get-Content -Raw $recordPath | ConvertFrom-Json
        $saved.installer.file | Should -Match '^get-v9\.9\.9-[0-9a-f]{12}\.ps1$'
        $saved.installer.version | Should -Be 'v9.9.9'
        $saved.installer.sha256 | Should -Be (Get-Sha256 $copy)
        $installerCopy.Name | Should -Be $saved.installer.file
        $errors = $null
        [void][Management.Automation.Language.Parser]::ParseFile($copy, [ref]$null, [ref]$errors)
        $errors | Should -BeNullOrEmpty
    }
    It 'stages an update without replacing the active recovery copy and retains its predecessor after promotion' {
        Save-SscInstallerCopy $record
        Complete-SscInstallerCopy $record
        $first = Join-Path (Get-InstallerFolder) $record.installer.file
        $sum = Get-Sha256 $first
        $written = (Get-Item $first).LastWriteTimeUtc
        Save-SscInstallerCopy $record
        (Get-Item $first).LastWriteTimeUtc | Should -Be $written
        $script:version = 'v9.9.10'
        Save-SscInstallerCopy $record
        (Read-SscRecord).installer.version | Should -Be 'v9.9.9'
        (Read-SscRecord).installerPending.version | Should -Be 'v9.9.10'
        Get-Sha256 $first | Should -Be $sum
        Complete-SscInstallerCopy $record
        (Read-SscRecord).installer.version | Should -Be 'v9.9.10'
        (Read-SscRecord).installerPrevious.version | Should -Be 'v9.9.9'
        Get-Sha256 $first | Should -Be $sum
        @(Get-ChildItem (Get-InstallerFolder)).Count | Should -Be 2
    }
    It 'preserves the record and active bytes when staging or promotion fails' {
        Save-SscInstallerCopy $record
        Complete-SscInstallerCopy $record
        $first = Join-Path (Get-InstallerFolder) $record.installer.file
        $sum = Get-Sha256 $first
        $recordSum = Get-Sha256 $recordPath
        $script:version = 'v9.9.10'
        Mock Save-SscRecord { throw 'interrupted record replacement' }
        { Save-SscInstallerCopy $record } | Should -Throw '*interrupted record*'
        Get-Sha256 $recordPath | Should -Be $recordSum
        Get-Sha256 $first | Should -Be $sum
        $record.installer.version | Should -Be 'v9.9.9'
        $record.installerPending | Should -BeNullOrEmpty
    }
    It 'rolls back in-memory promotion when its atomic record replacement fails' {
        Save-SscInstallerCopy $record
        Complete-SscInstallerCopy $record
        $script:version = 'v9.9.10'
        Save-SscInstallerCopy $record
        $before = Get-Sha256 $recordPath
        Mock Save-SscRecord { throw 'interrupted promotion' }
        { Complete-SscInstallerCopy $record } | Should -Throw '*interrupted promotion*'
        Get-Sha256 $recordPath | Should -Be $before
        $record.installer.version | Should -Be 'v9.9.9'
        $record.installerPending.version | Should -Be 'v9.9.10'
        Test-Path (Join-Path (Get-InstallerFolder) $record.installer.file) | Should -BeTrue
    }
    It 'retains the still-installed predecessor across a second interrupted promotion' {
        Save-SscInstallerCopy $record
        Complete-SscInstallerCopy $record
        $first = $record.installer.file
        [IO.File]::WriteAllText((Join-Path $stateFolder 'version'), 'v9.9.9')
        $script:version = 'v9.9.10'
        Save-SscInstallerCopy $record
        Complete-SscInstallerCopy $record
        # Stop before the version marker, then attempt a different update.
        $script:version = 'v9.9.11'
        Save-SscInstallerCopy $record
        Complete-SscInstallerCopy $record
        (Read-SscRecord).installerPrevious.version | Should -Be 'v9.9.9'
        Test-Path (Join-Path (Get-InstallerFolder) $first) | Should -BeTrue
        [IO.File]::ReadAllText((Join-Path $stateFolder 'version')) | Should -Be 'v9.9.9'
    }
    It 'keeps an earlier unpublished build with the same version and refuses tampered staging bytes' {
        Save-SscInstallerCopy $record
        Complete-SscInstallerCopy $record
        $first = Join-Path (Get-InstallerFolder) $record.installer.file
        Add-Content (Join-Path $archive 'get.ps1') '# another unpublished build'
        Save-SscInstallerCopy $record
        $next = Join-Path (Get-InstallerFolder) $record.installerPending.file
        $next | Should -Not -Be $first
        Add-Content $next '# tampered'
        { Complete-SscInstallerCopy $record } | Should -Throw '*checksum*'
        (Read-SscRecord).installer.file | Should -Be ([IO.Path]::GetFileName($first))
        Test-Path $first | Should -BeTrue
    }
    It 'keeps nothing when the archive''s get.ps1 is not the one this release pins' {
        Set-Content (Join-Path $archive 'get.ps1') 'Write-Host "something else"'
        { Save-SscInstallerCopy $record } | Should -Throw '*not the one this release pins*'
        Test-Path (Get-InstallerFolder) | Should -BeFalse
        Test-Path $recordPath | Should -BeFalse
        $installerCopy.Name | Should -Be ''
    }
    It 'keeps the verified offline restore command in RECOVERY.txt next to the copy (#108)' {
        Write-SscRecoveryNote | Should -Be ''
        Save-SscInstallerCopy $record
        $note = Write-SscRecoveryNote
        $note | Should -Be (Join-Path (Get-InstallerFolder) 'RECOVERY.txt')
        $text = [IO.File]::ReadAllText($note)
        $text | Should -Match 'ssc restore'
        $text.Contains((Get-SscCommand '-Restore')) | Should -BeTrue
        $bytes = [IO.File]::ReadAllBytes($note)
        @($bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0
    }
    It 'gives a pinned restore command that works offline and refuses changed bytes before execution' {
        Save-SscInstallerCopy $record
        $command = Get-SscCommand '-Restore'
        $command | Should -Match ([regex]::Escape($installerCopy.Sha256))
        $command | Should -Not -Match 'irm|DownloadData'
        $global:LASTEXITCODE = 9
        # Additional options are inside the command's scriptblock, just as a
        # user would edit the displayed -Restore command.
        Invoke-Expression ($command.Replace(' -Restore }', ' -Restore -DryRun }'))
        $LASTEXITCODE | Should -Be 0
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'Sexy Shell Config for Windows' }
        $copy = Join-Path (Get-InstallerFolder) $installerCopy.Name
        Add-Content $copy '$global:SscTamperedRan = $true'
        $global:SscTamperedRan = $false
        { Invoke-Expression $command } | Should -Throw '*checksum mismatch*'
        $global:SscTamperedRan | Should -BeFalse
    }

}

Describe 'What -Restore says about the WinGet packages (#111)' {
    It 'marks PowerShell 7, Git and unknown packages keep, the others optional, and gives no commands' {
        $lines = @(Get-SscPackageNotes @('Microsoft.PowerShell', 'Git.Git', 'JanDeDobbeleer.OhMyPosh', 'sharkdp.bat', 'Contoso.Other'))
        $lines[0] | Should -Match '^The programs SSC installed with WinGet stay installed\. Undoing SSC does not need them removed'
        $lines | Should -Contain '  PowerShell 7 (Microsoft.PowerShell): keep it. Other programs and scripts use it.'
        $lines | Should -Contain '  Git (Git.Git): keep it. Other programs and scripts use it.'
        $lines | Should -Contain "  Oh My Posh (JanDeDobbeleer.OhMyPosh): optional. SSC's profile used it; you or other programs may use it too."
        $lines | Should -Contain "  bat (sharkdp.bat): optional. SSC's profile used it; you or other programs may use it too."
        $lines | Should -Contain "  Contoso.Other: keep it. It is not one of SSC's packages."
        $lines[-1] | Should -Match 'INSTALLATION\.md, "Programs SSC installed": one at a time'
        $lines | Should -Contain '  winget list --id sharkdp.bat --exact'
        $lines | Should -Not -Contain '  winget list --id Contoso.Other --exact'
        ($lines -join "`n") | Should -Match 'Uninstall side effects'
        ($lines -join "`n") | Should -Not -Match 'winget\s+uninstall|Remove-AppxPackage|msiexec'
    }
    It 'never calls PowerShell 7 or Git optional' {
        foreach ($id in 'Microsoft.PowerShell', 'Git.Git') {
            (@(Get-SscPackageNotes @($id)) -join "`n") | Should -Not -Match 'optional\.'
        }
    }
    It 'says nothing without packages' {
        @(Get-SscPackageNotes @()).Count | Should -Be 0
    }
    It 'shows them as a section in the semantic colors (#109)' {
        $script:shown = [Collections.Generic.List[object]]::new()
        Mock Write-Host { $script:shown.Add(@("$Object", "$ForegroundColor")) }
        $saved = $env:NO_COLOR
        Remove-Item Env:NO_COLOR -ErrorAction Ignore
        try { Show-SscPackageNotes @(Get-SscPackageNotes @('Git.Git', 'sharkdp.bat')) } finally { $env:NO_COLOR = $saved }
        $shown.Count | Should -Be 9
        $shown[0][0] | Should -BeExactly ''
        $shown[1][1] | Should -Be 'Magenta'  # title
        $shown[2][1] | Should -Be 'DarkGray'  # keep it: secondary
        $shown[3][1] | Should -BeExactly ''   # optional: plain
        $shown[4][1] | Should -Be 'Yellow'  # residual risk
        $shown[5][1] | Should -Be 'Cyan'  # read-only Git inspection
        $shown[6][1] | Should -Be 'Cyan'  # read-only optional tool inspection
        $shown[7][1] | Should -Be 'DarkGray'  # identity caveat
        $shown[8][1] | Should -Be 'DarkGray'  # the hint
        Show-SscPackageNotes @()
        $shown.Count | Should -Be 9
    }
}

Describe 'The closing lines' {
    It 'names what works when another environment did not finish (#108)' {
        $outcomes = @([pscustomobject]@{ Open = 'PowerShell 7 (pwsh)'; Profile = 'PowerShell 7' })
        Get-DoneText $outcomes @('PowerShell 7') -Partly | Should -BeExactly "To use what SSC set up, choose 'SSC - PowerShell 7' in Windows Terminal (the arrow next to the tabs)."
    }
    It 'names <Expected>' -ForEach @(
        @{ Added = @('PowerShell 7'); Open = @('PowerShell 7'); Default = '';
           Expected = "Open Windows Terminal to get started, then choose 'SSC - PowerShell 7' (the arrow next to the tabs)." }
        @{ Added = @(); Open = @('PowerShell 7'); Default = '';
           Expected = 'To get started, open PowerShell 7 (pwsh).' }
        @{ Added = @('PowerShell 7', 'Ubuntu'); Open = @('PowerShell 7', 'Ubuntu'); Default = '';
           Expected = "Open Windows Terminal to get started, then choose 'SSC - PowerShell 7' or 'SSC - Ubuntu' (the arrow next to the tabs)." }
        @{ Added = @('Ubuntu'); Open = @('PowerShell 7', 'Ubuntu', 'Debian'); Default = '';
           Expected = "Open Windows Terminal to get started, then choose 'SSC - Ubuntu' (the arrow next to the tabs). Or open PowerShell 7 (pwsh) or Debian." }
        # The default for new tabs, when SSC set it (#108).
        @{ Added = @('PowerShell 7', 'Ubuntu'); Open = @('PowerShell 7', 'Ubuntu'); Default = 'Ubuntu';
           Expected = "Open Windows Terminal to get started: new tabs open 'SSC - Ubuntu'." }
        @{ Added = @('PowerShell 7'); Open = @('PowerShell 7'); Default = 'Ubuntu';
           Expected = "Open Windows Terminal to get started, then choose 'SSC - PowerShell 7' (the arrow next to the tabs)." }
    ) {
        $outcomes = @(foreach ($name in $Open) {
            $what = if ($name -eq 'PowerShell 7') { 'PowerShell 7 (pwsh)' } else { $name }
            [pscustomobject]@{ Open = $what; Profile = $name }
        })
        Get-DoneText $outcomes $Added -Default $Default | Should -BeExactly $Expected
    }
    It 'names standard login shells by name and keeps any other path (#108)' -ForEach @(
        @{ Path = '/bin/bash'; Name = 'Bash' }, @{ Path = '/usr/bin/bash'; Name = 'Bash' },
        @{ Path = '/bin/sh'; Name = 'sh' }, @{ Path = '/usr/bin/fish'; Name = 'Fish' },
        @{ Path = '/opt/shells/mysh'; Name = '/opt/shells/mysh' }, @{ Path = '/usr/local/bin/bash'; Name = '/usr/local/bin/bash' }
    ) {
        Get-SscShellName $Path | Should -BeExactly $Name
    }
    It 'gives a restore command one can type after irm | iex, for this release' {
        $command = Get-SscCommand '-Restore'
        $command | Should -Match 'download/v9\.9\.9/get\.ps1'
        $command | Should -Match 'SHA256SUMS'
        $command | Should -Match 'ComputeHash'
        $command | Should -Match 'checksum mismatch'
        # It parses as one command with the option.
        $errors = $null
        $ast = [Management.Automation.Language.Parser]::ParseInput($command, [ref]$null, [ref]$errors)
        $errors | Should -BeNullOrEmpty
        @($ast.EndBlock.Statements).Count | Should -Be 1
        $ast.Extent.Text | Should -Match ' -Restore \}$'
    }
}

Describe 'WSL distributions in the list (simulated WSL and registry)' {
    BeforeAll {
        $script:lxssRoot = 'HKCU:\Software\SSC-Pester-Native\Lxss'
        $script:supportedIds = @('ubuntu', 'debian')
        $script:newDistributions = @('Ubuntu', 'Debian')
        function Add-Registration([string]$Name, [hashtable]$Values = @{}) {
            $key = Join-Path $lxssRoot ([guid]::NewGuid().ToString('B'))
            New-Item -Path $key -Force | Out-Null
            New-ItemProperty -LiteralPath $key -Name DistributionName -Value $Name -PropertyType String | Out-Null
            foreach ($value in $Values.Keys) {
                $type = if ($Values[$value] -is [int]) { 'DWord' } else { 'String' }
                New-ItemProperty -LiteralPath $key -Name $value -Value $Values[$value] -PropertyType $type | Out-Null
            }
        }
    }
    BeforeEach {
        Remove-Item $lxssRoot -Recurse -Force -ErrorAction SilentlyContinue
        Mock Write-Host { }
        # Starting a distribution is what the list must not do.
        Mock Get-WslDetails { throw 'a distribution was started' }
        Mock Invoke-NativeConsole { throw 'a distribution was started' }
    }
    AfterAll { Remove-Item $lxssRoot -Recurse -Force -ErrorAction SilentlyContinue }

    It 'lists them from wsl --list and the registry without starting one' {
        Mock Get-WslDistributions {
            foreach ($item in @(@('Ubuntu', $true, 2), @('Fedora', $false, 2), @('mydev', $false, 2),
                    @('Debian', $false, 2), @('rootonly', $false, 2), @('oldone', $false, 1))) {
                [pscustomobject]@{ Name = $item[0]; Default = $item[1]; Version = $item[2] }
            }
        }
        Add-Registration 'Ubuntu' @{ DefaultUid = 1000; PackageFamilyName = 'CanonicalGroupLimited.Ubuntu_79rhkp1fndgsc' }
        Add-Registration 'Fedora' @{ DefaultUid = 1000; Flavor = 'fedora' }
        Add-Registration 'mydev' @{ DefaultUid = 1000 }
        # Modern (.wsl) distribution, its own first-run setup still to come (#93).
        Add-Registration 'Debian' @{ PackageFamilyName = 'TheDebianProject.DebianGNULinux_76v4gfsz19hv4'; RunOOBE = 1 }
        Add-Registration 'rootonly' @{ DefaultUid = 0; Flavor = 'ubuntu' }
        Add-Registration 'oldone' @{ DefaultUid = 1000 }
        $choices = @(Get-WslChoices 'wsl.exe' '')
        # Then a fresh instance of each catalog distribution, under a name of
        # its own where one is installed already (#93).
        @($choices | ForEach-Object Name) | Should -Be @('Ubuntu', 'mydev', 'Debian', 'Ubuntu-2', 'Debian-2')
        @($choices | ForEach-Object Action) | Should -Be @('check', 'check', 'open', 'install', 'install')
        @($choices | ForEach-Object Note) | Should -Be @('', 'system checked when chosen', 'not set up yet', '', '')
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'Fedora: fedora is not supported' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'rootonly: its default user is root' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'oldone: WSL1' }
        Should -Invoke Get-WslDetails -Times 0 -Exactly
    }

    It 'offers a first run only where WSL still has it to do (RunOOBE), never for root-only or legacy ones' {
        Mock Get-WslDistributions {
            foreach ($name in 'Ubuntu', 'Debian', 'Ubuntu-24.04', 'Done') { [pscustomobject]@{ Name = $name; Default = $false; Version = 2 } }
        }
        Add-Registration 'Ubuntu' @{ Flavor = 'ubuntu'; RunOOBE = 1 }
        # A legacy Store distribution left at root: no RunOOBE.
        Add-Registration 'Debian' @{ PackageFamilyName = 'TheDebianProject.DebianGNULinux_76v4gfsz19hv4' }
        Add-Registration 'Ubuntu-24.04' @{ Flavor = 'ubuntu'; RunOOBE = 1 }
        # Its first run succeeded once (RunOOBE cleared), its user removed since.
        Add-Registration 'Done' @{ Flavor = 'debian'; RunOOBE = 0 }
        $choices = @(Get-WslChoices 'wsl.exe' '')
        @($choices | Where-Object Action -eq 'open' | ForEach-Object Name) | Should -Be @('Ubuntu', 'Ubuntu-24.04')
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'Debian: its default user is root' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'Done: its default user is root' }
        Should -Invoke Get-WslDetails -Times 0 -Exactly
    }

    It 'checks a chosen distribution and stops when it is not Ubuntu or Debian' {
        Mock Get-WslDetails { @{ id = 'alpine'; curl = 'yes' } }
        $result = Install-WslTarget 'wsl.exe' ([pscustomobject]@{ Name = 'mydev'; Action = 'check' })
        $result.Ok | Should -BeFalse
        $result.Status | Should -Be 'unsupported'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'mydev runs alpine; SSC supports Ubuntu and Debian in WSL\. Nothing was changed\.' }
        Should -Invoke Invoke-NativeConsole -Times 0 -Exactly
    }

    It 'asks about curl only after the check, for a chosen distribution without it' {
        Mock Get-WslDetails { @{ id = 'debian'; curl = 'no' } }
        Mock Read-YesNo { $false }
        $result = Install-WslTarget 'wsl.exe' ([pscustomobject]@{ Name = 'mydev'; Action = 'check' })
        $result.Ok | Should -BeFalse
        Should -Invoke Read-YesNo -Times 1 -Exactly -ParameterFilter { $Prompt -match 'Install curl in mydev' }
        Should -Invoke Invoke-NativeConsole -Times 0 -Exactly
    }
}

Describe "SSC's block in PowerShell's profile" {
    BeforeEach {
        $script:file = Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '\profile.ps1')
        $script:backups = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:line = (Get-SscProfileBlock)[2]
    }
    It 'creates a missing profile and removes it again' {
        $added = Add-SscProfileBlock $file $backups
        $added.Created | Should -BeTrue
        $added.Backup | Should -BeNullOrEmpty
        [IO.File]::ReadAllText($file) | Should -Be (((Get-SscProfileBlock) -join "`r`n") + "`r`n")
        Remove-SscProfileBlock $file $true
        Test-Path $file | Should -BeFalse
    }
    It 'goes on top of <Name>, keeps it after the block and restores the exact bytes' -ForEach @(
        @{ Name = 'a profile with LF lines'; Text = "Set-Alias ll Get-ChildItem`n`$x = 1`n"; Prefix = '' }
        @{ Name = 'a profile with CRLF lines'; Text = "Set-Alias ll Get-ChildItem`r`n"; Prefix = '' }
        @{ Name = 'a profile without a final newline'; Text = 'Set-Alias ll Get-ChildItem'; Prefix = '' }
        @{ Name = 'using statements'; Text = "using namespace System.Text`r`nusing namespace System.IO`r`n[StringBuilder]::new() | Out-Null`r`n"; Prefix = "using namespace System.Text`r`nusing namespace System.IO`r`n" }
        @{ Name = 'a param block'; Text = "param([switch]`$Quiet)`nWrite-Output 1`n"; Prefix = "param([switch]`$Quiet)`n" }
        @{ Name = 'code after a param block on the same line'; Text = "param([switch]`$Quiet) Write-Output 1`r`n"; Prefix = "param([switch]`$Quiet)" }
        @{ Name = 'a param block without a final newline'; Text = "param([switch]`$Quiet)"; Prefix = "param([switch]`$Quiet)" }
    ) {
        New-Item -ItemType Directory (Split-Path $file) -Force | Out-Null
        [IO.File]::WriteAllText($file, $Text)
        $original = [IO.File]::ReadAllBytes($file)
        $added = Add-SscProfileBlock $file $backups
        $added.Created | Should -BeFalse
        [IO.File]::ReadAllBytes($added.Backup) | Should -Be $original
        $now = [IO.File]::ReadAllText($file)
        $now.StartsWith($Prefix + (Get-SscProfileBlock)[0]) | Should -BeTrue
        $now.EndsWith($Text.Substring($Prefix.Length)) | Should -BeTrue -Because 'the existing settings come after the block'
        $errors = $null
        [void][Management.Automation.Language.Parser]::ParseInput($now, [ref]$null, [ref]$errors)
        $errors | Should -BeNullOrEmpty
        Add-SscProfileBlock $file $backups | Should -BeNullOrEmpty
        Remove-SscProfileBlock $file $false
        [IO.File]::ReadAllBytes($file) | Should -Be $original
    }
    It 'keeps the encoding of <Name>' -ForEach @(
        @{ Name = 'UTF-16 with a BOM'; Encoding = (New-Object Text.UnicodeEncoding $false, $true) }
        @{ Name = 'UTF-8 with a BOM'; Encoding = (New-Object Text.UTF8Encoding $true) }
    ) {
        New-Item -ItemType Directory (Split-Path $file) -Force | Out-Null
        $text = "Write-Output 'Gr$([char]0xFC)$([char]0xDF)e'`r`n"
        [IO.File]::WriteAllBytes($file, [byte[]](@($Encoding.GetPreamble()) + @($Encoding.GetBytes($text))))
        $original = [IO.File]::ReadAllBytes($file)
        Add-SscProfileBlock $file $backups | Out-Null
        $bytes = [IO.File]::ReadAllBytes($file)
        $preamble = $Encoding.GetPreamble()
        $bytes[0..($preamble.Length - 1)] | Should -Be $preamble
        $Encoding.GetString($bytes, $preamble.Length, $bytes.Length - $preamble.Length) | Should -Match ([regex]::Escape($text))
        Remove-SscProfileBlock $file $false
        [IO.File]::ReadAllBytes($file) | Should -Be $original
    }
    It 'does not change <Name>' -ForEach @(
        @{ Name = 'a profile in a legacy code page'; Bytes = [byte[]](0x23, 0x20, 0xE9, 0x0D, 0x0A) }
        @{ Name = 'a profile with a syntax error'; Bytes = [Text.Encoding]::ASCII.GetBytes("function {`r`n") }
    ) {
        New-Item -ItemType Directory (Split-Path $file) -Force | Out-Null
        [IO.File]::WriteAllBytes($file, $Bytes)
        { Add-SscProfileBlock $file $backups } | Should -Throw
        [IO.File]::ReadAllBytes($file) | Should -Be $Bytes
    }
    It 'never overwrites a profile that changed meanwhile, and leaves no temporary file' {
        New-Item -ItemType Directory (Split-Path $file) -Force | Out-Null
        [IO.File]::WriteAllText($file, "Write-Output 1`n")
        { Write-ProfileText $file 'x' (New-Object Text.UTF8Encoding $false) 'not-its-sha' } | Should -Throw '*changed while SSC was working*'
        [IO.File]::ReadAllText($file) | Should -Be "Write-Output 1`n"
        Add-SscProfileBlock $file $backups | Out-Null
        @(Get-ChildItem (Split-Path $file) -Filter '*.ssc-new').Count | Should -Be 0
    }
    It 'does not replace a profile that is a symbolic link' {
        New-Item -ItemType Directory (Split-Path $file) -Force | Out-Null
        $target = Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '.ps1')
        [IO.File]::WriteAllText($target, "Write-Output 1`n")
        try { New-Item -ItemType SymbolicLink -Path $file -Target $target -ErrorAction Stop | Out-Null }
        catch { Set-ItResult -Skipped -Because "symbolic links need Developer Mode or administrator rights: $_"; return }
        { Add-SscProfileBlock $file $backups } | Should -Throw '*symbolic link*'
        (Get-Item $file).LinkType | Should -Be 'SymbolicLink'
        [IO.File]::ReadAllText($target) | Should -Be "Write-Output 1`n"
    }
    It 'leaves a profile without the block alone' {
        New-Item -ItemType Directory (Split-Path $file) -Force | Out-Null
        [IO.File]::WriteAllText($file, "Write-Output 1`n")
        Remove-SscProfileBlock $file $false
        [IO.File]::ReadAllText($file) | Should -Be "Write-Output 1`n"
    }
}

Describe '-Restore with a PowerShell 7 setup (simulated folders)' {
    BeforeEach {
        $script:savedAppData = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:stateFolder = Join-Path $env:LOCALAPPDATA 'Sexy Shell Config'
        $script:recordPath = Join-Path $stateFolder 'windows.json'
        $script:createdPath = Join-Path $stateFolder 'wsl-created.json'
        $script:DryRun = $false
        Mock Write-Host { }
        Mock Invoke-NativeConsole { 0 }
        $folder = Join-Path $stateFolder 'powershell'
        New-Item -ItemType Directory $folder -Force | Out-Null
        foreach ($name in 'profile.ps1', 'ssc.omp.json', 'profile.local.ps1') { Set-Content (Join-Path $folder $name) '#' }
        $script:profilePath = Join-Path $env:LOCALAPPDATA 'Documents\PowerShell\profile.ps1'
        New-Item -ItemType Directory (Split-Path $profilePath) -Force | Out-Null
        [IO.File]::WriteAllText($profilePath, "Set-Alias ll Get-ChildItem`r`n")
        $added = Add-SscProfileBlock $profilePath (Join-Path $stateFolder 'Backups')
        $files = @{ 'profile.ps1' = (Get-Sha256 (Join-Path $folder 'profile.ps1')); 'ssc.omp.json' = (Get-Sha256 (Join-Path $folder 'ssc.omp.json')) }
        Save-SscRecord @{ fonts = @(); profiles = @(); packages = @('JanDeDobbeleer.OhMyPosh', 'junegunn.fzf'); powershell = @{ profile = $profilePath; created = $false; backup = $added.Backup; files = $files } }
    }
    AfterEach { $env:LOCALAPPDATA = $script:savedAppData }

    It "removes SSC's block and files, keeps profile.local.ps1 and the WinGet packages, with no uninstall commands (#111)" {
        Restore-WindowsSetup
        [IO.File]::ReadAllText($profilePath) | Should -Be "Set-Alias ll Get-ChildItem`r`n"
        Test-Path (Join-Path $stateFolder 'powershell\profile.ps1') | Should -BeFalse
        Test-Path (Join-Path $stateFolder 'powershell\ssc.omp.json') | Should -BeFalse
        Test-Path (Join-Path $stateFolder 'powershell\profile.local.ps1') | Should -BeTrue
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq "  fzf (junegunn.fzf): optional. SSC's profile used it; you or other programs may use it too." }
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match 'winget uninstall' }
        Should -Invoke Invoke-NativeConsole -Times 0
        Test-Path $recordPath | Should -BeFalse
        $LASTEXITCODE | Should -Be 0
    }
    It 'leaves a block changed inside, keeps it in the record and removes it on a later -Restore' {
        $text = [IO.File]::ReadAllText($profilePath)
        [IO.File]::WriteAllText($profilePath, $text.Replace((Get-SscProfileBlock)[1], '# my own note'))
        Restore-WindowsSetup
        $LASTEXITCODE | Should -Be 1
        [IO.File]::ReadAllText($profilePath) | Should -Match '# my own note'
        (Get-Content -Raw $recordPath | ConvertFrom-Json).powershell.profile | Should -Be $profilePath
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'was changed after SSC added it' }
        [IO.File]::WriteAllText($profilePath, $text)
        Restore-WindowsSetup
        $LASTEXITCODE | Should -Be 0
        [IO.File]::ReadAllText($profilePath) | Should -Be "Set-Alias ll Get-ChildItem`r`n"
        Test-Path $recordPath | Should -BeFalse
    }
    It 'keeps a profile file changed since SSC wrote it, and one SSC did not write' {
        Set-Content (Join-Path $stateFolder 'powershell\ssc.omp.json') '{"mine": true}'
        $record = Read-SscRecord
        $record.powershell.files.Remove('profile.ps1')
        Save-SscRecord $record
        Restore-WindowsSetup
        Test-Path (Join-Path $stateFolder 'powershell\ssc.omp.json') | Should -BeTrue
        Test-Path (Join-Path $stateFolder 'powershell\profile.ps1') | Should -BeTrue
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'ssc\.omp\.json changed after SSC added it' }
        $LASTEXITCODE | Should -Be 0
    }
    It 'keeps what it could not remove in the record and says so' {
        Mock Remove-Item { throw 'in use' } -ParameterFilter { $LiteralPath -like '*ssc.omp.json' }
        Restore-WindowsSetup
        $LASTEXITCODE | Should -Be 1
        (Get-Content -Raw $recordPath | ConvertFrom-Json).powershell.files.'ssc.omp.json' | Should -Not -BeNullOrEmpty
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'could not remove .*ssc\.omp\.json' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'PowerShell 7 changes are still there' }
    }
    It '-Restore -PowerShell removes only the PowerShell 7 part and keeps what Zsh in WSL uses (#94)' {
        $terminal = Get-TerminalFolder
        New-Item -ItemType Directory $terminal -Force | Out-Null
        $fragments = @()
        # Real fragments carry their target's GUID: identity, not the file
        # name, makes one SSC's PowerShell 7 profile.
        foreach ($pair in @(@('powershell-7.json', 'PowerShell 7'), @('ubuntu.json', 'Ubuntu'))) {
            $path = Join-Path $terminal $pair[0]
            Set-Content $path "{ `"profiles`": [ { `"name`": `"SSC - $($pair[1])`", `"guid`": `"$(Get-TerminalProfileGuid $pair[1])`" } ] }"
            $fragments += @{ file = $path; sha256 = (Get-Sha256 $path) }
        }
        $record = Read-SscRecord
        $record.profiles = $fragments
        $record.fonts = @(@{ file = 'C:\elsewhere\MesloLGS NF Regular.ttf'; name = 'MesloLGS NF Regular (TrueType)'; sha256 = '0' })
        $record.terminal = @{ settings = 'C:\elsewhere\settings.json'; previous = '"{a}"'; value = '"{b}"'; backup = 'C:\elsewhere\b.json' }
        Save-SscRecord $record
        New-Item -Path $runOnce -Force | Out-Null
        Set-ItemProperty -Path $runOnce -Name $resumeName -Value 'powershell.exe -Command "pending"'
        # The profile's update notice files (#94) go with it.
        $updates = Join-Path $stateFolder 'updates'
        New-Item -ItemType Directory -Force -Path $updates | Out-Null
        Set-Content -LiteralPath (Join-Path $updates 'latest') -Value 'v9.9.9'

        Restore-WindowsSetup 'powershell'
        $LASTEXITCODE | Should -Be 0
        Test-Path -LiteralPath $updates | Should -BeFalse
        [IO.File]::ReadAllText($profilePath) | Should -Be "Set-Alias ll Get-ChildItem`r`n"
        Test-Path (Join-Path $terminal 'powershell-7.json') | Should -BeFalse
        Test-Path (Join-Path $terminal 'ubuntu.json') | Should -BeTrue
        (Get-ItemProperty $runOnce).$resumeName | Should -Be 'powershell.exe -Command "pending"'
        $left = Get-Content -Raw $recordPath | ConvertFrom-Json
        @($left.profiles).Count | Should -Be 1
        @($left.profiles)[0].file | Should -BeLike '*ubuntu.json'
        @($left.fonts).Count | Should -Be 1
        $left.terminal.value | Should -Be '"{b}"'
        $left.powershell | Should -BeNullOrEmpty
        @($left.packages).Count | Should -Be 0
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match '^  fzf \(junegunn\.fzf\): optional\.' }
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match 'winget uninstall' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match '^Kept for Zsh in WSL' }

        # A later full -Restore takes the rest.
        Restore-WindowsSetup
        Test-Path (Join-Path $terminal 'ubuntu.json') | Should -BeFalse
        (Get-ItemProperty $runOnce -ErrorAction SilentlyContinue).$resumeName | Should -BeNullOrEmpty
        Test-Path $recordPath | Should -BeFalse
        $LASTEXITCODE | Should -Be 0
    }
    It '-Restore -PowerShell asks which profile new Terminal tabs open when they opened SSC''s PowerShell 7 (#107)' {
        $terminal = Get-TerminalFolder
        New-Item -ItemType Directory $terminal -Force | Out-Null
        $fragment = Join-Path $terminal 'powershell-7.json'
        Set-Content $fragment "{ `"profiles`": [ { `"name`": `"SSC - PowerShell 7`", `"guid`": `"$(Get-TerminalProfileGuid 'PowerShell 7')`" } ] }"
        $settings = @(Get-TerminalSettingsCandidates)[0]
        New-Item -ItemType Directory (Split-Path $settings) -Force | Out-Null
        $sscGuid = Get-TerminalProfileGuid 'PowerShell 7'
        [IO.File]::WriteAllText($settings, "{ `"defaultProfile`": `"$sscGuid`", `"profiles`": {} }")
        $record = Read-SscRecord
        $record.profiles = @(@{ file = $fragment; sha256 = (Get-Sha256 $fragment) })
        $record.terminal = @{ settings = $settings; previous = '"{61c54bbd-c2c6-5271-96e7-009a87ff44bf}"'; value = "`"$sscGuid`""; backup = 'C:\elsewhere\b.json' }
        Save-SscRecord $record
        Mock Read-Host { '2' }

        Restore-WindowsSetup 'powershell'
        $LASTEXITCODE | Should -Be 0
        Should -Invoke Read-Host -Times 1 -Exactly
        [IO.File]::ReadAllText($settings) | Should -Match '"defaultProfile": "\{574e775e-4f2a-5b96-ac1e-a2962a402336\}"'
        Test-Path $fragment | Should -BeFalse
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'New Windows Terminal tabs open PowerShell 7 without SSC now.' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match '^PowerShell 7 \(pwsh\) stays installed.*Windows PowerShell 5\.1 \(powershell\.exe\) is a separate program' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'run ssc restore in that distribution' }
        # The Terminal default is settled: nothing about it stays in the record.
        if (Test-Path $recordPath) { (Get-Content -Raw $recordPath | ConvertFrom-Json).terminal | Should -BeNullOrEmpty }
    }
    It 'keeps SSC''s local copy of get.ps1 while something is left to undo, and removes it with the last of SSC (#107)' {
        $copy = Join-Path (Get-InstallerFolder) 'get-v9.9.9.ps1'
        New-Item -ItemType Directory (Split-Path $copy) -Force | Out-Null
        Set-Content $copy '# get.ps1 v9.9.9'
        $record = Read-SscRecord
        $record.installer = @{ file = 'get-v9.9.9.ps1'; version = 'v9.9.9'; sha256 = (Get-Sha256 $copy) }
        $record.fonts = @(@{ file = 'C:\elsewhere\MesloLGS NF Regular.ttf'; name = 'MesloLGS NF Regular (TrueType)'; sha256 = '0' })
        Save-SscRecord $record
        # -Restore -PowerShell keeps the fonts for Zsh, so the copy stays too.
        Restore-WindowsSetup 'powershell'
        Test-Path $copy | Should -BeTrue
        (Get-Content -Raw $recordPath | ConvertFrom-Json).installer.file | Should -Be 'get-v9.9.9.ps1'
        # A full -Restore leaves nothing, the copy, RECOVERY.txt (#108) and its folder included.
        Set-Content (Get-RecoveryNotePath) 'recovery'
        Restore-WindowsSetup
        $LASTEXITCODE | Should -Be 0
        Test-Path $recordPath | Should -BeFalse
        Test-Path (Get-InstallerFolder) | Should -BeFalse
    }
    It 'leaves a local copy of get.ps1 that changed since SSC wrote it, and says so' {
        $copy = Join-Path (Get-InstallerFolder) 'get-v9.9.9.ps1'
        New-Item -ItemType Directory (Split-Path $copy) -Force | Out-Null
        Set-Content $copy '# get.ps1 v9.9.9'
        $record = Read-SscRecord
        $record.installer = @{ file = 'get-v9.9.9.ps1'; version = 'v9.9.9'; sha256 = (Get-Sha256 $copy) }
        Save-SscRecord $record
        Add-Content $copy '# mine'
        Restore-WindowsSetup
        Test-Path $copy | Should -BeTrue
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match "^Left: .*get-v9\.9\.9\.ps1, SSC's copy of get\.ps1" }
        Test-Path $recordPath | Should -BeFalse
    }
    It 'never removes a file outside its folder that a record names as its copy' {
        $outside = Join-Path $env:LOCALAPPDATA 'keep.ps1'
        Set-Content $outside '# not SSC''s'
        $record = Read-SscRecord
        $record.installer = @{ file = '..\..\keep.ps1'; version = 'v9.9.9'; sha256 = (Get-Sha256 $outside) }
        Save-SscRecord $record
        Restore-WindowsSetup
        Test-Path $outside | Should -BeTrue
    }
    It 'changes nothing in a dry run' {
        $script:DryRun = $true
        Restore-WindowsSetup
        $script:DryRun = $false
        [IO.File]::ReadAllText($profilePath) | Should -Match ([regex]::Escape((Get-SscProfileBlock)[0]))
        Test-Path (Join-Path $stateFolder 'powershell\profile.ps1') | Should -BeTrue
        Test-Path $recordPath | Should -BeTrue
    }
}

# The release archive under a temporary folder whose name holds a space, an
# apostrophe and Czech letters outside the ANSI code page of an English
# Windows (#108): tar.exe is given only relative, ASCII arguments.
Describe 'The release archive in a non-ASCII temporary folder (#108)' {
    BeforeAll {
        $script:savedTemp = @{ TMP = $env:TMP; TEMP = $env:TEMP }
        $base = [IO.Path]::GetTempPath()
        $name = 'SSC zkou' + [char]0x0161 + 'ka Ji' + [char]0x0159 + [char]0x00ED + "'s " + [guid]::NewGuid().ToString('N').Substring(0, 6)
        $script:unicodeTemp = Join-Path $base $name
        New-Item -ItemType Directory -Path $script:unicodeTemp -Force | Out-Null
        # A small archive with the folders Get-SscArchive unpacks, made in an ASCII folder.
        $stage = Join-Path $base ('ssc-pester-' + [guid]::NewGuid().ToString('N'))
        foreach ($folder in 'fonts\meslo', 'config\powershell', 'wsl') {
            New-Item -ItemType Directory -Path (Join-Path $stage "ssc-v9.9.9\$folder") -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $stage "ssc-v9.9.9\$folder\file.txt") -Value $folder -Encoding ascii
        }
        Set-Content -LiteralPath (Join-Path $stage 'ssc-v9.9.9\get.ps1') -Value '# get.ps1' -Encoding ascii
        Push-Location -LiteralPath $stage
        try { & (Join-Path $env:SystemRoot 'System32\tar.exe') -czf 'source.tar.gz' 'ssc-v9.9.9' } finally { Pop-Location }
        $script:archiveSource = Join-Path $stage 'source.tar.gz'
        $script:stage = $stage
    }
    AfterAll {
        $env:TMP = $script:savedTemp.TMP; $env:TEMP = $script:savedTemp.TEMP
        Remove-Item -LiteralPath $script:unicodeTemp, $script:stage -Recurse -Force -ErrorAction SilentlyContinue
    }
    It 'downloads, checks and unpacks it there, and leaves the current location alone' {
        $env:TMP = $script:unicodeTemp; $env:TEMP = $script:unicodeTemp
        $script:archiveSha256 = Get-Sha256 $script:archiveSource
        $script:runCache = @{ Archive = $null; Temp = $null }
        Mock Invoke-WebRequest { Copy-Item -LiteralPath $script:archiveSource -Destination $OutFile }
        $before = (Get-Location).Path
        $folder = Get-SscArchive
        (Get-Location).Path | Should -Be $before
        $folder.StartsWith($script:unicodeTemp) | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $folder 'get.ps1') -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $folder 'wsl\file.txt') -PathType Leaf | Should -BeTrue
        Remove-Item -LiteralPath $script:runCache.Temp -Recurse -Force
    }
}
