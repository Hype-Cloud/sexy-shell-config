# The checksum block in docs/INSTALLATION.md (section Windows), run as
# written: it must report success only for a complete download whose SHA-256
# matches SHA256SUMS, never run what it downloads, and stop on any failure,
# also when files from an earlier attempt are still there. Downloads are
# mocks (Invoke-RestMethod, which irm names).
#
#   Invoke-Pester -Path tests/powershell

BeforeAll {
    $docs = Get-Content -Raw (Join-Path $PSScriptRoot '../../docs/INSTALLATION.md')
    $blocks = [regex]::Matches($docs, '(?s)```powershell\r?\n(& \{.*?)\r?\n```') |
        ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -match 'SHA256SUMS' }
    if (@($blocks).Count -ne 1) { throw "expected one checksum block in INSTALLATION.md, found $(@($blocks).Count)" }
    $script:Check = [scriptblock]::Create(@($blocks)[0])
    # What the installer would do if the block ran it: a file next to it.
    $script:Installer = "Set-Content -LiteralPath (Join-Path `$PSScriptRoot 'executed.txt') -Value ran"

    function Get-TextSha256([string]$Text) {
        $sha = [Security.Cryptography.SHA256]::Create()
        try { return (-join ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text)) | ForEach-Object { $_.ToString('x2') })) }
        finally { $sha.Dispose() }
    }
    function Get-Sums([string]$Hash) { "$(Get-TextSha256 'archive')  ssc-v9.9.9.tar.gz`n$Hash  get.ps1`n" }
    # The release as the mock serves it: file name -> content; $null fails that download.
    function Set-Release([hashtable]$Files) { $script:Release = $Files }
    function Write-Folder([hashtable]$Files) {
        foreach ($name in $Files.Keys) { [IO.File]::WriteAllText((Join-Path $script:Folder $name), $Files[$name]) }
    }
}

Describe 'The SHA-256 check for get.ps1 in INSTALLATION.md' {
    BeforeEach {
        $script:Folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:Folder | Out-Null
        Push-Location $script:Folder
        $script:output = $null
        Mock Invoke-RestMethod {
            $name = ($Uri -split '/')[-1]
            if (-not $script:Release.ContainsKey($name)) { throw "unexpected download: $Uri" }
            # As Invoke-RestMethod fails: a terminating error.
            if ($null -eq $script:Release[$name]) { throw "Response status code does not indicate success: 404 ($name)." }
            if ($script:Release[$name] -ne '<nothing>') {
                [IO.File]::WriteAllText((Join-Path (Get-Location).Path $OutFile), $script:Release[$name])
            }
        }
    }
    AfterEach { Pop-Location }

    It 'reports a match and runs nothing' {
        Set-Release @{ 'get.ps1' = $Installer; 'SHA256SUMS' = (Get-Sums (Get-TextSha256 $Installer)) }
        $output = & $Check
        $output | Should -Be 'ssc-get.ps1 matches SHA256SUMS.'
        Test-Path 'executed.txt' | Should -BeFalse
        Should -Invoke Invoke-RestMethod -Times 2
    }
    It 'stops when <Failed> cannot be downloaded, even with a matching pair from an earlier attempt' -ForEach @(
        @{ Failed = 'get.ps1' }, @{ Failed = 'SHA256SUMS' }
    ) {
        Write-Folder @{ 'ssc-get.ps1' = $Installer; 'SHA256SUMS' = (Get-Sums (Get-TextSha256 $Installer)) }
        $release = @{ 'get.ps1' = $Installer; 'SHA256SUMS' = (Get-Sums (Get-TextSha256 $Installer)) }
        $release[$Failed] = $null
        Set-Release $release
        { $script:output = & $Check } | Should -Throw '*404*'
        $script:output | Should -BeNullOrEmpty
        Test-Path 'executed.txt' | Should -BeFalse
    }
    It 'stops when downloads leave no files, and does not check the files of an earlier attempt' {
        Write-Folder @{ 'ssc-get.ps1' = $Installer; 'SHA256SUMS' = (Get-Sums (Get-TextSha256 $Installer)) }
        Set-Release @{ 'get.ps1' = '<nothing>'; 'SHA256SUMS' = '<nothing>' }
        { $script:output = & $Check } | Should -Throw
        $script:output | Should -BeNullOrEmpty
    }
    It 'stops at the first read error ($ErrorActionPreference = Stop), not later' {
        Set-Release @{ 'get.ps1' = $Installer; 'SHA256SUMS' = '<nothing>' }  # The download wrote no file.
        $message = try { & $Check; 'no error' } catch { $_.Exception.Message }
        $message | Should -Not -Be 'no error'
        $message | Should -Not -BeLike '*no line for get.ps1*'  # Get-Content's own error stopped it.
    }
    It 'stops when SHA256SUMS has no line for get.ps1' {
        Set-Release @{ 'get.ps1' = $Installer; 'SHA256SUMS' = "$(Get-TextSha256 'archive')  ssc-v9.9.9.tar.gz`n" }
        { $script:output = & $Check } | Should -Throw '*no line for get.ps1*'
        $script:output | Should -BeNullOrEmpty
    }
    It 'stops when get.ps1 does not match' {
        Set-Release @{ 'get.ps1' = "$Installer # changed"; 'SHA256SUMS' = (Get-Sums (Get-TextSha256 $Installer)) }
        { $script:output = & $Check } | Should -Throw '*does not match*'
        $script:output | Should -BeNullOrEmpty
        Test-Path 'executed.txt' | Should -BeFalse
    }
}
