#Requires -Version 5.1

<#
    Pester 5 tests for WiFiAutoFix.

    These tests never change a system setting, never need administrator rights
    and never touch the network. They are static analysis of the shipped files
    plus unit tests of the pure helper functions, so they are safe to run on
    any Windows machine and deterministic in CI.

    Everything is prepared inside a file-level BeforeAll because Pester 5 does
    not carry variables from the file body into the test blocks.
#>

BeforeAll {
    $script:RepoRoot = Split-Path -Parent $PSScriptRoot
    $script:ToolPath = Join-Path $script:RepoRoot 'WiFiAutoFix.ps1'
    $script:InstallBat = Join-Path $script:RepoRoot 'Install-AutoRun.bat'
    $script:UninstallBat = Join-Path $script:RepoRoot 'Uninstall-AutoRun.bat'
    $script:ReadmePath = Join-Path $script:RepoRoot 'README.txt'

    $script:ToolText = Get-Content -Path $script:ToolPath -Raw
    $script:InstallText = Get-Content -Path $script:InstallBat -Raw
    $script:UninstallText = Get-Content -Path $script:UninstallBat -Raw
    $script:ReadmeText = Get-Content -Path $script:ReadmePath -Raw

    # Parse the tool once and load only its function definitions, so the helper
    # functions can be unit tested without executing the main block.
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile(
        $script:ToolPath, [ref]$tokens, [ref]$parseErrors)

    $script:ParseErrors = @($parseErrors)
    $script:Ast = $ast
    $script:FnText = @{}
    foreach ($definition in $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
        $script:FnText[$definition.Name] = $definition.Extent.Text
        . ([scriptblock]::Create($definition.Extent.Text))
    }

    $script:ToolUrlMatches = [regex]::Matches($script:ToolText, 'https?://[^\s''"\)]+') |
        ForEach-Object { $_.Value }
}

Describe 'Shipped files' {

    It 'contains the four files the tool is made of' {
        foreach ($name in 'WiFiAutoFix.ps1', 'Install-AutoRun.bat', 'Uninstall-AutoRun.bat', 'README.txt') {
            Join-Path $script:RepoRoot $name | Should -Exist
        }
    }

    It 'keeps the batch files pure ASCII so cmd.exe renders them everywhere' {
        foreach ($path in $script:InstallBat, $script:UninstallBat, $script:ReadmePath) {
            $bytes = [System.IO.File]::ReadAllBytes($path)
            @($bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0 -Because "$path must stay ASCII"
        }
    }

    It 'uses CRLF line endings in the batch files' {
        foreach ($path in $script:InstallBat, $script:UninstallBat) {
            $text = [System.IO.File]::ReadAllText($path)
            $text | Should -Match "`r`n" -Because 'cmd.exe expects CRLF'
            ([regex]::Matches($text, "(?<!`r)`n")).Count | Should -Be 0 -Because "$path must not contain bare LF"
        }
    }
}

Describe 'WiFiAutoFix.ps1 parses' {

    It 'has no syntax errors' {
        $messages = ($script:ParseErrors | ForEach-Object { $_.Message }) -join '; '
        $script:ParseErrors.Count | Should -Be 0 -Because $messages
    }

    It 'exposes a -Diagnose switch' {
        $script:Ast.ParamBlock.Parameters.Name.VariablePath.UserPath | Should -Contain 'Diagnose'
    }
}

Describe 'Administrator handling' {

    It 'checks for administrator rights' {
        $script:ToolText | Should -Match 'WindowsBuiltInRole\]::Administrator'
    }

    It 're-launches itself elevated with Start-Process -Verb RunAs' {
        $script:ToolText | Should -Match 'Start-Process'
        $script:ToolText | Should -Match '-Verb\s+RunAs'
        $script:ToolText | Should -Match 'powershell\.exe'
    }

    It 'keeps diagnose mode usable without elevation' {
        $script:FnText['Invoke-DiagnoseMode'] | Should -Match 'read-only'
        $script:FnText['Invoke-FixMode'] | Should -Match 'Test-IsAdministrator'
    }
}

Describe 'Status line contract' {

    It 'maps every tag to a colour' {
        foreach ($tag in 'OK', 'SKIP', 'FAIL', 'INFO') {
            $script:FnText['Write-Status'].Contains($tag + " = '") | Should -BeTrue
        }
    }

    It 'prints one line per action, prefixed with the tag in brackets' {
        $script:FnText['Write-Status'].Contains("'[' + `$Tag + ']") | Should -BeTrue
    }
}

Describe 'The six fix steps' {

    It 'finds 802.11 adapters the documented way' {
        $script:ToolText | Should -Match "PhysicalMediaType -like '\*802\.11\*'"
    }

    It 'Step 1 disables adapter power management' {
        $script:ToolText | Should -Match 'Disable-NetAdapterPowerManagement -Name \$name -NoRestart'
    }

    It 'Step 1 also writes the registry power-saving value' {
        $script:FnText['Invoke-RegistryPowerSaveFix'] | Should -Match 'LpsEn'
        $script:FnText['Invoke-RegistryPowerSaveFix'] | Should -Match 'Set-ItemProperty'
    }

    It 'Step 2 targets the preferred band property' {
        $script:ToolText | Should -Match 'preferred band'
        $script:ToolText | Should -Match '5\s*GHz'
    }

    It 'Step 3 targets the wireless mode property' {
        $script:ToolText | Should -Match 'wireless mode'
    }

    It 'Step 4 runs the three network stack commands in order' {
        $winsock = $script:ToolText.IndexOf("'winsock', 'reset'")
        $ipreset = $script:ToolText.IndexOf("'int', 'ip', 'reset'")
        $flush = $script:ToolText.IndexOf("'/flushdns'")
        $winsock | Should -BeGreaterThan -1
        $ipreset | Should -BeGreaterThan $winsock
        $flush | Should -BeGreaterThan $ipreset
    }

    It 'Step 5 restarts the adapter and waits five seconds' {
        $script:ToolText | Should -Match 'Restart-NetAdapter -Name \$primaryName -Confirm:\$false'
        $script:ToolText | Should -Match 'Start-Sleep -Seconds 5'
    }

    It 'Step 6 summarises applied and skipped changes' {
        $script:ToolText | Should -Match 'Applied changes'
        $script:ToolText | Should -Match 'Skipped steps'
    }
}

Describe 'Diagnose mode is read-only' {

    It 'does not change adapter settings' {
        $script:FnText['Invoke-DiagnoseMode'] | Should -Not -Match 'Set-NetAdapter'
        $script:FnText['Invoke-DiagnoseMode'] | Should -Not -Match 'Restart-NetAdapter'
        $script:FnText['Invoke-DiagnoseMode'] | Should -Not -Match 'Disable-NetAdapter'
    }

    It 'does not reset the network stack' {
        $script:FnText['Invoke-DiagnoseMode'] | Should -Not -Match 'netsh winsock'
        $script:FnText['Invoke-DiagnoseMode'] | Should -Not -Match 'netsh int ip'
        $script:FnText['Invoke-DiagnoseMode'] | Should -Not -Match 'flushdns'
    }

    It 'does not write registry values or DNS servers' {
        $script:FnText['Invoke-DiagnoseMode'] | Should -Not -Match 'Set-ItemProperty'
        $script:FnText['Invoke-DiagnoseMode'] | Should -Not -Match 'New-ItemProperty'
        $script:FnText['Invoke-DiagnoseMode'] | Should -Not -Match 'Set-DnsClientServerAddress'
    }

    It 'measures the documented download endpoint' {
        $script:ToolText | Should -Match 'https://speed\.cloudflare\.com/__down\?bytes=10000000'
    }

    It 'pings 8.8.8.8 and the default gateway' {
        $script:ToolText | Should -Match "'8\.8\.8\.8'"
        $script:FnText['Invoke-DiagnoseMode'] | Should -Match 'Get-DefaultGatewayAddress'
    }

    It 'can print all four verdicts' {
        foreach ($verdict in 'Likely laptop issue', 'Likely router/WiFi issue', 'Likely ISP issue', 'Looks OK') {
            $script:ToolText | Should -Match ([regex]::Escape($verdict))
        }
    }
}

Describe 'Safety guarantees' {

    It 'never removes a network adapter' {
        $script:ToolText | Should -Not -Match 'Remove-NetAdapter'
        $script:ToolText | Should -Not -Match 'Disable-NetAdapter\s'
    }

    It 'never touches drivers or driver packages' {
        $script:ToolText | Should -Not -Match 'pnputil'
        $script:ToolText | Should -Not -Match 'Remove-WindowsDriver'
        $script:ToolText | Should -Not -Match 'dism\.exe'
    }

    It 'only contacts the speed-test host' {
        $script:ToolUrlMatches.Count | Should -BeGreaterThan 0
        foreach ($url in $script:ToolUrlMatches) {
            $url | Should -Match '^https://speed\.cloudflare\.com/'
        }
    }

    It 'makes no speed guarantees' {
        $script:ToolText | Should -Not -Match '100%'
        $script:ToolText | Should -Not -Match 'guaranteed speed'
        $script:ToolText | Should -Match 'Results vary'
    }

    It 'keeps going after a failed step instead of aborting' {
        ([regex]::Matches($script:ToolText, 'catch')).Count | Should -BeGreaterThan 10
        $script:ToolText | Should -Not -Match 'exit 1\b'
    }
}

Describe 'Wireless mode ranking' {

    It 'ranks newer standards higher' {
        (Get-ModeRank 'IEEE 802.11b') | Should -Be 1
        (Get-ModeRank 'IEEE 802.11b/g/n') | Should -Be 7
        (Get-ModeRank 'IEEE 802.11b/g/n/ax') | Should -Be 23
        (Get-ModeRank 'IEEE 802.11a/n/ac/ax') | Should -Be 29
    }

    It 'treats Disabled as unusable' {
        (Get-ModeRank 'Disabled') | Should -Be -1
        (Get-ModeRank '') | Should -Be -1
    }

    It 'never selects Disabled as the best mode' {
        $values = @('Disabled', 'IEEE 802.11b', 'IEEE 802.11b/g/n/ax')
        (Get-BestModeValue -Values $values) | Should -Be 'IEEE 802.11b/g/n/ax'
    }

    It 'picks the highest numbered value for numbered lists' {
        (Get-BestModeValue -Values @('1. Lowest', '2. Medium', '3. Highest')) | Should -Be '3. Highest'
    }

    It 'returns nothing when there is nothing to choose' {
        Get-BestModeValue -Values @() | Should -BeNullOrEmpty
    }
}

Describe 'Registry helper' {

    It 'returns nothing for an empty adapter identity instead of throwing' {
        { Get-NetClassKeyPath } | Should -Not -Throw
        Get-NetClassKeyPath | Should -BeNullOrEmpty
    }

    It 'returns nothing for an unknown adapter instead of throwing' {
        { Get-NetClassKeyPath -InstanceId '{00000000-0000-0000-0000-000000000000}' } | Should -Not -Throw
    }

    It 'refuses to write when no key path is given' {
        { Invoke-RegistryPowerSaveFix -KeyPath '' } | Should -Not -Throw
        Invoke-RegistryPowerSaveFix -KeyPath '' | Should -BeNullOrEmpty
    }
}

Describe 'Advanced property writer' {

    It 'supports -WhatIf so a caller can preview a change' {
        (Get-Command Set-AdvancedDisplayValue).Parameters.ContainsKey('WhatIf') | Should -BeTrue
    }

    It 'passes -NoRestart so the adapter restarts exactly once, in step 5' {
        $script:FnText['Set-AdvancedDisplayValue'] | Should -Match '-NoRestart'
    }
}

Describe 'Install-AutoRun.bat' {

    It 'creates an ONLOGON task named WiFiAutoFix' {
        $script:InstallText | Should -Match '/SC ONLOGON'
        $script:InstallText | Should -Match '/TN "WiFiAutoFix"'
    }

    It 'runs hidden, bypassing the execution policy' {
        $script:InstallText | Should -Match '-ExecutionPolicy Bypass'
        $script:InstallText | Should -Match '-WindowStyle Hidden'
    }

    It 'requests highest privileges and overwrites an existing task' {
        $script:InstallText | Should -Match '/RL HIGHEST'
        $script:InstallText | Should -Match '/F'
    }

    It 'elevates itself before calling schtasks' {
        $script:InstallText | Should -Match 'net session'
        $script:InstallText | Should -Match '-Verb RunAs'
    }

    It 'shows the created task back to the user' {
        $script:InstallText | Should -Match 'schtasks /Query /TN "WiFiAutoFix"'
    }
}

Describe 'Uninstall-AutoRun.bat' {

    It 'deletes the task without prompting' {
        $script:UninstallText | Should -Match 'schtasks /Delete /TN "WiFiAutoFix" /F'
    }

    It 'reports honestly when there is nothing to remove' {
        $script:UninstallText | Should -Match '\[SKIP\]'
    }

    It 'elevates itself before deleting' {
        $script:UninstallText | Should -Match '-Verb RunAs'
    }
}

Describe 'README.txt' {

    It 'documents the five fixes' {
        $script:ReadmeText | Should -Match 'five fixes'
        $script:ReadmeText | Should -Match 'power saving'
        $script:ReadmeText | Should -Match '5 GHz'
        $script:ReadmeText | Should -Match 'netsh winsock reset'
        $script:ReadmeText | Should -Match 'Restarts the Wi-Fi adapter'
    }

    It 'explains the one-time run' {
        $script:ReadmeText | Should -Match 'Run with PowerShell'
    }

    It 'explains how to undo the automatic start-up' {
        $script:ReadmeText | Should -Match 'Uninstall-AutoRun\.bat'
    }

    It 'states that results vary and promises nothing' {
        $script:ReadmeText | Should -Match 'Results vary'
        $script:ReadmeText | Should -Match 'does not guarantee'
    }
}
