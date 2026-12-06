# For install.py on macOS and Linux (issue #38): SSC's block in a copy of
# PowerShell 7's profile, added by get.ps1's own functions, so that Windows,
# macOS and Linux place it alike (after any using statements and param block,
# before the settings already there) and refuse the same profiles.
#
#   pwsh -NoProfile -NonInteractive -File powershell_block.ps1 COPY
#
# COPY is install.py's copy of the profile (absent for a new one), edited in
# place; the block's lines come from SSC_PROFILE_BLOCK. This script never
# touches the real profile: install.py writes the result as part of its
# transaction, with its backup and recovery. Prints two lines: the profile's
# path as this pwsh sees it, then unchanged, changed, or error TAB message.
param([Parameter(Mandatory = $true)] [string]$Copy)
$ErrorActionPreference = 'Stop'
$PROFILE.CurrentUserAllHosts
try {
    $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'get.ps1'), [ref]$null, [ref]$errors)
    if ($errors) { throw "get.ps1 does not parse ($($errors[0].Message))." }
    foreach ($name in 'Get-Sha256', 'Get-Sha256Bytes', 'Write-SscFile', 'Assert-ProfileNotLink', 'Read-ProfileText',
            'Write-ProfileText', 'Add-SscProfileBlock') {
        $function = $ast.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }, $true)
        if (-not $function) { throw "get.ps1 has no function $name." }
        . ([scriptblock]::Create($function.Extent.Text))
    }
    $lines = @("$env:SSC_PROFILE_BLOCK" -split "`n")
    if ($lines.Count -lt 2) { throw 'SSC_PROFILE_BLOCK is not set.' }
    # Add-SscProfileBlock takes the block from here.
    function Get-SscProfileBlock { return $lines }
    # Its backup copy is install.py's to make, in ~/SSC Backups.
    $scratch = Join-Path (Split-Path -Parent $Copy) 'backups'
    if (Add-SscProfileBlock $Copy $scratch) { 'changed' } else { 'unchanged' }
} catch {
    "error`t" + $_.Exception.Message
}
