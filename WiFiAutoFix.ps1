<#
    WiFiAutoFix.ps1  -  applies the most common Windows Wi-Fi fixes.

    Run once (fix mode):
        powershell -ExecutionPolicy Bypass -File .\WiFiAutoFix.ps1

    Check only, change nothing:
        powershell -ExecutionPolicy Bypass -File .\WiFiAutoFix.ps1 -Diagnose

    Safety:
      - No driver is removed and no adapter is permanently disabled.
      - Every action is wrapped in try/catch: a failure is printed and the
        script continues with the next step.
      - Nothing is downloaded from third parties.
      - Results vary with hardware and ISP. No speed boost is promised.
#>

[CmdletBinding()]
param(
    [switch]$Diagnose
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { Write-Verbose ('TLS 1.2 could not be selected: ' + $_.Exception.Message) }

$script:Applied = New-Object System.Collections.ArrayList
$script:Skipped = New-Object System.Collections.ArrayList
$script:Relaunched = $false

# ------------------------------------------------------------------ output
function Write-Status {
    param(
        [Parameter(Mandatory = $true)][string]$Tag,
        [Parameter(Mandatory = $true)][string]$Message
    )
    $colours = @{ OK = 'Green'; SKIP = 'Yellow'; FAIL = 'Red'; INFO = 'Gray' }
    $line = '[' + $Tag + '] ' + $Message
    try { Write-Host $line -ForegroundColor $colours[$Tag] } catch { Write-Output $line }
}

function Add-Applied {
    param([string]$Text)
    [void]$script:Applied.Add($Text)
}

function Add-Skipped {
    param([string]$Text)
    [void]$script:Skipped.Add($Text)
}

function Show-Header {
    param([string]$Text)
    Write-Host ''
    Write-Host ('=== ' + $Text + ' ' + ('=' * [Math]::Max(0, 58 - $Text.Length)))
}

# ------------------------------------------------------------- environment
function Test-IsAdministrator {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Test-InteractiveSession {
    # True when a human can see the console window. A scheduled task started by
    # the Task Scheduler has a service process as its parent, so we skip pauses.
    try {
        $self = Get-CimInstance -ClassName Win32_Process -Filter ('ProcessId = ' + $PID) -ErrorAction Stop
        if ($self -and $self.ParentProcessId) {
            $parent = Get-CimInstance -ClassName Win32_Process -Filter ('ProcessId = ' + $self.ParentProcessId) -ErrorAction SilentlyContinue
            if ($parent -and $parent.Name -match '^(taskeng|taskhostw|svchost)\.exe$') { return $false }
        }
        return [Environment]::UserInteractive
    } catch {
        return $false
    }
}

function Wait-ForClose {
    param([int]$Code = 0)
    if (Test-InteractiveSession) {
        Write-Host ''
        Read-Host 'Press Enter to close this window' | Out-Null
    }
    exit $Code
}

# ---------------------------------------------------------------- adapters
function Get-WifiAdapter {
    try {
        return @(Get-NetAdapter -ErrorAction Stop |
            Where-Object { $_.PhysicalMediaType -like '*802.11*' })
    } catch {
        return @()
    }
}

function Get-AdvancedPropertySet {
    param(
        [string]$AdapterName,
        [string]$DisplayNamePattern
    )
    try {
        $all = Get-NetAdapterAdvancedProperty -Name $AdapterName -ErrorAction Stop
    } catch {
        return @()
    }
    return @($all | Where-Object { $_.DisplayName -match $DisplayNamePattern })
}

function Set-AdvancedDisplayValue {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [string]$AdapterName,
        [string]$DisplayName,
        [string]$DisplayValue
    )
    $action = 'set "' + $DisplayName + '" to "' + $DisplayValue + '"'
    if ($PSCmdlet.ShouldProcess($AdapterName, $action)) {
        Set-NetAdapterAdvancedProperty -Name $AdapterName -DisplayName $DisplayName `
            -DisplayValue $DisplayValue -NoRestart -ErrorAction Stop
    }
}

function Get-ModeRank {
    # Ranks a wireless-mode string such as "IEEE 802.11b/g/n/ax".
    # Higher score = newer/faster mode. -1 means the mode is disabled.
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return -1 }
    if ($Value -match '(?i)^\s*disabled') { return -1 }
    $text = $Value.ToLowerInvariant()
    $tail = ''
    $marker = $text.IndexOf('802.11')
    if ($marker -ge 0) { $tail = $text.Substring($marker + 6) }
    $tokens = @()
    if ($tail) {
        $tokens = $tail -split '[^a-z0-9]+'
    } else {
        $tokens = $text -split '[^a-z0-9]+'
    }
    $weights = @{ 'a' = 1; 'b' = 1; 'g' = 2; 'n' = 4; 'ac' = 8; 'ax' = 16 }
    $score = 0
    foreach ($token in $tokens) {
        if ($weights.ContainsKey($token)) { $score += $weights[$token] }
    }
    if ($score -eq 0) { return -1 }
    return $score
}

function Get-BestModeValue {
    # Picks the fastest mode from a driver's list of valid values.
    # Falls back to the highest numbered entry for drivers that use a
    # plain "1. ...", "2. ..." list.
    param([string[]]$Values)
    $usable = @($Values | Where-Object { (Get-ModeRank $_) -ge 0 })
    if ($usable.Count -gt 0) {
        $best = $usable[0]
        $bestRank = Get-ModeRank $best
        foreach ($candidate in $usable) {
            $rank = Get-ModeRank $candidate
            if ($rank -gt $bestRank) { $best = $candidate; $bestRank = $rank }
        }
        return $best
    }
    $numbered = @($Values | Where-Object { $_ -match '^\s*\d+\s*[\.\)]' })
    if ($numbered.Count -eq 0) { return $null }
    $best = $numbered[0]
    $bestNumber = -1
    foreach ($candidate in $numbered) {
        $number = [int]([regex]::Match($candidate, '^\s*(\d+)').Groups[1].Value)
        if ($number -gt $bestNumber) { $best = $candidate; $bestNumber = $number }
    }
    return $best
}

function Get-NetClassKeyPath {
    # Finds the registry key for a network adapter class instance by its GUID,
    # falling back to the driver description. Some sibling keys in the class
    # branch are unreadable without full rights, so enumeration must tolerate
    # per-key errors instead of aborting.
    param(
        [string]$InstanceId,
        [string]$Description
    )
    $classRoot = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
    $wanted = ''
    if (-not [string]::IsNullOrWhiteSpace($InstanceId)) {
        $wanted = $InstanceId.Trim().Trim('{', '}').ToUpperInvariant()
    }
    if (-not $wanted -and [string]::IsNullOrWhiteSpace($Description)) { return $null }

    try {
        $subKeys = @(Get-ChildItem -Path $classRoot -ErrorAction SilentlyContinue)
    } catch {
        return $null
    }

    $byDescription = $null
    foreach ($sub in $subKeys) {
        try {
            if ($sub.PSChildName -notmatch '^\d{4}$') { continue }
            $props = Get-ItemProperty -Path $sub.PSPath -ErrorAction SilentlyContinue
            if (-not $props) { continue }
            if ($wanted -and $props.NetCfgInstanceId) {
                $found = ([string]$props.NetCfgInstanceId).Trim().Trim('{', '}').ToUpperInvariant()
                if ($found -eq $wanted) { return $sub.PSPath }
            }
            if (-not $byDescription -and $Description -and $props.DriverDesc -eq $Description) {
                $byDescription = $sub.PSPath
            }
        } catch {
            continue
        }
    }
    return $byDescription
}

function Invoke-RegistryPowerSaveFix {
    # Sets the driver's own power-saving registry value to 0 (off).
    # Returns $null when nothing matched, otherwise a short description.
    param([string]$KeyPath)
    if ([string]::IsNullOrWhiteSpace($KeyPath)) { return $null }
    $candidateNames = @('LpsEn', 'PowerSaveMode', '*PowerSaveMode', 'PowerSaveModeEnable')
    $props = Get-ItemProperty -Path $KeyPath -ErrorAction Stop
    $names = @($props.PSObject.Properties | Where-Object { $candidateNames -contains $_.Name })
    $names = @($names | Where-Object { $_.Name -ne 'PSPath' -and $_.Name -ne 'PSParentPath' -and
                                      $_.Name -ne 'PSChildName' -and $_.Name -ne 'PSDrive' -and
                                      $_.Name -ne 'PSProvider' })
    if ($names.Count -eq 0) { return $null }
    $changed = @()
    foreach ($item in $names) {
        $current = $item.Value
        if ($current -is [byte[]]) { continue }
        try {
            $number = [int]$current
        } catch {
            continue
        }
        if ($number -eq 0) {
            $changed += ($item.Name + ' already 0')
            continue
        }
        Set-ItemProperty -Path $KeyPath -Name $item.Name -Value 0 -Type DWord -ErrorAction Stop
        $changed += ($item.Name + ' ' + $number + ' -> 0')
    }
    if ($changed.Count -eq 0) { return $null }
    return ($changed -join ', ')
}

# ------------------------------------------------------------ step helpers
function Invoke-NativeCommand {
    # Runs an external command, returns $true on exit code 0.
    param(
        [string]$FilePath,
        [string[]]$Arguments
    )
    $output = & $FilePath @Arguments 2>&1
    $text = ($output | Out-String).Trim()
    if ($LASTEXITCODE -eq 0) { return @{ Ok = $true; Output = $text } }
    return @{ Ok = $false; Output = $text }
}

# ================================================================== FIX MODE
function Invoke-FixMode {

    if (-not (Test-IsAdministrator)) {
        Write-Host ''
        Write-Host '[INFO] Administrator rights are required. Windows will ask for permission now.' -ForegroundColor Gray
        Write-Host '[INFO] Choose "Yes" in the UAC prompt.' -ForegroundColor Gray
        $scriptPath = $PSCommandPath
        if ([string]::IsNullOrWhiteSpace($scriptPath)) { $scriptPath = $MyInvocation.MyCommand.Definition }
        $argumentList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $scriptPath + '"'))
        try {
            $elevated = Start-Process -FilePath 'powershell.exe' -Verb RunAs `
                -ArgumentList $argumentList -PassThru -ErrorAction Stop
        } catch {
            Write-Status -Tag 'FAIL' -Message ('Could not relaunch as administrator: ' + $_.Exception.Message)
            Wait-ForClose -Code 1
        }
        if ($elevated) { try { $elevated.WaitForExit() } catch { Write-Verbose ('Could not wait for the elevated window: ' + $_.Exception.Message) } }
        $script:Relaunched = $true
        return
    }

    Write-Host ''
    Write-Host 'WiFiAutoFix - applying the most common Wi-Fi fixes' -ForegroundColor Cyan
    Write-Host 'Results vary depending on your hardware and ISP. No speed boost is promised.' -ForegroundColor Gray

    $wifiAdapters = @(Get-WifiAdapter)
    $primaryName = $null
    if ($wifiAdapters.Count -gt 0) { $primaryName = $wifiAdapters[0].Name }

    # ------------------------------------------------------------- Step 1
    Show-Header 'Step 1 - Wi-Fi adapter power saving'

    if ($wifiAdapters.Count -eq 0) {
        Write-Status -Tag 'SKIP' -Message 'No 802.11 (Wi-Fi) adapter found. Nothing to tune.'
        Add-Skipped 'Step 1: no Wi-Fi adapter was found.'
    } else {
        foreach ($adapter in $wifiAdapters) {
            $name = $adapter.Name

            try {
                Disable-NetAdapterPowerManagement -Name $name -NoRestart -ErrorAction Stop | Out-Null
                Write-Status -Tag 'OK' -Message ('Power management disabled on "' + $name + '" (Windows can no longer switch the radio off).')
                Add-Applied ('Step 1: disabled adapter power management on "' + $name + '".')
            } catch {
                Write-Status -Tag 'SKIP' -Message ('This driver does not expose adapter power management for "' + $name + '" (' + $_.Exception.Message + '). Trying the registry value instead.')
                Add-Skipped ('Step 1: Disable-NetAdapterPowerManagement unsupported on "' + $name + '" - used the registry value instead.')
            }

            try {
                $keyPath = Get-NetClassKeyPath -InstanceId ([string]$adapter.InterfaceGuid) -Description ([string]$adapter.InterfaceDescription)
                if (-not $keyPath) {
                    Write-Status -Tag 'SKIP' -Message ('Driver registry key not found for "' + $name + '"; registry power-saving value not changed.')
                    Add-Skipped ('Step 1: driver registry key not found for "' + $name + '".')
                } else {
                    $result = Invoke-RegistryPowerSaveFix -KeyPath $keyPath
                    if ($result) {
                        Write-Status -Tag 'OK' -Message ('Registry power saving set to 0 on "' + $name + '" (' + $result + ').')
                        Add-Applied ('Step 1: registry power saving = 0 on "' + $name + '" (' + $result + ').')
                    } else {
                        Write-Status -Tag 'SKIP' -Message ('No power-saving registry value exists for "' + $name + '".')
                        Add-Skipped ('Step 1: no power-saving registry value for "' + $name + '".')
                    }
                }
            } catch {
                Write-Status -Tag 'FAIL' -Message ('Registry power saving change failed on "' + $name + '": ' + $_.Exception.Message)
                Add-Skipped ('Step 1: registry power saving change failed on "' + $name + '" (' + $_.Exception.Message + ').')
            }
        }
    }

    # ------------------------------------------------------------- Step 2
    Show-Header 'Step 2 - Prefer the 5 GHz band'

    if ($wifiAdapters.Count -eq 0) {
        Write-Status -Tag 'SKIP' -Message 'No Wi-Fi adapter found.'
        Add-Skipped 'Step 2: no Wi-Fi adapter was found.'
    } else {
        foreach ($adapter in $wifiAdapters) {
            $name = $adapter.Name
            try {
                $props = @(Get-AdvancedPropertySet -AdapterName $name -DisplayNamePattern '(?i)^(preferred band|prefer ?band)')
                if ($props.Count -eq 0) {
                    Write-Status -Tag 'SKIP' -Message ('"' + $name + '" has no "Preferred Band" option, so it was left alone.')
                    Add-Skipped ('Step 2: "Preferred Band" is not supported by "' + $name + '".')
                    continue
                }

                $property = $props[0]
                $valid = @($property.ValidDisplayValues)
                $fiveGhz = @($valid | Where-Object { $_ -match '(?i)5\s*GHz?' })

                $target = $null
                if ($fiveGhz.Count -gt 0) {
                    # Highest preference wins, compared by the leading number
                    # in values such as "3. 5G first" or "3. Prefer 5GHz band".
                    $target = @($fiveGhz | Sort-Object { if ($_ -match '^\s*(\d+)') { [int]$Matches[1] } else { 0 } } | Select-Object -Last 1)[0]
                    $explicit = @($fiveGhz | Where-Object { $_ -match '(?i)prefer' -and $_ -notmatch '(?i)no preference' })
                    if ($explicit.Count -gt 0) {
                        $target = @($explicit | Sort-Object { if ($_ -match '^\s*(\d+)') { [int]$Matches[1] } else { 0 } } | Select-Object -Last 1)[0]
                    }
                } elseif ($valid -contains '3. Prefer 5GHz band') {
                    $target = '3. Prefer 5GHz band'
                }

                if (-not $target) {
                    Write-Status -Tag 'SKIP' -Message ('"' + $name + '" offers no 5 GHz preference value (values: ' + ($valid -join ' | ') + ').')
                    Add-Skipped ('Step 2: no 5 GHz preference value offered by "' + $name + '".')
                    continue
                }

                if ($property.DisplayValue -eq $target) {
                    Write-Status -Tag 'OK' -Message ('"' + $name + '" already prefers 5 GHz ("' + $target + '").')
                    Add-Applied ('Step 2: "' + $name + '" already set to "' + $target + '".')
                    continue
                }

                Set-AdvancedDisplayValue -AdapterName $name -DisplayName $property.DisplayName -DisplayValue $target
                $after = Get-NetAdapterAdvancedProperty -Name $name -DisplayName $property.DisplayName -ErrorAction SilentlyContinue
                Write-Status -Tag 'OK' -Message ('"' + $name + '" now prefers 5 GHz ("' + $target + '"; read back: "' + $after.DisplayValue + '").')
                Add-Applied ('Step 2: "' + $name + '" preferred band -> "' + $target + '".')
            } catch {
                Write-Status -Tag 'FAIL' -Message ('Could not set the preferred band on "' + $name + '": ' + $_.Exception.Message)
                Add-Skipped ('Step 2: setting preferred band failed on "' + $name + '" (' + $_.Exception.Message + ').')
            }
        }
    }

    # ------------------------------------------------------------- Step 3
    Show-Header 'Step 3 - Highest supported 802.11 mode'

    if ($wifiAdapters.Count -eq 0) {
        Write-Status -Tag 'SKIP' -Message 'No Wi-Fi adapter found.'
        Add-Skipped 'Step 3: no Wi-Fi adapter was found.'
    } else {
        foreach ($adapter in $wifiAdapters) {
            $name = $adapter.Name
            try {
                $modeProps = @(Get-AdvancedPropertySet -AdapterName $name -DisplayNamePattern '(?i)(wireless mode|802\.11.*mode)')
                if ($modeProps.Count -eq 0) {
                    Write-Status -Tag 'SKIP' -Message ('"' + $name + '" has no wireless-mode option; the driver picks the mode itself.')
                    Add-Skipped ('Step 3: no wireless-mode property on "' + $name + '".')
                    continue
                }

                $didSomething = $false
                foreach ($property in $modeProps) {
                    $best = Get-BestModeValue -Values @($property.ValidDisplayValues)
                    if (-not $best) {
                        Write-Status -Tag 'SKIP' -Message ('"' + $property.DisplayName + '" has no usable value.')
                        Add-Skipped ('Step 3: "' + $property.DisplayName + '" has no usable value.')
                        continue
                    }

                    if ($property.DisplayValue -eq $best) {
                        Write-Status -Tag 'OK' -Message ('"' + $name + '" / "' + $property.DisplayName + '" already at the highest supported value ("' + $best + '").')
                        Add-Applied ('Step 3: "' + $property.DisplayName + '" already at "' + $best + '".')
                        $didSomething = $true
                        continue
                    }

                    Set-AdvancedDisplayValue -AdapterName $name -DisplayName $property.DisplayName -DisplayValue $best
                    $after = Get-NetAdapterAdvancedProperty -Name $name -DisplayName $property.DisplayName -ErrorAction SilentlyContinue
                    Write-Status -Tag 'OK' -Message ('"' + $name + '" / "' + $property.DisplayName + '" -> "' + $best + '" (read back: "' + $after.DisplayValue + '").')
                    Add-Applied ('Step 3: "' + $property.DisplayName + '" -> "' + $best + '".')
                    $didSomething = $true
                }

                if (-not $didSomething) {
                    Add-Skipped ('Step 3: no wireless-mode change possible on "' + $name + '".')
                }
            } catch {
                Write-Status -Tag 'FAIL' -Message ('Could not set the wireless mode on "' + $name + '": ' + $_.Exception.Message)
                Add-Skipped ('Step 3: wireless-mode change failed on "' + $name + '" (' + $_.Exception.Message + ').')
            }
        }
    }

    # ------------------------------------------------------------- Step 4
    Show-Header 'Step 4 - Reset the network stack'

    $stackCommands = @(
        @{ Label = 'netsh winsock reset'; File = 'netsh.exe'; Args = @('winsock', 'reset') },
        @{ Label = 'netsh int ip reset'; File = 'netsh.exe'; Args = @('int', 'ip', 'reset') },
        @{ Label = 'ipconfig /flushdns'; File = 'ipconfig.exe'; Args = @('/flushdns') }
    )

    foreach ($item in $stackCommands) {
        try {
            $result = Invoke-NativeCommand -FilePath $item.File -Arguments $item.Args
            if ($result.Ok) {
                Write-Status -Tag 'OK' -Message ($item.Label + ' completed.')
                Add-Applied ('Step 4: ' + $item.Label + ' completed.')
            } else {
                $detail = $result.Output
                if ($detail.Length -gt 200) { $detail = $detail.Substring(0, 200) + '...' }
                Write-Status -Tag 'FAIL' -Message ($item.Label + ' returned an error: ' + $detail)
                Add-Skipped ('Step 4: ' + $item.Label + ' failed (' + $detail + ').')
            }
        } catch {
            Write-Status -Tag 'FAIL' -Message ($item.Label + ' could not run: ' + $_.Exception.Message)
            Add-Skipped ('Step 4: ' + $item.Label + ' could not run (' + $_.Exception.Message + ').')
        }
    }

    # ------------------------------------------------------------- Step 5
    Show-Header 'Step 5 - Restart the Wi-Fi adapter'

    if (-not $primaryName) {
        Write-Status -Tag 'SKIP' -Message 'No Wi-Fi adapter found, so nothing was restarted.'
        Add-Skipped 'Step 5: no Wi-Fi adapter to restart.'
    } else {
        try {
            Restart-NetAdapter -Name $primaryName -Confirm:$false -ErrorAction Stop
            Start-Sleep -Seconds 5
            Write-Status -Tag 'OK' -Message ('"' + $primaryName + '" restarted; applied settings are now active. Wi-Fi reconnects on its own.')
            Add-Applied ('Step 5: restarted "' + $primaryName + '".')

            $status = 'unknown'
            for ($i = 0; $i -lt 20; $i++) {
                $current = Get-NetAdapter -Name $primaryName -ErrorAction SilentlyContinue
                if ($current) {
                    $status = [string]$current.Status
                    if ($status -eq 'Up') { break }
                }
                Start-Sleep -Seconds 1
            }
            Write-Status -Tag 'INFO' -Message ('Adapter status after restart: ' + $status + '.')
        } catch {
            Write-Status -Tag 'FAIL' -Message ('Could not restart "' + $primaryName + '": ' + $_.Exception.Message)
            Add-Skipped ('Step 5: restarting "' + $primaryName + '" failed (' + $_.Exception.Message + ').')
        }
    }

    # ------------------------------------------------------------- Step 6
    Show-Header 'Step 6 - Summary'

    if ($script:Applied.Count -eq 0) {
        Write-Host 'Applied changes: none.' -ForegroundColor Gray
    } else {
        Write-Host ('Applied changes (' + $script:Applied.Count + '):')
        foreach ($line in $script:Applied) { Write-Host ('  - ' + $line) }
    }

    Write-Host ''
    if ($script:Skipped.Count -eq 0) {
        Write-Host 'Skipped steps: none.' -ForegroundColor Gray
    } else {
        Write-Host ('Skipped steps (' + $script:Skipped.Count + '):')
        foreach ($line in $script:Skipped) { Write-Host ('  - ' + $line) }
    }

    Write-Host ''
    Write-Host 'Notes:'
    Write-Host '  - Some changes (like the 5 GHz preference and the network stack reset) may require a reboot.'
    Write-Host '  - Results vary depending on your hardware and ISP. This applies the most common fixes; it does not guarantee a speed boost.'
    Write-Host '  - If speed is still slow, check what the radio and the internet path are doing:'
    Write-Host ('      powershell -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" -Diagnose')
    Write-Host ''
}

# ============================================================= DIAGNOSE MODE
function Get-WifiLinkInfo {
    $info = @{ Ssid = ''; Band = ''; Channel = ''; RadioType = ''; LinkMbps = 0; Signal = 0; Rssi = -100 }
    try {
        $raw = & netsh wlan show interfaces 2>&1 | Out-String
        if ($raw -match '(?m)^\s*SSID\s*:\s*(.+)$') { $info.Ssid = $Matches[1].Trim() }
        if ($raw -match '(?m)^\s*Band\s*:\s*(.+)$') { $info.Band = $Matches[1].Trim() }
        if ($raw -match '(?m)^\s*Channel\s*:\s*(.+)$') { $info.Channel = $Matches[1].Trim() }
        if ($raw -match '(?m)^\s*Radio type\s*:\s*(.+)$') { $info.RadioType = $Matches[1].Trim() }
        if ($raw -match '(?m)^\s*Receive rate \(Mbps\)\s*:\s*([\d\.,]+)') {
            $info.LinkMbps = [double](($Matches[1]) -replace ',', '.')
        }
        if ($raw -match '(?m)^\s*Signal\s*:\s*(\d+)%') { $info.Signal = [int]$Matches[1] }
        if ($raw -match '(?m)^\s*Rssi\s*:\s*(-?\d+)') { $info.Rssi = [int]$Matches[1] }
    } catch { Write-Verbose ('Could not read the Wi-Fi link: ' + $_.Exception.Message) }
    return $info
}

function Get-PingStat {
    param([string]$Target, [int]$Count = 8)
    $stats = @{ Target = $Target; Sent = $Count; Received = 0; Loss = 100; Min = 0; Avg = 0; Max = 0; Ok = $false }
    try {
        $raw = & ping.exe -n $Count -w 2000 $Target 2>&1 | Out-String
        $times = @([regex]::Matches($raw, '(?i)time[=<]\s*(\d+)\s*ms') | ForEach-Object { [int]$_.Groups[1].Value })
        if ($times.Count -gt 0) {
            $stats.Received = $times.Count
            $stats.Loss = [int][Math]::Round((($Count - $times.Count) / [double]$Count) * 100, 0)
            $stats.Min = ($times | Measure-Object -Minimum).Minimum
            $stats.Max = ($times | Measure-Object -Maximum).Maximum
            $stats.Avg = [int][Math]::Round((($times | Measure-Object -Average).Average), 0)
            $stats.Ok = $true
        } else {
            $stats.Received = 0
            $stats.Loss = 100
        }
    } catch { Write-Verbose ('Ping failed: ' + $_.Exception.Message) }
    return $stats
}

function Measure-Download {
    param([string]$Url, [int]$TimeoutSec = 60)
    $result = @{ Ok = $false; Mbps = 0; Bytes = 0; Seconds = 0; Error = '' }
    try {
        $watch = [System.Diagnostics.Stopwatch]::StartNew()
        $response = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec $TimeoutSec -ErrorAction Stop
        $watch.Stop()
        $bytes = 0
        try { $bytes = [int64]$response.RawContentLength } catch { Write-Verbose ('Content length unavailable: ' + $_.Exception.Message) }
        if ($bytes -le 0 -and $response.Content) { $bytes = [int64]$response.Content.Length }
        $seconds = $watch.Elapsed.TotalSeconds
        if ($seconds -le 0) { $seconds = 0.001 }
        $result.Ok = $true
        $result.Bytes = $bytes
        $result.Seconds = [Math]::Round($seconds, 2)
        $result.Mbps = [Math]::Round((($bytes * 8) / ($seconds * 1e6)), 2)
    } catch {
        $result.Error = $_.Exception.Message
    }
    return $result
}

function Measure-Upload {
    param([int]$Bytes = 2000000, [int]$TimeoutSec = 45)
    $result = @{ Ok = $false; Mbps = 0; Error = '' }
    try {
        $payload = New-Object byte[] $Bytes
        $watch = [System.Diagnostics.Stopwatch]::StartNew()
        Invoke-WebRequest -Uri 'https://speed.cloudflare.com/__up' -Method Post -Body $payload `
            -UseBasicParsing -TimeoutSec $TimeoutSec -ErrorAction Stop | Out-Null
        $watch.Stop()
        $seconds = $watch.Elapsed.TotalSeconds
        if ($seconds -le 0) { $seconds = 0.001 }
        $result.Ok = $true
        $result.Mbps = [Math]::Round((($Bytes * 8) / ($seconds * 1e6)), 2)
    } catch {
        $result.Error = $_.Exception.Message
    }
    return $result
}

function Get-DefaultGatewayAddress {
    try {
        $cfg = Get-NetIPConfiguration -ErrorAction Stop |
            Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' }
        if ($cfg) { return @($cfg)[0].IPv4DefaultGateway.NextHop }
    } catch { Write-Verbose ('Get-NetIPConfiguration failed: ' + $_.Exception.Message) }
    try {
        $route = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop |
            Sort-Object RouteMetric | Select-Object -First 1
        if ($route) { return $route.NextHop }
    } catch { Write-Verbose ('Get-NetRoute failed: ' + $_.Exception.Message) }
    return $null
}

function Invoke-DiagnoseMode {
    Write-Host ''
    Write-Host 'WiFiAutoFix - diagnose only (nothing will be changed)' -ForegroundColor Cyan
    Write-Host ''

    if (Test-IsAdministrator) {
        Write-Status -Tag 'INFO' -Message 'Running as administrator, but diagnose mode never changes any setting.'
    } else {
        Write-Status -Tag 'INFO' -Message 'Running without administrator rights - fine for a read-only check.'
    }

    $link = Get-WifiLinkInfo
    $gateway = Get-DefaultGatewayAddress

    Write-Host ''
    Write-Host '--- Wi-Fi link ---'
    if ($link.Ssid) {
        Write-Host ('  Network        : ' + $link.Ssid)
        Write-Host ('  Band / channel : ' + $link.Band + ' / ' + $link.Channel + ' (' + $link.RadioType + ')')
        Write-Host ('  Link rate      : ' + $link.LinkMbps + ' Mbps')
        Write-Host ('  Signal         : ' + $link.Signal + '% (RSSI ' + $link.Rssi + ' dBm)')
    } else {
        Write-Host '  No active Wi-Fi connection reported by netsh.'
    }

    Write-Host ''
    Write-Host '--- Latency ---'
    $gatewayStats = $null
    if ($gateway) {
        $gatewayStats = Get-PingStat -Target $gateway -Count 8
        Write-Host ('  Gateway ' + $gateway + ' : avg ' + $gatewayStats.Avg + ' ms, max ' + $gatewayStats.Max + ' ms, loss ' + $gatewayStats.Loss + '%')
    } else {
        Write-Host '  Default gateway not found.'
    }

    $internetStats = Get-PingStat -Target '8.8.8.8' -Count 8
    Write-Host ('  8.8.8.8 (internet) : avg ' + $internetStats.Avg + ' ms, max ' + $internetStats.Max + ' ms, loss ' + $internetStats.Loss + '%')

    Write-Host ''
    Write-Host '--- Download (10 MB from Cloudflare) ---'
    $download = $null
    $urls = @(
        'https://speed.cloudflare.com/__down?bytes=10000000',
        'https://speed.cloudflare.com/__down?bytes=5000000',
        'https://speed.cloudflare.com/__down?bytes=1000000'
    )
    $lastError = ''
    foreach ($url in $urls) {
        $attempt = Measure-Download -Url $url -TimeoutSec 60
        if ($attempt.Ok -and $attempt.Bytes -gt 0) {
            $download = $attempt
            break
        }
        $lastError = $attempt.Error
        Write-Status -Tag 'SKIP' -Message ('Test file too large for this connection, trying a smaller one (' + $url + ').')
    }

    if ($download) {
        Write-Host ('  Downloaded ' + [Math]::Round($download.Bytes / 1MB, 1) + ' MB in ' + $download.Seconds + ' s = ' + $download.Mbps + ' Mbps')
    } else {
        Write-Status -Tag 'FAIL' -Message ('Download test failed: ' + $lastError)
    }

    Write-Host ''
    Write-Host '--- Upload (2 MB, for comparison) ---'
    $upload = Measure-Upload -Bytes 2000000 -TimeoutSec 45
    if ($upload.Ok) {
        Write-Host ('  Uploaded 2 MB = ' + $upload.Mbps + ' Mbps')
    } else {
        Write-Host '  Upload test failed (this does not affect the verdict).'
    }

    # ------------------------------------------------------------ verdict
    $speed = 0
    if ($download) { $speed = $download.Mbps }

    $reasons = New-Object System.Collections.ArrayList
    $verdict = 'Looks OK'

    $gatewayBad = $false
    if ($gatewayStats) {
        if ($gatewayStats.Loss -gt 0) { $gatewayBad = $true; [void]$reasons.Add('packets to the router are being lost') }
        elseif ($gatewayStats.Avg -ge 20) { $gatewayBad = $true; [void]$reasons.Add('idle ping to the router is ' + $gatewayStats.Avg + ' ms (should be under 10 ms)') }
    }
    if ($link.Rssi -ne -100 -and $link.Rssi -le -78) { $gatewayBad = $true; [void]$reasons.Add('signal is weak at ' + $link.Rssi + ' dBm') }
    if ($link.LinkMbps -gt 0 -and $link.LinkMbps -lt 54) { $gatewayBad = $true; [void]$reasons.Add('link rate is only ' + $link.LinkMbps + ' Mbps') }

    $internetBad = $false
    if ($internetStats.Loss -gt 0) { $internetBad = $true; [void]$reasons.Add('packets to 8.8.8.8 are being lost (' + $internetStats.Loss + '%)') }
    elseif ($internetStats.Avg -ge 150) { $internetBad = $true; [void]$reasons.Add('internet ping is ' + $internetStats.Avg + ' ms') }

    if ($speed -ge 25 -and -not $gatewayBad -and -not $internetBad) {
        $verdict = 'Looks OK'
        if ($reasons.Count -eq 0) { [void]$reasons.Add('download speed and latency are both healthy') }
    } elseif ($gatewayBad) {
        $verdict = 'Likely router/WiFi issue'
        [void]$reasons.Add('the local hop is already unhealthy, so fix that first')
    } elseif ($internetBad) {
        $verdict = 'Likely ISP issue'
    } elseif ($speed -lt 10) {
        if ($upload.Ok -and $upload.Mbps -gt ($speed * 1.5)) {
            $verdict = 'Likely ISP issue'
            [void]$reasons.Add('download is much slower than upload (' + $speed + ' vs ' + $upload.Mbps + ' Mbps) while latency is fine - typical of a line limit or throttling')
        } else {
            $verdict = 'Likely laptop issue'
            [void]$reasons.Add('the radio and latency look healthy but throughput is low, so something on this PC or its driver is limiting it')
        }
    } else {
        $verdict = 'Looks OK'
        [void]$reasons.Add('download is ' + $speed + ' Mbps, which is usable for general browsing')
    }

    Write-Host ''
    Write-Host '--- Verdict ---'
    $verdictColour = 'Green'
    if ($verdict -eq 'Likely router/WiFi issue' -or $verdict -eq 'Likely laptop issue') { $verdictColour = 'Yellow' }
    if ($verdict -eq 'Likely ISP issue') { $verdictColour = 'Red' }
    Write-Host ('  ' + $verdict) -ForegroundColor $verdictColour
    foreach ($reason in $reasons) { Write-Host ('  - ' + $reason) }

    Write-Host ''
    Write-Host 'What to try next:'
    switch ($verdict) {
        'Likely laptop issue' {
            Write-Host '  - Run this tool without -Diagnose to apply the local fixes, then test again.'
            Write-Host '  - Close background apps that stream (browsers, cloud sync, game launchers) and retest.'
            Write-Host '  - Update the Wi-Fi driver from the laptop manufacturer.'
        }
        'Likely router/WiFi issue' {
            Write-Host '  - Move closer to the router, or use a 5 GHz network if one exists.'
            Write-Host '  - Power-cycle the router (unplug 30 seconds) and retest.'
            Write-Host '  - Change the router channel to 1, 6 or 11 and retest.'
        }
        'Likely ISP issue' {
            Write-Host '  - Power-cycle the router/ONT, then retest.'
            Write-Host '  - Test with a phone on the same Wi-Fi. If it is also slow, the line is the limit.'
            Write-Host '  - Contact the ISP with these numbers (down/up speed and ping).'
        }
        default {
            Write-Host '  - Nothing obvious is wrong. If a specific site feels slow, the problem is that site.'
        }
    }
    Write-Host ''
}

# ===================================================================== main
if ($Diagnose) {
    try {
        Invoke-DiagnoseMode
    } catch {
        Write-Status -Tag 'FAIL' -Message ('Diagnosis failed: ' + $_.Exception.Message)
    }
    Wait-ForClose -Code 0
} else {
    try {
        Invoke-FixMode
    } catch {
        Write-Status -Tag 'FAIL' -Message ('Unexpected error: ' + $_.Exception.Message)
    }
    if (-not $script:Relaunched) { Wait-ForClose -Code 0 }
}
