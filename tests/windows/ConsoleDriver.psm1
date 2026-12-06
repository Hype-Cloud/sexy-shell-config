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
# password prompts). Send text is followed by Enter. Returns the exit code
# and the whole screen text, and fails on a timeout with the screen shown.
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

function Invoke-ConsoleSession {
    param(
        [Parameter(Mandatory)] [string]$FilePath,
        [string[]]$ArgumentList = @(),
        [hashtable[]]$Steps = @(),
        [hashtable[]]$Always = @(),
        [int]$TimeoutMinutes = 30,
        [int]$StepTimeoutMinutes = 15
    )
    # A new console of its own (not this step's redirected one), 220 x 32000,
    # so nothing scrolls away during an installation.
    $process = Start-Process -FilePath $FilePath -ArgumentList $ArgumentList -PassThru -WindowStyle Hidden
    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    $attached = $false
    while (-not $attached) {
        try { [SscConsole]::Attach([uint32]$process.Id); $attached = $true } catch {
            if ($process.HasExited -or (Get-Date) -gt $deadline) { throw "Could not attach to the console of ${FilePath}: $_" }
            Start-Sleep -Milliseconds 200
        }
    }
    $consumed = 0
    $index = 0
    $stepStarted = Get-Date
    $text = ''
    $shown = 0
    try {
        while ($true) {
            $text = ([SscConsole]::ReadScreen()) -join "`n"
            # Echo new screen lines to the job log as they appear.
            $lines = $text -split "`n"
            if ($lines.Count -gt $shown + 1) {
                $lines[$shown..($lines.Count - 2)] | ForEach-Object { Write-Host "  | $_" }
                $shown = $lines.Count - 1
            }
            $rest = if ($consumed -lt $text.Length) { $text.Substring($consumed) } else { '' }
            # Candidates: Always rules, the current step and optional steps up
            # to the next required one. The earliest match on screen wins.
            $best = $null
            $candidates = @()
            foreach ($rule in $Always) { $candidates += @{ Rule = $rule; Step = -1 } }
            for ($k = $index; $k -lt $Steps.Count; $k++) {
                $candidates += @{ Rule = $Steps[$k]; Step = $k }
                if (-not $Steps[$k]['Optional']) { break }
            }
            foreach ($candidate in $candidates) {
                $match = [regex]::Match($rest, $candidate.Rule.Expect)
                if ($match.Success -and (-not $best -or $match.Index -lt $best.Match.Index)) {
                    $best = @{ Match = $match; Rule = $candidate.Rule; Step = $candidate.Step }
                }
            }
            if ($best) {
                $consumed += $best.Match.Index + $best.Match.Length
                $shownText = if ($best.Rule['Secret']) { '(secret)' } else { $best.Rule.Send }
                Write-Host ">> matched '$($best.Rule.Expect)', typing: $shownText" -ForegroundColor Cyan
                Start-Sleep -Milliseconds 300
                [SscConsole]::Type("$($best.Rule.Send)`r")
                if ($best.Step -ge 0) { $index = $best.Step + 1; $stepStarted = Get-Date }
                continue
            }
            if ($process.HasExited) { break }
            if ((Get-Date) -gt $deadline -or ((Get-Date) - $stepStarted).TotalMinutes -gt $StepTimeoutMinutes) {
                $waiting = if ($index -lt $Steps.Count) { $Steps[$index].Expect } else { 'the program to end' }
                try { $process.Kill() } catch { }
                throw "Timed out waiting for: $waiting"
            }
            Start-Sleep -Milliseconds 500
        }
        $process.WaitForExit()
        $text = ([SscConsole]::ReadScreen()) -join "`n"
        $lines = $text -split "`n"
        if ($lines.Count -gt $shown) { $lines[$shown..($lines.Count - 1)] | ForEach-Object { Write-Host "  | $_" } }
        $missing = @($Steps[$index..($Steps.Count - 1)] | Where-Object { $index -lt $Steps.Count -and -not $_['Optional'] })
        return [pscustomobject]@{ ExitCode = $process.ExitCode; Text = $text; Missing = $missing.Count }
    } finally {
        [void][SscConsole]::FreeConsole()
    }
}

Export-ModuleMember -Function Invoke-ConsoleSession
