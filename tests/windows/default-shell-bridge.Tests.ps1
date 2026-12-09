# The exact PowerShell payload shipped in the POSIX helper, in an isolated
# child process and temp account-state folder. No real profile/settings read.
BeforeAll {
    $source = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '../../config/default-shell.sh'))
    $match = [regex]::Match($source, "(?s)<<'POWERSHELL'\r?\n(.*?)\r?\nPOWERSHELL")
    if (-not $match.Success) { throw 'Missing native bridge payload' }
    $script:bridgePayload = $match.Groups[1].Value
    $errors = $null
    [void][Management.Automation.Language.Parser]::ParseInput($bridgePayload, [ref]$null, [ref]$errors)
    if ($errors) { throw ($errors -join '; ') }
    $script:childPowerShell = (Get-Process -Id $PID).Path
    function Invoke-BridgeChild {
        $info = New-Object Diagnostics.ProcessStartInfo
        $info.FileName = $childPowerShell
        $info.Arguments = '-NoProfile -File "' + $bridgeScript + '"'
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $process = [Diagnostics.Process]::Start($info)
        try {
            $out = $process.StandardOutput.ReadToEndAsync()
            $err = $process.StandardError.ReadToEndAsync()
            if (-not $process.WaitForExit(30000)) { $process.Kill(); throw 'Bridge fixture timed out' }
            [void]$out.GetAwaiter().GetResult()
            [void]$err.GetAwaiter().GetResult()
            return $process.ExitCode
        } finally { $process.Dispose() }
    }
    function Bridge-Hash([byte[]]$Bytes) {
        $hash = [Security.Cryptography.SHA256]::Create()
        try { ([BitConverter]::ToString($hash.ComputeHash($Bytes))).Replace('-', '').ToLowerInvariant() }
        finally { $hash.Dispose() }
    }
}
Describe 'WSL default-shell native payload' {
    BeforeEach {
        $script:bridgeRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $folder = Join-Path $bridgeRoot 'Sexy Shell Config'
        New-Item -ItemType Directory -Force (Join-Path $folder 'installer') | Out-Null
        $script:bridgeMarker = Join-Path $bridgeRoot 'called.txt'
        $script:bridgeCopy = Join-Path $folder 'installer/get-v9.9.9-fixture.ps1'
        $fixture = "param([string]`$DefaultShell, [string]`$Distribution)`n[IO.File]::WriteAllText('$($bridgeMarker.Replace("'", "''"))', (`$DefaultShell + ':' + `$Distribution)); `$global:LASTEXITCODE = 0"
        [IO.File]::WriteAllText($bridgeCopy, $fixture)
        $script:bridgeRecord = Join-Path $folder 'windows.json'
        @{ installer = @{ version = 'v9.9.9'; file = 'get-v9.9.9-fixture.ps1'; sha256 = Bridge-Hash ([IO.File]::ReadAllBytes($bridgeCopy)) } } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $bridgeRecord
        [IO.File]::WriteAllText((Join-Path $folder 'version'), 'v9.9.9')
        # Replace only the OS account-state root for this subprocess fixture.
        $isolated = $bridgePayload.Replace("[Environment]::GetFolderPath('LocalApplicationData')", ("'" + $bridgeRoot.Replace("'", "''") + "'"))
        $script:bridgeScript = Join-Path $bridgeRoot 'bridge.ps1'
        [IO.File]::WriteAllText($bridgeScript, ("`$choice = 'zsh'; `$distribution = 'Debian-Test';`n" + $isolated))
    }
    It 'executes only the checksum-matched local installer with scoped arguments' {
        Invoke-BridgeChild | Should -Be 0
        [IO.File]::ReadAllText($bridgeMarker) | Should -BeExactly 'zsh:Debian-Test'
    }
    It 'fails closed on edited installer bytes' {
        Add-Content -LiteralPath $bridgeCopy '# modified'
        Invoke-BridgeChild | Should -Be 1
        Test-Path -LiteralPath $bridgeMarker | Should -BeFalse
    }
    It 'fails closed on a different installed release without downloading' {
        $record = Get-Content -Raw -LiteralPath $bridgeRecord | ConvertFrom-Json
        $record.installer.version = 'v9.9.8'
        $record | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $bridgeRecord
        Invoke-BridgeChild | Should -Be 1
        Test-Path -LiteralPath $bridgeMarker | Should -BeFalse
    }
    It 'uses the current verified copy of a WSL-only setup, which has no version marker' {
        Remove-Item -LiteralPath (Join-Path (Split-Path $bridgeRecord) 'version')
        Invoke-BridgeChild | Should -Be 0
        [IO.File]::ReadAllText($bridgeMarker) | Should -BeExactly 'zsh:Debian-Test'
        # Still only with matching bytes, and never an older copy instead.
        Add-Content -LiteralPath $bridgeCopy '# modified'
        Remove-Item -LiteralPath $bridgeMarker
        Invoke-BridgeChild | Should -Be 1
        Test-Path -LiteralPath $bridgeMarker | Should -BeFalse
    }
    It 'fails closed without a version marker or a current copy' {
        Remove-Item -LiteralPath (Join-Path (Split-Path $bridgeRecord) 'version')
        @{ installerPrevious = @{ version = 'v9.9.9'; file = 'get-v9.9.9-fixture.ps1'; sha256 = Bridge-Hash ([IO.File]::ReadAllBytes($bridgeCopy)) } } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $bridgeRecord
        Invoke-BridgeChild | Should -Be 1
        Test-Path -LiteralPath $bridgeMarker | Should -BeFalse
    }
}
