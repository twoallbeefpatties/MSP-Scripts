<#
.SYNOPSIS
  Sophos Registry-Based Health Monitor with Multi-AV Detection
.DESCRIPTION
  Extracts comprehensive Sophos endpoint health metrics from Windows Registry and WMI.
  Designed for N-central custom service monitors.
  
  Retrieves:
  - Tamper Protection status
  - Encryption State with TPM validation
  - Health Status with service/threat aggregate flags
  - Last Scan Times (Scheduled, Background, Full)
  - Component Update tracking
  - Installed Sophos products
  - Multi-AV detection via WMI Security Center
  - Windows Defender conflict detection
#>

$timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"

# Helper function to convert Unix timestamp to readable date
function ConvertFrom-UnixTime {
    param([long]$UnixTime)
    try {
        if ($UnixTime -gt 0) {
            $origin = New-Object DateTime 1970, 1, 1, 0, 0, 0, ([DateTimeKind]::Utc)
            return $origin.AddSeconds($UnixTime).ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss")
        }
    } catch {
        return $null
    }
    return $null
}

# Helper function to convert ISO compact timestamp to readable date
function ConvertFrom-CompactISO {
    param([string]$CompactISO)
    try {
        if ($CompactISO -match '(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})Z') {
            $dateStr = "$($matches[1])-$($matches[2])-$($matches[3])T$($matches[4]):$($matches[5]):$($matches[6])Z"
            return ([DateTime]::Parse($dateStr)).ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss")
        }
    } catch {
        return $null
    }
    return $null
}

# Initialize result object
$result = [ordered]@{
    HealthStatus = $null
    HealthStatusDescription = $null
    ServiceHealth = $null
    ThreatHealth = $null
    TamperProtectionEnabled = $null
    InstalledProducts = @()
    NonSophosAVCount = 0
    AutoUpdateVersion = $null
    CloudManaged = $null
    EncryptionState = $null
    EncryptionStateDescription = $null
    BitLockerError = $null
    TpmAvailable = $null
    TpmReady = $null
    AllAntivirusProducts = @()
    NonSophosAVDetected = @()
    LastScheduledScanStarted = $null
    LastScheduledScanCompleted = $null
    LastBackgroundScanCompleted = $null
    LastUpdateTime = $null
    LastSyncTime = $null
    CustomerID = $null
    Error = $null
}

try {
    # --- 1. Get Tamper Protection Status ---
    try {
        $policyDriverPath = "HKLM:\SOFTWARE\Sophos\Management\Policy\Driver"
        if (Test-Path $policyDriverPath) {
            # Get the most recent policy (highest timestamp folder)
            $latestPolicy = Get-ChildItem $policyDriverPath -ErrorAction SilentlyContinue | 
                            Sort-Object Name -Descending | 
                            Select-Object -First 1
            
            if ($latestPolicy) {
                $tamperPath = Join-Path $latestPolicy.PSPath "tamper_protection"
                if (Test-Path $tamperPath) {
                    $tamperEnabled = Get-ItemProperty -Path $tamperPath -Name "tamper_protection_enabled" -ErrorAction SilentlyContinue
                    $result.TamperProtectionEnabled = if ($tamperEnabled.tamper_protection_enabled -eq 1) { "Enabled" } else { "Disabled" }
                }
            }
        }
    } catch {
        $result.TamperProtectionEnabled = "Error reading"
    }

    # --- 2. Get Encryption Status ---
    try {
        $encryptionPath = "HKLM:\SOFTWARE\Sophos\DataProtection\Status"
        if (Test-Path $encryptionPath) {
            $encProps = Get-ItemProperty -Path $encryptionPath -ErrorAction SilentlyContinue
            
            $result.EncryptionState = $encProps.ComputerEncryptionState
            $result.EncryptionStateDescription = switch ($encProps.ComputerEncryptionState) {
                0 { "Not Encrypted" }
                1 { "Encryption In Progress" }
                2 { "Partially Encrypted" }
                3 { "Encryption Suspended" }
                4 { "Fully Encrypted" }
                5 { "Decryption In Progress" }
                default { "Unknown ($($encProps.ComputerEncryptionState))" }
            }
            
            $result.BitLockerError = $encProps.BitLockerError
            $result.TpmAvailable = if ($encProps.TpmAvailable -eq 1) { "Yes" } else { "No" }
            $result.TpmReady = if ($encProps.TpmReady -eq 1) { "Yes" } else { "No" }
        }
    } catch {
        $result.EncryptionState = "Error reading"
    }

    # --- 3. Get Health Status ---
    try {
        $healthStatusPath = "HKLM:\SOFTWARE\Sophos\Health\PersistedStatus"
        if (Test-Path $healthStatusPath) {
            # Get the most recent health status (highest timestamp folder)
            $latestHealth = Get-ChildItem $healthStatusPath -ErrorAction SilentlyContinue | 
                           Sort-Object Name -Descending | 
                           Select-Object -First 1
            
            if ($latestHealth) {
                $healthProps = Get-ItemProperty -Path $latestHealth.PSPath -ErrorAction SilentlyContinue
                
                $result.HealthStatus = $healthProps.health
                $result.HealthStatusDescription = switch ($healthProps.health) {
                    0 { "Bad" }
                    1 { "Poor" }
                    2 { "Suspicious" }
                    3 { "Good" }
                    default { "Unknown ($($healthProps.health))" }
                }
                
                $result.ServiceHealth = switch ($healthProps.service) {
                    0 { "Good" }
                    1 { "Issues Detected" }
                    default { "Unknown ($($healthProps.service))" }
                }
                
                $result.ThreatHealth = switch ($healthProps.threat) {
                    0 { "No Threats" }
                    1 { "Threats Detected" }
                    default { "Unknown ($($healthProps.threat))" }
                }
            }
        }
    } catch {
        $result.HealthStatus = "Error reading"
    }

    # --- 4. Get Last Scan Times ---
    try {
        $backgroundScanPath = "HKLM:\SOFTWARE\Sophos\EndpointDefense\BackgroundScanV2"
        if (Test-Path $backgroundScanPath) {
            $scanProps = Get-ItemProperty -Path $backgroundScanPath -ErrorAction SilentlyContinue
            
            $result.LastScheduledScanStarted = ConvertFrom-CompactISO $scanProps.OverallLastStartedTime
            $result.LastScheduledScanCompleted = ConvertFrom-CompactISO $scanProps.System32LastCompletedTime
            $result.LastBackgroundScanCompleted = ConvertFrom-CompactISO $scanProps.BurndownLastCompletedTime
        }
    } catch {
        $result.LastScheduledScanStarted = "Error reading"
    }

    # --- 5. Get Last Update Time ---
    try {
        $updateStatusPath = "HKLM:\SOFTWARE\Sophos\AutoUpdate\UpdateStatus"
        if (Test-Path $updateStatusPath) {
            $updateProps = Get-ItemProperty -Path $updateStatusPath -ErrorAction SilentlyContinue
            
            $result.LastUpdateTime = ConvertFrom-UnixTime $updateProps.LastUpdateTime
            $result.LastSyncTime = ConvertFrom-UnixTime $updateProps.LastSyncedTime
        }
    } catch {
        $result.LastUpdateTime = "Error reading"
    }

    # --- 6. Get Installed Products ---
    try {
        $productsPath = "HKLM:\SOFTWARE\Sophos\AutoUpdate\Products"
        if (Test-Path $productsPath) {
            $products = Get-ChildItem $productsPath -ErrorAction SilentlyContinue
            
            foreach ($product in $products) {
                $productProps = Get-ItemProperty -Path $product.PSPath -ErrorAction SilentlyContinue
                if ($productProps.ProductName) {
                    $result.InstalledProducts += $productProps.ProductName
                }
            }
        }
    } catch {
        $result.InstalledProducts = @("Error reading")
    }

    # --- 7. Get AutoUpdate Info ---
    try {
        $autoUpdatePath = "HKLM:\SOFTWARE\Sophos\AutoUpdate"
        if (Test-Path $autoUpdatePath) {
            $autoProps = Get-ItemProperty -Path $autoUpdatePath -ErrorAction SilentlyContinue
            
            $result.AutoUpdateVersion = $autoProps.ProductVersion
            $result.CustomerID = $autoProps.CustomerID
            $result.CloudManaged = if ($autoProps.IsManaged -eq 1) { "Yes" } else { "No" }
        }
    } catch {
        $result.AutoUpdateVersion = "Error reading"
    }

    # --- 8. Detect All Installed Antivirus Products via WMI ---
    try {
        $allAVProducts = @()
        $nonSophosAV = @()
        
        # Query Windows Security Center for antivirus products (Windows 8+)
        try {
            $avProducts = Get-CimInstance -Namespace "root\SecurityCenter2" -ClassName "AntiVirusProduct" -ErrorAction SilentlyContinue
            
            foreach ($av in $avProducts) {
                $avName = $av.displayName
                $avState = $av.productState
                
                # Decode product state (hex value contains multiple flags)
                # Bit 13-16: Product state (On/Off)
                # Bit 17-20: Definition state (Up-to-date/Out-of-date)
                $hex = [Convert]::ToString($avState, 16).PadLeft(6, '0')
                $productStateCode = $hex.Substring(2, 2)
                $defStateCode = $hex.Substring(4, 2)
                
                $isEnabled = switch ($productStateCode) {
                    "10" { "Enabled" }
                    "11" { "Enabled" }
                    "00" { "Disabled" }
                    "01" { "Disabled" }
                    default { "Unknown" }
                }
                
                $isUpToDate = switch ($defStateCode) {
                    "00" { "Up-to-date" }
                    "10" { "Out-of-date" }
                    default { "Unknown" }
                }
                
                $avInfo = "$avName (State: $isEnabled, Definitions: $isUpToDate)"
                $allAVProducts += $avInfo
                
                # Check if this is a non-Sophos product
                if ($avName -notmatch "Sophos") {
                    $nonSophosAV += $avInfo
                }
            }
        } catch {
            # SecurityCenter2 might not be available on older systems
        }
        
        # Fallback: Check Windows Defender status via registry
        try {
            $defenderPath = "HKLM:\SOFTWARE\Microsoft\Windows Defender"
            if (Test-Path $defenderPath) {
                $defenderProps = Get-ItemProperty -Path $defenderPath -ErrorAction SilentlyContinue
                
                # Check if Defender is disabled
                $disableRealtimeMonitoring = Get-ItemProperty -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection" -Name "DisableRealtimeMonitoring" -ErrorAction SilentlyContinue
                $defenderDisabled = Get-ItemProperty -Path $defenderPath -Name "DisableAntiSpyware" -ErrorAction SilentlyContinue
                
                $defenderEnabled = $true
                if ($defenderDisabled.DisableAntiSpyware -eq 1 -or $disableRealtimeMonitoring.DisableRealtimeMonitoring -eq 1) {
                    $defenderEnabled = $false
                }
                
                $defenderInfo = "Windows Defender (State: $(if($defenderEnabled){'Enabled'}else{'Disabled'}))"
                
                # Only add if not already detected via Security Center
                if ($allAVProducts -notmatch "Windows Defender|Microsoft Defender") {
                    $allAVProducts += $defenderInfo
                    if ($defenderEnabled) {
                        $nonSophosAV += $defenderInfo
                    }
                }
            }
        } catch {
            # Defender registry check failed
        }
        
        $result.AllAntivirusProducts = $allAVProducts
        $result.NonSophosAVDetected = $nonSophosAV
        $result.NonSophosAVCount = $nonSophosAV.Count
        
    } catch {
        $result.AllAntivirusProducts = @("Error reading")
        $result.NonSophosAVDetected = @("Error reading")
        $result.NonSophosAVCount = 0
    }

} catch {
    $result.Error = $_.Exception.Message
}

# --- Output for N-central (flatten arrays) ---
$outTamperProtectionEnabled = $result.TamperProtectionEnabled
$outEncryptionState = $result.EncryptionStateDescription
$outBitLockerError = $result.BitLockerError
$outTpmAvailable = $result.TpmAvailable
$outTpmReady = $result.TpmReady
$outHealthStatus = $result.HealthStatusDescription
$outServiceHealth = $result.ServiceHealth
$outThreatHealth = $result.ThreatHealth
$outLastScheduledScanStarted = $result.LastScheduledScanStarted
$outLastScheduledScanCompleted = $result.LastScheduledScanCompleted
$outLastBackgroundScanCompleted = $result.LastBackgroundScanCompleted
$outLastUpdateTime = $result.LastUpdateTime
$outLastSyncTime = $result.LastSyncTime
$outInstalledProducts = ($result.InstalledProducts -join ", ")
$outAutoUpdateVersion = $result.AutoUpdateVersion
$outCustomerID = $result.CustomerID
$outCloudManaged = $result.CloudManaged
$outAllAntivirusProducts = ($result.AllAntivirusProducts -join " | ")
$outNonSophosAVDetected = ($result.NonSophosAVDetected -join " | ")
$outNonSophosAVCount = $result.NonSophosAVCount
$outError = $result.Error

# Display results as table for console
$result
