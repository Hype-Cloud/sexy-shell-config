# Simulated tests (Pester 5) for get.ps1's Windows steps that a hosted runner
# cannot really go through: the restart and the automatic continuation
# (RunOnce), a refused administrator prompt (UAC), missing virtualization,
# declined questions, and failed installations. get.ps1 is not changed for
# them: its functions are taken from its syntax tree and run here with
# mocks. The real path (WSL2, Ubuntu and Debian, get.sh) is in
# Test-WslIntegration.ps1.
#
#   Invoke-Pester -Path tests/windows/get.Tests.ps1 -Output Detailed

BeforeAll {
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
    $script:runOnce = 'HKCU:\Software\SSC-Pester\RunOnce'
    $script:fonts = @('MesloLGS NF Regular')
    $script:DryRun = $false
    function Restart-Computer { }
}

AfterAll { Remove-Item 'HKCU:\Software\SSC-Pester' -Recurse -Force -ErrorAction SilentlyContinue }

Describe 'Invoke-NativeConsole argument quoting (PowerShell 5.1 bug)' {
    It 'quotes <Value> as CommandLineToArgvW reads it' -ForEach @(
        @{ Value = 'plain'; Expected = 'plain' },
        @{ Value = 'two words'; Expected = '"two words"' },
        @{ Value = 'say "hi"'; Expected = '"say \"hi\""' },
        @{ Value = 'C:\a b\'; Expected = '"C:\a b\\"' },
        @{ Value = ''; Expected = '""' }
    ) {
        ConvertTo-NativeArgument $Value | Should -BeExactly $Expected
    }
}

Describe 'Get-Sha256' {
    It 'matches Get-FileHash' {
        $file = Join-Path $TestDrive 'sample.bin'
        [IO.File]::WriteAllBytes($file, [byte[]](0..255))
        Get-Sha256 $file | Should -BeExactly (Get-FileHash $file -Algorithm SHA256).Hash.ToLowerInvariant()
    }
}

Describe 'ConvertFrom-WslList' {
    It 'reads rows by shape, whatever the header language' {
        $rows = @(ConvertFrom-WslList @('  NAME      ZUSTAND      VERSION', '* Ubuntu    Running      2', '  Debian    Stopped      1'))
        $rows.Count | Should -Be 2
        $rows[0].Name | Should -Be 'Ubuntu'; $rows[0].Default | Should -BeTrue; $rows[0].Version | Should -Be 2
        $rows[1].Name | Should -Be 'Debian'; $rows[1].Default | Should -BeFalse; $rows[1].Version | Should -Be 1
    }
}

Describe 'Resume after a restart (RunOnce, simulated)' {
    It 'is a readable command without execution policy or encoded options' {
        $command = Get-ResumeCommand "$releaseUrl/get.ps1" 'Ubuntu'
        $command | Should -Match '^powershell\.exe -NoExit -NoProfile -Command '
        $command | Should -Not -Match 'ExecutionPolicy|Bypass|EncodedCommand|-enc\b|-e\b'
        $command | Should -Match ([regex]::Escape("$releaseUrl/get.ps1"))
        $command | Should -Match '-Resume -Distribution Ubuntu"$'
    }
    It 'fits the 260 characters RunOnce allows, leaving out a long distribution name' {
        $command = Get-ResumeCommand "$releaseUrl/get.ps1" 'Ubuntu-24.04-A-Very-Long.Name'
        $command.Length | Should -BeLessOrEqual 260
        $command | Should -Match '-Resume"$'
    }
    It 'runs as valid PowerShell' {
        $command = Get-ResumeCommand "$releaseUrl/get.ps1" 'Debian'
        $inner = $command -replace '^powershell\.exe -NoExit -NoProfile -Command "', '' -replace '"$', ''
        $errors = $null
        [void][Management.Automation.Language.Parser]::ParseInput($inner, [ref]$null, [ref]$errors)
        $errors | Should -BeNullOrEmpty
    }
    It 'is set and cleared in the per-user RunOnce key' {
        Set-ResumeAfterReboot 'powershell.exe -Command "x"'
        (Get-ItemProperty $runOnce).$resumeName | Should -Be 'powershell.exe -Command "x"'
        Clear-ResumeAfterReboot
        (Get-ItemProperty $runOnce -ErrorAction SilentlyContinue).$resumeName | Should -BeNullOrEmpty
    }
}

Describe 'Install-WslPlatform (simulated: needs administrator rights and a restart)' {
    BeforeEach {
        $script:DryRun = $false
        $global:LASTEXITCODE = 0
        Mock Test-Virtualization { $true }
        Mock Invoke-NativeConsole { 0 }
        Mock Set-ResumeAfterReboot { }
        Mock Restart-Computer { }
        Mock Write-Host { }
    }
    It 'changes nothing in a dry run' {
        $script:DryRun = $true
        Install-WslPlatform 'wsl.exe' ''
        Should -Invoke Invoke-NativeConsole -Times 0
        Should -Invoke Set-ResumeAfterReboot -Times 0
        $LASTEXITCODE | Should -Be 0
    }
    It 'changes nothing when the user declines' {
        Mock Read-YesNo { $false }
        Install-WslPlatform 'wsl.exe' ''
        Should -Invoke Invoke-NativeConsole -Times 0
        Should -Invoke Set-ResumeAfterReboot -Times 0
        $LASTEXITCODE | Should -Be 1
    }
    It 'stops without resume or restart when the administrator prompt is refused' {
        Mock Read-YesNo { $true }
        Mock Invoke-NativeConsole { 1 }  # wsl.exe reports the refused UAC prompt as a failure.
        Install-WslPlatform 'wsl.exe' ''
        Should -Invoke Invoke-NativeConsole -Times 1 -ParameterFilter { ($ArgumentList -join ' ') -eq '--install --no-distribution' }
        Should -Invoke Set-ResumeAfterReboot -Times 0
        Should -Invoke Restart-Computer -Times 0
        $LASTEXITCODE | Should -Be 1
    }
    It 'arms the continuation and leaves the restart to the user' {
        $script:answers = [Collections.Queue]::new(@($true, $true, $false))
        Mock Read-YesNo { $script:answers.Dequeue() }
        Install-WslPlatform 'wsl.exe' 'Debian'
        Should -Invoke Set-ResumeAfterReboot -Times 1 -ParameterFilter { $Command -match '-Resume -Distribution Debian' }
        Should -Invoke Restart-Computer -Times 0
        $LASTEXITCODE | Should -Be 0
    }
    It 'restarts only after a yes, and without a continuation when declined' {
        $script:answers = [Collections.Queue]::new(@($true, $false, $true))
        Mock Read-YesNo { $script:answers.Dequeue() }
        Install-WslPlatform 'wsl.exe' ''
        Should -Invoke Set-ResumeAfterReboot -Times 0
        Should -Invoke Restart-Computer -Times 1
    }
    It 'explains missing virtualization and still lets the user decide' {
        Mock Test-Virtualization { $false }
        Mock Read-YesNo { $false }
        Install-WslPlatform 'wsl.exe' ''
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'virtualization looks off' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'does not change firmware settings' }
    }
}

Describe 'Install-NewDistro (simulated failures)' {
    BeforeEach {
        Mock Write-Host { }
        Mock Start-Sleep { }
    }
    It 'tries three times and reports a failure' {
        Mock Invoke-NativeConsole { 1 }
        Mock Get-WslDistributions { @() }
        Install-NewDistro 'wsl.exe' 'Ubuntu' | Should -BeFalse
        Should -Invoke Invoke-NativeConsole -Times 3 -ParameterFilter { ($ArgumentList -join ' ') -eq '--install --distribution Ubuntu --no-launch' }
    }
    It 'succeeds when WSL lists the distribution after a retry' {
        $script:attempt = 0
        Mock Invoke-NativeConsole { $script:attempt++; if ($script:attempt -lt 2) { 1 } else { 0 } }
        Mock Get-WslDistributions { if ($script:attempt -ge 2) { [pscustomobject]@{ Name = 'Ubuntu'; Default = $true; Version = 2 } } }
        Install-NewDistro 'wsl.exe' 'Ubuntu' | Should -BeTrue
        Should -Invoke Invoke-NativeConsole -Times 2
    }
}

Describe 'Initialize-Distro (simulated cancellation)' {
    It 'reports no user when the first-run setup is left without one' {
        Mock Write-Host { }
        Mock Invoke-NativeConsole { 0 }
        Mock Get-WslDefaultUid { 0 }
        Initialize-Distro 'wsl.exe' 'Debian' | Should -BeFalse
    }
}

Describe 'Read-YesNo' {
    BeforeEach { Mock Write-Host { }; Mock Reset-TerminalInputMode { } }
    It 'takes the default on Enter and asks again on other answers' {
        $script:replies = [Collections.Queue]::new(@('maybe', ''))
        Mock Read-Host { $script:replies.Dequeue() }
        Read-YesNo 'Go?' $true | Should -BeTrue
        Should -Invoke Read-Host -Times 2
    }
    It 'reads no' {
        Mock Read-Host { 'N' }
        Read-YesNo 'Go?' $true | Should -BeFalse
    }
}

Describe 'Windows Terminal fragment and -Restore (simulated folders)' {
    BeforeEach {
        $script:savedAppData = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory $env:LOCALAPPDATA | Out-Null
        $script:stateFolder = Join-Path $env:LOCALAPPDATA 'Sexy Shell Config'
        $script:recordPath = Join-Path $stateFolder 'windows.json'
        $script:DryRun = $false
        Mock Write-Host { }
        # The real per-user font registry is not touched in this test.
        Mock Remove-ItemProperty { } -ParameterFilter { $Path -like '*\Fonts' }
    }
    AfterEach { $env:LOCALAPPDATA = $script:savedAppData }

    It 'has a stable GUID per distribution and only sets the font' {
        $first = Get-TerminalFragment 'Ubuntu' | ConvertFrom-Json
        $again = Get-TerminalFragment 'Ubuntu' | ConvertFrom-Json
        $other = Get-TerminalFragment 'Debian' | ConvertFrom-Json
        $first.profiles[0].guid | Should -Be $again.profiles[0].guid
        $first.profiles[0].guid | Should -Not -Be $other.profiles[0].guid
        @($first.profiles[0].PSObject.Properties.Name) | Sort-Object | Should -Be @('commandline', 'font', 'guid', 'name')
    }
    It 'removes only what the record lists, and keeps the files of others' {
        $path = Install-TerminalProfile 'Ubuntu'
        $other = Join-Path (Get-TerminalFolder) 'mine.json'
        Set-Content $other '{}'
        $font = Join-Path $env:LOCALAPPDATA 'MesloLGS NF Regular.ttf'
        Set-Content $font 'x'
        Save-SscRecord @{ fonts = @(@{ file = $font; name = 'MesloLGS NF Regular (TrueType)' }); profiles = @($path) }
        Restore-WindowsSetup
        Test-Path $path | Should -BeFalse
        Test-Path $font | Should -BeFalse
        Test-Path $other | Should -BeTrue
        Test-Path $recordPath | Should -BeFalse
        $LASTEXITCODE | Should -Be 0
    }
    It 'changes nothing in a dry run, a pending continuation included' {
        $path = Install-TerminalProfile 'Debian'
        Save-SscRecord @{ fonts = @(); profiles = @($path) }
        Set-ResumeAfterReboot 'powershell.exe -Command "x"'
        $script:DryRun = $true
        Restore-WindowsSetup
        Test-Path $path | Should -BeTrue
        Test-Path $recordPath | Should -BeTrue
        (Get-ItemProperty $runOnce).$resumeName | Should -Not -BeNullOrEmpty
        $script:DryRun = $false
        Restore-WindowsSetup
        (Get-ItemProperty $runOnce -ErrorAction SilentlyContinue).$resumeName | Should -BeNullOrEmpty
    }
}
