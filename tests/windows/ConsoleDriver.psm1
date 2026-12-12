# Test-only: drives a program in its own Windows console the way a person
# does, by reading the console screen and typing into the console input
# (an "expect" for the Windows console). Used by the Windows integration
# workflow, where stdin is a pipe that neither get.ps1's Read-Host in a real
# console nor WSL's /dev/tty would read. Nothing in SSC itself uses it.
#
#   Invoke-ConsoleSession -FilePath pwsh.exe -ArgumentList @(...) -Steps @(
#       @{ Expect = 'Install Ubuntu in WSL now\?'; Send = 'y' },
#       @{ Expect = 'Install curl'; Send = 'y'; Optional = $true }
#   ) -Always @(@{ Expect = '\[sudo\] password for'; Send = $password })
#
# Steps are matched in order; an Optional step is skipped when a later
# step's prompt shows up first. Always rules answer every new match (sudo
# password prompts). Send text is followed by Enter; a NoInput step only has
# to show up and types nothing. Returns the exit code
# and the whole screen text.
#
# Bounded, so a prompt that does not match never blocks the job: a total
# timeout, a timeout per step, and an idle limit (the screen has not changed
# and nothing matched: most likely a question no step expects). On any stop
# the error names the step it waited for and the last screen line, the
# screen is shown, and the program's whole process tree is ended.
Set-StrictMode -Version 3

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class SscConsole {
    [StructLayout(LayoutKind.Sequential)] public struct COORD { public short X; public short Y; }
    [StructLayout(LayoutKind.Sequential)] public struct SMALL_RECT { public short Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct CSBI {
        public COORD Size; public COORD Cursor; public ushort Attributes; public SMALL_RECT Window; public COORD MaxSize;
    }
    [StructLayout(LayoutKind.Explicit, CharSet = CharSet.Unicode)] public struct KEY_INPUT {
        [FieldOffset(0)] public ushort EventType;
        [FieldOffset(4)] public int KeyDown;
        [FieldOffset(8)] public ushort RepeatCount;
        [FieldOffset(10)] public ushort VirtualKeyCode;
        [FieldOffset(12)] public ushort VirtualScanCode;
        [FieldOffset(14)] public char UnicodeChar;
        [FieldOffset(16)] public uint ControlKeyState;
    }
    [DllImport("kernel32.dll", SetLastError = true)] public static extern bool FreeConsole();
    [DllImport("kernel32.dll", SetLastError = true)] public static extern bool AttachConsole(uint processId);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true)] public static extern bool CloseHandle(IntPtr handle);
    [DllImport("kernel32.dll", SetLastError = true)] public static extern bool GetConsoleScreenBufferInfo(IntPtr output, out CSBI info);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern bool ReadConsoleOutputCharacterW(IntPtr output, [Out] char[] buffer, uint length, COORD start, out uint read);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern bool WriteConsoleInputW(IntPtr input, KEY_INPUT[] records, uint count, out uint written);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern short VkKeyScanW(char ch);

    static IntPtr Open(string name) {
        IntPtr handle = CreateFileW(name, 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
        if (handle == new IntPtr(-1)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(), "open " + name);
        return handle;
    }
    public static void Attach(uint processId) {
        FreeConsole();
        if (!AttachConsole(processId)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(), "AttachConsole");
    }
    // The screen buffer from the top to the cursor line, one string per row.
    public static string[] ReadScreen() {
        IntPtr output = Open("CONOUT$");
        try {
            CSBI info;
            if (!GetConsoleScreenBufferInfo(output, out info)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            int rows = info.Cursor.Y + 1, width = info.Size.X;
            char[] buffer = new char[rows * width];
            uint read;
            COORD start = new COORD();
            ReadConsoleOutputCharacterW(output, buffer, (uint)buffer.Length, start, out read);
            string[] lines = new string[rows];
            for (int row = 0; row < rows; row++) lines[row] = new string(buffer, row * width, width).TrimEnd();
            return lines;
        } finally { CloseHandle(output); }
    }
    public static void Type(string text) {
        IntPtr input = Open("CONIN$");
        try {
            KEY_INPUT[] records = new KEY_INPUT[text.Length * 2];
            for (int i = 0; i < text.Length; i++) {
                char ch = text[i];
                short scan = ch == '\r' ? (short)0x0D : VkKeyScanW(ch);
                ushort vk = (ushort)(scan == -1 ? 0 : scan & 0xFF);
                uint shift = (scan != -1 && (scan & 0x100) != 0) ? 0x10u : 0u;
                for (int down = 0; down < 2; down++) {
                    KEY_INPUT record = new KEY_INPUT();
                    record.EventType = 1;
                    record.KeyDown = down == 0 ? 1 : 0;
                    record.RepeatCount = 1;
                    record.VirtualKeyCode = vk;
                    record.UnicodeChar = ch;
                    record.ControlKeyState = shift;
                    records[i * 2 + down] = record;
                }
            }
            uint written;
            if (!WriteConsoleInputW(input, records, (uint)records.Length, out written))
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(), "WriteConsoleInput");
        } finally { CloseHandle(input); }
    }
}
'@

function Get-Key($Object, [string]$Name) {
    $property = $Object.PSObject.Properties[$Name]
    if ($property) { return $property.Value }
    return $null
}
function Out([string]$Text) { [Console]::Out.WriteLine($Text); [Console]::Out.Flush() }

# Ends a process and everything it started (wsl.exe, conhost): taskkill /T
# works in Windows PowerShell 5.1 and PowerShell 7 alike.
# Started without the console: the driver may have left its console, and
# then a console program cannot start in it ("The handle is invalid"), which
# hid the real error of the step that stopped.
function Stop-ProcessTree([int]$ProcessId) {
    try {
        Start-Process -FilePath "$env:SystemRoot\System32\taskkill.exe" -ArgumentList @('/T', '/F', '/PID', "$ProcessId") -WindowStyle Hidden -Wait -ErrorAction Stop
    } catch {
        Stop-Process -Id $ProcessId -Force -ErrorAction SilentlyContinue
    }
}

# Runs in a helper process of its own: attaching to the program's console
# means leaving the helper's console, which the calling CI step keeps.
function Invoke-ConsoleDriverLoop([int]$ProcessId, [string]$RequestFile) {
    $request = Get-Content -Raw -LiteralPath $RequestFile | ConvertFrom-Json
    $Steps = @($request.Steps)
    $Always = @($request.Always)
    $deadline = (Get-Date).AddMinutes($request.TimeoutMinutes)
    $result = @{ Text = ''; Missing = 0; Error = '' }
    try { $process = [Diagnostics.Process]::GetProcessById($ProcessId) } catch {
        $result.Error = 'The program ended before the driver could attach to its console.'
        ConvertTo-Json $result | Set-Content -LiteralPath $request.ResultFile
        return
    }
    $attached = $false
    while (-not $attached) {
        try { [SscConsole]::Attach([uint32]$ProcessId); $attached = $true } catch {
            if ($process.HasExited -or (Get-Date) -gt $deadline) {
                $result.Error = "Could not attach to the console: $_"
                ConvertTo-Json $result | Set-Content -LiteralPath $request.ResultFile
                return
            }
            Start-Sleep -Milliseconds 200
        }
    }
    $consumed = 0
    $index = 0
    $stepStarted = Get-Date
    $text = ''
    $shown = 0
    $lastChange = Get-Date
    while ($true) {
        $previous = $text
        $text = ([SscConsole]::ReadScreen()) -join "`n"
        if ($text -ne $previous) { $lastChange = Get-Date }
        # Echo new screen lines to the job log as they appear.
        $lines = $text -split "`n"
        for (; $shown -lt $lines.Count - 1; $shown++) { Out "  | $($lines[$shown])" }
        $rest = if ($consumed -lt $text.Length) { $text.Substring($consumed) } else { '' }
        # Candidates: Always rules, the current step and optional steps up
        # to the next required one. The earliest match on screen wins.
        $best = $null
        $candidates = @()
        foreach ($rule in $Always) { $candidates += @{ Rule = $rule; Step = -1 } }
        for ($k = $index; $k -lt $Steps.Count; $k++) {
            $candidates += @{ Rule = $Steps[$k]; Step = $k }
            if (-not (Get-Key $Steps[$k] 'Optional')) { break }
        }
        foreach ($candidate in $candidates) {
            $match = [regex]::Match($rest, $candidate.Rule.Expect)
            if ($match.Success -and (-not $best -or $match.Index -lt $best.Match.Index)) {
                $best = @{ Match = $match; Rule = $candidate.Rule; Step = $candidate.Step }
            }
        }
        if ($best) {
            $consumed += $best.Match.Index + $best.Match.Length
            $send = "$(Get-Key $best.Rule 'Send')"
            $shownText = if (Get-Key $best.Rule 'Secret') { '(secret)' } else { $send }
            if (Get-Key $best.Rule 'NoInput') {
                # Only has to show up (a message, not a prompt): nothing is typed.
                Out ">> matched '$($best.Rule.Expect)'"
            } else {
                Out ">> matched '$($best.Rule.Expect)', typing: $shownText"
                Start-Sleep -Milliseconds 300
                [SscConsole]::Type("$send`r")
            }
            if ($best.Step -ge 0) { $index = $best.Step + 1; $stepStarted = Get-Date }
            $lastChange = Get-Date
            continue
        }
        if ($process.HasExited) { break }
        $why = if ((Get-Date) -gt $deadline) { "the session took over $($request.TimeoutMinutes) minutes" }
            elseif (((Get-Date) - $stepStarted).TotalMinutes -gt $request.StepTimeoutMinutes) { "the step took over $($request.StepTimeoutMinutes) minutes" }
            elseif (((Get-Date) - $lastChange).TotalMinutes -gt $request.IdleMinutes) { "the screen did not change for $($request.IdleMinutes) minutes (an unexpected question?)" }
            else { '' }
        if ($why) {
            $waiting = if ($index -lt $Steps.Count) { "step $($index + 1) of $($Steps.Count), '$($Steps[$index].Expect)'" } else { 'the program to end' }
            for (; $shown -lt $lines.Count; $shown++) { Out "  | $($lines[$shown])" }
            $last = @($lines | Where-Object { $_.Trim() }) | Select-Object -Last 1
            Stop-ProcessTree $ProcessId
            $result.Error = "Stopped: $why. Waiting for $waiting. Last screen line: '$last'"
            break
        }
        Start-Sleep -Milliseconds 500
    }
    $text = ([SscConsole]::ReadScreen()) -join "`n"
    $lines = $text -split "`n"
    for (; $shown -lt $lines.Count; $shown++) { Out "  | $($lines[$shown])" }
    $result.Text = $text
    $result.Missing = @(for ($k = $index; $k -lt $Steps.Count; $k++) { if (-not (Get-Key $Steps[$k] 'Optional')) { $k } }).Count
    ConvertTo-Json $result | Set-Content -LiteralPath $request.ResultFile -Encoding utf8
}

function Invoke-ConsoleSession {
    param(
        [Parameter(Mandatory)] [string]$FilePath,
        [string[]]$ArgumentList = @(),
        [hashtable[]]$Steps = @(),
        [hashtable[]]$Always = @(),
        [int]$TimeoutMinutes = 40,
        [int]$StepTimeoutMinutes = 15,
        [int]$IdleMinutes = 10
    )
    # A new console of its own (not this step's redirected one).
    $process = Start-Process -FilePath $FilePath -ArgumentList $ArgumentList -PassThru -WindowStyle Hidden
    [void]$process.Handle  # Keeps the exit code readable after the program ends.
    $temp = [IO.Path]::GetTempPath()
    $id = [guid]::NewGuid().ToString('N')
    $requestFile = Join-Path $temp "ssc-driver-$id.json"
    $resultFile = Join-Path $temp "ssc-driver-$id-result.json"
    try {
        ConvertTo-Json -Depth 5 @{ Steps = @($Steps); Always = @($Always); TimeoutMinutes = $TimeoutMinutes
            StepTimeoutMinutes = $StepTimeoutMinutes; IdleMinutes = $IdleMinutes; ResultFile = $resultFile } |
            Set-Content -LiteralPath $requestFile -Encoding utf8
        $module = Join-Path $PSScriptRoot 'ConsoleDriver.psm1'
        # Single quotes in a path (a TEMP folder like Jiri's) are doubled for -Command.
        $quoted = { param($Path) "'" + $Path.Replace("'", "''") + "'" }
        & (Get-Process -Id $PID).Path -NoProfile -Command "Import-Module $(& $quoted $module); Invoke-ConsoleDriverLoop $($process.Id) $(& $quoted $requestFile)"
        if (-not (Test-Path -LiteralPath $resultFile)) { throw 'The console driver did not report a result.' }
        $result = Get-Content -Raw -LiteralPath $resultFile | ConvertFrom-Json
        if ($result.Error) {
            Write-Host '--- screen when the driver stopped'
            ("$($result.Text)" -split "`n") | Where-Object { $_.Trim() } | ForEach-Object { Write-Host "  | $_" }
            throw $result.Error
        }
        # The driver saw the program end; a short bound for its last exit.
        if (-not $process.WaitForExit(60000)) { throw 'The program did not end within a minute after its last screen.' }
        return [pscustomobject]@{ ExitCode = $process.ExitCode; Text = $result.Text; Missing = $result.Missing }
    } finally {
        # Whatever happened, nothing of this session is left running.
        if (-not $process.HasExited) { Stop-ProcessTree $process.Id }
        Remove-Item -LiteralPath $requestFile, $resultFile -Force -ErrorAction SilentlyContinue
    }
}

Export-ModuleMember -Function Invoke-ConsoleSession, Invoke-ConsoleDriverLoop
