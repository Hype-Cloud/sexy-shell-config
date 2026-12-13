# Test-only: the Windows integration scenario on a GitHub-hosted Windows
# runner with real WSL2. Each phase runs the CI build of get.ps1 in a console
# of its own and answers its questions like a person (ConsoleDriver.psm1):
#
#   1. fresh install (#93): get.ps1 installs the distribution from
#      Microsoft's catalog, prepares it as root before any account exists,
#      runs its own first-run setup, which creates a non-root user, and the
#      shell after it ends by itself (no exit typed); get.ps1 hands over to
#      get.sh, which installs SSC and its packages, makes Zsh the new
#      account's login shell, then the fonts and the Windows Terminal fragment;
#   2. checks: WSL2 (not WSL1), the Linux user, SSC and its tools, Zsh as
#      login shell and in a plain wsl session, the first-run file removed,
#      the backup, the Windows files and records;
#   3. a second install over the first (an update of the same version);
#   3a. ssc default-shell natively and through the WSL bridge (#94);
#   3b. a cancel at get.sh's menu, with a space in TMPDIR (audit SSC-A05):
#      no Windows question, no temporary file left;
#   4. restore inside Linux through get.ps1 (get.sh option 2);
#   5. get.ps1 -Restore for the Windows parts.
#
#   pwsh -File tests/windows/Test-WslIntegration.ps1 -Shell powershell.exe -Distribution Debian -Artifacts DIR
param(
    [Parameter(Mandatory)] [ValidateSet('powershell.exe', 'pwsh')] [string]$Shell,
    [Parameter(Mandatory)] [ValidateSet('Ubuntu', 'Debian')] [string]$Distribution,
    [Parameter(Mandatory)] [string]$Artifacts
)
$ErrorActionPreference = 'Stop'
# Installs real software: only on a disposable GitHub-hosted runner.
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'This test installs software for real and runs only on GitHub-hosted CI runners.' }
Import-Module (Join-Path $PSScriptRoot 'ConsoleDriver.psm1') -Force
$runner = Join-Path $PSScriptRoot 'Start-GetPs1.ps1'
# The files get.ps1 is run from (#108): a copy in a folder whose name has a
# space, an apostrophe and Czech letters, passed to Start-GetPs1.ps1 as a
# relative path from powershell.exe and as an absolute one from pwsh. The
# shim inside WSL must still serve them, or curl gets 404 from GitHub.
$unicodeName = 'SSC zkou' + [char]0x0161 + 'ka Ji' + [char]0x0159 + [char]0x00ED + "'s build"
$launchFolder = Join-Path $env:RUNNER_TEMP $unicodeName
New-Item -ItemType Directory -Force -Path $launchFolder | Out-Null
Get-ChildItem -LiteralPath $Artifacts -File | Copy-Item -Destination $launchFolder
Set-Location -LiteralPath $env:RUNNER_TEMP
$launchArtifacts = if ($Shell -eq 'powershell.exe') { ".\$unicodeName" } else { $launchFolder }
$getPs1 = Join-Path $launchArtifacts 'get.ps1'
Write-Host "Start-GetPs1.ps1 gets -Artifacts $launchArtifacts (working directory $env:RUNNER_TEMP)"
$user = 'tester'
$password = 'Ssc-' + [guid]::NewGuid().ToString('N').Substring(0, 12)
# sudo, and sudo-rs (Ubuntu 26.04), ask in different words.
$sudo = @{ Expect = "\[sudo\] password for ${user}:|\[sudo: authenticate\] Password:"; Send = $password; Secret = $true }
$env:WSL_UTF8 = '1'
$failures = [Collections.Generic.List[string]]::new()

function Check([string]$Name, [scriptblock]$Test) {
    try {
        if (& $Test) { Write-Host "PASS $Name" -ForegroundColor Green; return }
        Write-Host "FAIL $Name" -ForegroundColor Red
    } catch {
        Write-Host "FAIL $Name ($_)" -ForegroundColor Red
    }
    $failures.Add($Name)
}
# One argument as the Windows C runtime parses it: quoted when needed, with
# the backslashes before a quote doubled and the quote escaped.
function ConvertTo-NativeArgument([string]$Text) {
    if ($Text -and $Text -notmatch '[\s"]') { return $Text }
    $escaped = $Text -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1'
    return '"' + $escaped + '"'
}
# wsl.exe with ARGUMENTS (and INPUT on standard input), bounded: after
# SECONDS its whole process tree is ended and the check fails with what it
# printed so far, instead of the job hanging until its own timeout.
function Invoke-Wsl([string[]]$Arguments, [string]$InputText = $null, [int]$Seconds = 300) {
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = 'wsl.exe'
    $start.Arguments = ($Arguments | ForEach-Object { ConvertTo-NativeArgument $_ }) -join ' '
    $start.UseShellExecute = $false
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.RedirectStandardInput = $true
    $process = [Diagnostics.Process]::Start($start)
    $out = $process.StandardOutput.ReadToEndAsync()
    $err = $process.StandardError.ReadToEndAsync()
    if ($InputText) { $process.StandardInput.Write($InputText) }
    $process.StandardInput.Close()
    $code = if ($process.WaitForExit($Seconds * 1000)) { $process.WaitForExit(); $process.ExitCode } else {
        & "$env:SystemRoot\System32\taskkill.exe" /T /F /PID $process.Id 2>&1 | Out-Null
        Write-Host "  wsl.exe $($start.Arguments) did not end within $Seconds seconds; ended."
        -1
    }
    $text = ("$($out.Result)$($err.Result)" -replace "`0", '').TrimEnd()
    return [pscustomobject]@{ Code = $code; Text = $text }
}
function Linux([string]$Command) {
    # As the distribution's default user (the one get.ps1 installed for).
    return Invoke-Wsl @('--distribution', $Distribution, '--exec', 'bash', '-c', $Command)
}
function Run-GetPs1([string]$Phase, [hashtable[]]$Steps, [switch]$Restore) {
    Write-Host "`n=== $Phase ($Shell)" -ForegroundColor Magenta
    $exitFile = Join-Path $env:RUNNER_TEMP "ssc-exit-$([guid]::NewGuid().ToString('N')).txt"
    $arguments = @('-NoProfile', '-File', "`"$runner`"", '-GetPs1', "`"$getPs1`"", '-Artifacts', "`"$launchArtifacts`"",
        '-ExitFile', "`"$exitFile`"")
    if ($Restore) { $arguments += '-Restore' } else { $arguments += @('-Distribution', $Distribution) }
    if ($Steps.Count) {
        $result = Invoke-ConsoleSession -FilePath $Shell -ArgumentList $arguments -Steps $Steps -Always @($sudo)
    } else {
        # Nothing to answer: run it directly, its output goes to the log.
        $text = (& $Shell @($arguments | ForEach-Object { $_.Trim('"') }) 2>&1 | Out-String)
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

$fontFolder = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
$fragment = Join-Path $env:LOCALAPPDATA "Microsoft\Windows Terminal\Fragments\Sexy Shell Config\$($Distribution.ToLowerInvariant()).json"
$record = Join-Path $env:LOCALAPPDATA 'Sexy Shell Config\windows.json'
$fontKey = 'HKCU:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts'
# Windows Terminal is not on the runner. Its folder makes get.ps1 offer the
# fragment; whether the Terminal loads it is not tested here.
New-Item -ItemType Directory -Force (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal') | Out-Null

# A continuation left from an earlier run must be cleared when get.ps1 starts.
$runOnce = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce'
if (-not (Test-Path $runOnce)) { New-Item -Path $runOnce -Force | Out-Null }
Set-ItemProperty -Path $runOnce -Name SexyShellConfigResume -Value 'powershell.exe -Command "exit"'

# 1. Fresh install.
# Custom (#115): every question is asked. -Distribution names the fresh
# installation, which is its consent (#93): no install question.
$fresh = Run-GetPs1 'Fresh install' @(
    @{ Expect = 'Setup \[1/2/X, Enter for 1\]'; Send = '2' },
    # Ubuntu suggests the Windows user name: backspaces clear it first.
    @{ Expect = '(Enter new UNIX username|Create a default Unix user account):'; Send = ("`b" * 40) + $user },
    @{ Expect = 'New password:'; Send = $password; Secret = $true },
    @{ Expect = 'Retype new password:'; Send = $password; Secret = $true },
    # Ubuntu's optional usage reports, pre-filled with y: cleared and declined.
    @{ Expect = '\[Y/n/e\]:'; Send = ("`b" * 5) + 'n'; Optional = $true },
    # No Linux prompt to leave: the shell after the account setup ends by itself.
    @{ Expect = 'Your Linux account is ready\. The Sexy Shell Config setup continues in Windows\.'; NoInput = $true },
    @{ Expect = 'Install curl in .* with apt'; Send = 'y'; Optional = $true },
    @{ Expect = 'Your choice \[1/2/X, Enter for 1\]'; Send = '1' },
    @{ Expect = 'Use Nano as your default terminal editor\?'; Send = '' },
    @{ Expect = 'Install it with APT now\?'; Send = 'y'; Optional = $true },
    @{ Expect = 'Install the MesloLGS NF fonts'; Send = 'y' },
    # Windows Terminal's own profile when it opens Zsh, else SSC's (#109).
    @{ Expect = 'Add a Windows Terminal profile|Use the MesloLGS NF font in Windows Terminal''s own profile'; Send = 'y' },
    # Asked only when Windows Terminal's settings exist; declined (the default):
    # one question, or a menu when PowerShell is a choice too (#108).
    @{ Expect = 'the default profile for new Windows Terminal windows|Default profile \[1-[0-9]+, Enter for [0-9]+\]'; Send = ''; Optional = $true }
)
Check 'the release downloads came from the CI build' { $fresh.Text -match 'serving get\.sh from the CI build' -and $fresh.Text -match "serving ssc-v0\.0\.0\.tar\.gz" }

# 2. Checks.
$list = (& wsl.exe --list --verbose 2>&1 | ForEach-Object { "$_" -replace "`0", '' }) -join "`n"
Write-Host $list
Check "$Distribution runs as WSL2 in wsl --list" { $list -match "(?m)^\*?\s*$Distribution\s+\S+\s+2\s*$" }
Check 'the kernel is the WSL2 kernel' { (Linux 'uname -r').Text -match 'microsoft-standard-WSL2' }
Check "the default user is $user, not root" { (Linux 'id -un').Text.Trim() -eq $user -and (Linux 'id -u').Text.Trim() -ne '0' }
$uid = (Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss' | ForEach-Object { Get-ItemProperty $_.PSPath } |
    Where-Object DistributionName -eq $Distribution).DefaultUid
Check "WSL's registry has a non-root default user ($uid)" { $uid -gt 0 }
Check 'SSC v0.0.0 is installed' { (Linux 'cat ~/.local/share/ssc/version').Text.Trim() -eq 'v0.0.0' }
Check 'SSC state exists' { (Linux 'test -f ~/.local/share/ssc/state.json').Code -eq 0 }
Check 'zsh, git, fzf and fastfetch are installed' { (Linux 'command -v zsh && command -v git && command -v fzf && command -v fastfetch').Code -eq 0 }
Check 'an interactive Zsh loads p10k, tips and myip' {
    (Linux 'TERM=xterm-256color zsh -lic ''(( $+functions[p10k] && $+functions[tips] && $+aliases[myip] ))''').Code -eq 0
}
Check 'the first run was prepared as root before the account existed' { $fresh.Text -match "Preparing $Distribution for SSC before your Linux account exists" }
Check 'no first-run handoff file is left' { (Linux 'ls /etc/profile.d | grep -c ^00-ssc-first-run').Text.Trim() -eq '0' }
Check 'the login shell of the new account is Zsh' { (Linux "getent passwd $user | cut -d: -f7").Text.Trim() -match '^(/usr)?/bin/zsh$' }
Check 'SSC noted the new account and the shell it had' {
    $state = (Linux 'cat /var/lib/sexy-shell-config/wsl-first-run').Text
    $state -match "(?m)^account=$uid$" -and $state -match '(?m)^login-shell=changed /bin/bash (/usr)?/bin/zsh$'
}
Check 'the summary says what SSC did with the login shell' {
    # Said once in full, then one line in the summary; no internal marker (#108).
    $fresh.Text -match 'Zsh is now the login shell of the account created' -and $fresh.Text -match 'SSC changed only this new account' -and
        $fresh.Text -match 'Login shell: Bash -> Zsh' -and $fresh.Text -notmatch '(?m)^changed='
}
Check 'a plain wsl session (the ordinary way in) starts Zsh as a login shell' {
    $probe = (Invoke-Wsl @('--distribution', $Distribution) "echo SSC-PROBE:`$0:`$(id -un)`nexit`n" 120).Text
    $probe -match "SSC-PROBE:-zsh:$user"
}
Check 'the backup folder exists' { (Linux 'ls ~/"SSC Backups"').Code -eq 0 }
Check 'the Fastfetch greeting works in a real login shell' {
    $repo = (Invoke-Wsl @('--distribution', $Distribution, '--exec', 'wslpath', '-a', (Resolve-Path "$PSScriptRoot\..\..").Path) -Seconds 60).Text.Trim()
    $greeting = Linux "cd '$repo' && python3 tests/startup_check.py --summary-only"
    if ($greeting.Code -ne 0) {
        # Static assertion labels only, never raw greeting/profile output or
        # machine identifiers. Previously the wrapper hid every failing case.
        $labels = @($greeting.Text -split "`r?`n" | Where-Object { $_ -match '^FAIL ' })
        if ($labels.Count) { $labels | ForEach-Object { Write-Host "  Startup assertion: $_" } }
        else { Write-Host "  Startup check ended without assertion labels (exit $($greeting.Code))." }
    }
    $greeting.Code -eq 0
}
foreach ($font in 'MesloLGS NF Regular', 'MesloLGS NF Bold', 'MesloLGS NF Italic', 'MesloLGS NF Bold Italic') {
    Check "font $font is installed for the user and registered" {
        (Test-Path (Join-Path $fontFolder "$font.ttf")) -and (Get-ItemProperty $fontKey)."$font (TrueType)" -eq (Join-Path $fontFolder "$font.ttf")
    }
}
Check 'the font files are the ones in the SSC archive' {
    $archived = Join-Path $env:RUNNER_TEMP 'ssc-fonts'
    New-Item -ItemType Directory -Force $archived | Out-Null
    & "$env:SystemRoot\System32\tar.exe" -xzf (Join-Path $Artifacts 'ssc-v0.0.0.tar.gz') -C $archived 'ssc-v0.0.0/fonts/meslo'
    (Get-FileHash (Join-Path $fontFolder 'MesloLGS NF Regular.ttf')).Hash -eq
        (Get-FileHash (Join-Path $archived 'ssc-v0.0.0\fonts\meslo\MesloLGS NF Regular.ttf')).Hash
}
# Which profile SSC used (#109): Windows Terminal's own, with SSC's font
# only, when SSC could identify it; else SSC's own. The runner decides
# (whether WSL wrote a profile with a GUID for the registration).
$entry = @((Get-Content -Raw $record | ConvertFrom-Json).profiles)[0]
$native = "$($entry.kind)" -eq 'wsl-native'
Write-Host "Terminal profile used: $(if ($native) { "Windows Terminal's own ($($entry.label))" } else { "SSC's own" })"
# Diagnostics (#109): what WSL recorded for this registration on the runner
# (hosted runner data, nothing personal), to see why SSC could not use it.
foreach ($key in @(Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss' -ErrorAction Ignore)) {
    $values = Get-ItemProperty -LiteralPath $key.PSPath -ErrorAction Ignore
    if (-not $values -or "$($values.DistributionName)" -ne $Distribution) { continue }
    $path = if ($values.PSObject.Properties['TerminalProfilePath']) { "$($values.TerminalProfilePath)" } else { '' }
    Write-Host "WSL registration $($key.PSChildName): TerminalProfilePath '$path'"
    if ($path -and (Test-Path -LiteralPath ([Environment]::ExpandEnvironmentVariables($path)))) {
        Write-Host ([IO.File]::ReadAllText([Environment]::ExpandEnvironmentVariables($path)))
    }
}
if ($native) { $fragment = "$($entry.file)" }
$profileLabel = if ($native) { "$($entry.label)" } else { "SSC - $Distribution" }
Check 'the Terminal fragment is valid and complete' {
    $json = Get-Content -Raw $fragment | ConvertFrom-Json
    $item = @($json.profiles)[0]
    if ($native) {
        "$($item.updates)" -eq "$($entry.guid)" -and $item.font.face -eq 'MesloLGS NF' -and @($item.PSObject.Properties).Count -eq 2 -and
            $fresh.Text -match ([regex]::Escape("Windows Terminal profile '$profileLabel' uses the MesloLGS NF font now")) -and $fresh.Text -notmatch "Windows Terminal profile added: 'SSC - "
    } else {
        $item.guid -match '^\{[0-9a-f-]{36}\}$' -and $item.name -eq "SSC - $Distribution" -and
            $item.commandline -eq "wsl.exe --distribution $Distribution --cd ~ --exec /usr/bin/zsh -l" -and $item.font.face -eq 'MesloLGS NF'
    }
}
Check 'the record lists four fonts and the fragment' {
    $saved = Get-Content -Raw $record | ConvertFrom-Json
    @($saved.fonts).Count -eq 4 -and @($saved.profiles).Count -eq 1 -and @($saved.profiles)[0].file -eq $fragment -and
        @($saved.fonts | Where-Object { $_.sha256 -match '^[0-9a-f]{64}$' }).Count -eq 4
}
# SSC's local copy of get.ps1 for -Restore without the network (#107).
$copyEntry = (Get-Content -Raw $record | ConvertFrom-Json).installer
$copy = Join-Path (Join-Path $env:LOCALAPPDATA 'Sexy Shell Config\installer') $copyEntry.file
Check 'SSC keeps a local copy of the release''s get.ps1, byte for byte' {
    $sha = { param($Path) [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([IO.File]::ReadAllBytes($Path))).Replace('-', '').ToLowerInvariant() }
    (Test-Path $copy) -and (& $sha $copy) -eq (& $sha (Join-Path $launchFolder 'get.ps1')) -and $copyEntry.file -match '^get-v0\.0\.0-[0-9a-f]{12}\.ps1$' -and $copyEntry.version -eq 'v0.0.0' -and $copyEntry.sha256 -eq (& $sha $copy).ToLowerInvariant()
}
Check 'declining the default profile left the Terminal default alone' {
    -not (Get-Content -Raw $record | ConvertFrom-Json).terminal
}
Check 'the earlier automatic continuation was cleared at start' {
    -not (Get-ItemProperty $runOnce -ErrorAction Ignore).SexyShellConfigResume
}
$guid = "$($entry.guid)"

# 3. The same installation again.
# Recommended (#115, Enter): no routine question here or in get.sh; the
# Terminal default is still asked.
$again = Run-GetPs1 'Second install' @(
    @{ Expect = 'Setup \[1/2/X, Enter for 1\]'; Send = '' },
    @{ Expect = 'the default profile for new Windows Terminal windows|Default profile \[1-[0-9]+, Enter for [0-9]+\]'; Send = ''; Optional = $true }
)
Check 'the second run did not ask about fonts again' { $again.Text -notmatch 'Install the MesloLGS NF fonts' }
Check 'the second run did not reinstall the distribution' { $again.Text -notmatch "Installing $Distribution \(" }
Check 'Recommended reached get.sh: no menu or Nano question there' {
    $again.Text -match 'Recommended setup: installing or updating SSC\.' -and $again.Text -notmatch 'Your choice \[1/2/X|Use Nano as your default terminal editor\?'
}
Check 'the second run left the login shell as decided' { $again.Text -notmatch 'Zsh is now the login shell' }
Check 'the profile keeps its GUID' { (Test-Path $fragment) -and "$(@((Get-Content -Raw $record | ConvertFrom-Json).profiles)[0].guid)" -eq $guid }
Check 'the record still lists four fonts and one fragment' {
    $saved = Get-Content -Raw $record | ConvertFrom-Json
    @($saved.fonts).Count -eq 4 -and @($saved.profiles).Count -eq 1
}
Check 'SSC is still installed' { (Linux 'test -f ~/.local/share/ssc/state.json').Code -eq 0 }

# 3a. ssc default-shell (#94) with a settings file shaped like Windows
# Terminal's (comments included): chosen natively from SSC's verified local
# copy of get.ps1, then shown and restored from Zsh's script in WSL, which
# goes through native Windows PowerShell and the same copy, not Linux pwsh.
# The runner image may have a Windows Terminal settings file already: then
# that one is used (get.ps1 refuses to guess between two) and its bytes are
# put back afterwards; otherwise the unpackaged location gets the fixture.
$terminalCandidates = @(foreach ($relative in 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json',
        'Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json', 'Microsoft\Windows Terminal\settings.json') {
    $candidate = Join-Path $env:LOCALAPPDATA $relative
    if (Test-Path -LiteralPath $candidate -PathType Leaf) { $candidate }
})
Check 'at most one Windows Terminal settings file exists on the runner' { $terminalCandidates.Count -le 1 }
$terminalSettings = if ($terminalCandidates.Count) { $terminalCandidates[0] } else { Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\settings.json' }
$terminalOriginal = if ($terminalCandidates.Count) { [IO.File]::ReadAllBytes($terminalSettings) } else { $null }
# The hosted runner's own Windows Terminal runs during this phase (it hosts
# the runner's console: stopping it shuts the runner down) and rewrites a
# settings file that lacks its generated profiles, in its own format. So the
# fixture is the runner's own file when it has one, with Windows PowerShell
# as its default: Terminal has nothing to add to that.
$terminalBefore = "{`r`n    // runner fixture`r`n    `"defaultProfile`": `"{61c54bbd-c2c6-5271-96e7-009a87ff44bf}`",`r`n    `"profiles`": { `"list`": [] }`r`n}`r`n"
if ($terminalOriginal) {
    $ownText = (New-Object Text.UTF8Encoding $false).GetString($terminalOriginal)
    $ownDefault = [regex]::Matches($ownText, '"defaultProfile"\s*:\s*"[^"]*"')
    if ($ownDefault.Count -eq 1) {
        $terminalBefore = $ownText.Substring(0, $ownDefault[0].Index) + '"defaultProfile": "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}"' + $ownText.Substring($ownDefault[0].Index + $ownDefault[0].Length)
    }
}
[IO.File]::WriteAllText($terminalSettings, $terminalBefore)
Write-Host "`n=== Default shell ($Shell)" -ForegroundColor Magenta
$choose = Invoke-ConsoleSession -FilePath $Shell -ArgumentList @('-NoProfile', '-File', "`"$copy`"", '-DefaultShell', 'zsh', '-Distribution', $Distribution) -Steps @(
    @{ Expect = 'the default profile for new Windows Terminal windows'; Send = 'y' }
)
($choose.Text -split "`n") | Where-Object { $_.Trim() } | ForEach-Object { Write-Host "  | $_" }
Check 'native default-shell zsh asked once and made SSC''s profile the Terminal default' {
    $choose.Missing -eq 0 -and [IO.File]::ReadAllText($terminalSettings) -match [regex]::Escape("`"defaultProfile`": `"$guid`"")
}
$shown = Linux 'sh ~/.ssc-default-shell.sh show'
Write-Host $shown.Text
Check 'from WSL, default-shell show names SSC''s profile through native Windows' {
    $shown.Code -eq 0 -and $shown.Text -match ([regex]::Escape("New Windows Terminal tabs open '$profileLabel'"))
}
$back = Linux 'sh ~/.ssc-default-shell.sh restore'
Write-Host $back.Text
$restored = [IO.File]::ReadAllBytes($terminalSettings)
$expected = (New-Object Text.UTF8Encoding $false).GetBytes($terminalBefore)
Write-Host "default-shell restore: exit $($back.Code); $($restored.Length) bytes now, $($expected.Length) expected"
for ($i = 0; $i -lt [Math]::Min($restored.Length, $expected.Length); $i++) {
    if ($restored[$i] -ne $expected[$i]) {
        $from = [Math]::Max(0, $i - 24)
        Write-Host "first difference at byte $i; now: $([Text.Encoding]::UTF8.GetString($restored, $from, [Math]::Min(64, $restored.Length - $from)) -replace "`r", '\r' -replace "`n", '\n')"
        break
    }
}
$terminalRunning = @(Get-Process -Name WindowsTerminal, WindowsTerminalPreview -ErrorAction Ignore)
if ($terminalRunning.Count) { Write-Host "Windows Terminal runs on this runner ($($terminalRunning.Count) process(es)); it may rewrite its settings." }
Check 'from WSL, default-shell restore exits 0' { $back.Code -eq 0 }
Check 'from WSL, default-shell restore sets the earlier default back byte for byte' {
    [Convert]::ToBase64String($restored) -ceq [Convert]::ToBase64String($expected)
}
Check 'default-shell left the profile, its record entry and SSC in WSL in place' {
    (Test-Path $fragment) -and @((Get-Content -Raw $record | ConvertFrom-Json).profiles).Count -eq 1 -and
        -not (Get-Content -Raw $record | ConvertFrom-Json).terminal -and (Linux 'test -f ~/.local/share/ssc/state.json').Code -eq 0
}
if ($terminalOriginal) { [IO.File]::WriteAllBytes($terminalSettings, $terminalOriginal) } else { Remove-Item -LiteralPath $terminalSettings -Force }

# 3b. Cancel at get.sh's menu on an installed distribution, with a space in
# TMPDIR inside Linux (passed through WSLENV): the old state.json must not
# count as a finished installation.
$tmp = '/tmp/ssc test dir'
Linux "mkdir -p '$tmp'" | Out-Null
$savedTmp = $env:TMPDIR; $savedWslEnv = $env:WSLENV
$env:TMPDIR = $tmp
$env:WSLENV = (@($env:WSLENV, 'TMPDIR/u') | Where-Object { $_ }) -join ':'
try {
    $cancel = Run-GetPs1 'Cancel on an installed distribution' @(
        @{ Expect = 'Setup \[1/2/X, Enter for 1\]'; Send = '2' },
        @{ Expect = 'Your choice \[1/2/X, Enter for 1\]'; Send = 'x' })
} finally { $env:TMPDIR = $savedTmp; $env:WSLENV = $savedWslEnv }
Check 'the cancel says so and offers no Windows changes' {
    $cancel.Text -match "Canceled in $Distribution" -and $cancel.Text -notmatch 'Add a Windows Terminal profile|Install the MesloLGS NF fonts|Done\.'
}
Check 'the cancel left no temporary file in a TMPDIR with a space' { (Linux "ls -A '$tmp' | wc -l").Text.Trim() -eq '0' }
Check 'SSC is still installed after the cancel' { (Linux 'test -f ~/.local/share/ssc/state.json').Code -eq 0 }
Check 'explicit cancel discarded this setup intent without leaving unfinished pending work' {
    -not (Test-Path (Join-Path $env:LOCALAPPDATA 'Sexy Shell Config\pending-install.json'))
}

# 4. Restore inside Linux, through get.ps1 and get.sh's option 2.
$linuxRestore = Run-GetPs1 'Restore in Linux' @(
    @{ Expect = 'Setup \[1/2/X, Enter for 1\]'; Send = '2' },
    @{ Expect = 'Your choice \[1/2/X, Enter for 1\]'; Send = '2' },
    @{ Expect = 'Restore your original shell configuration\? \[y/N\]'; Send = 'y' },
    # Asked by get.ps1 before it changes the login shell back (#93).
    @{ Expect = 'Set /bin/bash back as its login shell\? \[Y/n\]'; Send = 'y' }
)
Check 'the Linux restore did not offer Windows fonts or a profile' {
    $linuxRestore.Text -match 'is restored, so no Windows fonts' -and $linuxRestore.Text -notmatch 'Add a Windows Terminal profile'
}
Check 'SSC state is gone after the restore' { (Linux 'test -e ~/.local/share/ssc/state.json').Code -ne 0 }
Check 'the account has its login shell from before SSC again' {
    $linuxRestore.Text -match 'login shell from before SSC again' -and (Linux "getent passwd $user | cut -d: -f7").Text.Trim() -eq '/bin/bash'
}
Check 'SSC files are gone from the home folder' { (Linux 'test ! -e ~/.p10k.zsh').Code -eq 0 }
Check 'the backups are kept' { (Linux 'ls ~/"SSC Backups"').Code -eq 0 }
# #107: restoring this distribution removes its own Terminal profile only;
# the record and the fonts stay for the full Windows restore below.
Check 'the Linux restore removed only this distribution''s Terminal profile' {
    -not (Test-Path $fragment) -and (Test-Path $record) -and (Get-ChildItem $fontFolder -Filter 'MesloLGS NF*' -ErrorAction Ignore)
}

# 5. Restore the Windows parts.
Run-GetPs1 'Restore in Windows' @() -Restore | Out-Null
Check 'the fragment is removed' { -not (Test-Path $fragment) }
Check 'the fonts and their registry values are removed' {
    -not (Get-ChildItem $fontFolder -Filter 'MesloLGS NF*' -ErrorAction Ignore) -and
        -not ((Get-ItemProperty $fontKey -ErrorAction Ignore).PSObject.Properties.Name -like 'MesloLGS NF*')
}
Check 'the record is removed' { -not (Test-Path $record) }
Check 'the local copy of get.ps1 and its folder are removed' { -not (Test-Path (Split-Path $copy)) }
Check "WSL and $Distribution are kept" { (Linux 'true').Code -eq 0 }

if ($failures.Count) {
    Write-Host "`n$($failures.Count) check(s) failed:" -ForegroundColor Red
    $failures | ForEach-Object { Write-Host "  - $_" }
    throw "$($failures.Count) check(s) failed."
}
Write-Host "`nAll checks passed ($Shell, $Distribution)." -ForegroundColor Green
