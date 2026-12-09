BeforeAll {
    $path = Join-Path $PSScriptRoot 'Measure-Startup.ps1'
    $ast = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$null)
    $helper = $ast.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-StartupStatistics' }, $true)
    . ([scriptblock]::Create($helper.Extent.Text))
}

Describe 'Startup sample statistics' {
    It 'retains the cold and tail samples and averages the even median' {
        $result = Get-StartupStatistics @(100, 1, 2, 3)
        $result.Median | Should -Be 2.5
        $result.Cold | Should -Be 100
        $result.P95 | Should -Be 100
        $result.Slowest | Should -Be 100
    }
    It 'handles a single sample without indexing an ordered dictionary by position' {
        $result = Get-StartupStatistics @(7)
        $result.Median | Should -Be 7
        $result.P95 | Should -Be 7
        $columns = [ordered]@{}
        $columns['0'] = $result
        $columns['0'].Median | Should -Be 7
    }
    It 'rejects an empty sample set' {
        { Get-StartupStatistics @() } | Should -Throw '*No completed*'
    }
}
