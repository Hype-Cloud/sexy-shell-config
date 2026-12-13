# Test-only: PowerShell 7 on Windows (issue #38) on a GitHub-hosted runner,
# x64 or ARM64. Runs the CI build of get.ps1 with -PowerShell -WithTools in a
# console of its own and answers like a person (ConsoleDriver.psm1):
#
#   1. install: WinGet installs the missing native tools and the optional
#      ones (jq, ripgrep, fd, bat, lazygit), SSC's profile is
#      put in place and loaded from PowerShell 7's profile, fonts, Terminal;
#   2. checks: every tool resolves to a native build, a new pwsh loads SSC,
#      the record lists what was installed;
#   3. a second run installs and asks nothing new;
#   4. ssc restore in a new pwsh, with no way to the network: SSC's local
#      copy of this unpublished release's get.ps1 removes the PowerShell 7
#      part (#107);
#   5. get.ps1 -Restore removes the rest, the local copy included; the
#      WinGet packages stay, with a note on each and no uninstall commands (#111).
#
#   pwsh -File tests/windows/Test-NativePowerShell.ps1 -Artifacts DIR
param([Parameter(Mandatory)] [string]$Artifacts)
$ErrorActionPreference = 'Stop'
# Installs real software: only on a disposable GitHub-hosted runner.
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'This test installs software for real and runs only on GitHub-hosted CI runners.' }
Import-Module (Join-Path $PSScriptRoot 'ConsoleDriver.psm1') -Force
$runner = Join-Path $PSScriptRoot 'Start-GetPs1.ps1'
$getPs1 = Join-Path $Artifacts 'get.ps1'
# A temporary folder like that of an account whose name has a space, an
# apostrophe and Czech letters (#108): get.ps1 unpacks its archive there and
# WinGet downloads there, in every phase below.
$unicodeTemp = Join-Path $env:RUNNER_TEMP ('SSC zkou' + [char]0x0161 + 'ka Ji' + [char]0x0159 + [char]0x00ED + "'s temp")
New-Item -ItemType Directory -Force -Path $unicodeTemp | Out-Null
$env:TMP = $unicodeTemp
$env:TEMP = $unicodeTemp
Write-Host "TEMP and TMP: $unicodeTemp"
$failures = [Collections.Generic.List[string]]::new()

# get.ps1's own functions, for the same architecture checks it makes.
$errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($getPs1, [ref]$null, [ref]$errors)
foreach ($function in $ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
    . ([scriptblock]::Create($function.Extent.Text))
}
$architecture = ConvertTo-PackageArchitecture (Get-NativeArchitecture)

function Check([string]$Name, [scriptblock]$Test) {
    try {
        if (& $Test) { Write-Host "PASS $Name" -ForegroundColor Green; return }
        Write-Host "FAIL $Name" -ForegroundColor Red
    } catch {
        Write-Host "FAIL $Name ($_)" -ForegroundColor Red
    }
    $failures.Add($Name)
}
function Run-GetPs1([string]$Phase, [hashtable[]]$Steps, [switch]$Restore) {
    Write-Host "`n=== $Phase" -ForegroundColor Magenta
    $exitFile = Join-Path $env:RUNNER_TEMP "ssc-exit-$([guid]::NewGuid().ToString('N')).txt"
    $arguments = @('-NoProfile', '-File', "`"$runner`"", '-GetPs1', "`"$getPs1`"", '-Artifacts', "`"$Artifacts`"",
        '-ExitFile', "`"$exitFile`"")
    $arguments += $(if ($Restore) { '-Restore' } else { '-PowerShell', '-WithTools' })
    if ($Steps.Count) {
        $result = Invoke-ConsoleSession -FilePath 'powershell.exe' -ArgumentList $arguments -Steps $Steps
    } else {
        $text = (& powershell.exe @($arguments | ForEach-Object { $_.Trim('"') }) 2>&1 | Out-String)
        $result = [pscustomobject]@{ Text = $text; Missing = 0 }
    }
    Write-Host "--- screen of $Phase"
    ($result.Text -split "`n") | Where-Object { $_.Trim() } | ForEach-Object { Write-Host "  | $_" }
    Write-Host "--- end of screen"
    $code = if (Test-Path $exitFile) { [int](Get-Content $exitFile) } else { -1 }
    Check "$Phase`: get.ps1 exit code 0 (got $code)" { $code -eq 0 }
    Check "$Phase`: every expected question was asked" { $result.Missing -eq 0 }
    return $result
}
# A new shell: PATH as Windows gives it to a new window, from the registry.
function Invoke-NewPwsh([string]$Command) {
    $saved = $env:Path
    try {
        $env:Path = Merge-SscPath '' ([Environment]::GetEnvironmentVariable('Path', 'Machine')) ([Environment]::GetEnvironmentVariable('Path', 'User'))
        $pwsh = (Get-Command pwsh -CommandType Application | Select-Object -First 1).Source
        return (& $pwsh -NoLogo -Command $Command *>&1 | Out-String)
    } finally { $env:Path = $saved }
}

$record = Join-Path $env:LOCALAPPDATA 'Sexy Shell Config\windows.json'
$folder = Join-Path $env:LOCALAPPDATA 'Sexy Shell Config\powershell'
New-Item -ItemType Directory -Force (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal') | Out-Null
Write-Host "Native architecture: $architecture"
$packages = @(Get-SscPackageList) + @(Get-SscExtraPackageList)
$before = @{}
foreach ($package in $packages) {
    $found = Find-SscTool $package
    $before[$package.Id] = $found
    Write-Host ("Before: {0,-12} {1}" -f $package.Name, $(if ($found) { "$($found.Path) ($($found.Architecture))" } else { 'missing' }))
}

# 1. Install.
# Custom (#115): every question is asked.
$fresh = Run-GetPs1 'Install' @(
    @{ Expect = 'Setup \[1/2/X, Enter for 1\]'; Send = '2' },
    @{ Expect = 'Register App Installer for your account now\?'; Send = 'y'; Optional = $true },
    @{ Expect = 'Install them now\?'; Send = 'y'; Optional = $true },
    @{ Expect = 'Install the MesloLGS NF fonts'; Send = 'y'; Optional = $true },
    @{ Expect = "Add a Windows Terminal profile 'SSC - PowerShell 7'"; Send = 'y' }
)
Check 'the archive came from the CI build' { $fresh.Text -match 'serving ssc-v0\.0\.0\.tar\.gz from the CI build' }

# 2. Checks, with PATH as a new window would have it (kept for the rest).
$env:Path = Merge-SscPath $env:Path ([Environment]::GetEnvironmentVariable('Path', 'Machine')) ([Environment]::GetEnvironmentVariable('Path', 'User'))
foreach ($package in $packages) {
    $found = Find-SscTool $package
    if ($package.Architectures -notcontains $architecture) {
        Check "$($package.Name) has no $architecture build, so SSC did not install it" { $fresh.Text -match "$($package.Name): no native $architecture build" }
        continue
    }
    # One the runner image had, built for another CPU: SSC keeps it and adds no second copy.
    $earlier = $before[$package.Id]
    if ($earlier -and $earlier.Architecture -and @($architecture, 'other') -notcontains $earlier.Architecture) {
        Check "$($package.Name) was there as $($earlier.Architecture), so SSC left it" { $fresh.Text -match "$([regex]::Escape($package.Name)): .* so it runs emulated" }
        continue
    }
    Check "$($package.Name) is on PATH" { [bool]$found }
    Check "$($package.Name) is a native $architecture build ($($found.Path): $($found.Architecture))" {
        -not $found.Architecture -or $found.Architecture -eq $architecture -or $found.Architecture -eq 'other'
    }
}
$recorded = Get-Content -Raw $record | ConvertFrom-Json
$profilePath = $recorded.powershell.profile
Write-Host "Record: $(Get-Content -Raw $record)"
Check "the record names PowerShell 7's profile ($profilePath)" { $profilePath -and (Test-Path $profilePath) }
Check "the profile has SSC's block" { (Get-Content -Raw $profilePath).Contains((Get-SscProfileBlock)[2]) }
Check "SSC's profile and theme are in its folder" { (Test-Path "$folder\profile.ps1") -and (Test-Path "$folder\ssc.omp.json") }
Check 'every recorded package is one SSC lists' { @($recorded.packages | Where-Object { $packages.Id -notcontains $_ }).Count -eq 0 }
$loaded = Invoke-NewPwsh 'if ((Get-Command Show-SscStatus -ErrorAction Ignore) -and (Get-Command ll -ErrorAction Ignore)) { "ssc-loaded" }; [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture'
Write-Host $loaded
Check 'a new pwsh loads SSC (Show-SscStatus and ll)' { $loaded -match 'ssc-loaded' }
Check "a new pwsh runs as $architecture" { $loaded -match "(?i)\b$architecture\b" }
# Oh My Posh's init sets POSH_* variables and replaces the prompt function.
$prompt = Invoke-NewPwsh '"posh-variables=" + ((Get-ChildItem Env:POSH_*).Name -join ","); "modules=" + ((Get-Module).Name -join ","); "prompt=" + (Get-Command prompt).ScriptBlock.ToString().Trim().Split("`n")[0]'
Write-Host $prompt
Check 'the prompt comes from Oh My Posh' { $prompt -match '(?im)^posh-variables=\S*POSH_|^modules=.*posh' }
$fragment = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\Fragments\Sexy Shell Config\powershell-7.json'
Check 'the Terminal fragment starts pwsh in the home folder with the font' {
    $item = @((Get-Content -Raw $fragment | ConvertFrom-Json).profiles)[0]
    $item.commandline -match '^pwsh\.exe -NoLogo( -NoProfileLoadTime)?$' -and $item.font.face -eq 'MesloLGS NF' -and
        $item.name -eq 'SSC - PowerShell 7' -and $item.startingDirectory -eq '%USERPROFILE%'
}
# The closing lines name the Terminal profile and a restore command one can type.
Check 'the closing line names the Terminal profile' { $fresh.Text -match "Open Windows Terminal to get started, then choose 'SSC - PowerShell 7'" }
# SSC's local copy of get.ps1 (#107): the release's own file, byte for byte.
$copy = Join-Path (Join-Path $env:LOCALAPPDATA 'Sexy Shell Config\installer') $recorded.installer.file
Check 'SSC keeps a local copy of the release''s get.ps1' { Test-Path $copy }
Check 'the local copy is the release''s get.ps1, byte for byte' { (Get-Sha256 $copy) -eq (Get-Sha256 $getPs1) }
Check 'the record names the local copy with its SHA-256' {
    $recorded.installer.file -match '^get-v0\.0\.0-[0-9a-f]{12}\.ps1$' -and $recorded.installer.version -eq 'v0.0.0' -and $recorded.installer.sha256 -eq (Get-Sha256 $copy)
}
# After a success the verified offline command is kept in RECOVERY.txt,
# not printed (#108); the closing lines name SSC's commands and the file.
$recovery = Join-Path (Split-Path $copy) 'RECOVERY.txt'
Check 'RECOVERY.txt holds a restore command that runs the local copy' {
    $note = if (Test-Path $recovery) { [IO.File]::ReadAllText($recovery) } else { '' }
    ($note -replace '\s', '').Contains($recorded.installer.sha256) -and
        ($note -replace '\s', '').Contains('SSCrecoveryinstallerchecksummismatch;nothingwasrun.')
}
Check 'the closing lines name ssc restore and RECOVERY.txt, without the raw command' {
    $fresh.Text -match 'To undo later: ssc restore' -and ($fresh.Text -replace '\s', '').Contains(($recovery -replace '\s', '')) -and
        -not $fresh.Text.Contains('SSC recovery installer checksum mismatch')
}

# Explorer's Run with PowerShell 7 for .ps1 files (#94): SSC's verb for
# this account, run as Explorer would (CreateProcess with its command line,
# %1 replaced), without -NoExit so that the run ends; a path with spaces
# and non-ASCII letters.
$verbKey = 'Software\Classes\SystemFileAssociations\.ps1\shell\SscRunPwsh'
$verb = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("$verbKey\command")
$verbCommand = if ($verb) { "$($verb.GetValue(''))" } else { '' }
Write-Host "Explorer verb: $verbCommand"
Check 'Explorer has Run with PowerShell 7 for .ps1 files, with -NoExit -File and no -Command' {
    $verbCommand -match '^"[^"]+\\pwsh\.exe" -NoLogo -NoExit -File "%1"$' -and $recorded.explorer.command -ceq $verbCommand
}
if ($verbCommand -match '^"([^"]+)" (.*)$') {
    $launcher = $Matches[1]
    $folderName = 'Explorer test ' + [string][char]0x010D + [string][char]0x00E9 + ' x'
    $scriptFolder = Join-Path $env:TEMP $folderName
    New-Item -ItemType Directory -Force $scriptFolder | Out-Null
    $scriptPath = Join-Path $scriptFolder 'run me.ps1'
    $marker = Join-Path $env:TEMP 'ssc-explorer-ran.txt'
    Remove-Item -LiteralPath $marker -ErrorAction Ignore
    # The marker's path comes from the environment: TEMP has an apostrophe.
    [IO.File]::WriteAllText($scriptPath, 'Set-Content -LiteralPath $env:SSC_EXPLORER_MARKER -Value $PSCommandPath -Encoding utf8')
    $start = [Diagnostics.ProcessStartInfo]::new($launcher, ($Matches[2] -replace ' -NoExit', '').Replace('%1', $scriptPath))
    $start.UseShellExecute = $false
    $start.Environment['SSC_EXPLORER_MARKER'] = $marker
    $process = [Diagnostics.Process]::Start($start)
    if (-not $process.WaitForExit(120000)) { $process.Kill() }
    Check 'Run with PowerShell 7 runs a script in a folder with spaces and non-ASCII letters' {
        (Test-Path -LiteralPath $marker) -and (Get-Content -Raw -LiteralPath $marker).Trim() -ceq $scriptPath
    }
}

# 3. Again: nothing new to install or ask.
# Recommended (#115, Enter): the profile question takes its default.
$again = Run-GetPs1 'Second run' @(
    @{ Expect = 'Setup \[1/2/X, Enter for 1\]'; Send = '' }
)
Check 'Recommended asked no routine question' { $again.Text -notmatch "Add a Windows Terminal profile 'SSC - PowerShell 7'\?" }
Check 'the second run installed nothing' { $again.Text -notmatch 'Install them now\?' }
# Missing-only also inside WinGet: asked again for a package it installed in
# step 1, it reports it as installed instead of upgrading it (#74).
$installed = Get-SscPackageList | Where-Object { @($recorded.packages) -contains $_.Id } | Select-Object -First 1
if ($installed) {
    $code = Install-WinGetPackage (Get-WinGetPath) $installed $architecture
    Write-Host "WinGet for the installed $($installed.Id): exit code $code"
    Check "WinGet leaves the installed $($installed.Id) as it is (PACKAGE_ALREADY_INSTALLED)" { $code -eq -1978335135 }
}
Check 'the second run left one block in the profile' {
    ([regex]::Matches((Get-Content -Raw $profilePath), [regex]::Escape((Get-SscProfileBlock)[0]))).Count -eq 1
}

# 4. ssc restore from the profile, offline: v0.0.0 is not published, and
# the proxy goes nowhere, so only the local copy can do it (#107).
Write-Host "`n=== ssc restore (offline, local copy)" -ForegroundColor Magenta
$offline = Invoke-NewPwsh ('$env:HTTPS_PROXY = ''http://127.0.0.1:9''; $env:HTTP_PROXY = ''http://127.0.0.1:9''; ' +
    'function global:Read-Host { ''y'' }; ssc restore; "ssc-restore-exit=$LASTEXITCODE"')
($offline -split "`n") | Where-Object { $_.Trim() } | ForEach-Object { Write-Host "  | $_" }
Check 'ssc restore ran the local copy without the network' { $offline -match 'ssc-restore-exit=0' -and $offline -notmatch 'Downloading|404|Could not download' }
Check 'ssc restore removed the PowerShell 7 part' { $offline -match "SSC's PowerShell 7 changes on Windows are removed\." }
Check "the profile has no SSC block" { -not (Test-Path $profilePath) -or -not (Get-Content -Raw $profilePath).Contains((Get-SscProfileBlock)[0]) }
Check "SSC's profile files are removed" { -not (Test-Path "$folder\profile.ps1") }
Check 'the PowerShell 7 Terminal profile is removed' { -not (Test-Path $fragment) }
Check "Explorer's Run with PowerShell 7 is removed" { -not [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($verbKey) }
Check 'the local copy stays while the record has more to undo' { -not (Test-Path $record) -or (Test-Path $copy) }

# 5. The rest with get.ps1 -Restore.
$restore = Run-GetPs1 'Restore' @() -Restore
Check 'the record is removed' { -not (Test-Path $record) }
Check 'the local copy and its folder are removed' { -not (Test-Path (Split-Path $copy)) }
$notes = "$($offline)`n$($restore.Text)"
Check 'no restore prints a WinGet uninstall command (#111)' { $notes -notmatch 'winget uninstall' }
if (@($recorded.packages).Count) {
    Check 'the WinGet packages stay, each with a note' {
        $first = @($recorded.packages)[0]
        $notes -match "\($([regex]::Escape($first))\): (keep it|optional)" -and (Find-SscTool ($packages | Where-Object Id -eq $first))
    }
}

if ($failures.Count) {
    Write-Host "`n$($failures.Count) check(s) failed:" -ForegroundColor Red
    $failures | ForEach-Object { Write-Host "  - $_" }
    throw "$($failures.Count) check(s) failed."
}
Write-Host "`nAll checks passed ($architecture)." -ForegroundColor Green
