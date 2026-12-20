#Requires -Modules Pester

<#
Pester smoke tests for representative disk-space and performance wrappers.

Run from repo root:
    Invoke-Pester tests/wrappers/WrapperSmoke.Tests.ps1

The execution test stops before Invoke-RepoSql by making the runner path appear
missing. Invoke-Sqlcmd is mocked so the test proves no SQL connection is attempted.
#>

$wrapperCases = @(
    @{ Name = 'Get-DatabaseGrowthForecast'; RelativePath = 'powershell\wrappers\monitoring\disk-space\Get-DatabaseGrowthForecast.ps1'; Parameters = @('ServerInstance', 'Database', 'OutputFormat', 'OutputPath') }
    @{ Name = 'Get-LogReuseWaits'; RelativePath = 'powershell\wrappers\monitoring\disk-space\Get-LogReuseWaits.ps1'; Parameters = @('ServerInstance', 'OutputFormat', 'OutputPath') }
    @{ Name = 'Get-DiskSpace'; RelativePath = 'powershell\wrappers\monitoring\disk-space\Get-DiskSpace.ps1'; Parameters = @('ServerInstance', 'Database', 'OutputFormat', 'OutputPath') }
    @{ Name = 'Get-QueryMemoryGrants'; RelativePath = 'powershell\wrappers\performance\active-sessions\Get-QueryMemoryGrants.ps1'; Parameters = @('ServerInstance', 'Database', 'OutputFormat', 'OutputPath') }
    @{ Name = 'Get-SessionInputBuffer'; RelativePath = 'powershell\wrappers\performance\active-sessions\Get-SessionInputBuffer.ps1'; Parameters = @('ServerInstance', 'Database', 'OutputFormat', 'OutputPath') }
    @{ Name = 'Get-IndexFragmentation'; RelativePath = 'powershell\wrappers\performance\indexes\Get-IndexFragmentation.ps1'; Parameters = @('ServerInstance', 'OutputFormat', 'OutputPath') }
    @{ Name = 'Get-DatabaseIoUsage'; RelativePath = 'powershell\wrappers\performance\Get-DatabaseIoUsage.ps1'; Parameters = @('ServerInstance', 'Database', 'OutputFormat', 'OutputPath') }
    @{ Name = 'Get-WaitStatistics'; RelativePath = 'powershell\wrappers\performance\Get-WaitStatistics.ps1'; Parameters = @('ServerInstance', 'Database', 'OutputFormat', 'OutputPath') }
    @{ Name = 'Get-PlanCacheHealth'; RelativePath = 'powershell\wrappers\performance\queries\Get-PlanCacheHealth.ps1'; Parameters = @('ServerInstance', 'Database', 'OutputFormat', 'OutputPath') }
    @{ Name = 'Get-SingleUsePlanSources'; RelativePath = 'powershell\wrappers\performance\queries\Get-SingleUsePlanSources.ps1'; Parameters = @('ServerInstance', 'Database', 'OutputFormat', 'OutputPath') }
)

BeforeAll {
    $repoRoot = (Resolve-Path "$PSScriptRoot\..\..").Path

    function Invoke-Sqlcmd {
        throw 'Invoke-Sqlcmd should be mocked during wrapper tests.'
    }

    function Get-WrapperAst {
        param([string]$Path)

        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile(
            $Path,
            [ref]$tokens,
            [ref]$errors
        )

        [PSCustomObject]@{
            Ast    = $ast
            Errors = @($errors)
        }
    }

    function Get-HelpText {
        param([string]$Path)

        $source = Get-Content -LiteralPath $Path -Raw
        $match = [regex]::Match($source, '<#(.*?)#>', 'Singleline')
        if ($match.Success) { return $match.Groups[1].Value }
        return ''
    }

}

Describe 'Representative disk-space and performance wrappers' {
    It '<Name> parses' -ForEach $wrapperCases {
        $path = Join-Path $repoRoot $RelativePath
        $parsed = Get-WrapperAst -Path $path

        $parsed.Errors | Should -BeNullOrEmpty
        $parsed.Ast | Should -Not -BeNullOrEmpty
    }

    It '<Name> exposes the documented parameter names' -ForEach $wrapperCases {
        $path = Join-Path $repoRoot $RelativePath
        $parsed = Get-WrapperAst -Path $path
        $actual = @(
            $parsed.Ast.ParamBlock.Parameters |
                ForEach-Object { $_.Name.VariablePath.UserPath }
        )
        $helpText = Get-HelpText -Path $path
        $documented = @(
            [regex]::Matches($helpText, '(?im)^\s*\.PARAMETER\s+([A-Za-z][A-Za-z0-9_]*)') |
                ForEach-Object { $_.Groups[1].Value }
        )

        $documented.Count | Should -BeGreaterThan 0
        foreach ($parameter in $documented) {
            $actual | Should -Contain $parameter
        }
        foreach ($parameter in $Parameters) {
            $actual | Should -Contain $parameter
        }
    }

    It '<Name> dry path stops before any SQL connection' -ForEach $wrapperCases {
        $path = Join-Path $repoRoot $RelativePath

        Mock Invoke-Sqlcmd { throw 'Invoke-Sqlcmd must not be called on the dry path.' }
        Mock Test-Path {
            param($Path, $LiteralPath)
            $candidate = if ($LiteralPath) { $LiteralPath } else { $Path }
            if ([string]$candidate -like '*Invoke-RepoSql.ps1') { return $false }
            return $true
        }

        $invokeParams = @{
            ServerInstance = 'WRAPPER-DRY-TEST'
            OutputPath     = Join-Path $TestDrive "$Name.csv"
        }
        $parsed = Get-WrapperAst -Path $path
        $actual = @($parsed.Ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
        if ($actual -contains 'Database') {
            $invokeParams.Database = 'wrapper_dry_test'
        }
        if ($actual -contains 'OutputFormat') {
            $invokeParams.OutputFormat = 'Csv'
        }

        { & $path @invokeParams } | Should -Throw '*Runner not found*'
        Should -Invoke Invoke-Sqlcmd -Times 0 -Exactly
    }

    It '<Name> example script paths exist' -ForEach $wrapperCases {
        $path = Join-Path $repoRoot $RelativePath
        $helpText = Get-HelpText -Path $path
        $exampleBlocks = @(
            [regex]::Matches(
                $helpText,
                '(?ims)^\s*\.EXAMPLE\s*\r?\n(.*?)(?=^\s*\.(?:EXAMPLE|PARAMETER|NOTES|DESCRIPTION|SYNOPSIS)\b|\z)'
            ) |
                ForEach-Object { $_.Groups[1].Value }
        )

        $exampleBlocks.Count | Should -BeGreaterThan 0
        $examplePaths = @(
            foreach ($block in $exampleBlocks) {
                [regex]::Matches($block, '(?i)(?:\.\\)?(?:[A-Za-z0-9_.-]+[\\/])*[A-Za-z0-9_.-]+\.ps1') |
                    ForEach-Object { $_.Value }
            }
        ) | Select-Object -Unique

        $examplePaths.Count | Should -BeGreaterThan 0
        foreach ($examplePath in $examplePaths) {
            $relativePath = $examplePath -replace '/', '\'
            if ($relativePath.StartsWith('.\')) {
                $relativePath = $relativePath.Substring(2)
            }
            Test-Path -LiteralPath (Join-Path $repoRoot $relativePath) | Should -BeTrue -Because "example path '$examplePath' should exist"
        }
    }
}
