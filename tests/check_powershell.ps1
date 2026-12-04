# Static checks for SSC's PowerShell files, for PowerShell 7 in CI:
#   pwsh -NoProfile -File tests/check_powershell.ps1 FILE...
# Each file must parse, be ASCII (Windows PowerShell 5.1 reads a file without
# a byte order mark as the ANSI code page) and never call exit, which would
# close the user's window when the file is run with irm | iex.
$failed = $false
foreach ($file in $args) {
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $file), [ref]$tokens, [ref]$errors)
    foreach ($e in $errors) {
        Write-Host "${file}:$($e.Extent.StartLineNumber): $($e.Message)"
        $failed = $true
    }
    $bytes = [System.IO.File]::ReadAllBytes((Resolve-Path $file))
    if ($bytes | Where-Object { $_ -gt 127 }) {
        Write-Host "${file}: not ASCII"
        $failed = $true
    }
    $exits = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.ExitStatementAst] }, $true)
    foreach ($node in $exits) {
        Write-Host "${file}:$($node.Extent.StartLineNumber): exit closes the window under irm | iex; use return"
        $failed = $true
    }
}
if ($failed) { exit 1 }
Write-Host "PowerShell checks passed: $($args -join ', ')"
