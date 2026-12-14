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
    $script:runOnce = 'HKCU:\Software\SSC-Pester\RunOnce'
    $script:fontRegistry = 'HKCU:\Software\SSC-Pester\Fonts'
    $script:fonts = @('MesloLGS NF Regular')
    $script:DryRun = $false
    $script:firmware = @{ Resumed = $false; Restarting = $false }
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
        $rows[0].State | Should -Be 'Running'; $rows[1].State | Should -Be 'Stopped'
    }
}

Describe 'Resume after a restart (RunOnce, simulated)' {
    It 'is a readable command without execution policy or encoded options' {
        $command = Get-ResumeCommand "$releaseUrl/get.ps1"
        $command | Should -Match '^powershell\.exe -NoExit -NoProfile -Command '
        $command | Should -Not -Match 'ExecutionPolicy|Bypass|EncodedCommand|-enc\b|-e\b'
        $command | Should -Match ([regex]::Escape("$releaseUrl/get.ps1"))
        $command | Should -Match '-Resume"$'
    }
    It 'fits the 260 characters RunOnce allows with the tag <Tag>' -ForEach @(
        @{ Tag = 'v1.2.0' }, @{ Tag = 'v1.2.0-beta.1' }, @{ Tag = 'v1.2.0-rc.12' }, @{ Tag = 'v10.10.10-beta.1000' }
    ) {
        # A pre-release tag made the command with -Distribution Ubuntu 261 characters long.
        $command = Get-ResumeCommand "https://github.com/Hype-Cloud/sexy-shell-config/releases/download/$Tag/get.ps1"
        $command.Length | Should -BeLessOrEqual 260
    }
    It 'keeps the chosen distribution for -Resume in SSC''s folder, and clears it' {
        $script:stateFolder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        try {
            Get-ResumeDistribution | Should -BeExactly ''
            Set-ResumeAfterReboot (Get-ResumeCommand "$releaseUrl/get.ps1") 'Debian'
            Get-ResumeDistribution | Should -BeExactly 'Debian'
            [IO.File]::WriteAllText((Join-Path $stateFolder 'resume-distribution'), 'x; rm -rf /')
            Get-ResumeDistribution | Should -BeExactly ''  # Not a distribution name.
            Clear-ResumeAfterReboot
            Test-Path (Join-Path $stateFolder 'resume-distribution') | Should -BeFalse
            (Get-ItemProperty $runOnce -ErrorAction SilentlyContinue).$resumeName | Should -BeNullOrEmpty
        } finally { Remove-Variable -Name stateFolder -Scope Script -ErrorAction Ignore }
    }
    It 'runs as valid PowerShell' {
        $command = Get-ResumeCommand "$releaseUrl/get.ps1"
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
        $script:firmware = @{ Resumed = $false; Restarting = $false }
        Mock Get-VirtualizationState { 'enabled' }
        Mock Invoke-NativeConsole { 0 }
        Mock Set-ResumeAfterReboot { }
        Mock Restart-Computer { }
        Mock Write-Host { }
        Mock Test-SscFileRuns { $true }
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
        Should -Invoke Set-ResumeAfterReboot -Times 1 -ParameterFilter { $Command -match '-Resume"$' -and $Name -eq 'Debian' }
        Should -Invoke Restart-Computer -Times 0
        $LASTEXITCODE | Should -Be 0
    }
    It 'in Recommended, says the continuation in the WSL consent and asks nothing else about it (#115)' {
        $script:setupMode = 'recommended'
        try {
            $script:answers = [Collections.Queue]::new(@($true, $false))
            Mock Read-YesNo { $script:answers.Dequeue() }
            Install-WslPlatform 'wsl.exe' 'Debian'
            Should -Invoke Read-YesNo -Times 2  # Install WSL (with the continuation), restart now.
            Should -Invoke Read-YesNo -Times 1 -ParameterFilter { $Prompt -match '^Install WSL now\? .*SSC continues once by itself when you sign in' }
            Should -Invoke Read-YesNo -Times 1 -ParameterFilter { $Prompt -eq 'Restart now?' -and -not $Default }
            Should -Invoke Set-ResumeAfterReboot -Times 1
            Should -Invoke Write-Host -ParameterFilter { "$Object" -match '^SSC opens a window once after you sign in.*Closing it skips that' }
        } finally { Remove-Variable -Name setupMode -Scope Script -ErrorAction Ignore }
    }
    It 'does not offer the continuation when its command would not fit RunOnce' {
        Mock Get-ResumeCommand { 'x' * 261 }
        $script:answers = [Collections.Queue]::new(@($true, $false))
        Mock Read-YesNo { $script:answers.Dequeue() }
        Install-WslPlatform 'wsl.exe' 'Debian'
        Should -Invoke Read-YesNo -Times 2  # Install WSL, restart now: no continuation question.
        Should -Invoke Set-ResumeAfterReboot -Times 0
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'After the restart, run in PowerShell (also offline):' }
    }
    It 'tries again only after a yes, without choosing the setup again (#108)' {
        $script:codes = [Collections.Queue]::new(@(1, 0))
        Mock Invoke-NativeConsole { $script:codes.Dequeue() }
        $script:answers = [Collections.Queue]::new(@($true, $true, $false, $false))
        Mock Read-YesNo { $script:answers.Dequeue() }
        Install-WslPlatform 'wsl.exe' ''
        Should -Invoke Invoke-NativeConsole -Times 2 -Exactly
        Should -Invoke Read-YesNo -Times 1 -Exactly -ParameterFilter { $Prompt -eq 'Try again? Windows asks for permission again.' -and -not $Default }
        $LASTEXITCODE | Should -Be 0
        # No: stops, and says what stays.
        Mock Invoke-NativeConsole { 1 }
        $script:answers = [Collections.Queue]::new(@($true, $false))
        Install-WslPlatform 'wsl.exe' ''
        $LASTEXITCODE | Should -Be 1
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'What SSC finished before stays' }
    }
    It 'warns before the restart question and shows the manual command on its own line (#108)' {
        $script:answers = [Collections.Queue]::new(@($true, $true, $false))
        Mock Read-YesNo { $script:answers.Dequeue() }
        Install-WslPlatform 'wsl.exe' ''
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'Save your work first: the PC restarts right away.' -and $ForegroundColor -eq 'Yellow' }
        Should -Invoke Read-YesNo -ParameterFilter { $Prompt -eq 'Restart now?' -and -not $Default }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match '^  & \{ .* -Resume \}$' }
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match '-Restore' }
    }
    It 'does not schedule a continuation that the execution policy would block (#90)' {
        Mock Get-ResumeCommand { 'powershell.exe -NoExit -NoProfile -File "C:\x\resume.ps1"' }
        Mock Test-SscFileRuns { $false }
        $script:answers = [Collections.Queue]::new(@($true, $false))
        Mock Read-YesNo { $script:answers.Dequeue() }
        Install-WslPlatform 'wsl.exe' 'Debian'
        Should -Invoke Set-ResumeAfterReboot -Times 0
        Should -Invoke Read-YesNo -Times 0 -ParameterFilter { $Prompt -match 'automatically' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'execution policy here does not run script files' }
    }
    It 'restarts only after a yes, and without a continuation when declined' {
        $script:answers = [Collections.Queue]::new(@($true, $false, $true))
        Mock Read-YesNo { $script:answers.Dequeue() }
        Install-WslPlatform 'wsl.exe' ''
        Should -Invoke Set-ResumeAfterReboot -Times 0
        Should -Invoke Restart-Computer -Times 1
    }
    It 'explains missing virtualization and still lets the user decide' {
        Mock Get-VirtualizationState { 'disabled' }
        Mock Get-FirmwareIdentity { [pscustomobject]@{ Scope = ''; Vendor = ''; Model = ''; Bios = ''; Family = ''; Virtual = $false } }
        Mock Test-InteractiveSession { $false }
        Mock Read-YesNo { $false }
        Install-WslPlatform 'wsl.exe' ''
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'virtualization looks off' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'does not change firmware settings' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'UEFI Firmware Settings' }
    }
    It 'shows no firmware guidance when virtualization is on or unknown (<State>)' -ForEach @(@{ State = 'enabled' }, @{ State = 'unknown' }) {
        Mock Get-VirtualizationState { $State }
        Mock Get-FirmwareIdentity { throw 'not read' }
        Mock Read-YesNo { $false }
        Install-WslPlatform 'wsl.exe' ''
        Should -Invoke Get-FirmwareIdentity -Times 0
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match 'Manual instructions|google' }
    }
}

Describe 'Virtualization state (#90)' {
    It 'is <Expected> for hypervisor <Hypervisor> and firmware flags <Flags>' -ForEach @(
        @{ Hypervisor = $true; Flags = @($false); Expected = 'enabled' },
        @{ Hypervisor = $false; Flags = @($true); Expected = 'enabled' },
        @{ Hypervisor = $false; Flags = @($true, $true); Expected = 'enabled' },
        @{ Hypervisor = $false; Flags = @($false); Expected = 'disabled' },
        @{ Hypervisor = $false; Flags = @($null); Expected = 'unknown' },
        @{ Hypervisor = $false; Flags = @($true, $false); Expected = 'unknown' },
        @{ Hypervisor = $false; Flags = @(); Expected = 'unknown' }
    ) {
        Mock Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_ComputerSystem' } { [pscustomobject]@{ HypervisorPresent = $Hypervisor } }
        Mock Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_Processor' } { foreach ($flag in $Flags) { [pscustomobject]@{ VirtualizationFirmwareEnabled = $flag } } }
        Get-VirtualizationState | Should -BeExactly $Expected
    }
    It 'is unknown when Windows cannot be asked' {
        Mock Get-CimInstance { throw 'WMI is not available' }
        Get-VirtualizationState | Should -BeExactly 'unknown'
    }
}

Describe 'UEFI entry hints and search link (#89, simulated registry)' {
    BeforeAll {
        function Use-Bios([hashtable]$Values) { $script:bios = [pscustomobject]$Values }
    }
    BeforeEach {
        Mock Write-Host { }
        Mock Get-ItemProperty -ParameterFilter { $Path -eq 'HKLM:\HARDWARE\DESCRIPTION\System\BIOS' } { $script:bios }
    }
    It 'uses the system identity of a PC from a manufacturer' {
        Use-Bios @{ SystemManufacturer = 'Dell Inc.'; SystemProductName = 'Latitude 5490'; BaseBoardManufacturer = 'Dell Inc.'; BaseBoardProduct = '0KP0FT'; BIOSVersion = '1.15.0' }
        $identity = Get-FirmwareIdentity
        $identity.Scope | Should -Be 'system'
        Get-FirmwareName $identity | Should -BeExactly 'Dell Latitude 5490'
        Get-UefiEntryHint $identity | Should -Match '^Dell: usually F2'
        Get-UefiSearchUrl $identity | Should -BeExactly 'https://www.google.com/search?q=Dell%20Latitude%205490%20how%20to%20get%20to%20UEFI'
    }
    It 'uses the motherboard of a custom build with placeholder system fields' {
        Use-Bios @{ SystemManufacturer = 'System manufacturer'; SystemProductName = 'System Product Name'; BaseBoardManufacturer = 'ASUSTeK COMPUTER INC.'; BaseBoardProduct = 'ROG STRIX B550-F GAMING'; BIOSVersion = '2803' }
        $identity = Get-FirmwareIdentity
        $identity.Scope | Should -Be 'board'
        Get-FirmwareName $identity | Should -BeExactly 'ASUS ROG STRIX B550-F GAMING'
        Get-UefiEntryHint $identity | Should -Match 'motherboards: often Delete'
        Get-UefiSearchUrl $identity | Should -BeExactly 'https://www.google.com/search?q=ASUS%20ROG%20STRIX%20B550-F%20GAMING%20how%20to%20get%20to%20UEFI'
        Show-FirmwareGuidance $identity
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'This motherboard looks like: ASUS ROG STRIX B550-F GAMING' }
    }
    It 'gives only the Windows route when everything is a placeholder' {
        Use-Bios @{ SystemManufacturer = 'To Be Filled By O.E.M.'; SystemProductName = 'To Be Filled By O.E.M.'; BaseBoardManufacturer = 'Default string'; BaseBoardProduct = 'Default string'; BIOSVersion = 'P1.40' }
        $identity = Get-FirmwareIdentity
        $identity.Vendor | Should -BeExactly ''
        $identity.Model | Should -BeExactly ''
        Get-UefiEntryHint $identity | Should -BeExactly ''
        Get-UefiSearchUrl $identity | Should -BeExactly ''
        Show-FirmwareGuidance $identity
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'In Windows: Settings > .*UEFI Firmware Settings' }
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match 'looks like|Or at startup|google' }
    }
    It 'gives an empty identity when the registry key cannot be read' {
        Mock Get-ItemProperty -ParameterFilter { $Path -eq 'HKLM:\HARDWARE\DESCRIPTION\System\BIOS' } { throw 'no key' }
        $identity = Get-FirmwareIdentity
        $identity.Vendor + $identity.Model + $identity.Bios | Should -BeExactly ''
        { Show-FirmwareGuidance $identity } | Should -Not -Throw
    }
    It 'qualifies Lenovo by family: <Family>' -ForEach @(
        @{ Family = 'ThinkPad T14 Gen 1'; Expected = 'ThinkPad: often F1' },
        @{ Family = 'IdeaPad 5 14ALC05'; Expected = 'often F2' },
        @{ Family = ''; Expected = 'F1 or Fn\+F1 on a ThinkPad; some models use F2' }
    ) {
        Use-Bios @{ SystemManufacturer = 'LENOVO'; SystemProductName = '20UD0013GE'; SystemFamily = $Family; BIOSVersion = 'R1BET65W(1.34 )' }
        Get-UefiEntryHint (Get-FirmwareIdentity) | Should -Match $Expected
    }
    It 'falls back to a BIOS version code when there is no model' {
        Use-Bios @{ SystemManufacturer = 'LENOVO'; SystemProductName = ''; BIOSVersion = 'N2IET98W (1.76 )' }
        Get-UefiSearchUrl (Get-FirmwareIdentity) | Should -BeExactly 'https://www.google.com/search?q=Lenovo%20N2IET98W%20how%20to%20get%20to%20UEFI'
    }
    It 'does not name the manufacturer twice, and encodes the query' {
        Use-Bios @{ SystemManufacturer = 'HP'; SystemProductName = 'HP EliteBook 840 G8 Notebook PC' }
        Get-UefiSearchUrl (Get-FirmwareIdentity) | Should -BeExactly 'https://www.google.com/search?q=HP%20EliteBook%20840%20G8%20Notebook%20PC%20how%20to%20get%20to%20UEFI'
        Use-Bios @{ SystemManufacturer = 'Northstar & Co'; SystemProductName = 'X14 #2/2026?' }
        $url = Get-UefiSearchUrl (Get-FirmwareIdentity)
        $url | Should -BeExactly 'https://www.google.com/search?q=Northstar%20%26%20Co%20X14%20%232%2F2026%3F%20how%20to%20get%20to%20UEFI'
        Get-UefiEntryHint (Get-FirmwareIdentity) | Should -BeExactly ''
    }
    It 'recognizes a virtual machine' {
        Use-Bios @{ SystemManufacturer = 'Microsoft Corporation'; SystemProductName = 'Virtual Machine' }
        (Get-FirmwareIdentity).Virtual | Should -BeTrue
    }
    It 'has a hint for MSI and HP' {
        Use-Bios @{ SystemManufacturer = 'Micro-Star International Co., Ltd.'; SystemProductName = 'MS-7C91' }
        Get-UefiEntryHint (Get-FirmwareIdentity) | Should -Match '^MSI: usually Delete'
        Use-Bios @{ SystemManufacturer = 'Hewlett-Packard'; SystemProductName = 'HP ProDesk 600 G1 SFF' }
        Get-UefiEntryHint (Get-FirmwareIdentity) | Should -Match '^HP: Esc'
    }
}

Describe 'Restart into UEFI and continue (#90, simulated)' {
    BeforeAll {
        function Set-Answers([object[]]$Answers) { $script:answers = [Collections.Queue]::new($Answers) }
        function Get-Pending { (Get-ItemProperty $runOnce -ErrorAction SilentlyContinue).$resumeName }
    }
    BeforeEach {
        $script:DryRun = $false
        $global:LASTEXITCODE = 0
        $script:firmware = @{ Resumed = $false; Restarting = $false }
        $script:stateFolder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        Remove-ItemProperty -Path $runOnce -Name $resumeName -ErrorAction SilentlyContinue
        Mock Write-Host { }
        Mock Get-VirtualizationState { 'disabled' }
        Mock Get-FirmwareIdentity { [pscustomobject]@{ Scope = 'system'; Vendor = 'Dell'; Model = 'Latitude 5490'; Bios = ''; Family = ''; Virtual = $false } }
        Mock Test-InteractiveSession { $true }
        Mock Test-UefiBoot { $true }
        Mock Invoke-NativeConsole { 0 }
        Mock Invoke-ElevatedProgram { 0 }
        Mock Restart-Computer { }
        $script:answers = [Collections.Queue]::new()
        Mock Read-YesNo { if ($script:answers.Count) { $script:answers.Dequeue() } else { $false } }
    }
    AfterEach { Remove-Variable -Name stateFolder -Scope Script -ErrorAction Ignore }

    It 'asks twice, registers the continuation, then restarts into UEFI without /f' {
        Set-Answers @($true, $true)
        Install-WslPlatform 'wsl.exe' 'Debian'
        Should -Invoke Read-YesNo -Times 1 -ParameterFilter { $Prompt -eq 'Restart into UEFI and continue SSC after signing back in?' -and -not $Default }
        Should -Invoke Read-YesNo -Times 1 -ParameterFilter { $Prompt -eq 'This PC will restart now. Have you saved all your work?' -and -not $Default }
        Should -Invoke Invoke-NativeConsole -Times 1 -ParameterFilter { $FilePath -eq 'shutdown.exe' -and ($ArgumentList -join ' ') -eq '/r /fw /t 0' }
        Should -Invoke Invoke-NativeConsole -Times 0 -ParameterFilter { $FilePath -eq 'wsl.exe' }
        Should -Invoke Restart-Computer -Times 0
        Get-Pending | Should -Match '-Resume"$'
        Get-ResumeDistribution | Should -BeExactly 'Debian'
        Get-ResumeStage | Should -BeExactly 'firmware'
        $firmware.Restarting | Should -BeTrue
        $LASTEXITCODE | Should -Be 0
    }
    It 'changes nothing when the first question is declined, and goes on with WSL' {
        Set-Answers @($false, $false)
        Install-WslPlatform 'wsl.exe' 'Debian'
        Should -Invoke Invoke-NativeConsole -Times 0
        Should -Invoke Read-YesNo -Times 1 -ParameterFilter { $Prompt -match '^Install WSL now' }
        Get-Pending | Should -BeNullOrEmpty
        Get-ResumeStage | Should -BeExactly ''
    }
    It 'changes nothing when the second question is declined' {
        Set-Answers @($true, $false, $false)
        Install-WslPlatform 'wsl.exe' 'Debian'
        Should -Invoke Invoke-NativeConsole -Times 0
        Get-Pending | Should -BeNullOrEmpty
        Get-ResumeStage | Should -BeExactly ''
        $firmware.Restarting | Should -BeFalse
    }
    It 'only describes the offer in a dry run' {
        $script:DryRun = $true
        Mock Read-YesNo { throw 'no questions in a dry run' }
        Install-WslPlatform 'wsl.exe' ''
        Should -Invoke Invoke-NativeConsole -Times 0
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'Dry run: on a PC that starts with UEFI' }
        Get-Pending | Should -BeNullOrEmpty
    }
    It 'does not offer it in a session without a person at the keyboard' {
        Mock Test-InteractiveSession { $false }
        Set-Answers @($false)
        Install-WslPlatform 'wsl.exe' ''
        Should -Invoke Read-YesNo -Times 0 -ParameterFilter { $Prompt -match 'UEFI' }
        Should -Invoke Invoke-NativeConsole -Times 0
    }
    It 'does not offer it on a PC that did not start with UEFI' {
        Mock Test-UefiBoot { $false }
        Set-Answers @($false)
        Install-WslPlatform 'wsl.exe' ''
        Should -Invoke Read-YesNo -Times 0 -ParameterFilter { $Prompt -match 'UEFI' }
    }
    It 'does not offer it in a virtual machine' {
        Mock Get-FirmwareIdentity { [pscustomobject]@{ Scope = 'system'; Vendor = 'Microsoft Corporation'; Model = 'Virtual Machine'; Bios = ''; Family = ''; Virtual = $true } }
        Set-Answers @($false)
        Install-WslPlatform 'wsl.exe' ''
        Should -Invoke Read-YesNo -Times 0 -ParameterFilter { $Prompt -match 'UEFI' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'nested virtualization' }
    }
    It 'puts an earlier continuation back when the firmware refuses' {
        Set-ResumeAfterReboot 'powershell.exe -Command "earlier"' 'Ubuntu'
        Mock Invoke-NativeConsole { 50 } -ParameterFilter { $FilePath -eq 'shutdown.exe' }
        Set-Answers @($true, $true, $false)
        Install-WslPlatform 'wsl.exe' 'Debian'
        Get-Pending | Should -BeExactly 'powershell.exe -Command "earlier"'
        Get-ResumeDistribution | Should -BeExactly 'Ubuntu'
        Get-ResumeStage | Should -BeExactly ''
        Should -Invoke Invoke-ElevatedProgram -Times 0
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'exact verified installer: .*checksum mismatch.*-Resume' }
        $firmware.Restarting | Should -BeFalse
        Should -Invoke Read-YesNo -Times 1 -ParameterFilter { $Prompt -match '^Install WSL now' }
    }
    It 'asks for administrator rights only after shutdown.exe is refused, and cleans up when that is declined' {
        Mock Invoke-NativeConsole { 5 } -ParameterFilter { $FilePath -eq 'shutdown.exe' }
        Mock Invoke-ElevatedProgram { 1223 }
        Set-Answers @($true, $true, $false)
        Install-WslPlatform 'wsl.exe' 'Debian'
        Should -Invoke Invoke-ElevatedProgram -Times 1 -ParameterFilter { $FilePath -eq 'shutdown.exe' -and $Arguments -eq '/r /fw /t 0' }
        Get-Pending | Should -BeNullOrEmpty
        Get-ResumeStage | Should -BeExactly ''
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'administrator prompt was declined' }
    }
    It 'restarts with administrator rights when they are given' {
        Mock Invoke-NativeConsole { 5 } -ParameterFilter { $FilePath -eq 'shutdown.exe' }
        Set-Answers @($true, $true)
        Install-WslPlatform 'wsl.exe' ''
        Should -Invoke Invoke-ElevatedProgram -Times 1
        Get-ResumeStage | Should -BeExactly 'firmware'
        $firmware.Restarting | Should -BeTrue
    }
    It 'does not restart when the continuation cannot be registered' {
        Set-ResumeAfterReboot 'powershell.exe -Command "earlier"' ''
        Mock Set-ResumeAfterReboot { throw 'access denied' }
        Set-Answers @($true, $true, $false)
        Install-WslPlatform 'wsl.exe' 'Debian'
        Should -Invoke Invoke-NativeConsole -Times 0 -ParameterFilter { $FilePath -eq 'shutdown.exe' }
        Get-Pending | Should -BeExactly 'powershell.exe -Command "earlier"'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'could not register its continuation' }
    }
    It 'does not restart when the continuation would not fit RunOnce' {
        Mock Get-ResumeCommand { 'x' * 261 }
        Set-Answers @($true, $true, $false)
        Install-WslPlatform 'wsl.exe' ''
        Should -Invoke Invoke-NativeConsole -Times 0 -ParameterFilter { $FilePath -eq 'shutdown.exe' }
        Get-Pending | Should -BeNullOrEmpty
    }
    It 'offers no second restart into UEFI in the run that follows one' {
        $script:firmware.Resumed = $true
        Set-Answers @($false)
        Install-WslPlatform 'wsl.exe' ''
        Should -Invoke Get-VirtualizationState -Times 0
        Should -Invoke Read-YesNo -Times 0 -ParameterFilter { $Prompt -match 'UEFI' }
        Should -Invoke Invoke-NativeConsole -Times 0
    }
    It 'after the restart, continues when virtualization is on (<State>)' -ForEach @(@{ State = 'enabled' }, @{ State = 'unknown' }) {
        Mock Get-VirtualizationState { $State }
        Test-VirtualizationAfterFirmware | Should -BeTrue
    }
    It 'after the restart, stops with the way by hand when virtualization is still off' {
        Test-VirtualizationAfterFirmware | Should -BeFalse
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'still off' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'UEFI Firmware Settings' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'run the same SSC command again' }
    }
    It 'keeps the stage only for its own value, and clears it with the continuation' {
        New-Item -ItemType Directory -Path $stateFolder -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $stateFolder 'resume-stage'), 'something else')
        Get-ResumeStage | Should -BeExactly ''
        [IO.File]::WriteAllText((Join-Path $stateFolder 'resume-stage'), "firmware`r`n")
        Get-ResumeStage | Should -BeExactly 'firmware'
        Clear-ResumeAfterReboot
        Test-Path (Join-Path $stateFolder 'resume-stage') | Should -BeFalse
    }
}

Describe 'Install-NewDistro (simulated failures)' {
    BeforeEach {
        Mock Write-Host { }
        Mock Start-Sleep { }
        Mock Get-WslRegistrationIds { }
        Mock Add-SscCreated { }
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

# Optional removal of a distribution that SSC installed (#107): provenance
# noted at wsl --install, an offer only after a full interactive restore, a
# question that defaults to No, an optional export, DELETE NAME typed exactly
# and the registration checked again just before wsl --unregister. WSL and
# its registry are simulated: nothing is exported or removed here.
Describe 'Removing a distribution that SSC installed (#107, simulated WSL)' {
    BeforeAll {
        $script:lxssRoot = 'HKCU:\Software\SSC-Pester\Lxss'
        $script:stateFolder = Join-Path ([IO.Path]::GetTempPath()) ('ssc-created-' + [guid]::NewGuid().ToString('N'))
        $script:createdPath = Join-Path $stateFolder 'wsl-created.json'
        function Add-Registration([string]$Name) {
            $guid = [guid]::NewGuid().ToString('B')
            $key = Join-Path $lxssRoot $guid
            New-Item -Path $key -Force | Out-Null
            New-ItemProperty -LiteralPath $key -Name DistributionName -Value $Name -PropertyType String | Out-Null
            return $guid
        }
    }
    BeforeEach {
        Remove-Item $lxssRoot -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -Path $lxssRoot -Force | Out-Null
        Remove-Item -LiteralPath $stateFolder -Recurse -Force -ErrorAction SilentlyContinue
        Mock Write-Host { }
        Mock Start-Sleep { }
        Mock Reset-TerminalInputMode { }
        Mock Get-WslDistributions { foreach ($entry in @(Get-WslRegistrationIds)) { [pscustomobject]@{ Name = $entry.Name; Default = $false; State = 'Stopped'; Version = 2 } } }
        $script:answers = [Collections.Generic.Queue[string]]::new()
        Mock Read-Host { if ($script:answers.Count) { $script:answers.Dequeue() } else { throw 'an unexpected question' } }
        $script:native = [Collections.Generic.List[string]]::new()
        # wsl --unregister removes the key of that name; --export writes a file.
        Mock Invoke-NativeConsole {
            $script:native.Add(($ArgumentList -join '|'))
            if ($ArgumentList[0] -eq '--unregister') {
                foreach ($entry in @(Get-WslRegistrationIds | Where-Object { $_.Name -ceq $ArgumentList[1] })) { Remove-Item (Join-Path $lxssRoot $entry.Guid) -Recurse -Force }
                return $script:unregisterCode
            }
            if ($ArgumentList[0] -eq '--export') {
                if ($script:exportCode -eq 0) { Set-Content -LiteralPath $ArgumentList[2] -Value 'tar' }
                return $script:exportCode
            }
            if ($ArgumentList[0] -eq '--install') {
                $named = [array]::IndexOf([string[]]$ArgumentList, '--name')
                $script:installedGuid = Add-Registration $(if ($named -ge 0) { $ArgumentList[$named + 1] } else { $ArgumentList[2] })
                return 0
            }
            throw "unexpected wsl call: $($ArgumentList -join ' ')"
        }
        $script:unregisterCode = 0
        $script:exportCode = 0
    }
    AfterAll {
        Remove-Item $lxssRoot -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $stateFolder -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'notes a distribution only when wsl --install created it under a free name' {
        Install-NewDistro 'wsl.exe' 'Debian' | Should -BeTrue
        $entry = @(Read-SscCreated)
        $entry.Count | Should -Be 1
        $entry[0].name | Should -BeExactly 'Debian'
        $entry[0].guid | Should -Be $script:installedGuid
        (Get-SscCreatedMatch 'Debian').guid | Should -Be $script:installedGuid
        # A name that WSL has already is refused before wsl --install (#93):
        # never reused as a fresh installation, and never noted as SSC's.
        [void](Add-Registration 'Ubuntu')
        $script:native.Clear()
        Install-NewDistro 'wsl.exe' 'ubuntu' | Should -BeFalse
        $script:native.Count | Should -Be 0
        @(Read-SscCreated).name | Should -Be @('Debian')
        Get-SscCreatedMatch 'Ubuntu' | Should -BeNullOrEmpty
    }
    It 'installs a fresh instance of an installed distribution under its own name, and notes it (#93)' {
        [void](Add-Registration 'Debian')
        Mock Invoke-WslText { @{ Code = 0; Lines = @('    --name <Name>', '        Installs the distribution under a custom name.') } }
        Install-NewDistro 'wsl.exe' 'Debian-2' 'Debian' | Should -BeTrue
        $script:native | Should -Contain '--install|--distribution|Debian|--no-launch|--name|Debian-2'
        (Get-SscCreatedMatch 'Debian-2').guid | Should -Be $script:installedGuid
        Get-SscCreatedMatch 'Debian' | Should -BeNullOrEmpty
    }
    It 'changes nothing when WSL is too old to install under another name (#93)' {
        [void](Add-Registration 'Debian')
        Mock Invoke-WslText { @{ Code = 0; Lines = @('    --distribution, -d <Distro>') } }
        Install-NewDistro 'wsl.exe' 'Debian-2' 'Debian' | Should -BeFalse
        $script:native.Count | Should -Be 0
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'Update WSL \(wsl --update; WSL 2\.4\.4 or later\)' }
    }
    It 'trusts only the exact registration it noted' {
        $guid = Add-Registration 'Debian'
        Save-SscCreated @([pscustomobject]@{ name = 'Debian'; guid = $guid })
        (Get-SscCreatedMatch 'Debian').guid | Should -Be $guid
        Get-SscCreatedMatch 'debian' | Should -BeNullOrEmpty
        # Removed and installed again by hand: same name, another GUID.
        Remove-Item (Join-Path $lxssRoot $guid) -Recurse -Force
        [void](Add-Registration 'Debian')
        Get-SscCreatedMatch 'Debian' | Should -BeNullOrEmpty
        # Renamed (the noted GUID now has another name).
        Remove-Item $lxssRoot -Recurse -Force; New-Item -Path $lxssRoot -Force | Out-Null
        New-Item -Path (Join-Path $lxssRoot $guid) -Force | Out-Null
        New-ItemProperty -LiteralPath (Join-Path $lxssRoot $guid) -Name DistributionName -Value 'Mine' | Out-Null
        Get-SscCreatedMatch 'Debian' | Should -BeNullOrEmpty
        # A record that cannot be read offers nothing.
        Set-Content -LiteralPath $createdPath -Value '{ broken'
        Get-SscCreatedMatch 'Mine' | Should -BeNullOrEmpty
        @(Get-SscRemovableNames).Count | Should -Be 0
    }
    It 'keeps the distribution on No, on Enter, and on anything but DELETE NAME' -TestCases @(
        @{ Answers = @('') }, @{ Answers = @('n') },
        @{ Answers = @('y', 'n', 'yes') }, @{ Answers = @('y', 'n', 'delete Debian') },
        @{ Answers = @('y', 'n', 'DELETE Debian ') }, @{ Answers = @('y', 'n', 'DELETE') }, @{ Answers = @('y', 'n', '') }
    ) {
        param($Answers)
        $guid = Add-Registration 'Debian'
        Save-SscCreated @([pscustomobject]@{ name = 'Debian'; guid = $guid })
        foreach ($answer in $Answers) { $script:answers.Enqueue($answer) }
        Remove-SscDistribution 'wsl.exe' 'Debian' | Should -Be 'kept'
        $script:native.Count | Should -Be 0
        (Get-SscCreatedMatch 'Debian').guid | Should -Be $guid
    }
    It 'exports first when asked, then removes it with WSL and forgets it' {
        $guid = Add-Registration 'Debian-Test'
        $other = Add-Registration 'Debian'
        Save-SscCreated @([pscustomobject]@{ name = 'Debian-Test'; guid = $guid })
        New-Item -ItemType Directory -Force -Path $stateFolder | Out-Null
        $backup = Join-Path $stateFolder "Debian-Test's backup.tar"
        foreach ($answer in 'y', 'y', $backup, 'DELETE Debian-Test') { $script:answers.Enqueue($answer) }
        Remove-SscDistribution 'wsl.exe' 'Debian-Test' | Should -Be 'removed'
        $script:native | Should -Be @("--export|Debian-Test|$backup", '--unregister|Debian-Test')
        Test-Path -LiteralPath $createdPath | Should -BeFalse
        # The other distribution of the same family stays.
        @(Get-WslRegistrationIds).Guid | Should -Be @($other)
    }
    It 'removes nothing when the export fails or its file exists already' {
        $guid = Add-Registration 'Debian'
        Save-SscCreated @([pscustomobject]@{ name = 'Debian'; guid = $guid })
        New-Item -ItemType Directory -Force -Path $stateFolder | Out-Null
        $script:exportCode = 1
        foreach ($answer in 'y', 'y', (Join-Path $stateFolder 'new.tar')) { $script:answers.Enqueue($answer) }
        Remove-SscDistribution 'wsl.exe' 'Debian' | Should -Be 'failed'
        $existing = Join-Path $stateFolder 'old.tar'
        Set-Content -LiteralPath $existing -Value 'mine'
        foreach ($answer in 'y', 'y', $existing) { $script:answers.Enqueue($answer) }
        Remove-SscDistribution 'wsl.exe' 'Debian' | Should -Be 'failed'
        Get-Content -LiteralPath $existing | Should -Be 'mine'
        $script:native | Should -Not -Contain '--unregister|Debian'
        (Get-SscCreatedMatch 'Debian').guid | Should -Be $guid
    }
    It 'refuses when the registration changed before the confirmation was checked' {
        $guid = Add-Registration 'Debian'
        Save-SscCreated @([pscustomobject]@{ name = 'Debian'; guid = $guid })
        # Replaced while the question was open.
        Mock Read-Host {
            $answer = $script:answers.Dequeue()
            if ($answer -ceq 'DELETE Debian') {
                Remove-Item (Join-Path $lxssRoot $guid) -Recurse -Force
                [void](Add-Registration 'Debian')
            }
            $answer
        }
        foreach ($answer in 'y', 'n', 'DELETE Debian') { $script:answers.Enqueue($answer) }
        Remove-SscDistribution 'wsl.exe' 'Debian' | Should -Be 'failed'
        $script:native.Count | Should -Be 0
    }
    It 'reports a failed wsl --unregister and keeps the evidence' {
        $guid = Add-Registration 'Debian'
        Save-SscCreated @([pscustomobject]@{ name = 'Debian'; guid = $guid })
        Mock Invoke-NativeConsole { $script:native.Add(($ArgumentList -join '|')); 5 }
        foreach ($answer in 'y', 'n', 'DELETE Debian') { $script:answers.Enqueue($answer) }
        Remove-SscDistribution 'wsl.exe' 'Debian' | Should -Be 'failed'
        $script:native | Should -Be @('--unregister|Debian')
        (Get-SscCreatedMatch 'Debian').guid | Should -Be $guid
    }
    It 'offers only with a person at the keyboard, and sets the exit code from the outcome' {
        $guid = Add-Registration 'Debian'
        Save-SscCreated @([pscustomobject]@{ name = 'Debian'; guid = $guid })
        Mock Get-WslPath { 'wsl.exe' }
        Mock Test-InteractiveSession { $false }
        Invoke-SscRemovalOffer
        Should -Invoke Read-Host -Times 0
        Mock Test-InteractiveSession { $true }
        $script:answers.Enqueue('')
        $global:LASTEXITCODE = 7
        Invoke-SscRemovalOffer
        $LASTEXITCODE | Should -Be 0
        (Get-SscCreatedMatch 'Debian').guid | Should -Be $guid
    }
    It 'is offered after a full -Restore, never after -Restore -PowerShell or a dry run' {
        Mock Invoke-SscRemovalOffer { }
        Mock Get-SscPackageNotes { @() }
        $script:recordPath = Join-Path $stateFolder 'windows.json'
        Restore-WindowsSetup 'powershell'
        Should -Invoke Invoke-SscRemovalOffer -Times 0
        Restore-WindowsSetup 'terminal'
        Should -Invoke Invoke-SscRemovalOffer -Times 0
        $script:DryRun = $true
        try { Restore-WindowsSetup 'all' } finally { $script:DryRun = $false }
        Should -Invoke Invoke-SscRemovalOffer -Times 0
        Restore-WindowsSetup 'all'
        Should -Invoke Invoke-SscRemovalOffer -Times 1
    }
}

Describe 'First run of a new distribution (#93, simulated WSL)' {
    BeforeEach {
        Mock Write-Host { }
        Mock Get-SscArchive { 'C:\ssc-test\ssc-v9.9.9' }
        $script:calls = [Collections.Generic.List[object]]::new()
        $script:savedWslEnv = $env:WSLENV
        $env:WSLENV = 'BASH_ENV/p'
        Remove-Item Env:SSC_FIRST_RUN -ErrorAction SilentlyContinue
        # Each wsl.exe call with what WSL would see: arguments, script on stdin, environment.
        Mock Invoke-NativeConsole {
            $script:calls.Add([pscustomobject]@{ Args = @($ArgumentList); Input = $InputFile; Token = $env:SSC_FIRST_RUN; WslEnv = $env:WSLENV })
            $first = @($ArgumentList)
            if ($first -contains 'prepare') { return $script:prepareCode }
            if ($first -contains 'finish') { return 0 }
            if ($first -contains 'adopt') { return $script:adoptCode }
            if ($first.Count -eq 2) { if ($script:oobeThrows) { throw 'console closed' }; return 0 }
            return 0
        }
        $script:prepareCode = 0
        $script:adoptCode = 0
        $script:oobeThrows = $false
    }
    AfterEach { $env:WSLENV = $script:savedWslEnv }

    It 'prepares as root before the account exists, runs the distribution''s own setup, then removes the handoff' {
        Mock Get-WslDefaultUid { 1000 }
        Initialize-Distro 'wsl.exe' 'Debian' | Should -Be 'ready'
        $calls.Count | Should -Be 4
        $prepare, $oobe, $finish, $adopt = $calls
        $script = 'C:\ssc-test\ssc-v9.9.9\wsl\first-run.sh'
        # 1. As root, with --exec: WSL does not start the distribution's setup for a command.
        ($prepare.Args[0..7] -join ' ') | Should -BeExactly '--distribution Debian --user root --exec sh -s --'
        $prepare.Args[8] | Should -BeExactly 'prepare'
        $token = $prepare.Args[9]
        $token | Should -Match '^[0-9a-f]{32}$'
        $prepare.Input | Should -BeExactly $script
        # 2. A plain session, the only kind WSL runs the setup for; the token reaches Linux through WSLENV.
        ($oobe.Args -join ' ') | Should -BeExactly '--distribution Debian'
        $oobe.Input | Should -BeNullOrEmpty
        $oobe.Token | Should -BeExactly $token
        $oobe.WslEnv | Should -BeExactly 'BASH_ENV/p:SSC_FIRST_RUN'
        # 3. This run's handoff removed again as root.
        ($finish.Args -join ' ') | Should -BeExactly "--distribution Debian --user root --exec sh -s -- finish $token"
        $finish.Input | Should -BeExactly $script
        $finish.Token | Should -BeNullOrEmpty
        # 4. The account the setup created noted as the one SSC set up.
        ($adopt.Args -join ' ') | Should -BeExactly '--distribution Debian --user root --exec sh -s -- adopt 1000'
        $adopt.Input | Should -BeExactly $script
        # The caller's environment is as before.
        $env:WSLENV | Should -BeExactly 'BASH_ENV/p'
        $env:SSC_FIRST_RUN | Should -BeNullOrEmpty
    }
    It 'uses a new token each run' {
        Mock Get-WslDefaultUid { 1000 }
        [void](Initialize-Distro 'wsl.exe' 'Debian')
        [void](Initialize-Distro 'wsl.exe' 'Debian')
        $calls[0].Args[8] | Should -BeExactly 'prepare'
        $calls[4].Args[8] | Should -BeExactly 'prepare'
        $calls[0].Args[9] | Should -Not -Be $calls[4].Args[9]
    }
    It 'sets WSLENV on its own when it was empty' {
        $env:WSLENV = $null
        Mock Get-WslDefaultUid { 1000 }
        [void](Initialize-Distro 'wsl.exe' 'Ubuntu')
        $calls[1].WslEnv | Should -BeExactly 'SSC_FIRST_RUN'
        $env:WSLENV | Should -BeNullOrEmpty
    }
    It 'reports no user when the setup is left without an account, after removing the handoff' {
        Mock Get-WslDefaultUid { 0 }
        Initialize-Distro 'wsl.exe' 'Debian' | Should -Be 'no-user'
        @($calls | Where-Object { $_.Args -contains 'finish' }).Count | Should -Be 1
        @($calls | Where-Object { $_.Args -contains 'adopt' }).Count | Should -Be 0
    }
    It 'goes on when the account cannot be noted, and says its login shell stays' {
        Mock Get-WslDefaultUid { 1000 }
        $script:adoptCode = 5
        Initialize-Distro 'wsl.exe' 'Debian' | Should -Be 'ready'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'leaves its login shell as it is' }
    }
    It 'removes the handoff also when the console session fails' {
        $script:oobeThrows = $true
        Mock Get-WslDefaultUid { 0 }
        { Initialize-Distro 'wsl.exe' 'Debian' } | Should -Throw
        @($calls | Where-Object { $_.Args -contains 'finish' }).Count | Should -Be 1
        $env:WSLENV | Should -BeExactly 'BASH_ENV/p'
        $env:SSC_FIRST_RUN | Should -BeNullOrEmpty
    }
    It 'stops before the setup when the system is not Ubuntu or Debian' {
        $script:prepareCode = 3
        Initialize-Distro 'wsl.exe' 'Fedora' | Should -Be 'unsupported'
        @($calls | Where-Object { $_.Args.Count -eq 2 }).Count | Should -Be 0
    }
    It 'stops before the setup when the preparation fails (no network), and cleans up' {
        $script:prepareCode = 1
        Initialize-Distro 'wsl.exe' 'Debian' | Should -Be 'failed'
        @($calls | Where-Object { $_.Args.Count -eq 2 }).Count | Should -Be 0
        @($calls | Where-Object { $_.Args -contains 'finish' }).Count | Should -Be 1
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'Debian stays installed and SSC continues where it stopped' }
    }
}

Describe 'Zsh as login shell of an account SSC set up (#93, simulated WSL)' {
    BeforeEach {
        Mock Write-Host { }
        Mock Get-SscArchive { 'C:\ssc-test\ssc-v9.9.9' }
        Mock Get-WslDefaultUid { 1000 }
        Mock Read-YesNo { $true }
    }
    It 'changes it as root for the default user, confirms it as that user and says what it was' {
        Mock Invoke-NativeConsole { 0 }
        Mock Invoke-WslText { @{ Code = 0; Lines = @('uid=1000', 'shell=/usr/bin/zsh', 'home=own', 'decision=changed /bin/bash /usr/bin/zsh') } }
        $note = Set-WslLoginShell 'wsl.exe' 'Ubuntu'
        $note.Status | Should -Be 'changed'
        $note.Text | Should -Match 'it was /bin/bash'
        $note.Text | Should -Match 'SSC changed only this new account'
        $note.Text | Should -Match 'chsh -s /bin/bash'
        Should -Invoke Invoke-NativeConsole -Times 1 -Exactly -ParameterFilter {
            ($ArgumentList -join ' ') -eq '--distribution Ubuntu --user root --exec sh -s -- login-shell 1000' -and $InputFile -like '*\wsl\first-run.sh'
        }
        # One line in the summary; first-run.sh's markers (changed=/bin/bash)
        # go to a file that is removed, not to the screen (#108).
        $note.Short | Should -BeExactly 'Login shell: Bash -> Zsh'
        Should -Invoke Invoke-NativeConsole -Times 1 -Exactly -ParameterFilter { $OutputFile -and -not (Test-Path -LiteralPath $OutputFile) }
    }
    It 'says so when Zsh already was its login shell' {
        Mock Invoke-NativeConsole { 0 }
        Mock Invoke-WslText { @{ Code = 0; Lines = @('uid=1000', 'shell=/usr/bin/zsh', 'home=own', 'decision=unchanged') } }
        (Set-WslLoginShell 'wsl.exe' 'Ubuntu').Status | Should -Be 'already'
    }
    It 'reports a shell it could not confirm' {
        Mock Invoke-NativeConsole { 0 }
        Mock Invoke-WslText { @{ Code = 0; Lines = @('uid=1000', 'shell=/bin/bash', 'home=own') } }
        (Set-WslLoginShell 'wsl.exe' 'Ubuntu').Text | Should -Match 'could not confirm'
    }
    It 'leaves an account''s own login shell' {
        Mock Invoke-NativeConsole { 4 }
        (Set-WslLoginShell 'wsl.exe' 'Ubuntu').Text | Should -Match 'has a login shell of its own'
    }
    It 'says nothing for an account SSC did not see created' {
        Mock Invoke-NativeConsole { 5 }
        Mock Invoke-WslText { throw 'not asked' }
        $note = Set-WslLoginShell 'wsl.exe' 'Ubuntu'
        $note.Status | Should -Be 'skipped'
        $note.Text | Should -BeNullOrEmpty
    }
    It 'says nothing when it was decided in an earlier run' {
        Mock Invoke-NativeConsole { 6 }
        Mock Invoke-WslText { throw 'not asked' }
        $note = Set-WslLoginShell 'wsl.exe' 'Ubuntu'
        $note.Status | Should -Be 'decided'
        $note.Text | Should -BeNullOrEmpty
    }
    It 'never touches root' {
        Mock Get-WslDefaultUid { 0 }
        Mock Invoke-NativeConsole { 0 }
        (Set-WslLoginShell 'wsl.exe' 'Ubuntu').Text | Should -Match 'could not tell'
        Should -Invoke Invoke-NativeConsole -Times 0 -Exactly
    }
    It 'gives the earlier login shell back after a restore' {
        Mock Invoke-NativeConsole { 0 }
        Restore-WslLoginShell 'wsl.exe' 'Ubuntu'
        Should -Invoke Invoke-NativeConsole -Times 1 -Exactly -ParameterFilter {
            ($ArgumentList -join ' ') -eq '--distribution Ubuntu --user root --exec sh -s -- restore-login-shell 1000'
        }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'from before SSC again' }
    }
    It 'leaves a login shell that was changed after SSC set Zsh' {
        Mock Invoke-NativeConsole { 4 }
        Restore-WslLoginShell 'wsl.exe' 'Ubuntu'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'was changed after SSC set Zsh' }
    }
    It 'says how to do it by hand when the restore fails' {
        Mock Invoke-NativeConsole { 1 }
        Restore-WslLoginShell 'wsl.exe' 'Ubuntu'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'could not give your account.*chsh -s /bin/bash' }
    }
    It 'says nothing when there is nothing to restore' {
        Mock Invoke-NativeConsole { 6 }
        Mock Invoke-WslText { @{ Code = 0; Lines = @('shell=/bin/bash', 'decision=restored /bin/bash') } }
        Restore-WslLoginShell 'wsl.exe' 'Ubuntu'
        Should -Invoke Write-Host -Times 0 -Exactly
        Should -Invoke Read-YesNo -Times 0 -Exactly
    }
    It 'asks first, naming the earlier shell, and keeps Zsh on no (#93)' {
        Mock Read-YesNo { $false }
        Mock Invoke-NativeConsole { 0 }
        Mock Invoke-WslText { @{ Code = 0; Lines = @('shell=/usr/bin/zsh', 'decision=changed /bin/bash /usr/bin/zsh') } }
        Restore-WslLoginShell 'wsl.exe' 'Ubuntu'
        Should -Invoke Read-YesNo -Times 1 -Exactly -ParameterFilter { $Prompt -eq 'Set /bin/bash back as its login shell?' -and $Default }
        Should -Invoke Invoke-NativeConsole -Times 0 -Exactly
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match '^Zsh stays the login shell in Ubuntu\..*zsh-newuser-install.*chsh -s /bin/bash$' }
    }
    It 'does not ask about a login shell chosen after SSC set Zsh' {
        Mock Invoke-NativeConsole { 4 }
        Mock Invoke-WslText { @{ Code = 0; Lines = @('shell=/usr/bin/fish', 'decision=changed /bin/bash /usr/bin/zsh') } }
        Restore-WslLoginShell 'wsl.exe' 'Ubuntu'
        Should -Invoke Read-YesNo -Times 0 -Exactly
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'was changed after SSC set Zsh' }
    }
}

Describe 'A first run that was interrupted finishes in a later run (#93, simulated WSL)' {
    BeforeEach {
        Mock Write-Host { }
        $script:supportedIds = @('ubuntu', 'debian')
        $script:getSha256 = 'a' * 64
        # The account exists now (WSL reports it as the default user), so the
        # distribution is a plain 'check' in this run: no first run here.
        Mock Get-WslDetails { @{ id = 'ubuntu'; curl = 'yes' } }
        Mock Invoke-NativeConsole { $script:getShCode }
        Mock Invoke-WslText { @{ Code = 0; Lines = @() } }
        Mock Set-WslLoginShell { New-LoginShellNote 'changed' 'Zsh is now the login shell (test).' }
        Mock Restore-WslLoginShell { }
        $script:getShCode = 0
    }
    It 'still makes Zsh the login shell when SSC''s first run of the distribution was before this run' {
        Mock Test-SscFirstRun { $true }
        $result = Install-WslTarget 'wsl.exe' ([pscustomobject]@{ Name = 'Ubuntu'; Action = 'check' })
        $result.Installed | Should -BeTrue
        Should -Invoke Set-WslLoginShell -Times 1 -Exactly
        $result.LoginShell | Should -Be 'Zsh is now the login shell (test).'
    }
    It 'never asks for the login shell of a distribution SSC did not set up' {
        Mock Test-SscFirstRun { $false }
        $result = Install-WslTarget 'wsl.exe' ([pscustomobject]@{ Name = 'mine'; Action = 'check' })
        $result.Installed | Should -BeTrue
        Should -Invoke Set-WslLoginShell -Times 0 -Exactly
        $result.LoginShell | Should -BeNullOrEmpty
    }
    It 'gives the login shell back when SSC is restored in such a distribution' {
        Mock Test-SscFirstRun { $true }
        $script:getShCode = 80
        $result = Install-WslTarget 'wsl.exe' ([pscustomobject]@{ Name = 'Ubuntu'; Action = 'check' })
        $result.Status | Should -Be 'restored'
        Should -Invoke Restore-WslLoginShell -Times 1 -Exactly
        Should -Invoke Set-WslLoginShell -Times 0 -Exactly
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
    It 'reads the end of input as No, never as the default (#115)' {
        Mock Read-Host { $null }
        Read-YesNo 'Go?' $true | Should -BeFalse
        Should -Invoke Read-Host -Times 1 -Exactly
    }
}

# Recommended or Custom (#115): one question, Enter for Recommended; in
# Recommended only routine questions take their default, said in one line.
Describe 'Recommended and Custom setup (#115)' {
    BeforeEach { Mock Write-Host { }; Mock Reset-TerminalInputMode { }; $script:setupMode = '' }
    AfterAll { $script:setupMode = '' }
    It 'reads Enter and 1 as Recommended, 2 as Custom, and X or the end of input as cancel' {
        $script:replies = [Collections.Queue]::new(@('', ' 1 ', '2', 'x', '3', 'X'))
        Mock Read-Host { $script:replies.Dequeue() }
        Read-SscSetupMode | Should -BeExactly 'recommended'
        Read-SscSetupMode | Should -BeExactly 'recommended'
        Read-SscSetupMode | Should -BeExactly 'custom'
        Read-SscSetupMode | Should -BeExactly ''
        Read-SscSetupMode | Should -BeExactly ''  # 3 is asked again, then X.
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'Enter 1 or 2 \(Enter for 1\), or X to cancel' }
        Should -Invoke Read-Host -ParameterFilter { $Prompt -eq 'Setup [1/2/X, Enter for 1]' }
        Mock Read-Host { $null }
        Read-SscSetupMode | Should -BeExactly ''
    }
    It 'answers a routine question with its default only in Recommended, and says so' {
        Mock Read-YesNo { $false }
        Read-SscRoutine 'Add fonts?' $true 'Fonts: added.' | Should -BeFalse
        Should -Invoke Read-YesNo -Times 1 -Exactly
        $script:setupMode = 'recommended'
        Read-SscRoutine 'Add fonts?' $true 'Fonts: added.' | Should -BeTrue
        Read-SscRoutine 'Something optional?' $false '' | Should -BeFalse
        Should -Invoke Read-YesNo -Times 1 -Exactly
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { "$Object" -eq '  Fonts: added.' }
    }
    It 'passes Recommended to get.sh in WSL, and nothing in Custom' {
        $script:setupMode = 'custom'
        Get-LinuxCommand 'https://example.invalid/get.sh' ('a' * 64) | Should -Not -Match 'SSC_SETUP_MODE'
        $script:setupMode = 'recommended'
        Get-LinuxCommand 'https://example.invalid/get.sh' ('a' * 64) | Should -Match ' SSC_SETUP_MODE=recommended SSC_RESULT=\$r bash \$f;'
    }
}

# Existing distributions apart from fresh instances (#93).
Describe 'Choosing WSL targets: existing distributions and fresh instances (#93)' {
    BeforeEach {
        Mock Write-Host { }
        Mock Reset-TerminalInputMode { }
        $script:newDistributions = @('Ubuntu', 'Debian')
        $script:supportedIds = @('ubuntu', 'debian')
        Mock Get-WslDefaultUid { 1000 }
        Mock Get-WslFlavor { 'debian' }
        Mock Get-WslDistributions { [pscustomobject]@{ Name = 'Debian'; Default = $true; Version = 2 }; [pscustomobject]@{ Name = 'debian-2'; Default = $false; Version = 2 } }
    }
    It 'offers a fresh instance of every catalog distribution, under a free name when one is installed' {
        $choices = @(Get-WslChoices 'wsl.exe' '')
        $choices.Name | Should -Be @('Debian', 'debian-2', 'Ubuntu', 'Debian-3')
        $choices.Action | Should -Be @('check', 'check', 'install', 'install')
        $choices[3].Catalog | Should -BeExactly 'Debian'
        $choices[3].NeedsName | Should -BeTrue
        $choices[2].NeedsName | Should -BeFalse
    }
    It 'never offers a second registration of a named distribution' {
        @(Get-WslChoices 'wsl.exe' 'Debian').Name | Should -Be @('Debian')
        @(Get-WslChoices 'wsl.exe' 'Ubuntu').Action | Should -Be @('install')
    }
    It 'checks fresh names: WSL''s characters, and no name taken in any case' {
        Test-SscFreshName 'Debian-dev' @('Debian') | Should -BeTrue
        Test-SscFreshName 'DEBIAN' @('Debian') | Should -BeFalse
        Test-SscFreshName '-x' @() | Should -BeFalse
        Test-SscFreshName 'my debian' @() | Should -BeFalse
        Test-SscFreshName ('a' * 65) @() | Should -BeFalse
        Get-SscFreshName 'Ubuntu' @('Ubuntu', 'ubuntu-2') | Should -BeExactly 'Ubuntu-3'
    }
    It 'shows existing distributions and fresh installations apart; A takes every existing one only' {
        $choices = @(Get-WslChoices 'wsl.exe' '')
        $script:replies = [Collections.Queue]::new(@('a'))
        Mock Read-Host { $script:replies.Dequeue() }
        @(Read-SscWslSelection $choices) | Should -Be @(0, 1)
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'Configure existing WSL distributions' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'Install a new WSL distribution with SSC' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq '  1) Debian (WSL default)' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq '  4) Fresh Debian installation' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq '  A) All existing distributions above' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'Enter one or more numbers (for example 1,4), A, or A with numbers (for example A,3), or X.' }
    }
    It 'places A inside the existing group, before the fresh installations, and X last (#93)' {
        $choices = @(Get-WslChoices 'wsl.exe' '')
        $script:said = @()
        Mock Write-Host { $script:said += "$Object" }
        Mock Read-Host { 'x' }
        [void]@(Read-SscWslSelection $choices)
        $lines = @($said | Where-Object { $_ -match '^  [0-9AX]+\)' })
        $lines | Should -Be @('  1) Debian (WSL default)', '  2) debian-2', '  A) All existing distributions above',
            '  3) Fresh Ubuntu installation', '  4) Fresh Debian installation', '  X) Cancel')
    }
    It 'reads A with numbers as one answer, or refuses it whole (#93): <Answer>' -ForEach @(
        @{ Answer = 'A,3,4'; Expected = @(0, 1, 2, 3) }
        @{ Answer = 'a, 3, 4'; Expected = @(0, 1, 2, 3) }
        @{ Answer = ' A 4 '; Expected = @(0, 1, 3) }
        @{ Answer = 'A,1,3'; Expected = @(0, 1, 2) }
        @{ Answer = '4;a'; Expected = @(0, 1, 3) }
        @{ Answer = 'A,A'; Expected = @(0, 1) }
        @{ Answer = 'A'; Expected = @(0, 1) }
        @{ Answer = '3'; Expected = @(2) }
        @{ Answer = '1,2'; Expected = @(0, 1) }
        @{ Answer = 'A,5'; Expected = $null }
        @{ Answer = 'A,x'; Expected = $null }
        @{ Answer = 'A3'; Expected = $null }
        @{ Answer = 'AA'; Expected = $null }
        @{ Answer = 'A,0'; Expected = $null }
        @{ Answer = 'B,3'; Expected = $null }
    ) {
        $result = ConvertFrom-SscWslSelection $Answer 4 @(0, 1)
        if ($null -eq $Expected) { $result | Should -BeNullOrEmpty; ($null -eq $result) | Should -BeTrue }
        else { @($result) | Should -Be $Expected }
    }
    It 'cancels with X and refuses A without existing distributions (#93)' {
        $x = ConvertFrom-SscWslSelection 'X' 4 @(0, 1)
        ($null -eq $x) | Should -BeFalse
        @($x).Count | Should -Be 0
        ($null -eq (ConvertFrom-SscWslSelection 'A,1' 2 @())) | Should -BeTrue
        ($null -eq (ConvertFrom-SscWslSelection 'A' 2 @())) | Should -BeTrue
        $both = ConvertFrom-SscWslSelection '1,2' 2 @()
        @($both) | Should -Be @(0, 1)
    }
    It 'asks again after a mixed answer that is not valid, and changes nothing before (#93)' {
        $choices = @(Get-WslChoices 'wsl.exe' '')
        $script:replies = [Collections.Queue]::new(@('A,9', 'a 4'))
        Mock Read-Host { $script:replies.Dequeue() }
        @(Read-SscWslSelection $choices) | Should -Be @(0, 1, 3)
        Should -Invoke Read-Host -Times 2 -Exactly
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'A for all existing ones \(also with numbers, A,3\)' }
    }
    It 'reads numbers as indexes, asks again after a wrong answer, and cancels on X or the end of input' {
        $choices = @(Get-WslChoices 'wsl.exe' '')
        $script:replies = [Collections.Queue]::new(@('5', '1,4'))
        Mock Read-Host { $script:replies.Dequeue() }
        @(Read-SscWslSelection $choices) | Should -Be @(0, 3)
        Should -Invoke Read-Host -Times 2 -Exactly
        Mock Read-Host { 'x' }
        @(Read-SscWslSelection $choices).Count | Should -Be 0
        Mock Read-Host { $null }
        @(Read-SscWslSelection $choices).Count | Should -Be 0
    }
    It 'offers no A when there is no existing distribution, also for one entry' {
        Mock Get-WslDistributions { }
        $choices = @(Get-WslChoices 'wsl.exe' 'Ubuntu')
        $script:replies = [Collections.Queue]::new(@('A', '1'))
        Mock Read-Host { $script:replies.Dequeue() }
        @(Read-SscWslSelection $choices) | Should -Be @(0)
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match '^  A\)' }
    }
    It 'suggests a fresh name, takes Enter for it and refuses a taken one' {
        $choice = @(Get-WslChoices 'wsl.exe' '')[3]
        $script:replies = [Collections.Queue]::new(@('debian', 'Debian work', 'Debian-work'))
        Mock Read-Host { $script:replies.Dequeue() }
        Read-SscFreshName $choice @('Debian', 'debian-2') | Should -BeExactly 'Debian-work'
        Should -Invoke Read-Host -Times 3 -Exactly -ParameterFilter { $Prompt -eq 'Enter a name [Debian-3]' }
        Mock Read-Host { '' }
        Read-SscFreshName $choice @('Debian') | Should -BeExactly 'Debian-3'
        Mock Read-Host { $null }
        Read-SscFreshName $choice @('Debian') | Should -BeNullOrEmpty
    }
}

Describe 'The three setups (#6)' {
    BeforeEach { Mock Write-Host { }; Mock Reset-TerminalInputMode { } }
    It 'reads Enter and 1 as Zsh + PowerShell, 2 as PowerShell only and 3 as Zsh only' {
        $script:replies = [Collections.Queue]::new(@('', '1', ' 2 ', '3'))
        Mock Read-Host { $script:replies.Dequeue() }
        Read-SscSetupChoice | Should -BeExactly 'both'
        Read-SscSetupChoice | Should -BeExactly 'both'
        Read-SscSetupChoice | Should -BeExactly 'powershell'
        Read-SscSetupChoice | Should -BeExactly 'zsh'
    }
    It 'cancels on X and at the end of input' {
        Mock Read-Host { 'x' }
        Read-SscSetupChoice | Should -BeNullOrEmpty
        Mock Read-Host { $null }
        Read-SscSetupChoice | Should -BeNullOrEmpty
    }
    It 'asks again after an answer that is not on the list, and recommends Zsh + PowerShell' {
        $script:replies = [Collections.Queue]::new(@('4', 'all', '3'))
        Mock Read-Host { $script:replies.Dequeue() }
        Read-SscSetupChoice | Should -BeExactly 'zsh'
        Should -Invoke Read-Host -Times 3 -Exactly
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match '1\) Zsh \+ PowerShell \(recommended\)' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match '2\) PowerShell only: WSL is not used or changed' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match '3\) Zsh only: your PowerShell profile is not changed' }
    }
}

Describe 'Windows Terminal settings: the top-level defaultProfile (JSON with comments)' {
    It 'finds the value of the outermost object only' {
        $text = @'
// "defaultProfile": "{in-a-comment}"
{
    /* "defaultProfile": "{in-a-block}" */
    "$help": "https://aka.ms/terminal-documentation",
    "note": "a \"defaultProfile\": \"{in-a-string}\"",
    "profiles": { "defaults": { "defaultProfile": "{nested}" }, "list": [ { "guid": "{x}", }, ], },
    "defaultProfile": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}",
    "actions": [],
}
'@
        $token = Find-JsoncTopLevelString $text 'defaultProfile'
        $token.Raw | Should -BeExactly '"{61c54bbd-c2c6-5271-96e7-009a87ff44bf}"'
        $text.Substring($token.Index, $token.Length) | Should -BeExactly $token.Raw
    }
    It 'gives up rather than guess: <Case>' -ForEach @(
        @{ Case = 'missing'; Text = '{ "profiles": { "defaultProfile": "{x}" } }' },
        @{ Case = 'twice'; Text = '{ "defaultProfile": "{a}", "defaultProfile": "{b}" }' },
        @{ Case = 'not a string'; Text = '{ "defaultProfile": 5 }' },
        @{ Case = 'an unfinished string'; Text = '{ "defaultProfile": "{a}' },
        @{ Case = 'an unfinished comment'; Text = '{ "defaultProfile": "{a}" /* ' }
    ) {
        Find-JsoncTopLevelString $Text 'defaultProfile' | Should -BeNullOrEmpty
    }
}

Describe 'SSC''s PowerShell 7 Terminal profile command line (#109, #72)' {
    It 'hides the profile load time line only where pwsh has -NoProfileLoadTime: <Version>' -ForEach @(
        @{ Version = '7.5.4'; Line = 'pwsh.exe -NoLogo -NoProfileLoadTime' }, @{ Version = '7.3.0'; Line = 'pwsh.exe -NoLogo -NoProfileLoadTime' },
        @{ Version = '7.2.24'; Line = 'pwsh.exe -NoLogo' }, @{ Version = ''; Line = 'pwsh.exe -NoLogo' }, @{ Version = '8.0.0'; Line = 'pwsh.exe -NoLogo -NoProfileLoadTime' }
    ) {
        Get-PwshCommandLine ([pscustomobject]@{ PwshVersion = $Version }) | Should -BeExactly $Line
        Get-PwshCommandLine ([pscustomobject]@{ Ok = $true }) | Should -BeExactly 'pwsh.exe -NoLogo'
    }
}

Describe 'Windows Terminal default profile, opt-in (#6, simulated folders)' {
    BeforeEach {
        $script:savedAppData = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory $env:LOCALAPPDATA | Out-Null
        $script:stateFolder = Join-Path $env:LOCALAPPDATA 'Sexy Shell Config'
        $script:recordPath = Join-Path $stateFolder 'windows.json'
        $script:DryRun = $false
        Mock Write-Host { }
        $script:settings = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'
        New-Item -ItemType Directory -Force (Split-Path $settings) | Out-Null
        $script:original = "{`r`n    // mine`r`n    `"defaultProfile`": `"{61c54bbd-c2c6-5271-96e7-009a87ff44bf}`",`r`n    `"profiles`": { `"list`": [], },`r`n}`r`n"
        [IO.File]::WriteAllText($settings, $original, (New-Object Text.UTF8Encoding $true))
        $script:guid = Get-TerminalProfileGuid 'Ubuntu'
        # No real WSL registration or distribution is read or started.
        Mock Get-WslRegistrationIds { }
        Mock Test-WslSscZsh { $false }
    }
    AfterEach { $env:LOCALAPPDATA = $script:savedAppData }

    It 'changes only the value, after a backup, and records what it was' {
        $record = Read-SscRecord
        Set-TerminalDefaultProfile $record 'Ubuntu' $guid | Should -BeExactly ''
        $now = [IO.File]::ReadAllText($settings)
        $now | Should -BeExactly ($original -replace '\{61c54bbd-c2c6-5271-96e7-009a87ff44bf\}', $guid)
        [IO.File]::ReadAllBytes($settings)[0] | Should -Be 0xEF  # The byte order mark stays.
        $saved = Get-Content -Raw $recordPath | ConvertFrom-Json
        $saved.terminal.settings | Should -BeExactly $settings
        $saved.terminal.previous | Should -BeExactly '"{61c54bbd-c2c6-5271-96e7-009a87ff44bf}"'
        $saved.terminal.value | Should -BeExactly "`"$guid`""
        [IO.File]::ReadAllText($saved.terminal.backup) | Should -BeExactly $original
        # It is the fragment's GUID.
        (Get-TerminalFragment 'Ubuntu' | ConvertFrom-Json).profiles[0].guid | Should -BeExactly $guid
    }
    It 'keeps the value from before SSC when SSC changes its own choice' {
        $record = Read-SscRecord
        [void](Set-TerminalDefaultProfile $record 'Ubuntu' $guid)
        [void](Set-TerminalDefaultProfile $record 'Debian' (Get-TerminalProfileGuid 'Debian'))
        (Get-Content -Raw $recordPath | ConvertFrom-Json).terminal.previous | Should -BeExactly '"{61c54bbd-c2c6-5271-96e7-009a87ff44bf}"'
    }
    It 'explains the way by hand when it cannot tell which Terminal: <Case>' -ForEach @(
        @{ Case = 'two installed'; Two = $true }, @{ Case = 'none set up yet'; Two = $false }
    ) {
        if ($Two) {
            $other = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\settings.json'
            New-Item -ItemType Directory -Force (Split-Path $other) | Out-Null
            Set-Content $other '{ "defaultProfile": "{b}" }'
        } else {
            Remove-Item $settings
        }
        $record = Read-SscRecord
        Set-TerminalDefaultProfile $record 'Ubuntu' $guid | Should -Match "Settings, Startup, Default profile, then 'SSC - Ubuntu'"
        $record.terminal | Should -BeNullOrEmpty
        if ($Two) { [IO.File]::ReadAllText($settings) | Should -BeExactly $original }
    }
    It 'leaves a settings file without a single defaultProfile' {
        [IO.File]::WriteAllText($settings, '{ "profiles": {} }')
        $record = Read-SscRecord
        Set-TerminalDefaultProfile $record 'Ubuntu' $guid | Should -Match 'no single defaultProfile'
        [IO.File]::ReadAllText($settings) | Should -BeExactly '{ "profiles": {} }'
    }
    It '-Restore sets the earlier default back while it is still SSC''s' {
        $record = Read-SscRecord
        [void](Set-TerminalDefaultProfile $record 'Ubuntu' $guid)
        Restore-WindowsSetup
        [IO.File]::ReadAllText($settings) | Should -BeExactly $original
        Test-Path $recordPath | Should -BeFalse
        $LASTEXITCODE | Should -Be 0
    }
    It '-Restore keeps a default the user chose after SSC' {
        $record = Read-SscRecord
        [void](Set-TerminalDefaultProfile $record 'Ubuntu' $guid)
        $mine = [IO.File]::ReadAllText($settings) -replace [regex]::Escape($guid), '{mine}'
        [IO.File]::WriteAllText($settings, $mine)
        Restore-WindowsSetup
        [IO.File]::ReadAllText($settings) | Should -BeExactly $mine
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match "Left: Windows Terminal's default profile changed after SSC" }
    }
    It '-DryRun -Restore changes nothing' {
        $record = Read-SscRecord
        [void](Set-TerminalDefaultProfile $record 'Ubuntu' $guid)
        $before = [IO.File]::ReadAllText($settings)
        $script:DryRun = $true
        Restore-WindowsSetup
        [IO.File]::ReadAllText($settings) | Should -BeExactly $before
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match "Would set Windows Terminal's default profile back" }
    }
    It 'ssc default-shell (-DefaultShell) sets, shows and sets back only the default profile (#94)' {
        $script:Distribution = ''
        $record = Read-SscRecord
        $record.packages = @('Git.Git')
        [void](Install-TerminalProfile 'PowerShell 7' $record 'pwsh.exe -NoLogo' 'powershell-7.json')
        [void](Install-TerminalProfile 'Debian' $record)
        Get-SscProfileNames (Read-SscRecord) | Should -Be @('PowerShell 7', 'Debian')
        # A profile from an SSC before v1.2.0, with the long name, still counts.
        $file = @((Read-SscRecord).profiles)[1].file
        $written = [IO.File]::ReadAllText($file)
        [IO.File]::WriteAllText($file, ($written -replace '"SSC - Debian"', '"Sexy Shell Config - Debian"'))
        Get-SscProfileNames (Read-SscRecord) | Should -Be @('PowerShell 7', 'Debian')
        [IO.File]::WriteAllText($file, $written)
        Invoke-DefaultShell 'pwsh'
        [IO.File]::ReadAllText($settings) | Should -Match ([regex]::Escape((Get-TerminalProfileGuid 'PowerShell 7')))
        Invoke-DefaultShell 'show'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq "New Windows Terminal tabs open 'SSC - PowerShell 7'." }
        Mock Read-YesNo { $true }
        Invoke-DefaultShell 'zsh'
        [IO.File]::ReadAllText($settings) | Should -Match ([regex]::Escape((Get-TerminalProfileGuid 'Debian')))
        # restore undoes only SSC's most recent change (#94): back to PowerShell 7.
        Invoke-DefaultShell 'restore'
        $LASTEXITCODE | Should -Be 0
        [IO.File]::ReadAllText($settings) | Should -Match ([regex]::Escape((Get-TerminalProfileGuid 'PowerShell 7')))
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq "New Windows Terminal tabs open 'SSC - PowerShell 7' again, as before your last change." }
        $saved = Get-Content -Raw $recordPath | ConvertFrom-Json
        $saved.terminal.last | Should -BeExactly ''
        # Once more: nothing more to undo, and nothing changes.
        $now = [IO.File]::ReadAllText($settings)
        Invoke-DefaultShell 'restore'
        [IO.File]::ReadAllText($settings) | Should -BeExactly $now
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match '^SSC already set its last change of the default profile back.*ssc default-shell restore --original$' }
        # --original: the default from before SSC, and the record entry goes.
        Invoke-DefaultShell 'original'
        $LASTEXITCODE | Should -Be 0
        [IO.File]::ReadAllText($settings) | Should -BeExactly $original
        # Everything else stays: the profiles, their files and the packages.
        $saved = Get-Content -Raw $recordPath | ConvertFrom-Json
        $saved.terminal | Should -BeNullOrEmpty
        @($saved.packages) | Should -Be @('Git.Git')
        @($saved.profiles).Count | Should -Be 2
        foreach ($entry in $saved.profiles) { Test-Path -LiteralPath $entry.file | Should -BeTrue }
    }
    Context 'undo of the most recent change (#94)' {
        BeforeEach {
            $record = Read-SscRecord
            [void](Install-TerminalProfile 'PowerShell 7' $record 'pwsh.exe -NoLogo' 'powershell-7.json')
            [void](Install-TerminalProfile 'Debian' $record)
            $script:pwshValue = '"' + (Get-TerminalProfileGuid 'PowerShell 7') + '"'
            $script:debianValue = '"' + (Get-TerminalProfileGuid 'Debian') + '"'
            [void](Set-TerminalDefaultProfile $record 'PowerShell 7' (Get-TerminalProfileGuid 'PowerShell 7'))
            [void](Set-TerminalDefaultProfile $record 'Debian' (Get-TerminalProfileGuid 'Debian'))
        }
        It 'records the value right before each change; the one from before SSC stays' {
            $saved = (Get-Content -Raw $recordPath | ConvertFrom-Json).terminal
            $saved.previous | Should -BeExactly '"{61c54bbd-c2c6-5271-96e7-009a87ff44bf}"'
            $saved.last | Should -BeExactly $pwshValue
            $saved.value | Should -BeExactly $debianValue
            (Read-SscRecord).terminal.last | Should -BeExactly $pwshValue
        }
        It 'a record from before last sets back the one from before SSC' {
            $old = Get-Content -Raw $recordPath | ConvertFrom-Json
            $old.terminal.PSObject.Properties.Remove('last')
            [IO.File]::WriteAllText($recordPath, ($old | ConvertTo-Json -Depth 4))
            (Read-SscRecord).terminal.ContainsKey('last') | Should -BeFalse
            Restore-WindowsSetup 'terminal'
            [IO.File]::ReadAllText($settings) | Should -BeExactly $original
            (Get-Content -Raw $recordPath | ConvertFrom-Json).terminal | Should -BeNullOrEmpty
        }
        It 'keeps a default the user chose after SSC''s change' {
            $mine = [IO.File]::ReadAllText($settings).Replace($debianValue, '"{0caa0dad-35be-5f56-a8ff-afceeeaa6101}"')
            [IO.File]::WriteAllText($settings, $mine)
            Restore-WindowsSetup 'terminal'
            [IO.File]::ReadAllText($settings) | Should -BeExactly $mine
            Should -Invoke Write-Host -ParameterFilter { "$Object" -match "Left: Windows Terminal's default profile changed after SSC" }
        }
        It 'a full -Restore after an undo goes back to the one from before SSC' {
            Restore-WindowsSetup 'terminal'
            [IO.File]::ReadAllText($settings) | Should -Match ([regex]::Escape($pwshValue))
            Restore-WindowsSetup
            [IO.File]::ReadAllText($settings) | Should -BeExactly $original
        }
        It 'a new change after an undo can be undone again' {
            Restore-WindowsSetup 'terminal'
            $record = Read-SscRecord
            [void](Set-TerminalDefaultProfile $record 'Debian' (Get-TerminalProfileGuid 'Debian'))
            Restore-WindowsSetup 'terminal'
            [IO.File]::ReadAllText($settings) | Should -Match ([regex]::Escape($pwshValue))
            (Get-Content -Raw $recordPath | ConvertFrom-Json).terminal.previous | Should -BeExactly '"{61c54bbd-c2c6-5271-96e7-009a87ff44bf}"'
        }
        It '-DryRun undo says what it would set and changes nothing' {
            $before = [IO.File]::ReadAllText($settings)
            $script:DryRun = $true
            Restore-WindowsSetup 'terminal'
            [IO.File]::ReadAllText($settings) | Should -BeExactly $before
            Should -Invoke Write-Host -ParameterFilter { "$Object" -eq "Would set Windows Terminal's default profile back to 'SSC - PowerShell 7'" }
        }
    }
    It 'discovers a recorded identity after arbitrary label edits but refuses a changed launch target' {
        $record = Read-SscRecord
        $file = Install-TerminalProfile 'Debian' $record
        $profile = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($file))
        $profile.profiles[0].name = 'My freely chosen label'
        [IO.File]::WriteAllText($file, (ConvertTo-Json $profile -Depth 5))
        Get-SscProfileNames (Read-SscRecord) | Should -Be @('Debian')
        $profile.profiles[0].commandline = 'cmd.exe'
        [IO.File]::WriteAllText($file, (ConvertTo-Json $profile -Depth 5))
        @(Get-SscProfileNames (Read-SscRecord)).Count | Should -Be 0
    }

    It 'keeps a named WSL instance separate from the native PowerShell fragment' {
        $record = Read-SscRecord
        $native = Install-TerminalProfile 'PowerShell 7' $record 'pwsh.exe -NoLogo' 'powershell-7.json'
        $before = [IO.File]::ReadAllBytes($native)
        $wslFile = Install-TerminalProfile 'powershell-7' $record
        $wslFile | Should -Not -Be $native
        [IO.Path]::GetFileName($wslFile) | Should -Match '^wsl-[0-9a-f-]+[.]json$'
        [IO.File]::ReadAllBytes($native) | Should -Be $before
        @($record.profiles).Count | Should -Be 2
    }
    It 'refuses a legacy colliding file belonging to a different engine identity' {
        $record = Read-SscRecord
        $old = Install-TerminalProfile 'powershell-7' $record '' 'powershell-7.json'
        $before = [IO.File]::ReadAllBytes($old)
        Install-TerminalProfile 'PowerShell 7' $record 'pwsh.exe -NoLogo' 'powershell-7.json' | Should -BeNullOrEmpty
        [IO.File]::ReadAllBytes($old) | Should -Be $before
        @($record.profiles).Count | Should -Be 1
    }

    It 'scoped PowerShell restore keeps a same-named WSL fragment and durable continuation' {
        $record = Read-SscRecord
        $file = Install-TerminalProfile 'powershell-7' $record '' 'powershell-7.json'
        $pendingFile = Get-SscPendingPath
        [IO.File]::WriteAllText($pendingFile, '{"fixture":"durable pending intent"}')
        Restore-WindowsSetup 'powershell'
        Test-Path -LiteralPath $file | Should -BeTrue
        Test-Path -LiteralPath $pendingFile | Should -BeTrue
        @((Read-SscRecord).profiles).Count | Should -Be 1
    }
    It 'scoped restore retains recovery metadata for durable pending work even without fragments' {
        $record = Read-SscRecord
        $record.installer = @{ file = 'get-v9.9.9-fixture.ps1'; version = 'v9.9.9'; sha256 = 'a' * 64 }
        Save-SscRecord $record
        [IO.File]::WriteAllText((Get-SscPendingPath), '{"fixture":"durable pending intent"}')
        Restore-WindowsSetup 'powershell'
        Test-Path -LiteralPath $recordPath | Should -BeTrue
        (Read-SscRecord).installer.file | Should -Be 'get-v9.9.9-fixture.ps1'
        Test-Path -LiteralPath (Get-SscPendingPath) | Should -BeTrue
    }
    It 'full restore explicitly clears durable pending intent without a RunOnce trigger' {
        Save-SscRecord (Read-SscRecord)
        [IO.File]::WriteAllText((Get-SscPendingPath), '{"fixture":"durable pending intent"}')
        Remove-ItemProperty -Path $runOnce -Name $resumeName -ErrorAction Ignore
        Restore-WindowsSetup
        Test-Path -LiteralPath (Get-SscPendingPath) | Should -BeFalse
    }

    It 'binds new WSL profile ownership to the actual registration and rejects replacement' {
        Mock Get-WslRegistrationIds { [pscustomobject]@{ Name = 'Debian'; Guid = '{00000000-0000-0000-0000-000000000001}' } }
        $record = Read-SscRecord
        $file = Install-TerminalProfile 'Debian' $record
        $saved = Read-SscRecord
        $saved.profiles[0].kind | Should -Be 'wsl'
        $saved.profiles[0].registration | Should -Be '{00000000-0000-0000-0000-000000000001}'
        $profile = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($file))
        $profile.profiles[0].name = 'Custom label without a prefix'
        [IO.File]::WriteAllText($file, (ConvertTo-Json $profile -Depth 5))
        $target = @(Get-SscProfileTargets $saved)[0]
        $target.Target | Should -Be 'Debian'
        $target.Label | Should -Be 'Custom label without a prefix'
        $target.Guid | Should -Be (Get-TerminalProfileGuid 'Debian')
        Mock Get-WslRegistrationIds { [pscustomobject]@{ Name = 'Debian'; Guid = '{00000000-0000-0000-0000-000000000002}' } }
        @(Get-SscProfileTargets $saved).Count | Should -Be 0
    }
    It 'rejects duplicate ownership GUIDs instead of choosing a coincidental label' {
        $record = Read-SscRecord
        [void](Install-TerminalProfile 'PowerShell 7' $record 'pwsh.exe -NoLogo' 'powershell-7.json')
        $record.profiles += $record.profiles[0]
        @(Get-SscProfileTargets $record).Count | Should -Be 0
    }
    It 'shows the edited fragment label while retaining its stable profile identity' {
        $record = Read-SscRecord
        $file = Install-TerminalProfile 'PowerShell 7' $record 'pwsh.exe -NoLogo' 'powershell-7.json'
        $profile = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($file))
        $profile.profiles[0].name = 'My native shell'
        [IO.File]::WriteAllText($file, (ConvertTo-Json $profile -Depth 5))
        Invoke-DefaultShell 'pwsh'
        Invoke-DefaultShell 'show'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq "New Windows Terminal tabs open 'My native shell'." }
        [IO.File]::ReadAllText($settings) | Should -Match ([regex]::Escape((Get-TerminalProfileGuid 'PowerShell 7')))
    }

    It 'shows the name the user gave the profile in Windows Terminal''s settings, by GUID (#94)' {
        $record = Read-SscRecord
        [void](Install-TerminalProfile 'Debian' $record)
        $debian = Get-TerminalProfileGuid 'Debian'
        $list = "`r`n        { `"guid`": `"$debian`", `"name`": `"Work \`"shell\`"`", `"font`": { `"name`": `"x`" }, `"source`": `"Sexy Shell Config`" }`r`n    "
        [IO.File]::WriteAllText($settings, $original.Replace('"list": []', "`"list`": [$list]"))
        $target = @(Get-SscProfileTargets (Read-SscRecord))[0]
        $target.Target | Should -Be 'Debian'
        $target.Label | Should -Be 'Work "shell"'
        $target.Guid | Should -Be $debian
        Mock Read-YesNo { $true }
        $script:Distribution = ''
        Invoke-DefaultShell 'zsh'
        Should -Invoke Read-YesNo -ParameterFilter { $Prompt -match [regex]::Escape("'Work `"shell`" [Debian]'") }
        [IO.File]::ReadAllText($settings) | Should -Match ([regex]::Escape("`"defaultProfile`": `"$debian`""))
        Invoke-DefaultShell 'show'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq "New Windows Terminal tabs open 'Work `"shell`"'." }
    }
    It 'reports and never chooses a profile hidden or redirected in Windows Terminal''s settings (#94)' {
        $record = Read-SscRecord
        [void](Install-TerminalProfile 'Debian' $record)
        $debian = Get-TerminalProfileGuid 'Debian'
        foreach ($entry in @("`"hidden`": true", "`"commandline`": `"cmd.exe`"")) {
            [IO.File]::WriteAllText($settings, $original.Replace('"list": []', "`"list`": [ { `"guid`": `"$debian`", $entry } ]"))
            $before = [IO.File]::ReadAllText($settings)
            @(Get-SscProfileTargets (Read-SscRecord)).Count | Should -Be 0
            @(Get-SscProfileTargets (Read-SscRecord) -All)[0].Problem | Should -Not -BeNullOrEmpty
            $script:Distribution = ''
            Invoke-DefaultShell 'zsh'
            $LASTEXITCODE | Should -Be 1
            [IO.File]::ReadAllText($settings) | Should -BeExactly $before
        }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match "^Not offered: 'SSC - Debian' \[Debian\], because it is hidden" }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'because its command line was changed' }
        # The same GUID twice cannot be told apart: not chosen either.
        [IO.File]::WriteAllText($settings, $original.Replace('"list": []', "`"list`": [ { `"guid`": `"$debian`" }, { `"guid`": `"$debian`" } ]"))
        @(Get-SscProfileTargets (Read-SscRecord)).Count | Should -Be 0
    }
    It 'offers SSC installed in WSL without a Terminal profile, and adds one only with a yes (#94)' {
        Mock Get-WslRegistrationIds {
            [pscustomobject]@{ Name = 'Ubuntu'; Guid = '{00000000-0000-0000-0000-00000000000a}' }
            [pscustomobject]@{ Name = 'Plain'; Guid = '{00000000-0000-0000-0000-00000000000b}' }
        }
        Mock Test-WslSscZsh { $Name -eq 'Ubuntu' }
        $script:Distribution = ''
        Mock Read-YesNo { $false }
        Invoke-DefaultShell 'zsh'
        Should -Invoke Read-YesNo -Times 1 -Exactly -ParameterFilter { $Prompt -match 'Zsh in Ubuntu \[no SSC Terminal profile yet\]' }
        [IO.File]::ReadAllText($settings) | Should -BeExactly $original
        Test-Path $recordPath | Should -BeFalse
        Mock Read-YesNo { $true }
        Invoke-DefaultShell 'zsh'
        Should -Invoke Read-YesNo -ParameterFilter { $Prompt -match "SSC has no Windows Terminal profile for it\. Add 'SSC - Ubuntu'" }
        $saved = Read-SscRecord
        @($saved.profiles).Count | Should -Be 1
        @($saved.profiles)[0].target | Should -Be 'Ubuntu'
        @($saved.profiles)[0].registration | Should -Be '{00000000-0000-0000-0000-00000000000a}'
        [IO.File]::ReadAllText($settings) | Should -Match ([regex]::Escape($guid))
        Should -Invoke Test-WslSscZsh -ParameterFilter { $Name -eq 'Plain' }
        $LASTEXITCODE | Should -Be 0
    }
    It 'checks no WSL installation that already has SSC''s profile, and only the named one (#94)' {
        Mock Get-WslRegistrationIds {
            [pscustomobject]@{ Name = 'Debian'; Guid = '{00000000-0000-0000-0000-00000000000c}' }
            [pscustomobject]@{ Name = 'Ubuntu'; Guid = '{00000000-0000-0000-0000-00000000000a}' }
        }
        Mock Test-WslSscZsh { $true }
        $record = Read-SscRecord
        [void](Install-TerminalProfile 'Debian' $record)
        $script:Distribution = 'Debian'
        Mock Read-YesNo { $true }
        Invoke-DefaultShell 'zsh'
        Should -Invoke Test-WslSscZsh -Times 0 -Exactly
        $script:Distribution = ''
    }
    It 'ssc default-shell zsh names what new tabs open now, from any shell (#108)' -ForEach @(
        @{ Current = 'SSC - PowerShell 7' }, @{ Current = '' }) {
        Mock Get-WslRegistrationIds {
            [pscustomobject]@{ Name = 'Debian'; Guid = '{00000000-0000-0000-0000-00000000000c}' }
            [pscustomobject]@{ Name = 'Ubuntu'; Guid = '{00000000-0000-0000-0000-00000000000a}' }
        }
        Mock Test-WslSscZsh { $true }
        $record = Read-SscRecord
        [void](Install-TerminalProfile 'Debian' $record)
        [void](Install-TerminalProfile 'Ubuntu' $record)
        $script:Distribution = ''
        Mock Get-TerminalCurrentDefault { $Current }
        Mock Read-Host { '' }
        Invoke-DefaultShell 'zsh'
        $keep = if ($Current) { "  3) Keep the current default ($Current)" } else { '  3) Keep the current default' }
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { "$Object" -eq $keep }
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match '\(default\)' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'Nothing was changed.' }
    }
    It 'ssc default-shell zsh without SSC in WSL changes nothing' {
        $script:Distribution = ''
        $record = Read-SscRecord
        [void](Install-TerminalProfile 'PowerShell 7' $record 'pwsh.exe -NoLogo' 'powershell-7.json')
        Invoke-DefaultShell 'zsh'
        $LASTEXITCODE | Should -Be 1
        [IO.File]::ReadAllText($settings) | Should -BeExactly $original
        (Get-Content -Raw $recordPath | ConvertFrom-Json).terminal | Should -BeNullOrEmpty
    }
    It 'renames the copy of an old long profile name in settings.json, and only that (#109)' {
        $pwsh = Get-TerminalProfileGuid 'PowerShell 7'
        $other = '{2c4de342-38b7-51cf-b940-2309a097f518}'
        $list = "`r`n        { `"guid`": `"$pwsh`", `"hidden`": false, `"name`": `"Sexy Shell Config - PowerShell 7`", `"font`": { `"size`": 11 }, `"source`": `"Sexy Shell Config`" },`r`n" +
            "        { `"guid`": `"$other`", `"name`": `"Sexy Shell Config - Ubuntu`" },`r`n" +
            "        { `"guid`": `"$guid`", `"name`": `"My Ubuntu`" }`r`n    "
        $text = $original.Replace('"list": []', "`"list`": [$list]")
        [IO.File]::WriteAllText($settings, $text, (New-Object Text.UTF8Encoding $true))
        $record = Read-SscRecord
        [void](Install-TerminalProfile 'PowerShell 7' $record 'pwsh.exe -NoLogo' 'powershell-7.json')
        [void](Install-TerminalProfile 'Ubuntu' $record)
        # SSC's own copy gets the short name, with its other settings; another
        # GUID and a name the user chose stay as they were.
        [IO.File]::ReadAllText($settings) | Should -BeExactly $text.Replace('"name": "Sexy Shell Config - PowerShell 7"', '"name": "SSC - PowerShell 7"')
        [IO.File]::ReadAllBytes($settings)[0] | Should -Be 0xEF
        @(Get-ChildItem (Join-Path $stateFolder 'terminal') -Filter '*-name.json').Count | Should -Be 1
        # A second run has nothing to rename.
        [void](Install-TerminalProfile 'PowerShell 7' $record 'pwsh.exe -NoLogo' 'powershell-7.json')
        @(Get-ChildItem (Join-Path $stateFolder 'terminal') -Filter '*-name.json').Count | Should -Be 1
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match 'did not rename' }
    }
    It 'says how to rename by hand when the old name is there twice (#109)' {
        $pwsh = Get-TerminalProfileGuid 'PowerShell 7'
        $entry = "{ `"guid`": `"$pwsh`", `"name`": `"Sexy Shell Config - PowerShell 7`" }"
        $text = $original.Replace('"list": []', "`"list`": [ $entry, $entry ]")
        [IO.File]::WriteAllText($settings, $text)
        [void](Install-TerminalProfile 'PowerShell 7' (Read-SscRecord) 'pwsh.exe -NoLogo' 'powershell-7.json')
        [IO.File]::ReadAllText($settings) | Should -BeExactly $text
        Should -Invoke Write-Host -Times 1 -ParameterFilter { "$Object" -match "did not rename its old profile name\. In Windows Terminal: Settings, 'Sexy Shell Config - PowerShell 7', Name: SSC - PowerShell 7\." }
    }
    It 'asks with No as the default, and offers a choice for several distributions' {
        Mock Reset-TerminalInputMode { }
        Mock Read-YesNo { $Default }
        Read-TerminalDefaultChoice @('Ubuntu') | Should -BeExactly ''
        $script:replies = [Collections.Queue]::new(@('4', 'K', '2'))
        Mock Read-Host { $script:replies.Dequeue() }
        Read-TerminalDefaultChoice @('Ubuntu', 'Debian') | Should -BeExactly 'Debian'
        Should -Invoke Write-Host -Times 2 -ParameterFilter { "$Object" -eq '  Enter a number from 1 to 3 (Enter keeps the current default).' }
        Mock Read-Host { '' }
        Read-TerminalDefaultChoice @('Ubuntu', 'Debian') | Should -BeExactly ''
    }
    It 'numbers keeping the current default as the last choice, and Enter picks it (#108)' {
        Mock Reset-TerminalInputMode { }
        Mock Read-Host { '3' }
        Read-TerminalDefaultChoice @('Ubuntu', 'Debian') | Should -BeExactly ''
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq '  3) Keep the current default' }
        Should -Invoke Read-Host -ParameterFilter { "$Prompt" -eq 'Default profile [1-3, Enter for 3]' }
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match 'K\)' }
    }
    It 'names what new tabs open now in the keep choice, and has no PowerShell boilerplate (#108)' {
        Mock Reset-TerminalInputMode { }
        Mock Read-Host { '' }
        Read-TerminalDefaultChoice @('Ubuntu', 'PowerShell 7') @{} 'Windows PowerShell 5.1' | Should -BeExactly ''
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq '  2) SSC - PowerShell 7' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq '  3) Keep the current default (Windows PowerShell 5.1)' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'Which profile should new Windows Terminal windows and tabs open?' }
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match 'stays in the Terminal' }
        # What new tabs open now, from the settings (the GUID, not a label).
        Get-TerminalCurrentDefault | Should -BeExactly 'Windows PowerShell 5.1'
    }
    It 'names the current default by what it is, never 5.1 by guess (#108): <Case>' -ForEach @(
        @{ Case = 'renamed Windows PowerShell'; Default = '{61c54bbd-c2c6-5271-96e7-009a87ff44bf}'
            List = '{ "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}", "name": "Mine", "commandline": "%SystemRoot%\\System32\\WindowsPowerShell\\v1.0\\powershell.exe" }'; Expected = 'Mine, Windows PowerShell 5.1' }
        @{ Case = 'its GUID with another program'; Default = '{61c54bbd-c2c6-5271-96e7-009a87ff44bf}'
            List = '{ "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}", "name": "Windows PowerShell", "commandline": "cmd.exe /k" }'; Expected = 'Windows PowerShell' }
        @{ Case = 'Windows Terminal''s own PowerShell 7'; Default = '{574e775e-4f2a-5b96-ac1e-a2962a402336}'
            List = '{ "guid": "{574e775e-4f2a-5b96-ac1e-a2962a402336}", "name": "PowerShell", "source": "Windows.Terminal.PowershellCore" }'; Expected = "PowerShell 7, Windows Terminal's own without SSC" }
        @{ Case = 'Command Prompt'; Default = '{0caa0dad-35be-5f56-a8ff-afceeeaa6101}'; List = ''; Expected = 'Command Prompt' }
        @{ Case = 'a GUID no profile has'; Default = '{11111111-2222-3333-4444-555555555555}'; List = ''; Expected = 'a profile that does not work' }
    ) {
        $text = $original.Replace('{61c54bbd-c2c6-5271-96e7-009a87ff44bf}', $Default).Replace('"list": []', "`"list`": [ $List ]")
        [IO.File]::WriteAllText($settings, $text)
        Get-TerminalCurrentDefault | Should -BeExactly $Expected
    }
    It 'offers SSC''s PowerShell 7 profile, else Windows Terminal''s own single visible PowerShell 7 profile' {
        $record = Read-SscRecord
        [void](Install-TerminalProfile 'PowerShell 7' $record 'pwsh.exe -NoLogo' 'powershell-7.json')
        $choice = Get-TerminalPowerShellChoice $record @()
        $choice.Name | Should -Be 'PowerShell 7'
        $choice.Guid | Should -BeExactly (Get-TerminalProfileGuid 'PowerShell 7')
        $record.profiles = @()
        Get-TerminalPowerShellChoice $record @() | Should -BeNullOrEmpty
        $own = '{ "guid": "{574e775e-4f2a-5b96-ac1e-a2962a402336}", "hidden": false, "name": "PowerShell", "source": "Windows.Terminal.PowershellCore" }'
        [IO.File]::WriteAllText($settings, $original.Replace('"list": []', "`"list`": [ $own ]"))
        $choice = Get-TerminalPowerShellChoice $record @()
        $choice.Guid | Should -BeExactly '{574e775e-4f2a-5b96-ac1e-a2962a402336}'
        $choice.Label | Should -BeExactly "PowerShell (Windows Terminal's own, without SSC)"
        [IO.File]::WriteAllText($settings, $original.Replace('"list": []', "`"list`": [ $($own.Replace('"hidden": false', '"hidden": true')) ]"))
        Get-TerminalPowerShellChoice $record @() | Should -BeNullOrEmpty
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
        Remove-Item $fontRegistry -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -Path $fontRegistry -Force | Out-Null
        Mock Write-Host { }
        # An SSC font as Install-SscFonts leaves it: file, registry value, record entry.
        function New-SscFont($Record) {
            New-Item -ItemType Directory -Force (Get-FontFolder) | Out-Null
            $file = Join-Path (Get-FontFolder) 'MesloLGS NF Regular.ttf'
            Set-Content $file 'font'
            New-ItemProperty -LiteralPath $fontRegistry -Name 'MesloLGS NF Regular (TrueType)' -Value $file -PropertyType String | Out-Null
            $Record.fonts += @{ file = $file; name = 'MesloLGS NF Regular (TrueType)'; sha256 = (Get-Sha256 $file) }
            return $file
        }
        function Get-FontValue { (Get-ItemProperty -LiteralPath $fontRegistry -ErrorAction SilentlyContinue).'MesloLGS NF Regular (TrueType)' }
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
    It 'names the profile SSC - NAME and starts PowerShell 7 in the home folder' {
        $wsl = @((Get-TerminalFragment 'Ubuntu' | ConvertFrom-Json).profiles)[0]
        $wsl.name | Should -BeExactly 'SSC - Ubuntu'
        $pwsh = @((Get-TerminalFragment 'PowerShell 7' 'pwsh.exe -NoLogo' | ConvertFrom-Json).profiles)[0]
        $pwsh.name | Should -BeExactly 'SSC - PowerShell 7'
        $pwsh.commandline | Should -BeExactly 'pwsh.exe -NoLogo'
        $pwsh.startingDirectory | Should -BeExactly '%USERPROFILE%'
        # The GUID depends on NAME only, so the Terminal keeps the profile after the rename.
        $pwsh.guid | Should -BeExactly (Get-TerminalProfileGuid 'PowerShell 7')
    }
    It 'starts SSC''s Zsh, also where the login shell is another one' {
        (Get-TerminalFragment 'Ubuntu' | ConvertFrom-Json).profiles[0].commandline | Should -BeExactly 'wsl.exe --distribution Ubuntu --cd ~ --exec /usr/bin/zsh -l'
    }
    It 'removes only what the record lists, and keeps the files of others' {
        $record = @{ fonts = @(); profiles = @() }
        $path = Install-TerminalProfile 'Ubuntu' $record
        $other = Join-Path (Get-TerminalFolder) 'mine.json'
        Set-Content $other '{}'
        $font = New-SscFont $record
        Save-SscRecord $record
        Restore-WindowsSetup
        Test-Path $path | Should -BeFalse
        Test-Path $font | Should -BeFalse
        Get-FontValue | Should -BeNullOrEmpty
        Test-Path $other | Should -BeTrue
        Test-Path $recordPath | Should -BeFalse
        $LASTEXITCODE | Should -Be 0
    }
    It 'changes nothing in a dry run, a pending continuation included' {
        $record = @{ fonts = @(); profiles = @() }
        $path = Install-TerminalProfile 'Debian' $record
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

Describe 'Explorer Run with PowerShell 7 for .ps1 files (#94, simulated registry)' {
    BeforeEach {
        $script:savedAppData = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory $env:LOCALAPPDATA | Out-Null
        $script:stateFolder = Join-Path $env:LOCALAPPDATA 'Sexy Shell Config'
        $script:recordPath = Join-Path $stateFolder 'windows.json'
        $script:explorerKey = 'Software\SSC-Pester\Explorer\SscRunPwsh'
        $script:DryRun = $false
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree('Software\SSC-Pester\Explorer', $false)
        $script:pwshPath = 'C:\Program Files\PowerShell\7\pwsh.exe'
        Mock Write-Host { }
        function Get-Command7 { (Get-SscExplorerState).Command }
    }
    AfterEach { $env:LOCALAPPDATA = $script:savedAppData }

    It 'runs the script with -File and keeps the window open, without -Command or a policy change' {
        $record = Read-SscRecord
        Set-SscExplorerVerb $record $pwshPath | Should -BeExactly ''
        Get-Command7 | Should -BeExactly '"C:\Program Files\PowerShell\7\pwsh.exe" -NoLogo -NoExit -File "%1"'
        Get-Command7 | Should -Not -Match '(?i)-Command|-ExecutionPolicy|Bypass|-EncodedCommand'
        $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($explorerKey)
        $key.GetValue('MUIVerb') | Should -BeExactly 'Run with PowerShell 7'
        $key.Dispose()
        (Read-SscRecord).explorer.command | Should -BeExactly (Get-Command7)
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match '^Explorer: right-click a \.ps1 file, Run with PowerShell 7' -and $ForegroundColor -eq 'Green' }
    }
    It 'uses the Store app execution alias, never the versioned package folder' {
        $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\pwsh.exe'
        New-Item -ItemType Directory -Force (Split-Path $alias) | Out-Null
        Set-Content $alias ''
        Get-SscExplorerLauncher 'C:\Program Files\WindowsApps\Microsoft.PowerShell_7.7.1.0_x64__8wekyb3d8bbwe\pwsh.exe' | Should -BeExactly $alias
        Remove-Item $alias
        Get-SscExplorerLauncher 'C:\Program Files\WindowsApps\Microsoft.PowerShell_7.7.1.0_x64__8wekyb3d8bbwe\pwsh.exe' | Should -BeExactly ''
        Get-SscExplorerLauncher $pwshPath | Should -BeExactly $pwshPath
    }
    It 'leaves an action that SSC did not write, and one changed since' {
        $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey("$explorerKey\command")
        $key.SetValue('', 'notepad.exe "%1"'); $key.Dispose()
        $record = Read-SscRecord
        Set-SscExplorerVerb $record $pwshPath | Should -Match 'SSC did not write'
        Get-Command7 | Should -BeExactly 'notepad.exe "%1"'
        $record.explorer | Should -BeNullOrEmpty
        # Changed after SSC wrote it: restore leaves it too.
        $record.explorer = @{ command = '"x" -File "%1"' }
        Save-SscRecord $record
        Restore-WindowsSetup 'powershell'
        Get-Command7 | Should -BeExactly 'notepad.exe "%1"'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match "^Left: Explorer's Run with PowerShell 7 action" }
    }
    It 'is removed by -Restore and -Restore -PowerShell, kept by default-shell restore (<Scope>)' -ForEach @(
        @{ Scope = 'all'; Gone = $true }, @{ Scope = 'powershell'; Gone = $true }, @{ Scope = 'terminal'; Gone = $false }) {
        $record = Read-SscRecord
        [void](Set-SscExplorerVerb $record $pwshPath)
        [IO.File]::WriteAllText((Join-Path $stateFolder 'explorer-noexit-off'), '')
        Restore-WindowsSetup $Scope
        (Get-SscExplorerState).Present | Should -Be (-not $Gone)
        Test-Path (Join-Path $stateFolder 'explorer-noexit-off') | Should -Be (-not $Gone)
        if (-not $Gone) { (Read-SscRecord).explorer.command | Should -BeExactly (Get-Command7) }
    }
    It 'ssc explorer off removes it and stays off for later setups; on and noexit off bring it back without -NoExit' {
        Mock Find-SscTool { [pscustomobject]@{ Path = $script:pwshPath } }
        Mock Get-SscPackageList { @(@{ Id = 'Microsoft.PowerShell' }) }
        Invoke-SscExplorer 'on'
        (Get-SscExplorerState).Present | Should -BeTrue
        Invoke-SscExplorer 'off'
        (Get-SscExplorerState).Present | Should -BeFalse
        (Read-SscRecord).explorer | Should -BeNullOrEmpty
        # The setup respects the opt-out.
        $record = Read-SscRecord
        Set-SscExplorerVerb $record $pwshPath | Should -BeExactly ''
        (Get-SscExplorerState).Present | Should -BeFalse
        Invoke-SscExplorer 'noexit-off'
        (Get-SscExplorerState).Present | Should -BeFalse
        Invoke-SscExplorer 'on'
        Get-Command7 | Should -BeExactly '"C:\Program Files\PowerShell\7\pwsh.exe" -NoLogo -File "%1"'
        Invoke-SscExplorer 'noexit-on'
        Get-Command7 | Should -Match ' -NoExit -File "%1"$'
        Invoke-SscExplorer 'show'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'Run with PowerShell 7 in Explorer is on, and the window stays open after the script.' }
        $LASTEXITCODE | Should -Be 0
    }
}

Describe 'VS Code terminal font, ssc vscode (#109, simulated folders)' {
    BeforeEach {
        $script:savedLocal = $env:LOCALAPPDATA
        $script:savedRoaming = $env:APPDATA
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $env:LOCALAPPDATA = Join-Path $root 'Local'
        $env:APPDATA = Join-Path $root 'Roaming'
        New-Item -ItemType Directory $env:LOCALAPPDATA | Out-Null
        $script:stateFolder = Join-Path $env:LOCALAPPDATA 'Sexy Shell Config'
        $script:recordPath = Join-Path $stateFolder 'windows.json'
        $script:vsCodeKey = '"terminal.integrated.fontFamily"'
        $script:vsCodeValue = '"MesloLGS NF"'
        $script:DryRun = $false
        $script:settings = Join-Path $env:APPDATA 'Code\User\settings.json'
        Mock Write-Host { }
        Mock Test-FontsPresent { $true }
        function Set-Settings([string]$Text, [switch]$Bom) {
            New-Item -ItemType Directory -Force (Split-Path -Parent $script:settings) | Out-Null
            $encoding = New-Object Text.UTF8Encoding $Bom.IsPresent
            [IO.File]::WriteAllBytes($script:settings, [byte[]](@($encoding.GetPreamble()) + @($encoding.GetBytes($Text))))
        }
        function Get-Settings { [IO.File]::ReadAllText($script:settings) }
    }
    AfterEach { $env:LOCALAPPDATA = $script:savedLocal; $env:APPDATA = $script:savedRoaming }

    It 'adds one line to settings with comments and a trailing comma, and off gives back the exact bytes' {
        Set-Settings "{`r`n    // mine`r`n    `"editor.fontSize`": 14,`r`n    `"a`": [1, {`"b`": `"}`"}],`r`n}`r`n" -Bom
        $before = [IO.File]::ReadAllBytes($settings)
        Invoke-SscVsCode 'on'
        $LASTEXITCODE | Should -Be 0
        $after = [IO.File]::ReadAllBytes($settings)
        $after[0..2] | Should -Be @(0xEF, 0xBB, 0xBF)
        Get-Settings | Should -BeExactly "{`r`n    `"terminal.integrated.fontFamily`": `"MesloLGS NF`",`r`n    // mine`r`n    `"editor.fontSize`": 14,`r`n    `"a`": [1, {`"b`": `"}`"}],`r`n}`r`n"
        (Read-SscRecord).vscode.value | Should -BeExactly '"MesloLGS NF"'
        Invoke-SscVsCode 'show'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'uses MesloLGS NF, set by SSC' }
        Invoke-SscVsCode 'off'
        [IO.File]::ReadAllBytes($settings) | Should -Be $before
        (Read-SscRecord).vscode | Should -BeNullOrEmpty
    }
    It 'removes only its line when the file changed since, and leaves a font changed since' {
        Set-Settings "{`n    `"x`": true`n}`n"
        Invoke-SscVsCode 'on'
        Set-Settings ((Get-Settings) -replace '"x": true', '"x": false, "y": 1')
        Invoke-SscVsCode 'off'
        Get-Settings | Should -BeExactly "{`n    `"x`": false, `"y`": 1`n}`n"
        Invoke-SscVsCode 'on'
        Set-Settings ((Get-Settings) -replace 'MesloLGS NF', 'Consolas')
        Invoke-SscVsCode 'off'
        Get-Settings | Should -Match '"Consolas"'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match "^Left: VS Code's terminal font changed after SSC set it" }
        (Read-SscRecord).vscode | Should -BeNullOrEmpty
    }
    It 'keeps a font of your own (<Font>) and changes nothing' -ForEach @(
        @{ Font = 'Consolas'; Code = 1; Text = 'your own choice' }
        @{ Font = 'FiraCode Nerd Font, monospace'; Code = 0; Text = 'a Nerd Font already' }
        @{ Font = 'Hack NFM'; Code = 0; Text = 'a Nerd Font already' }
    ) {
        Set-Settings "{ `"terminal.integrated.fontFamily`": `"$Font`" }"
        $before = Get-Settings
        Invoke-SscVsCode 'on'
        $LASTEXITCODE | Should -Be $Code
        Get-Settings | Should -BeExactly $before
        (Read-SscRecord).vscode | Should -BeNullOrEmpty
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match $Text }
    }
    It 'changes nothing in a file it cannot read safely: <Case>' -ForEach @(
        @{ Case = 'the key twice'; Text = '{"terminal.integrated.fontFamily": "a", "terminal.integrated.fontFamily": "b"}' }
        @{ Case = 'not a string'; Text = '{"terminal.integrated.fontFamily": 1}' }
        @{ Case = 'an open comment'; Text = '{ /* x' }
        @{ Case = 'not an object'; Text = '[]' }
        @{ Case = 'a missing comma'; Text = '{"a": 1 "b": 2}' }
    ) {
        Set-Settings $Text
        Invoke-SscVsCode 'on'
        $LASTEXITCODE | Should -Be 1
        Get-Settings | Should -BeExactly $Text
        (Read-SscRecord).vscode | Should -BeNullOrEmpty
    }
    It 'creates settings.json when VS Code has none yet, and off removes it again' {
        New-Item -ItemType Directory -Force (Split-Path -Parent $settings) | Out-Null
        Invoke-SscVsCode 'on'
        Get-Settings | Should -BeExactly "{`n    `"terminal.integrated.fontFamily`": `"MesloLGS NF`"`n}`n"
        Invoke-SscVsCode 'off'
        Test-Path -LiteralPath $settings | Should -BeFalse
    }
    It 'goes with a full -Restore; -Restore -PowerShell keeps it' {
        Mock Invoke-SscRemovalOffer { }
        Mock Get-SscPackageNotes { @() }
        Set-Settings '{"x": 1}'
        Invoke-SscVsCode 'on'
        Restore-WindowsSetup 'powershell'
        Get-Settings | Should -Match 'MesloLGS NF'
        (Read-SscRecord).vscode.value | Should -BeExactly '"MesloLGS NF"'
        Restore-WindowsSetup 'all'
        Get-Settings | Should -BeExactly '{"x": 1}'
    }
    It 'says nothing is to be done without VS Code, and asks for the fonts first' {
        Invoke-SscVsCode 'show'
        $LASTEXITCODE | Should -Be 0
        Invoke-SscVsCode 'on'
        $LASTEXITCODE | Should -Be 1
        Test-Path -LiteralPath (Split-Path -Parent $settings) | Should -BeFalse
        Mock Test-FontsPresent { $false }
        Set-Settings '{}'
        Invoke-SscVsCode 'on'
        $LASTEXITCODE | Should -Be 1
        Get-Settings | Should -BeExactly '{}'
    }
}

Describe 'Scoped restore removes SSC''s Windows Terminal profiles (#107, simulated folders)' {
    BeforeEach {
        $script:savedAppData = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory $env:LOCALAPPDATA | Out-Null
        $script:stateFolder = Join-Path $env:LOCALAPPDATA 'Sexy Shell Config'
        $script:recordPath = Join-Path $stateFolder 'windows.json'
        $script:DryRun = $false
        Remove-Item $fontRegistry -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -Path $fontRegistry -Force | Out-Null
        Mock Write-Host { }
        Mock Get-WslRegistrationIds { }
        $script:settings = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\settings.json'
        New-Item -ItemType Directory -Force (Split-Path $settings) | Out-Null
        $script:debian = Get-TerminalProfileGuid 'Debian'
        $script:ubuntu = Get-TerminalProfileGuid 'Ubuntu'
        $script:pwshGuid = Get-TerminalProfileGuid 'PowerShell 7'
        # Windows Terminal's own copies, as it writes them when it first shows a fragment profile.
        $script:original = @"
// comment stays
{
    "defaultProfile": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}",
    "profiles": {
        "defaults": {},
        "list": [
            { "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}", "name": "Windows PowerShell", "hidden": false },
            { "guid": "$debian", "hidden": false, "name": "SSC - Debian", "source": "Sexy Shell Config" },
            { "guid": "$ubuntu", "hidden": false, "name": "SSC - Ubuntu", "source": "Sexy Shell Config" },
            { "guid": "$pwshGuid", "hidden": false, "name": "SSC - PowerShell 7", "source": "Sexy Shell Config" }
        ]
    }
}
"@
        [IO.File]::WriteAllText($settings, $original)
        $script:record = @{ fonts = @(); profiles = @() }
        $script:debianFile = Install-TerminalProfile 'Debian' $record
        $script:ubuntuFile = Install-TerminalProfile 'Ubuntu' $record
        $script:pwshFile = Install-TerminalProfile 'PowerShell 7' $record 'pwsh.exe -NoLogo' 'powershell-7.json'
    }
    AfterEach { $env:LOCALAPPDATA = $script:savedAppData }

    It '-Restore -Distribution removes only that distribution''s fragment and Terminal entry' {
        Restore-WindowsSetup 'wsl' 'Debian'
        Test-Path $debianFile | Should -BeFalse
        Test-Path $ubuntuFile | Should -BeTrue
        Test-Path $pwshFile | Should -BeTrue
        $now = [IO.File]::ReadAllText($settings)
        $now | Should -Not -Match ([regex]::Escape($debian))
        $now | Should -Match ([regex]::Escape($ubuntu))
        $now | Should -Match 'comment stays'
        { $now -replace '(?m)^//.*$', '' | ConvertFrom-Json } | Should -Not -Throw
        $saved = Get-Content -Raw $recordPath | ConvertFrom-Json
        @($saved.profiles).Count | Should -Be 2
        $LASTEXITCODE | Should -Be 0
        # Again: nothing left to do, nothing else changes.
        Restore-WindowsSetup 'wsl' 'Debian'
        [IO.File]::ReadAllText($settings) | Should -BeExactly $now
    }
    It 'removes the last entry of the list without leaving a trailing comma' {
        Restore-WindowsSetup 'powershell'
        Test-Path $pwshFile | Should -BeFalse
        $now = [IO.File]::ReadAllText($settings)
        $now | Should -Not -Match ([regex]::Escape($pwshGuid))
        { $now -replace '(?m)^//.*$', '' | ConvertFrom-Json } | Should -Not -Throw
        Test-Path $debianFile | Should -BeTrue
    }
    It 'full restore removes every SSC entry and keeps the native ones' {
        Restore-WindowsSetup
        $now = [IO.File]::ReadAllText($settings)
        foreach ($guid in $debian, $ubuntu, $pwshGuid) { $now | Should -Not -Match ([regex]::Escape($guid)) }
        $now | Should -Match 'Windows PowerShell'
        { $now -replace '(?m)^//.*$', '' | ConvertFrom-Json } | Should -Not -Throw
    }
    It 'keeps an entry the user renamed or changed, and says how to remove it' {
        $mine = $original -replace '"name": "SSC - Debian"', '"name": "My Debian"'
        [IO.File]::WriteAllText($settings, $mine)
        Restore-WindowsSetup 'wsl' 'Debian'
        Test-Path $debianFile | Should -BeFalse
        [IO.File]::ReadAllText($settings) | Should -BeExactly $mine
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'has your own changes' }
    }
    It 'removes the entry left by an earlier restore that removed only the fragment' {
        Remove-Item $debianFile
        Restore-WindowsSetup 'wsl' 'Debian'
        [IO.File]::ReadAllText($settings) | Should -Not -Match ([regex]::Escape($debian))
    }
    It 'never leaves the default pointing at a removed profile' {
        $default = $original -replace '"defaultProfile": "\{61c54bbd-c2c6-5271-96e7-009a87ff44bf\}"', "`"defaultProfile`": `"$debian`""
        [IO.File]::WriteAllText($settings, $default)
        Restore-WindowsSetup 'wsl' 'Debian'
        Test-Path $debianFile | Should -BeTrue
        [IO.File]::ReadAllText($settings) | Should -BeExactly $default
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match "New Windows Terminal tabs open 'SSC - Debian', so SSC keeps it" }
        $LASTEXITCODE | Should -Be 1
    }
    It 'sets the default back first when SSC made that profile the default' {
        [void](Set-TerminalDefaultProfile $record 'Debian' $debian)
        Restore-WindowsSetup 'wsl' 'Debian'
        Test-Path $debianFile | Should -BeFalse
        $now = [IO.File]::ReadAllText($settings)
        $now | Should -Match '"defaultProfile": "\{61c54bbd-c2c6-5271-96e7-009a87ff44bf\}"'
        $now | Should -Not -Match ([regex]::Escape($debian))
    }
    It 'keeps the default SSC set for another distribution' {
        [void](Set-TerminalDefaultProfile $record 'Ubuntu' $ubuntu)
        Restore-WindowsSetup 'wsl' 'Debian'
        [IO.File]::ReadAllText($settings) | Should -Match ('"defaultProfile": "' + [regex]::Escape($ubuntu) + '"')
        (Get-Content -Raw $recordPath | ConvertFrom-Json).terminal.value | Should -BeExactly "`"$ubuntu`""
    }
    It 'changes nothing in a dry run' {
        $script:DryRun = $true
        Restore-WindowsSetup 'wsl' 'Debian'
        Test-Path $debianFile | Should -BeTrue
        [IO.File]::ReadAllText($settings) | Should -BeExactly $original
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match "Would remove Windows Terminal's entry for 'SSC - Debian'" }
    }
    It 'removes a zsh-distribution preference only when it names this distribution' {
        $preference = Join-Path $stateFolder 'zsh-distribution'
        [IO.File]::WriteAllText($preference, "Ubuntu`n")
        Restore-WindowsSetup 'wsl' 'Debian'
        Test-Path $preference | Should -BeTrue
        Restore-WindowsSetup 'wsl' 'Ubuntu'
        Test-Path $preference | Should -BeFalse
    }
}

Describe 'Windows Terminal''s own WSL profile instead of a duplicate (#109, #93, simulated folders)' {
    BeforeEach {
        $script:savedAppData = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory $env:LOCALAPPDATA | Out-Null
        $script:stateFolder = Join-Path $env:LOCALAPPDATA 'Sexy Shell Config'
        $script:recordPath = Join-Path $stateFolder 'windows.json'
        $script:DryRun = $false
        Mock Write-Host { }
        $script:regId = '{0f0f0f0f-1111-2222-3333-444455556666}'
        Mock Get-WslRegistrationIds { [pscustomobject]@{ Guid = $script:regId; Name = 'Ubuntu' } }
        Mock Get-WslRegistration { [pscustomobject]@{ PSChildName = $script:regId; DistributionName = 'Ubuntu' } }
        $script:settings = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\settings.json'
        New-Item -ItemType Directory -Force (Split-Path $settings) | Out-Null
        $script:native = '{2c4de342-38b7-51cf-b940-2309a097f518}'
        $script:ssc = Get-TerminalProfileGuid 'Ubuntu'
        $script:writeSettings = { param($Default = '{61c54bbd-c2c6-5271-96e7-009a87ff44bf}', $NativeEntry = "{ `"guid`": `"$native`", `"hidden`": false, `"name`": `"Ubuntu`", `"source`": `"Windows.Terminal.Wsl`" }", $Extra = '')
            $script:original = @"
{
    "defaultProfile": "$Default",$Extra
    "profiles": {
        "list": [
            { "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}", "name": "Windows PowerShell", "hidden": false },
            $NativeEntry,
            { "guid": "$ssc", "hidden": false, "name": "SSC - Ubuntu", "source": "Sexy Shell Config" }
        ]
    }
}
"@
            [IO.File]::WriteAllText($settings, $script:original)
        }
        & $writeSettings
        $script:record = @{ fonts = @(); profiles = @() }
    }
    AfterEach { $env:LOCALAPPDATA = $script:savedAppData }

    It 'knows the GUID Windows Terminal''s WSL generator gives a distribution' {
        Get-WslGeneratorGuid 'Ubuntu' | Should -BeExactly '{2c4de342-38b7-51cf-b940-2309a097f518}'
        Get-WslGeneratorGuid 'Debian' | Should -BeExactly '{58ad8b0c-3ef8-5f4d-bc6f-13e4c00f2530}'
    }
    It 'finds the generated profile, and says when it cannot be used (<Case>)' -ForEach @(
        @{ Case = 'usable'; Entry = ''; Extra = ''; Problem = '' }
        @{ Case = 'hidden'; Entry = '{ "guid": "{2c4de342-38b7-51cf-b940-2309a097f518}", "hidden": true, "name": "Ubuntu", "source": "Windows.Terminal.Wsl" }'; Extra = ''; Problem = 'it is hidden in Windows Terminal' }
        @{ Case = 'changed command line'; Entry = '{ "guid": "{2c4de342-38b7-51cf-b940-2309a097f518}", "commandline": "wsl.exe -d Ubuntu -- bash", "name": "Ubuntu" }'; Extra = ''; Problem = 'its command line was changed in Windows Terminal''s settings' }
        @{ Case = 'source turned off'; Entry = ''; Extra = "`n    `"disabledProfileSources`": [ `"Windows.Terminal.Wsl`" ],"; Problem = 'Windows Terminal''s WSL profiles are turned off in its settings' }
    ) {
        if ($Entry) { & $writeSettings -NativeEntry $Entry -Extra $Extra } else { & $writeSettings -Extra $Extra }
        $found = Get-WslNativeProfile 'Ubuntu'
        $found.Guid | Should -BeExactly $native
        $found.Label | Should -BeExactly 'Ubuntu'
        $found.Source | Should -Be 'generator'
        $found.Problem | Should -BeExactly $Problem
        # Not yet shown by the Terminal (it adds it when it starts): usable.
        [IO.File]::WriteAllText($settings, '{ "defaultProfile": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}", "profiles": { "list": [] } }')
        (Get-WslNativeProfile 'Ubuntu').Problem | Should -BeExactly ''
        Mock Get-WslRegistration { $null }
        Get-WslNativeProfile 'Ubuntu' | Should -BeNullOrEmpty
    }
    It 'finds the profile WSL wrote for a modern distribution by its registration, with the name the Terminal shows' {
        $fragment = Join-Path $TestDrive 'wsl-fragment.json'
        $script:wslFragment = $fragment
        # As WSL 2.x writes it: an entry that hides the generator's profile, then its own.
        Set-Content -LiteralPath $fragment -Value (ConvertTo-Json -Depth 4 @{ profiles = @(
                    @{ hidden = $true; updates = '{2c4de342-38b7-51cf-b940-2309a097f518}' },
                    @{ guid = '{abcdefab-1111-2222-3333-444455556666}'; name = 'Ubuntu 24.04 LTS'; commandline = "C:\Windows\system32\wsl.exe --distribution-id $regId" }) })
        Mock Get-WslRegistration { [pscustomobject]@{ PSChildName = $script:regId; TerminalProfilePath = $script:wslFragment } }
        $found = Get-WslNativeProfile 'Ubuntu'
        $found.Guid | Should -BeExactly '{abcdefab-1111-2222-3333-444455556666}'
        $found.Label | Should -BeExactly 'Ubuntu 24.04 LTS'
        $found.Source | Should -Be 'fragment'
        $found.Problem | Should -BeExactly ''
        # Another registration's profile, or one without a GUID: not guessed.
        Set-Content -LiteralPath $fragment -Value (ConvertTo-Json -Depth 4 @{ profiles = @(@{ name = 'Ubuntu'; commandline = "wsl.exe --distribution-id $regId" }) })
        (Get-WslNativeProfile 'Ubuntu').Problem | Should -Match 'cannot tell which'
        Set-Content -LiteralPath $fragment -Value (ConvertTo-Json -Depth 4 @{ profiles = @(@{ guid = '{abcdefab-1111-2222-3333-444455556666}'; commandline = 'wsl.exe --distribution-id {99999999-1111-2222-3333-444455556666}' }) })
        (Get-WslNativeProfile 'Ubuntu').Problem | Should -Match 'cannot tell which'
    }
    It 'uses the native profile only when it opens Zsh as the login shell' {
        Mock Invoke-WslText { @{ Code = 0; Lines = @('/bin/bash') } }
        $reuse = Get-WslTerminalReuse 'wsl.exe' 'Ubuntu'
        $reuse.Native | Should -BeNullOrEmpty
        $reuse.Why | Should -BeExactly "Windows Terminal's own 'Ubuntu' profile opens your login shell (Bash), not Zsh."
        Mock Invoke-WslText { @{ Code = 0; Lines = @('/usr/bin/zsh') } }
        (Get-WslTerminalReuse 'wsl.exe' 'Ubuntu').Native.Guid | Should -BeExactly $native
        & $writeSettings -NativeEntry "{ `"guid`": `"$native`", `"hidden`": true, `"name`": `"Ubuntu`" }"
        $reuse = Get-WslTerminalReuse 'wsl.exe' 'Ubuntu'
        $reuse.Native | Should -BeNullOrEmpty
        $reuse.Why | Should -Match 'hidden'
    }
    It 'adds only SSC''s font to the native profile, removes SSC''s duplicate and moves the default SSC set' {
        $old = Install-TerminalProfile 'Ubuntu' $record
        [void](Set-TerminalDefaultProfile $record 'Ubuntu' $ssc)
        $found = Get-WslNativeProfile 'Ubuntu'
        $result = Install-TerminalNativeProfile 'Ubuntu' $record $found
        $result.Path | Should -Not -BeNullOrEmpty
        $item = @((Get-Content -Raw $result.Path | ConvertFrom-Json).profiles)[0]
        $item.updates | Should -BeExactly $native
        $item.font.face | Should -Be 'MesloLGS NF'
        @($item.PSObject.Properties.Name | Sort-Object) | Should -Be @('font', 'updates')
        Test-Path $old | Should -BeFalse
        $now = [IO.File]::ReadAllText($settings)
        $now | Should -Not -Match ([regex]::Escape($ssc))
        $now | Should -Match ('"defaultProfile": "' + [regex]::Escape($native) + '"')
        $now | Should -Match '"name": "Ubuntu", "source": "Windows.Terminal.Wsl"'
        $saved = Get-Content -Raw $recordPath | ConvertFrom-Json
        @($saved.profiles).Count | Should -Be 1
        $saved.profiles[0].kind | Should -Be 'wsl-native'
        $saved.profiles[0].guid | Should -BeExactly $native
        $saved.profiles[0].registration | Should -BeExactly $regId
        $saved.terminal.previous | Should -BeExactly '"{61c54bbd-c2c6-5271-96e7-009a87ff44bf}"'
        $result.Notes | Should -Contain "Removed SSC's duplicate profile 'SSC - Ubuntu'."
        # The default-shell targets name the Terminal's own profile.
        $target = @(Get-SscProfileTargets $record)
        $target.Count | Should -Be 1
        $target[0].Label | Should -BeExactly 'Ubuntu'
        $target[0].Guid | Should -BeExactly $native
        $target[0].Kind | Should -Be 'wsl-native'
        # Again: the same file, nothing else changes.
        $again = Install-TerminalNativeProfile 'Ubuntu' $record $found
        $again.Path | Should -BeExactly $result.Path
        [IO.File]::ReadAllText($settings) | Should -BeExactly $now
    }
    It 'keeps SSC''s profile while it is the default the user chose, or has the user''s changes' {
        & $writeSettings -Default $ssc
        $old = Install-TerminalProfile 'Ubuntu' $record
        $result = Install-TerminalNativeProfile 'Ubuntu' $record (Get-WslNativeProfile 'Ubuntu')
        Test-Path $old | Should -BeTrue
        [IO.File]::ReadAllText($settings) | Should -BeExactly $original
        $result.Notes | Should -Contain "SSC keeps its profile 'SSC - Ubuntu': new Windows Terminal tabs open it, as you chose."
        & $writeSettings
        Add-Content -LiteralPath $old -Value ' '
        $result = Install-TerminalNativeProfile 'Ubuntu' $record (Get-WslNativeProfile 'Ubuntu')
        Test-Path $old | Should -BeTrue
        $result.Notes | Should -Contain "SSC keeps its profile 'SSC - Ubuntu': it has your changes."
    }
    It 'leaves a file it did not write' {
        $path = Join-Path (Get-TerminalFolder) ('native-' + $ssc.Trim('{', '}') + '.json')
        New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
        Set-Content -LiteralPath $path -Value 'mine'
        (Install-TerminalNativeProfile 'Ubuntu' $record (Get-WslNativeProfile 'Ubuntu')).Path | Should -BeNullOrEmpty
        Get-Content -Raw $path | Should -Match 'mine'
    }
    It 'restore removes only SSC''s font fragment, never the Terminal''s own profile, and sets SSC''s default back' {
        $result = Install-TerminalNativeProfile 'Ubuntu' $record (Get-WslNativeProfile 'Ubuntu')
        [void](Set-TerminalDefaultProfile $record 'Ubuntu' $native 'Ubuntu')
        Restore-WindowsSetup 'wsl' 'Ubuntu'
        Test-Path $result.Path | Should -BeFalse
        $now = [IO.File]::ReadAllText($settings)
        $now | Should -Match '"name": "Ubuntu", "source": "Windows.Terminal.Wsl"'
        $now | Should -Match '"defaultProfile": "\{61c54bbd-c2c6-5271-96e7-009a87ff44bf\}"'
        @((Get-Content -Raw $recordPath | ConvertFrom-Json).profiles | Where-Object { $_ }).Count | Should -Be 0
        $LASTEXITCODE | Should -Be 0
    }
    It 'removes its font fragment when SSC adds its own profile for the distribution instead' {
        $result = Install-TerminalNativeProfile 'Ubuntu' $record (Get-WslNativeProfile 'Ubuntu')
        Remove-TerminalNativeFragment 'Ubuntu' $record
        Test-Path $result.Path | Should -BeFalse
        @((Get-Content -Raw $recordPath | ConvertFrom-Json).profiles | Where-Object { $_ }).Count | Should -Be 0
    }
    It 'restore removes the font fragment also while new tabs open the native profile the user chose' {
        $result = Install-TerminalNativeProfile 'Ubuntu' $record (Get-WslNativeProfile 'Ubuntu')
        & $writeSettings -Default $native
        Restore-WindowsSetup 'wsl' 'Ubuntu'
        Test-Path $result.Path | Should -BeFalse
        [IO.File]::ReadAllText($settings) | Should -BeExactly $original
    }
}

Describe 'Restoring the default never opens Command Prompt under another name (#107, #94 P0, simulated folders)' {
    BeforeEach {
        $script:savedAppData = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory $env:LOCALAPPDATA | Out-Null
        $script:stateFolder = Join-Path $env:LOCALAPPDATA 'Sexy Shell Config'
        $script:recordPath = Join-Path $stateFolder 'windows.json'
        $script:DryRun = $false
        Mock Write-Host { }
        Mock Reset-TerminalInputMode { }
        $script:regId = '{0f0f0f0f-1111-2222-3333-444455556666}'
        Mock Get-WslRegistrationIds { [pscustomobject]@{ Guid = $script:regId; Name = 'Ubuntu' } }
        Mock Get-WslRegistration { [pscustomobject]@{ PSChildName = $script:regId; DistributionName = 'Ubuntu' } }
        $script:settings = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\settings.json'
        New-Item -ItemType Directory -Force (Split-Path $settings) | Out-Null
        # The physical report: the default from before SSC was a WSL profile
        # whose distribution is gone; Terminal keeps its entry, named Ubuntu.
        $script:stale = '{b54598cd-9ac8-5817-82bd-0d295be9e38f}'
        $script:native = '{2c4de342-38b7-51cf-b940-2309a097f518}'
        $script:ssc = Get-TerminalProfileGuid 'Ubuntu'
        $script:writeSettings = { param($Default, $Stale = "{ `"guid`": `"$stale`", `"hidden`": false, `"name`": `"Ubuntu`", `"source`": `"Microsoft.WSL`" }")
            [IO.File]::WriteAllText($settings, @"
{
    "defaultProfile": "$Default",
    "profiles": {
        "list": [
            { "guid": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}", "name": "Windows PowerShell", "commandline": "%SystemRoot%\\System32\\WindowsPowerShell\\v1.0\\powershell.exe", "hidden": false },
            $Stale,
            { "guid": "$native", "hidden": false, "name": "Ubuntu", "source": "Windows.Terminal.Wsl" }
        ]
    }
}
"@)
        }
        $script:record = @{ fonts = @(); profiles = @() }
        [void](Install-TerminalProfile 'Ubuntu' $record)
    }
    AfterEach { $env:LOCALAPPDATA = $script:savedAppData }

    It 'tells a leftover WSL entry from a working profile (<Case>)' -ForEach @(
        @{ Case = 'distribution gone'; Guid = '{b54598cd-9ac8-5817-82bd-0d295be9e38f}'; Ok = $false; Name = 'Ubuntu'; Why = 'its WSL distribution is no longer registered' }
        @{ Case = 'registered distribution'; Guid = '{2c4de342-38b7-51cf-b940-2309a097f518}'; Ok = $true; Name = 'Ubuntu'; Why = '' }
        @{ Case = 'a command line'; Guid = '{61c54bbd-c2c6-5271-96e7-009a87ff44bf}'; Ok = $true; Name = 'Windows PowerShell'; Why = '' }
        @{ Case = 'unknown GUID'; Guid = '{12345678-1111-2222-3333-444455556666}'; Ok = $false; Name = ''; Why = 'no profile with it' }
        @{ Case = 'SSC''s profile, still there'; Guid = 'SSC'; Ok = $true; Name = ''; Why = '' }
    ) {
        & $writeSettings -Default $native
        $value = if ($Guid -eq 'SSC') { $ssc } else { $Guid }
        $check = Resolve-TerminalProfile ('"' + $value + '"')
        $check.Ok | Should -Be $Ok
        if ($Name) { $check.Name | Should -BeExactly $Name }
        if ($Why) { $check.Why | Should -Match ([regex]::Escape($Why)) }
    }
    It 'a profile entry without a command line or source opens Command Prompt: not OK' {
        & $writeSettings -Default $native -Stale "{ `"guid`": `"$stale`", `"name`": `"Ubuntu`" }"
        (Resolve-TerminalProfile "`"$stale`"").Why | Should -Match 'no command line'
        & $writeSettings -Default $native -Stale "{ `"guid`": `"$stale`", `"name`": `"Ubuntu`", `"hidden`": true, `"commandline`": `"wsl.exe -d Ubuntu`" }"
        (Resolve-TerminalProfile "`"$stale`"").Why | Should -Match 'hidden'
        # A name or two settings files: the user's, not checked.
        (Resolve-TerminalProfile '"Ubuntu"').Ok | Should -BeTrue
    }
    It 'keeps the current default, says why and keeps the record when the earlier default is a leftover' {
        & $writeSettings -Default $stale
        [void](Set-TerminalDefaultProfile $record 'Ubuntu' $ssc)
        $before = [IO.File]::ReadAllText($settings)
        Mock Read-Host { '' }
        Restore-WindowsSetup 'terminal'
        [IO.File]::ReadAllText($settings) | Should -BeExactly $before
        $before | Should -Match ('"defaultProfile": "' + [regex]::Escape($ssc) + '"')
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match "^SSC does not set the default from before SSC back: 'Ubuntu' no longer works, because its WSL distribution is no longer registered" -and $ForegroundColor -eq 'Yellow' }
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match 'b54598cd' }
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match 'Close Windows Terminal, then run' }
        (Get-Content -Raw $recordPath | ConvertFrom-Json).terminal.previous | Should -BeExactly "`"$stale`""
        $LASTEXITCODE | Should -Be 1
    }
    It 'sets a valid replacement the user chooses, by number' {
        & $writeSettings -Default $stale
        [void](Set-TerminalDefaultProfile $record 'Ubuntu' $ssc)
        Mock Read-Host { '2' }
        Restore-WindowsSetup 'terminal'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq '  1) Windows PowerShell' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq '  2) Ubuntu' }
        # What new tabs open now, by name; never a placeholder (#108).
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match '^  3\) Keep the current default for now \(.+\)$' }
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match '\(default\)' }
        [IO.File]::ReadAllText($settings) | Should -Match ('"defaultProfile": "' + [regex]::Escape($native) + '"')
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq "New Windows Terminal tabs open 'Ubuntu' now." }
        (Get-Content -Raw $recordPath | ConvertFrom-Json).terminal | Should -BeNullOrEmpty
    }
    It 'sets a working earlier default back and names it, not its GUID' {
        & $writeSettings -Default $native
        [void](Set-TerminalDefaultProfile $record 'Ubuntu' $ssc)
        Restore-WindowsSetup 'terminal'
        [IO.File]::ReadAllText($settings) | Should -Match ('"defaultProfile": "' + [regex]::Escape($native) + '"')
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq "New Windows Terminal tabs open 'Ubuntu' again, as before SSC." }
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match '\{[0-9a-f-]{36}\}' }
        $LASTEXITCODE | Should -Be 0
    }
    It 'default-shell show says when the default does not work' {
        & $writeSettings -Default $stale
        Invoke-DefaultShell 'show'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match "^New Windows Terminal tabs open 'Ubuntu', which does not work: its WSL distribution is no longer registered" }
    }
}

Describe 'Ownership of the Windows changes (audit SSC-A02, simulated folders)' {
    BeforeEach {
        $script:savedAppData = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory $env:LOCALAPPDATA | Out-Null
        $script:stateFolder = Join-Path $env:LOCALAPPDATA 'Sexy Shell Config'
        $script:recordPath = Join-Path $stateFolder 'windows.json'
        $script:DryRun = $false
        Remove-Item $fontRegistry -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -Path $fontRegistry -Force | Out-Null
        Mock Write-Host { }
        $script:fragment = Join-Path (Get-TerminalFolder) 'ubuntu.json'
        $script:fontFile = Join-Path (Get-FontFolder) 'MesloLGS NF Regular.ttf'
        $script:fontName = 'MesloLGS NF Regular (TrueType)'
        # A release archive with one font, served by a mocked download.
        $script:archiveRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $meslo = Join-Path $archiveRoot "ssc-$version\fonts\meslo"
        New-Item -ItemType Directory -Force $meslo | Out-Null
        Set-Content (Join-Path $meslo 'MesloLGS NF Regular.ttf') 'ssc font'
        # get.ps1 unpacks the fonts, the PowerShell profile and wsl/ together, once per run.
        New-Item -ItemType Directory -Force (Join-Path $archiveRoot "ssc-$version\config\powershell") | Out-Null
        Set-Content (Join-Path $archiveRoot "ssc-$version\config\powershell\profile.ps1") '# SSC profile'
        # And the first-run script for new WSL distributions (#93).
        New-Item -ItemType Directory -Force (Join-Path $archiveRoot "ssc-$version\wsl") | Out-Null
        Set-Content (Join-Path $archiveRoot "ssc-$version\wsl\first-run.sh") '#!/bin/sh'
        # And get.ps1, for SSC's local copy of it (#107).
        Set-Content (Join-Path $archiveRoot "ssc-$version\get.ps1") '# get.ps1'
        $script:runCache = @{ Archive = $null; Temp = $null }
        $script:archive = Join-Path $archiveRoot 'ssc.tar.gz'
        & (Join-Path $env:SystemRoot 'System32\tar.exe') -czf $archive -C $archiveRoot "ssc-$version"
        $script:archiveSha256 = Get-Sha256 $archive
        Mock Invoke-WebRequest { Copy-Item $script:archive $OutFile }
    }
    AfterEach { $env:LOCALAPPDATA = $script:savedAppData }

    It 'never replaces a Terminal fragment it did not write' {
        New-Item -ItemType Directory -Force (Get-TerminalFolder) | Out-Null
        Set-Content $fragment '{"mine": true}'
        $record = @{ fonts = @(); profiles = @() }
        Install-TerminalProfile 'Ubuntu' $record | Should -BeNullOrEmpty
        Get-Content -Raw $fragment | Should -Match 'mine'
        $record.profiles.Count | Should -Be 0
        Test-Path $recordPath | Should -BeFalse
    }
    It 'leaves a fragment with SSC''s content that was there before SSC' {
        New-Item -ItemType Directory -Force (Get-TerminalFolder) | Out-Null
        [IO.File]::WriteAllBytes($fragment, (New-Object Text.UTF8Encoding $false).GetBytes((Get-TerminalFragment 'Ubuntu')))
        $record = @{ fonts = @(); profiles = @() }
        Install-TerminalProfile 'Ubuntu' $record | Should -BeNullOrEmpty
        $record.profiles.Count | Should -Be 0
        Restore-WindowsSetup
        Test-Path $fragment | Should -BeTrue
    }
    It 'writes a fragment in one step and leaves no temporary file' {
        $record = @{ fonts = @(); profiles = @() }
        Install-TerminalProfile 'Ubuntu' $record | Should -Be $fragment
        Install-TerminalProfile 'Ubuntu' $record | Should -Be $fragment  # Its own file: replaced.
        @(Get-ChildItem (Get-TerminalFolder) -Filter '*.ssc-new').Count | Should -Be 0
        Get-Sha256 $fragment | Should -Be $record.profiles[0].sha256
    }
    It 'keeps a fragment the user changed after SSC wrote it, and says so' {
        $record = @{ fonts = @(); profiles = @() }
        Install-TerminalProfile 'Ubuntu' $record | Should -Be $fragment
        Add-Content $fragment ' '
        Install-TerminalProfile 'Ubuntu' $record | Should -BeNullOrEmpty  # A later run leaves it too.
        Restore-WindowsSetup
        Test-Path $fragment | Should -BeTrue
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'changed after SSC added it' }
        Test-Path $recordPath | Should -BeFalse
        $LASTEXITCODE | Should -Be 0
    }
    It 'skips a font whose registry value is already there, and leaves that value' {
        New-ItemProperty -LiteralPath $fontRegistry -Name $fontName -Value 'C:\Elsewhere\meslo.ttf' -PropertyType String | Out-Null
        $record = @{ fonts = @(); profiles = @() }
        Install-SscFonts $record
        Test-Path $fontFile | Should -BeFalse
        $record.fonts.Count | Should -Be 0
        (Get-ItemProperty -LiteralPath $fontRegistry).$fontName | Should -Be 'C:\Elsewhere\meslo.ttf'
    }
    It 'records each font before copying it, so an interrupted copy can be undone' {
        Mock Copy-Item { throw 'disk full' } -ParameterFilter { $Destination -like '*Fonts*' }
        $record = @{ fonts = @(); profiles = @() }
        { Install-SscFonts $record } | Should -Throw '*disk full*'
        @((Get-Content -Raw $recordPath | ConvertFrom-Json).fonts).Count | Should -Be 1
        Restore-WindowsSetup
        Test-Path $recordPath | Should -BeFalse
        $LASTEXITCODE | Should -Be 0
    }
    It 'changes nothing when the record cannot be saved' {
        Mock Save-SscRecord { throw 'access denied' }
        $record = @{ fonts = @(); profiles = @() }
        { Install-SscFonts $record } | Should -Throw '*access denied*'
        Test-Path $fontFile | Should -BeFalse
        (Get-ItemProperty -LiteralPath $fontRegistry -ErrorAction SilentlyContinue).$fontName | Should -BeNullOrEmpty
        { Install-TerminalProfile 'Ubuntu' $record } | Should -Throw '*access denied*'
        Test-Path $fragment | Should -BeFalse
    }
    It 'installs and restores a font and its registry value' {
        $record = @{ fonts = @(); profiles = @() }
        Install-SscFonts $record
        (Get-ItemProperty -LiteralPath $fontRegistry).$fontName | Should -Be $fontFile
        Restore-WindowsSetup
        Test-Path $fontFile | Should -BeFalse
        (Get-ItemProperty -LiteralPath $fontRegistry -ErrorAction SilentlyContinue).$fontName | Should -BeNullOrEmpty
        $LASTEXITCODE | Should -Be 0
    }
    It 'leaves a registry value that now points elsewhere and a font file that changed' {
        $record = @{ fonts = @(); profiles = @() }
        Install-SscFonts $record
        Set-ItemProperty -LiteralPath $fontRegistry -Name $fontName -Value 'C:\Elsewhere\meslo.ttf'
        Add-Content $fontFile 'edited'
        Restore-WindowsSetup
        Test-Path $fontFile | Should -BeTrue
        (Get-ItemProperty -LiteralPath $fontRegistry).$fontName | Should -Be 'C:\Elsewhere\meslo.ttf'
        Should -Invoke Write-Host -Times 2 -Exactly -ParameterFilter { "$Object" -match 'changed after SSC added it' }
    }
    It 'keeps what it could not remove in the record and does not claim success' {
        $record = @{ fonts = @(); profiles = @() }
        Install-SscFonts $record
        Install-TerminalProfile 'Ubuntu' $record | Out-Null
        Mock Remove-ItemProperty { throw 'access denied' }
        Restore-WindowsSetup
        $LASTEXITCODE | Should -Be 1
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match "SSC's Windows changes are removed" } -Times 0 -Exactly
        $left = Get-Content -Raw $recordPath | ConvertFrom-Json
        @($left.fonts).Count | Should -Be 1
        @($left.profiles).Count | Should -Be 0
        Test-Path $fragment | Should -BeFalse
    }
    It 'removes nothing outside its own folders, whatever the record says' {
        $elsewhere = Join-Path $env:LOCALAPPDATA 'important.json'
        Set-Content $elsewhere '{}'
        $outside = Join-Path $env:LOCALAPPDATA 'MesloLGS NF Regular.ttf'
        Set-Content $outside 'x'
        Save-SscRecord @{ profiles = @(@{ file = $elsewhere; sha256 = (Get-Sha256 $elsewhere) })
            fonts = @(@{ file = $outside; name = $fontName; sha256 = (Get-Sha256 $outside) }) }
        Restore-WindowsSetup
        Test-Path $elsewhere | Should -BeTrue
        Test-Path $outside | Should -BeTrue
        Should -Invoke Write-Host -Times 2 -Exactly -ParameterFilter { "$Object" -match '^Skipped a record entry' }
    }
    It 'changes nothing when the record cannot be read' {
        $record = @{ fonts = @(); profiles = @() }
        Install-TerminalProfile 'Ubuntu' $record | Out-Null
        Set-Content $recordPath '{ not json'
        Restore-WindowsSetup
        $LASTEXITCODE | Should -Be 1
        Test-Path $fragment | Should -BeTrue
        Get-Content -Raw $recordPath | Should -Match 'not json'
    }
}

# The main flow of get.ps1 (#6), checked against the independent acceptance
# scenarios of #97. get.ps1's own top-level statements run unchanged, with
# its functions mocked: every installation step is a mock that records the
# order, so nothing is installed and a failure can be injected at any step.
Describe 'The setup flow (#6, #97 acceptance scenarios, simulated)' {
    BeforeAll {
        $file = Join-Path $PSScriptRoot '..\..\get.ps1'
        $parsed = [Management.Automation.Language.Parser]::ParseFile((Resolve-Path $file), [ref]$null, [ref]$null)
        $body = $parsed.EndBlock.Statements | Where-Object { $_.Extent.Text.StartsWith('& {') } | Select-Object -First 1
        $block = $body.Find({ param($node) $node -is [Management.Automation.Language.ScriptBlockExpressionAst] }, $true).ScriptBlock
        $statements = @($block.EndBlock.Statements | Where-Object { $_ -isnot [Management.Automation.Language.FunctionDefinitionAst] } | ForEach-Object { $_.Extent.Text })
        $text = ($statements -join "`n").Replace('@SSC_VERSION@', 'v9.9.9').Replace('@SSC_GET_SHA256@', ('0' * 64)).Replace('@SSC_SHA256@', ('0' * 64))
        $script:main = [scriptblock]::Create($text)
        # get.ps1's parameters, then its main statements in this scope.
        function Invoke-GetMain([switch]$DryRun, [string]$Distribution, [switch]$PowerShell, [switch]$Resume) {
            $Restore = $false; $WithTools = $false
            . $script:main
        }
        function New-Choice([string]$Name) { [pscustomobject]@{ Name = $Name; Default = ($Name -eq 'Ubuntu'); Note = '' } }
        function New-WslResult([bool]$Ok) {
            [pscustomobject]@{ Ok = $Ok; Installed = $Ok; Code = $(if ($Ok) { 0 } else { 7 }); Status = ''; LoginShell = $null }
        }
    }
    BeforeEach {
        $global:SscSteps = [Collections.Generic.List[string]]::new()
        $global:SscWslOk = @{ Ubuntu = $true; Debian = $true }
        Mock Write-Host { }
        Mock Clear-ResumeAfterReboot { }
        Mock Get-NativeArchitecture { 'AMD64' }
        Mock Get-WslPath { 'C:\Windows\System32\wsl.exe' }
        Mock Test-WslReady { $true }
        Mock Get-WslChoices { New-Choice 'Ubuntu' }
        Mock Find-SscTool { 'C:\Program Files\PowerShell\7\pwsh.exe' }
        Mock Read-SscSetupChoice { 'both' }
        Mock Read-SscWslSelection { @(0) }
        Mock Read-SscSetupMode { 'custom' }
        Mock Read-SscRecord { [pscustomobject]@{ } }
        Mock Install-PowerShellTarget { $global:SscSteps.Add('powershell'); [pscustomobject]@{ Ok = $true; Configured = $true; Problems = @(); Notes = @() } }
        Mock Install-WslTarget { $global:SscSteps.Add("wsl:$($Chosen.Name)"); New-WslResult $global:SscWslOk[$Chosen.Name] }
        Mock Install-WslPlatform { $global:SscSteps.Add('wsl-platform'); $global:LASTEXITCODE = 0 }
        Mock Test-FontsPresent { $true }
        Mock Test-WindowsTerminal { $true }
        Mock Read-YesNo { $true }
        Mock Install-TerminalProfile { $global:SscSteps.Add("fragment:$Name"); $true }
        Mock Get-WslTerminalReuse { @{ Native = $null; Why = '' } }
        Mock Remove-TerminalNativeFragment { }
        Mock Get-TerminalCurrentDefault { '' }
        Mock Get-TerminalDefaultGuid { '' }
        Mock Get-TerminalPowerShellChoice { if ($Added -contains 'PowerShell 7') { @{ Name = 'PowerShell 7'; Label = 'SSC - PowerShell 7'; Guid = (Get-TerminalProfileGuid 'PowerShell 7') } } }
        Mock Install-TerminalNativeProfile { $global:SscSteps.Add("native:$Name"); @{ Path = 'native.json'; Notes = @("Removed SSC's duplicate profile 'SSC - $Name'.") } }
        Mock Read-TerminalDefaultChoice { '' }
        Mock Set-TerminalDefaultProfile { $global:SscSteps.Add("default:$Name"); '' }
        Mock Get-ResumeDistribution { '' }
        Mock Get-ResumeStage { '' }
        Mock Show-SscSetupChoices { }
        Mock Save-SscInstallerCopy { }
        Mock Write-SscRecoveryNote { 'C:\SSC\installer\RECOVERY.txt' }
        # Orchestration tests isolate persistence; the real state contract is
        # exercised separately below, including write and identity failures.
        Mock Read-SscPending { $null }
        Mock Save-SscPendingTargets { }
        Mock Complete-SscPendingTarget { }
        Mock Consume-SscResumeTrigger { }
    }
    AfterAll { Remove-Variable -Name SscSteps, SscWslOk -Scope Global -ErrorAction Ignore }

    It 'changes nothing when the setup question is canceled' {
        Mock Read-SscSetupChoice { $null }
        Invoke-GetMain
        $global:SscSteps.Count | Should -Be 0
        Should -Invoke Read-SscRecord -Times 0
        Should -Invoke Test-WslReady -Times 0
        Should -Invoke Install-TerminalProfile -Times 0
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'Canceled. Nothing was changed.' }
        $LASTEXITCODE | Should -Be 0
    }
    It 'PowerShell only does not look at or change WSL (<How>)' -ForEach @(@{ How = 'answer 2' }, @{ How = '-PowerShell' }) {
        Mock Read-SscSetupChoice { 'powershell' }
        if ($How -eq '-PowerShell') { Invoke-GetMain -PowerShell } else { Invoke-GetMain }
        $global:SscSteps | Should -Be @('powershell', 'fragment:PowerShell 7')
        Should -Invoke Test-WslReady -Times 0
        Should -Invoke Get-WslChoices -Times 0
        Should -Invoke Read-TerminalDefaultChoice -Times 0
    }
    It 'Zsh only leaves the PowerShell setup alone' {
        Mock Read-SscSetupChoice { 'zsh' }
        Invoke-GetMain
        $global:SscSteps | Should -Be @('wsl:Ubuntu', 'fragment:Ubuntu')
        Should -Invoke Install-PowerShellTarget -Times 0
    }
    It 'configures PowerShell before any WSL change: <Case>' -ForEach @(
        @{ Case = 'a distribution'; Ready = $true; Expected = @('powershell', 'wsl:Ubuntu') },
        @{ Case = 'WSL still to install (restart)'; Ready = $false; Expected = @('powershell', 'wsl-platform') }
    ) {
        Mock Test-WslReady { $Ready }
        Invoke-GetMain
        @($global:SscSteps | Where-Object { $_ -notlike 'fragment:*' }) | Should -Be $Expected
        Should -Invoke Install-PowerShellTarget -Times 1
    }
    It 'treats an explicit Linux menu cancel as discarding only its setup intent' {
        Mock Read-SscSetupChoice { 'zsh' }
        Mock Install-WslTarget { [pscustomobject]@{ Ok = $true; Installed = $false; Code = 0; Status = 'canceled'; LoginShell = '' } }
        Invoke-GetMain
        Should -Invoke Complete-SscPendingTarget -Times 1 -Exactly -ParameterFilter { $Kind -eq 'wsl' -and $Name -eq 'Ubuntu' -and $Discard }
        Should -Invoke Install-TerminalProfile -Times 0
        $LASTEXITCODE | Should -Be 0
    }
    It 'keeps PowerShell and reports each target when WSL fails' {
        $global:SscWslOk.Ubuntu = $false
        Invoke-GetMain
        $global:SscSteps | Should -Be @('powershell', 'wsl:Ubuntu', 'fragment:PowerShell 7')
        Should -Invoke Save-SscInstallerCopy -Times 1 -Exactly
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'PowerShell 7 (Windows)  done' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'Zsh (Ubuntu WSL2)       not finished: fix what is shown above, then run SSC again' }
        Should -Invoke Read-TerminalDefaultChoice -Times 0
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { "$Object" -eq 'Summary: 1 of 2 environments ready' }
        # What works, what did not, and how to undo it (#108).
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq "To use what SSC set up, choose 'SSC - PowerShell 7' in Windows Terminal (the arrow next to the tabs)." }
        # Said once, in the summary; what works stays in the success color (#108).
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match '^Not finished: ' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match '^To use what SSC set up, ' -and $ForegroundColor -eq 'Green' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match '^To undo later: ssc restore in an SSC shell' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match '^  & \{ ' -and "$Object" -match ' -Restore \}$' }
        Should -Invoke Write-SscRecoveryNote -Times 0
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match '^Done\.' }
        # The optional tools that exist, in one line (#108).
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { "$Object" -eq 'Optional command-line tools for PowerShell 7 (jq, ripgrep, fd, bat, lazygit; not the Zsh extras): run SSC again with -WithTools to install them with WinGet.' }
        $LASTEXITCODE | Should -Be 7
    }
    It 'ends a success with SSC''s own undo commands and the ready line last, no raw recovery command (#108)' {
        $global:SscSaid = [Collections.Generic.List[string]]::new()
        Mock Write-Host { $global:SscSaid.Add("$Object") }
        Invoke-GetMain
        $LASTEXITCODE | Should -Be 0
        $said = @($global:SscSaid | Where-Object { $_ })
        $said | Should -Contain 'To undo later: ssc restore in an SSC shell. Only the default profile: ssc default-shell restore.'
        $said | Should -Contain 'Without SSC or offline: the command in C:\SSC\installer\RECOVERY.txt'
        @($said | Where-Object { $_ -match '^  & \{ ' -or $_ -match 'checksum mismatch' }).Count | Should -Be 0
        $said[-1] | Should -Match '^Open Windows Terminal to get started'
        Remove-Variable -Name SscSaid -Scope Global
    }
    It 'names ssc reload last only when this PowerShell already has SSC (#108)' {
        Mock Read-SscSetupChoice { 'powershell' }
        Invoke-GetMain
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match 'ssc reload' }
        function global:Invoke-SscReload { }
        try { Invoke-GetMain } finally { Remove-Item Function:\Invoke-SscReload }
        # Only the command in the command color (#108).
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { "$Object" -eq 'In this window: ' -and $NoNewline -and $ForegroundColor -eq 'DarkGray' }
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { "$Object" -eq 'ssc reload' -and $NoNewline -and $ForegroundColor -eq 'Cyan' }
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { "$Object" -eq ' loads the new settings.' -and $NoNewline -and $ForegroundColor -eq 'DarkGray' }
    }
    It 'isolates a WSL target that throws: the next distribution still runs and PowerShell stays done (#108)' {
        Mock Get-WslChoices { @((New-Choice 'Ubuntu'), (New-Choice 'Debian')) }
        Mock Read-SscWslSelection { @(0, 1) }
        Mock Install-WslTarget {
            $global:SscSteps.Add("wsl:$($Chosen.Name)")
            if ($Chosen.Name -eq 'Ubuntu') { throw 'simulated failure in Ubuntu' }
            New-WslResult $true
        }
        Invoke-GetMain
        @($global:SscSteps | Where-Object { $_ -notlike 'fragment:*' }) | Should -Be @('powershell', 'wsl:Ubuntu', 'wsl:Debian')
        $global:SscSteps | Should -Contain 'fragment:Debian'
        $global:SscSteps | Should -Not -Contain 'fragment:Ubuntu'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq '  Zsh (Ubuntu WSL2): simulated failure in Ubuntu' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'PowerShell 7 (Windows)  done' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'Zsh (Ubuntu WSL2)       not finished: fix what is shown above, then run SSC again' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'Zsh (Debian WSL2)       done' }
        # Said once, in the summary; what works stays in the success color (#108).
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match '^Not finished: ' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match '^To use what SSC set up, ' -and $ForegroundColor -eq 'Green' }
        $LASTEXITCODE | Should -Be 1
    }
    It 'uses Windows Terminal''s own profile when it opens SSC''s Zsh, and names it truthfully (#109)' {
        Mock Get-WslTerminalReuse { @{ Native = [pscustomobject]@{ Guid = '{2c4de342-38b7-51cf-b940-2309a097f518}'; Label = 'Ubuntu'; Source = 'generator'; Problem = '' }; Why = '' } }
        Mock Read-TerminalDefaultChoice { 'Ubuntu' }
        Invoke-GetMain
        $global:SscSteps | Should -Be @('powershell', 'wsl:Ubuntu', 'fragment:PowerShell 7', 'native:Ubuntu', 'default:Ubuntu')
        Should -Invoke Read-TerminalDefaultChoice -Times 1 -ParameterFilter { $Labels['Ubuntu'] -eq 'Ubuntu' }
        Should -Invoke Set-TerminalDefaultProfile -Times 1 -ParameterFilter { $Guid -eq '{2c4de342-38b7-51cf-b940-2309a097f518}' -and $Label -eq 'Ubuntu' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq "Windows Terminal profile 'Ubuntu' uses the MesloLGS NF font now and opens SSC's Zsh." }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq "Removed SSC's duplicate profile 'SSC - Ubuntu'." }
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match "SSC - Ubuntu'\.?$" -and "$Object" -notmatch 'duplicate' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq "Open Windows Terminal to get started: new tabs open 'Ubuntu'." }
    }
    It 'Recommended does not ask again for a Zsh default chosen already, Custom does (#115)' -ForEach @(
        @{ Mode = 'recommended'; Current = 'Ubuntu'; Asked = 0 }
        @{ Mode = 'custom'; Current = 'Ubuntu'; Asked = 1 }
        @{ Mode = 'recommended'; Current = 'PowerShell 7'; Asked = 1 }
        @{ Mode = 'recommended'; Current = ''; Asked = 1 }) {
        Mock Read-SscSetupMode { $Mode }
        $script:currentGuid = if ($Current) { (Get-TerminalProfileGuid $Current).ToLowerInvariant() } else { '' }
        Mock Get-TerminalDefaultGuid { $script:currentGuid }
        Invoke-GetMain
        Should -Invoke Read-TerminalDefaultChoice -Times $Asked -Exactly
        Should -Invoke Set-TerminalDefaultProfile -Times 0
        $said = "  Recommended setup: new Windows Terminal tabs keep opening 'SSC - Ubuntu' (ssc default-shell changes it)."
        Should -Invoke Write-Host -Times (1 - $Asked) -Exactly -ParameterFilter { "$Object" -eq $said }
    }
    It 'adds SSC''s own profile and says why when the native one does not open Zsh (#109)' {
        Mock Get-WslTerminalReuse { @{ Native = $null; Why = "Windows Terminal's own 'Ubuntu' profile opens your login shell (Bash), not Zsh." } }
        Invoke-GetMain
        $global:SscSteps | Should -Contain 'fragment:Ubuntu'
        $global:SscSteps | Should -Not -Contain 'native:Ubuntu'
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq "Windows Terminal's own 'Ubuntu' profile opens your login shell (Bash), not Zsh. SSC adds its own profile for Ubuntu." }
    }
    It 'aligns the summary rows with its heading, statuses in one column, the login shell under its status (#108)' {
        Mock Get-WslChoices { @((New-Choice 'Ubuntu'), (New-Choice 'Debian')) }
        Mock Read-SscWslSelection { @(0, 1) }
        Mock Install-WslTarget {
            $result = New-WslResult $true
            $result | Add-Member -Force NoteProperty LoginShell 'Login shell: Bash -> Zsh'
            $result
        }
        $script:shown = [Collections.Generic.List[object]]::new()
        Mock Write-Host { $script:shown.Add(@("$Object", "$ForegroundColor")) }
        Invoke-GetMain
        $lines = @($script:shown | ForEach-Object { $_[0] })
        $start = [array]::IndexOf($lines, 'Summary: 3 of 3 environments ready')
        $start | Should -BeGreaterThan -1
        $lines[($start + 1)..($start + 6)] | Should -Be @(
            'PowerShell 7 (Windows)  done',
            'Zsh (Ubuntu WSL2)       done', '                        Login shell: Bash -> Zsh',
            'Zsh (Debian WSL2)       done', '                        Login shell: Bash -> Zsh', '')
        $script:shown[$start + 3][1] | Should -BeExactly ''
    }
    It 'starts no target when it cannot preserve the recovery installer (#107, #90)' {
        Mock Save-SscInstallerCopy { $global:SscSteps.Add('installer-copy'); throw 'no network' }
        Mock Read-SscSetupChoice { 'powershell' }
        Invoke-GetMain
        $global:SscSteps | Should -Be @('installer-copy')
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'SSC could not keep a local copy of its installer \(no network\).*No new target was started.*previous recovery copy' }
        Should -Invoke Save-SscPendingTargets -Times 0
        $LASTEXITCODE | Should -Be 1
    }
    It 'starts no target when pending-state persistence fails' {
        Mock Save-SscPendingTargets { throw 'disk unavailable' }
        Invoke-GetMain -PowerShell
        $global:SscSteps.Count | Should -Be 0
        $LASTEXITCODE | Should -Be 1
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'could not preserve.*disk unavailable.*No new target' }
    }
    It 'continues only the WSL part after a restart, with the distribution chosen before it' {
        Mock Get-ResumeDistribution { 'Debian' }
        Mock Get-WslChoices { New-Choice $Only }
        Mock Read-SscPending { [pscustomobject]@{ version = 'v9.9.9'; archive = '0' * 64; get = '0' * 64
            stage = 'wsl-restart'; tools = $false; completed = @('powershell')
            remaining = @([pscustomobject]@{ kind = 'wsl'; name = 'Debian'; guid = '' }) } }
        Invoke-GetMain -Resume
        $global:SscSteps | Should -Be @('wsl:Debian', 'fragment:Debian')
        Should -Invoke Read-SscSetupChoice -Times 0
        Should -Invoke Install-PowerShellTarget -Times 0
        Should -Invoke Get-WslChoices -ParameterFilter { $Only -eq 'Debian' }
    }
    It 'refuses a distribution override outside the recorded resume scope' {
        Mock Read-SscPending { [pscustomobject]@{ version = 'v9.9.9'; archive = '0' * 64; get = '0' * 64
            stage = 'wsl-restart'; tools = $false; completed = @('powershell')
            remaining = @([pscustomobject]@{ kind = 'wsl'; name = 'Debian'; guid = '' }) } }
        Invoke-GetMain -Resume -Distribution Ubuntu
        $global:SscSteps.Count | Should -Be 0
        $LASTEXITCODE | Should -Be 1
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'distribution argument differs from the recorded continuation scope' }
        Should -Invoke Save-SscPendingTargets -Times 0
    }
    It 'asks separately for the default profile and changes nothing without a yes' {
        Invoke-GetMain
        # PowerShell is a choice too, last before keeping the current one (#108).
        Should -Invoke Read-TerminalDefaultChoice -Times 1 -ParameterFilter { @($Names) -join ',' -eq 'Ubuntu,PowerShell 7' }
        Should -Invoke Set-TerminalDefaultProfile -Times 0
    }
    It 'offers only verified Zsh profiles, and sets the one chosen' {
        Mock Get-WslChoices { New-Choice 'Ubuntu'; New-Choice 'Debian'; New-Choice 'Kali' }
        Mock Read-SscWslSelection { @(0, 1, 2) }
        $global:SscWslOk.Kali = $false
        Mock Read-TerminalDefaultChoice { 'Debian' }
        Invoke-GetMain
        Should -Invoke Read-TerminalDefaultChoice -Times 1 -ParameterFilter { @($Names) -join ',' -eq 'Ubuntu,Debian,PowerShell 7' }
        Should -Invoke Set-TerminalDefaultProfile -Times 1 -ParameterFilter { $Name -eq 'Debian' -and $Guid -eq (Get-TerminalProfileGuid 'Debian') }
    }
    It 'sets SSC''s PowerShell 7 profile when it is chosen, and says how to go back in one line (#108)' {
        Mock Read-TerminalDefaultChoice { 'PowerShell 7' }
        Invoke-GetMain
        Should -Invoke Set-TerminalDefaultProfile -Times 1 -ParameterFilter { $Name -eq 'PowerShell 7' -and $Guid -eq (Get-TerminalProfileGuid 'PowerShell 7') -and $Label -eq 'SSC - PowerShell 7' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'Default profile: SSC - PowerShell 7. To set the earlier one back: ssc default-shell restore' }
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match 'still in the list|Ctrl\+Shift\+Space' }
    }
    It 'offers no default for a distribution whose profile was declined or not written' {
        Mock Get-WslChoices { New-Choice 'Ubuntu'; New-Choice 'Debian' }
        Mock Read-SscWslSelection { @(0, 1) }
        Mock Read-YesNo { $Prompt -notmatch "'SSC - Ubuntu'" }
        Mock Install-TerminalProfile { $Name -ne 'Debian' }
        Invoke-GetMain
        Should -Invoke Read-TerminalDefaultChoice -Times 0
    }
    It 'keeps the shells and reports them done when the Terminal settings cannot be changed' {
        Mock Read-TerminalDefaultChoice { 'Ubuntu' }
        Mock Set-TerminalDefaultProfile { throw 'Access to the path is denied.' }
        Invoke-GetMain
        Should -Invoke Write-Host -ParameterFilter { "$Object" -match '^A Windows step did not finish: Access to the path is denied' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'PowerShell 7 (Windows)  done' }
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'Zsh (Ubuntu WSL2)       done' }
        $LASTEXITCODE | Should -Be 0
    }
    It 'changes nothing in a dry run of the recommended setup' {
        Mock Show-WslPlan { }
        Mock Install-PowerShellTarget { $global:SscSteps.Add('powershell-plan') }
        Invoke-GetMain -DryRun
        Should -Invoke Read-SscSetupChoice -Times 0
        Should -Invoke Clear-ResumeAfterReboot -Times 0
        Should -Invoke Install-WslTarget -Times 0
        Should -Invoke Read-SscRecord -Times 0
        Should -Invoke Show-WslPlan -Times 1
        Should -Invoke Save-SscInstallerCopy -Times 0
        Should -Invoke Read-SscSetupMode -Times 0
    }
    It 'asks Recommended or Custom once, after the targets, and changes nothing on cancel (#115)' {
        Mock Read-SscSetupMode { '' }
        Invoke-GetMain
        Should -Invoke Read-SscSetupMode -Times 1 -Exactly
        Should -Invoke Read-SscWslSelection -Times 1 -Exactly
        $global:SscSteps.Count | Should -Be 0
        Should -Invoke Save-SscInstallerCopy -Times 0
        Should -Invoke Save-SscPendingTargets -Times 0
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'Canceled. Nothing was changed.' }
    }
    It 'keeps the mode of a continuation instead of asking again (#115)' {
        Mock Get-WslChoices { New-Choice $Only }
        Mock Read-SscPending { [pscustomobject]@{ version = 'v9.9.9'; archive = '0' * 64; get = '0' * 64; mode = 'recommended'
            stage = 'wsl-restart'; tools = $false; completed = @('powershell')
            remaining = @([pscustomobject]@{ kind = 'wsl'; name = 'Debian'; guid = '' }) } }
        Invoke-GetMain -Resume
        Should -Invoke Read-SscSetupMode -Times 0
        $global:SscSteps | Should -Contain 'wsl:Debian'
    }
    It 'shows the menu for one entry too, and installs a fresh instance under the name given (#93)' {
        Mock Get-WslChoices {
            [pscustomobject]@{ Name = 'Debian'; Default = $true; Note = ''; Action = 'check' }
            [pscustomobject]@{ Name = 'Debian-2'; Catalog = 'Debian'; Default = $false; Note = ''; Action = 'install'; NeedsName = $true }
        }
        Mock Get-WslRegistrationIds { [pscustomobject]@{ Name = 'Debian'; Guid = '{00000000-0000-0000-0000-00000000000a}' } }
        Mock Read-SscWslSelection { @(1) }
        Mock Read-SscFreshName { 'Debian-dev' }
        Mock Install-WslTarget { $global:SscSteps.Add("wsl:$($Chosen.Name):$($Chosen.Catalog)"); New-WslResult $true }
        Invoke-GetMain
        Should -Invoke Read-SscFreshName -Times 1 -Exactly -ParameterFilter { @($Taken) -contains 'Debian' }
        $global:SscSteps | Should -Contain 'wsl:Debian-dev:Debian'
        $global:SscSteps | Should -Not -Contain 'wsl:Debian:'
    }
    It 'changes nothing when the name of a fresh instance is not given (#93)' {
        Mock Get-WslChoices { [pscustomobject]@{ Name = 'Debian-2'; Catalog = 'Debian'; Default = $false; Note = ''; Action = 'install'; NeedsName = $true } }
        Mock Get-WslRegistrationIds { }
        Mock Read-SscSetupChoice { 'zsh' }
        Mock Read-SscWslSelection { @(0) }
        Mock Read-SscFreshName { $null }
        Invoke-GetMain
        $global:SscSteps.Count | Should -Be 0
        Should -Invoke Read-SscSetupMode -Times 0
        Should -Invoke Write-Host -ParameterFilter { "$Object" -eq 'Canceled. Nothing was changed.' }
    }
}

# The test launcher (tests/windows/Start-GetPs1.ps1) with relative paths in a
# folder with a space, an apostrophe and Czech letters, while the process
# directory differs from PowerShell's location (#108): every path reaches
# get.ps1 and WSL absolute, and the session is left as it was.
Describe 'Start-GetPs1.ps1 with relative and non-ASCII paths (#108)' {
    BeforeAll {
        $script:launcher = Join-Path $PSScriptRoot 'Start-GetPs1.ps1'
        $script:root = Join-Path ([IO.Path]::GetTempPath()) ('ssc-launcher-' + [guid]::NewGuid().ToString('N'))
        $script:name = 'SSC zkou' + [char]0x0161 + 'ka Ji' + [char]0x0159 + [char]0x00ED + "'s build"
        $script:folder = Join-Path $script:root $script:name
        New-Item -ItemType Directory -Path $script:folder -Force | Out-Null
        # A stand-in get.ps1 of an internal build (#108): notes what it sees
        # and downloads files of its version, with a $version of its own.
        Set-Content -LiteralPath (Join-Path $script:folder 'get.ps1') -Encoding ascii -Value @'
param([string]$Distribution, [switch]$Restore, [switch]$PowerShell, [switch]$WithTools)
& {
    $version = 'v1.2.0-beta.7'
    $out = Join-Path $env:SSC_TEST_ARTIFACTS 'seen.txt'
    Invoke-WebRequest -Uri "https://github.com/Hype-Cloud/sexy-shell-config/releases/download/$version/get.sh" -OutFile (Join-Path $env:SSC_TEST_ARTIFACTS 'served.sh') -UseBasicParsing
    Invoke-WebRequest -Uri "https://github.com/Hype-Cloud/sexy-shell-config/releases/download/$version/ssc-$version.tar.gz" -OutFile (Join-Path $env:SSC_TEST_ARTIFACTS 'served.tar.gz') -UseBasicParsing
    [IO.File]::WriteAllLines($out, [string[]]@($env:SSC_TEST_ARTIFACTS, $env:BASH_ENV, $env:WSLENV, $Distribution, $env:SSC_TEST_VERSION))
}
$global:LASTEXITCODE = 0
'@
        Set-Content -LiteralPath (Join-Path $script:folder 'get.sh') -Value 'echo test' -Encoding ascii
        Set-Content -LiteralPath (Join-Path $script:folder 'ssc-v1.2.0-beta.7.tar.gz') -Value 'archive' -Encoding ascii
        Set-Content -LiteralPath (Join-Path $script:folder 'SHA256SUMS') -Encoding ascii -Value @(
            (('0' * 64) + '  ssc-v1.2.0-beta.7.tar.gz'), (('1' * 64) + '  get.sh'), (('2' * 64) + '  get.ps1'))
        $script:other = Join-Path $script:root 'elsewhere'
        New-Item -ItemType Directory -Path $script:other -Force | Out-Null
    }
    AfterAll { Remove-Item -LiteralPath $script:root -Recurse -Force -ErrorAction SilentlyContinue }

    It 'resolves them against the location, serves the file and restores the session' {
        $saved = @{ WSLENV = $env:WSLENV; BASH_ENV = $env:BASH_ENV; SSC_TEST_ARTIFACTS = $env:SSC_TEST_ARTIFACTS }
        $savedDirectory = [Environment]::CurrentDirectory
        $env:WSLENV = 'MINE/u'; $env:BASH_ENV = 'mine.sh'; Remove-Item Env:SSC_TEST_ARTIFACTS -ErrorAction SilentlyContinue
        Push-Location -LiteralPath $script:root
        try {
            # .NET's process directory is not PowerShell's location.
            [Environment]::CurrentDirectory = $script:other
            & $script:launcher -GetPs1 ".\$($script:name)\get.ps1" -Artifacts ".\$($script:name)" -ExitFile '.\exit.txt' -Distribution 'Debian'
        } finally {
            Pop-Location
            [Environment]::CurrentDirectory = $savedDirectory
        }
        try {
            (Get-Content -LiteralPath (Join-Path $script:root 'exit.txt')).Trim() | Should -Be '0'
            $seen = [IO.File]::ReadAllLines((Join-Path $script:folder 'seen.txt'))
            $seen[0] | Should -Be $script:folder
            $seen[1] | Should -Be (Join-Path $script:folder 'ssc-test-env.sh')
            $seen[2] | Should -Be 'MINE/u:SSC_TEST_ARTIFACTS/p:BASH_ENV/p'
            $seen[3] | Should -Be 'Debian'
            $seen[4] | Should -Be 'v1.2.0-beta.7'
            Test-Path -LiteralPath $seen[1] -PathType Leaf | Should -BeTrue
            (Get-Content -LiteralPath (Join-Path $script:folder 'served.sh')).Trim() | Should -Be 'echo test'
            (Get-Content -LiteralPath (Join-Path $script:folder 'served.tar.gz')).Trim() | Should -Be 'archive'
            # Inside WSL, only this build's three URLs are served.
            $shim = Get-Content -Raw -LiteralPath $seen[1]
            $shim | Should -Match ([regex]::Escape('/download/v1.2.0-beta.7/ssc-v1.2.0-beta.7.tar.gz|'))
            $shim | Should -Not -Match 'v0\.0\.0|download/v1\.2\.0-beta\.7/\*'
            $env:SSC_TEST_VERSION | Should -BeNullOrEmpty
            Test-Path -LiteralPath (Join-Path $script:other 'ssc-test-env.sh') | Should -BeFalse
            # The session as it was: variables and no Invoke-WebRequest function left.
            $env:WSLENV | Should -Be 'MINE/u'
            $env:BASH_ENV | Should -Be 'mine.sh'
            $env:SSC_TEST_ARTIFACTS | Should -BeNullOrEmpty
            Get-Command Invoke-WebRequest -CommandType Function -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
        } finally {
            foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key, $saved[$key]) }
        }
    }
    It 'refuses a folder without the build files' {
        Push-Location -LiteralPath $script:root
        try {
            { & $script:launcher -GetPs1 ".\$($script:name)\get.ps1" -Artifacts '.\elsewhere' -ExitFile '.\exit2.txt' } |
                Should -Throw '*get.ps1 is not in*'
        } finally { Pop-Location }
    }
    It 'refuses a build whose archive SHA256SUMS does not list' {
        $partial = Join-Path $script:root 'partial'
        New-Item -ItemType Directory -Force -Path $partial | Out-Null
        foreach ($file in 'get.ps1', 'get.sh', 'ssc-v1.2.0-beta.7.tar.gz') { Copy-Item -LiteralPath (Join-Path $script:folder $file) -Destination $partial }
        Set-Content -LiteralPath (Join-Path $partial 'SHA256SUMS') -Encoding ascii -Value (('1' * 64) + '  get.sh')
        { & $script:launcher -GetPs1 (Join-Path $partial 'get.ps1') -Artifacts $partial -ExitFile (Join-Path $script:root 'exit3.txt') } |
            Should -Throw '*must be in*SHA256SUMS*'
    }
}


Describe 'Native local Terminal icons (#109)' {
    BeforeEach {
        $script:iconRoot = Join-Path $TestDrive 'native-package'
        New-Item -ItemType Directory -Force $iconRoot | Out-Null
        Set-Content -LiteralPath (Join-Path $iconRoot 'AppxManifest.xml') -Value '<Package><Applications><Application><VisualElements Square44x44Logo="logo.png" /></Application></Applications></Package>'
        Set-Content -LiteralPath (Join-Path $iconRoot 'logo.scale-200.png') -Value 'test image fixture'
        Mock Get-SscAppxPackages { [pscustomobject]@{ PackageFamilyName = 'Microsoft.PowerShell_8wekyb3d8bbwe'; InstallLocation = $iconRoot } }
    }
    It 'uses the exact package identity and a manifest-declared scaled local asset' {
        Get-TerminalNativeIcon 'PowerShell 7' | Should -Be (Join-Path $iconRoot 'logo.scale-200.png')
        $profile = Get-TerminalFragment 'PowerShell 7' 'pwsh.exe -NoLogo' | ConvertFrom-Json
        $profile.profiles[0].icon | Should -Be (Join-Path $iconRoot 'logo.scale-200.png')
    }
    It 'uses registration identity rather than the Terminal display label' {
        Mock Get-WslRegistration { [pscustomobject]@{ PackageFamilyName = 'Microsoft.PowerShell_8wekyb3d8bbwe' } }
        Get-TerminalNativeIcon 'Named test instance' | Should -Be (Join-Path $iconRoot 'logo.scale-200.png')
        Mock Get-WslRegistration { [pscustomobject]@{ PackageFamilyName = 'Unknown.Family' } }
        Get-TerminalNativeIcon 'Named test instance' | Should -BeNullOrEmpty
    }
    It 'falls back without an eligible package or resolvable local image' {
        Mock Get-SscAppxPackages { @() }
        Get-TerminalNativeIcon 'PowerShell 7' | Should -BeNullOrEmpty
        Resolve-AppxIcon $iconRoot '..\outside.png' | Should -BeNullOrEmpty
        Resolve-AppxIcon $iconRoot 'https://example.invalid/icon.png' | Should -BeNullOrEmpty
        Resolve-AppxIcon $iconRoot 'missing.png' | Should -BeNullOrEmpty
    }
    It 'uses the icon of the profile WSL generated for a modern distribution, bound to its registration' {
        $id = '{0f0f0f0f-1111-2222-3333-444455556666}'
        $base = Join-Path $TestDrive 'modern-distribution'
        New-Item -ItemType Directory -Force $base | Out-Null
        $ico = Join-Path $base 'shortcut.ico'
        Set-Content -LiteralPath $ico -Value 'icon fixture'
        $wslFragment = Join-Path $base 'wsl-profile.json'
        $write = { param($Command, $Icon) Set-Content -LiteralPath $wslFragment -Value (ConvertTo-Json -Depth 4 @{ profiles = @(@{ name = 'Ubuntu'; commandline = $Command; icon = $Icon }) }) }
        & $write "wsl.exe --distribution-id $id" $ico
        $script:modernId = $id
        $script:modernFragment = $wslFragment
        Mock Get-WslRegistration { [pscustomobject]@{ PSChildName = $script:modernId; TerminalProfilePath = $script:modernFragment } }
        Get-TerminalNativeIcon 'Custom instance name' | Should -Be $ico
        (Get-TerminalFragment 'Custom instance name' | ConvertFrom-Json).profiles[0].icon | Should -Be $ico
        # Another registration's profile, a remote or relative icon, a
        # missing file or no WSL profile at all: the Terminal's default icon.
        & $write 'wsl.exe --distribution-id {99999999-1111-2222-3333-444455556666}' $ico
        Get-TerminalNativeIcon 'Custom instance name' | Should -BeNullOrEmpty
        foreach ($bad in @('https://example.invalid/i.ico', 'shortcut.ico', (Join-Path $base 'missing.ico'), '\\server\share\i.ico')) {
            & $write "wsl.exe --distribution-id $id" $bad
            Get-TerminalNativeIcon 'Custom instance name' | Should -BeNullOrEmpty
        }
        Mock Get-WslRegistration { [pscustomobject]@{ PSChildName = $script:modernId } }
        Get-TerminalNativeIcon 'Custom instance name' | Should -BeNullOrEmpty
    }
}


Describe 'Durable pending installation state (#90)' {
    BeforeEach {
        $script:stateFolder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:archiveSha256 = 'a' * 64
        $script:getSha256 = 'b' * 64
        $script:WithTools = $true
        $script:version = 'v9.9.9'
        Mock Get-SscAccountSid { 'S-1-5-21-1' }
        Mock Get-WslRegistrationIds { [pscustomobject]@{ Name = 'Debian'; Guid = '{00000000-0000-0000-0000-000000000001}' } }
        New-Item -ItemType Directory -Force (Get-InstallerFolder) | Out-Null
        $script:copyPath = Join-Path (Get-InstallerFolder) 'get-v9.9.9-fixture.ps1'
        $text = "    `$version = 'v9.9.9'`n    `$getSha256 = '$getSha256'`n    `$archiveSha256 = '$archiveSha256'`n"
        [IO.File]::WriteAllText($copyPath, $text)
        $script:pendingRecord = @{ installer = $null; installerPending = @{ file = 'get-v9.9.9-fixture.ps1'; version = 'v9.9.9'; sha256 = Get-Sha256 $copyPath } }
        $script:pendingTargets = @([pscustomobject]@{ Kind = 'powershell'; Choice = $null },
            [pscustomobject]@{ Kind = 'wsl'; Choice = [pscustomobject]@{ Name = 'Debian' } })
    }
    It 'writes an empty completed array before the first target and reads legacy null safely' {
        Save-SscPendingTargets $pendingRecord $pendingTargets
        [IO.File]::ReadAllText((Get-SscPendingPath)) | Should -Match '"completed"\s*:\s*\[\s*\]'
        $saved = Read-SscPending
        $saved.completed = $null
        Write-SscPending $saved
        { Read-SscPending } | Should -Not -Throw
    }
    It 'survives consumed or missing RunOnce and repeated stage entry' {
        Save-SscPendingTargets $pendingRecord $pendingTargets
        Set-SscPendingStage 'firmware'
        Consume-SscResumeTrigger
        (Read-SscPending).stage | Should -Be 'firmware'
        Set-SscPendingStage 'wsl-restart'
        Consume-SscResumeTrigger
        $saved = Read-SscPending
        $saved.stage | Should -Be 'wsl-restart'
        @($saved.remaining).Count | Should -Be 2
        $saved.tools | Should -BeTrue
    }
    It 'keeps an explicit distribution even before WSL itself is installed' {
        $script:Distribution = 'Debian'
        try {
            Save-SscPendingTargets $pendingRecord @([pscustomobject]@{ Kind = 'wsl-platform'; Choice = $null })
            $saved = Read-SscPending
            $saved.remaining[0].kind | Should -Be 'wsl-platform'
            $saved.remaining[0].name | Should -Be 'Debian'
            $saved.remaining[0].guid | Should -BeNullOrEmpty
        } finally { Remove-Variable Distribution -Scope Script -ErrorAction Ignore }
    }
    It 'records completion independently without discarding recoverable state' {
        Save-SscPendingTargets $pendingRecord $pendingTargets
        Complete-SscPendingTarget 'powershell' ''
        $saved = Read-SscPending
        @($saved.completed) | Should -Be @('powershell')
        @($saved.remaining).Count | Should -Be 1
        $saved.remaining[0].name | Should -Be 'Debian'
        Complete-SscPendingTarget 'powershell' ''
        Test-Path (Get-SscPendingPath) | Should -BeTrue
    }
    It 'discards only an explicitly canceled target without claiming an installation' {
        Save-SscPendingTargets $pendingRecord $pendingTargets
        Complete-SscPendingTarget 'wsl' 'Debian' -Discard
        $saved = Read-SscPending
        @($saved.remaining).Count | Should -Be 1
        $saved.remaining[0].kind | Should -Be 'powershell'
        @($saved.completed).Count | Should -Be 0
        Test-Path (Get-SscPendingPath) | Should -BeTrue
    }
    It 'refuses a replaced registration without clearing its record' {
        Save-SscPendingTargets $pendingRecord $pendingTargets
        Mock Get-WslRegistrationIds { [pscustomobject]@{ Name = 'Debian'; Guid = '{00000000-0000-0000-0000-000000000002}' } }
        { Read-SscPending } | Should -Throw '*registration*'
        Test-Path (Get-SscPendingPath) | Should -BeTrue
    }
    It 'refuses a different account and tampered installer bytes' {
        Save-SscPendingTargets $pendingRecord $pendingTargets
        Mock Get-SscAccountSid { 'S-1-5-21-2' }
        { Read-SscPending } | Should -Throw '*identity*'
        Mock Get-SscAccountSid { 'S-1-5-21-1' }
        Add-Content -LiteralPath $copyPath '# changed'
        { Read-SscPending } | Should -Throw '*checksum*'
    }
    It 'refuses changed pins even if an unchanged copy is still available' {
        Save-SscPendingTargets $pendingRecord $pendingTargets
        $saved = Read-SscPending
        $saved.archive = 'c' * 64
        Write-SscPending $saved
        { Read-SscPending } | Should -Throw '*release identity*'
    }
    It 'never erases an existing record on write failure' {
        Save-SscPendingTargets $pendingRecord $pendingTargets
        $before = [IO.File]::ReadAllBytes((Get-SscPendingPath))
        Mock Write-SscFile { throw 'disk unavailable' }
        { Set-SscPendingStage 'firmware' } | Should -Throw '*disk unavailable*'
        [IO.File]::ReadAllBytes((Get-SscPendingPath)) | Should -Be $before
    }
    It 'uses a local checksum-pinned continuation without a policy bypass' {
        Save-SscPendingTargets $pendingRecord $pendingTargets
        $script:installerCopy = @{ Name = 'get-v9.9.9-fixture.ps1'; Sha256 = Get-Sha256 $copyPath }
        $command = Get-ResumeCommand 'https://example.invalid/get.ps1'
        $command | Should -Match '^powershell.exe -NoExit -NoProfile -File '
        $command | Should -Not -Match 'ExecutionPolicy|Bypass|EncodedCommand|https:'
        $loader = Get-ChildItem -LiteralPath $stateFolder -Filter 'resume-*.ps1'
        [IO.File]::ReadAllText($loader.FullName) | Should -Match 'checksum mismatch'
        [IO.File]::ReadAllText($loader.FullName) | Should -Match ([regex]::Escape($installerCopy.Sha256))
        # The window says what it is before anything slow (#90).
        [IO.File]::ReadAllLines($loader.FullName)[0] | Should -BeExactly "Write-Host 'Sexy Shell Config: continuing the setup after the restart...'"
        $script:installerCopy = @{ Name = '' }
    }
}
