<#
.SYNOPSIS
  Sophos Health Monitor via CLI (Registry-Compatible Output)
.DESCRIPTION
  Queries SophosInterceptXCLI for real-time health status and formats output
  to match the registry-based monitoring script fields.
  Designed for N-central custom service monitors.
  
  Provides the same 22 fields as sophos_registry_monitoring.ps1 but using
  live CLI data instead of potentially stale registry values.
#>

$timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
$cliPath = "C:\Program Files\Sophos\Endpoint Defense\SophosInterceptXCLI.exe"

# Initialize result object (matching registry script structure)
$result = [ordered]@{
    HealthStatus = $null
    HealthStatusDescription = $null
    ServiceHealth = $null
    ThreatHealth = $null
    AdminIsolation = $null
    RebootRequired = $null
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

if (-not (Test-Path $cliPath)) {
    $result.Error = "SophosInterceptXCLI not found"
    # Fallback to registry for basic info
    try {
        $autoUpdatePath = "HKLM:\SOFTWARE\Sophos\AutoUpdate"
        if (Test-Path $autoUpdatePath) {
            $autoProps = Get-ItemProperty -Path $autoUpdatePath -ErrorAction SilentlyContinue
            $result.AutoUpdateVersion = $autoProps.ProductVersion
            $result.CustomerID = $autoProps.CustomerID
            $result.CloudManaged = if ($autoProps.IsManaged -eq 1) { "Yes" } else { "No" }
        }
    } catch {}
    
    $result
    exit 0
}

try {
    # --- Query CLI for software monitor data ---
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $cliPath
    $psi.Arguments = "query softwaremonitor all --json"
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $psi
    $process.Start() | Out-Null
    
    $json = $process.StandardOutput.ReadToEnd()
    $process.WaitForExit()
    
    if (-not $json -or $process.ExitCode -ne 0) { 
        throw "CLI returned no data or error code $($process.ExitCode)" 
    }
    
    $data = $json | ConvertFrom-Json
    $sm = $data.SoftwareMonitoring
    $software = $sm.software_details
    $threat = $sm.threat_details
    $system = $sm.system_details
    
    # --- 1. Map Health Status (from overall_endpoint_assessment) ---
    # CLI uses: "good", "suspicious", "poor", "bad"
    # Registry uses: 0=Bad, 1=Poor, 2=Suspicious, 3=Good
    $result.HealthStatusDescription = switch ($sm.overall_endpoint_assessment) {
        "good"       { $result.HealthStatus = 3; "Good" }
        "suspicious" { $result.HealthStatus = 2; "Suspicious" }
        "poor"       { $result.HealthStatus = 1; "Poor" }
        "bad"        { $result.HealthStatus = 0; "Bad" }
        default      { $result.HealthStatus = $null; "Unknown" }
    }
    
    # --- 2. Map Service Health (from operational_assessment) ---
    $result.ServiceHealth = switch ($software.operational_details.operational_assessment) {
        "good" { "Good" }
        default { "Issues Detected" }
    }
    
    # --- 3. Map Threat Health (from overall_threat_assessment) ---
    $result.ThreatHealth = switch ($threat.overall_threat_assessment) {
        "good" { "No Threats" }
        default { "Threats Detected" }
    }
    
    # --- 4. Get AdminIsolation status from threat details ---
    $result.AdminIsolation = $threat.admin_isolation
    
    # --- 5. Get RebootRequired status from updating details ---
    $result.RebootRequired = $software.updating_details.reboot_required
    
    # --- 6. Get Tamper Protection from Registry (CLI doesn't expose this) ---
    try {
        $policyDriverPath = "HKLM:\SOFTWARE\Sophos\Management\Policy\Driver"
        if (Test-Path $policyDriverPath) {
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
        $result.TamperProtectionEnabled = "Unknown"
    }
    
    # --- 5. Get Encryption Status from Registry (CLI doesn't provide encryption details) ---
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
                default { "Unknown" }
            }
            
            $result.BitLockerError = $encProps.BitLockerError
            $result.TpmAvailable = if ($encProps.TpmAvailable -eq 1) { "Yes" } else { "No" }
            $result.TpmReady = if ($encProps.TpmReady -eq 1) { "Yes" } else { "No" }
        }
    } catch {}
    
    # --- 6. Get Installed Products from Version Info ---
    $installedProducts = @()
    if ($software.updating_details.VersionInfo) {
        foreach ($ver in $software.updating_details.VersionInfo) {
            if ($ver.name) {
                $installedProducts += $ver.name
            }
        }
    }
    $result.InstalledProducts = $installedProducts
    
    # --- 7. Get Version Info from CLI and Registry ---
    $coreVersion = ($software.updating_details.VersionInfo | Where-Object { $_.name -eq "Core Agent" } | Select-Object -ExpandProperty Version -ErrorAction SilentlyContinue)
    $result.AutoUpdateVersion = if ($coreVersion) { $coreVersion } else { $null }
    
    # Get CustomerID and CloudManaged from registry
    try {
        $autoUpdatePath = "HKLM:\SOFTWARE\Sophos\AutoUpdate"
        if (Test-Path $autoUpdatePath) {
            $autoProps = Get-ItemProperty -Path $autoUpdatePath -ErrorAction SilentlyContinue
            $result.CustomerID = $autoProps.CustomerID
            $result.CloudManaged = if ($autoProps.IsManaged -eq 1) { "Yes" } else { "No" }
            if (-not $result.AutoUpdateVersion) {
                $result.AutoUpdateVersion = $autoProps.ProductVersion
            }
        }
    } catch {}
    
    # --- 8. Multi-AV Detection from WMI/Security Center ---
    try {
        $allAVProducts = @()
        $nonSophosAV = @()
        
        # Use CLI security products data first
        if ($system.security_products.antivirus_details) {
            foreach ($av in $system.security_products.antivirus_details) {
                $avState = switch ($av.state) {
                    "on" { "Enabled" }
                    "off" { "Disabled" }
                    default { $av.state }
                }
                $avInfo = "$($av.name) (State: $avState)"
                $allAVProducts += $avInfo
                
                if ($av.name -notmatch "Sophos") {
                    $nonSophosAV += $avInfo
                }
            }
        }
        
        # Fallback to WMI if CLI didn't provide AV data
        if ($allAVProducts.Count -eq 0) {
            try {
                $avProducts = Get-CimInstance -Namespace "root\SecurityCenter2" -ClassName "AntiVirusProduct" -ErrorAction SilentlyContinue
                
                foreach ($av in $avProducts) {
                    $avName = $av.displayName
                    $avState = $av.productState
                    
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
                    
                    if ($avName -notmatch "Sophos") {
                        $nonSophosAV += $avInfo
                    }
                }
            } catch {}
        }
        
        $result.AllAntivirusProducts = $allAVProducts
        $result.NonSophosAVDetected = $nonSophosAV
        $result.NonSophosAVCount = $nonSophosAV.Count
        
    } catch {
        $result.AllAntivirusProducts = @("Error reading")
        $result.NonSophosAVDetected = @("Error reading")
    }
    
    # --- 9. Get Scan Times from Registry (CLI doesn't provide scan history) ---
    try {
        $backgroundScanPath = "HKLM:\SOFTWARE\Sophos\EndpointDefense\BackgroundScanV2"
        if (Test-Path $backgroundScanPath) {
            $scanProps = Get-ItemProperty -Path $backgroundScanPath -ErrorAction SilentlyContinue
            
            # Convert compact ISO format
            if ($scanProps.OverallLastStartedTime -match '(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})Z') {
                $dateStr = "$($matches[1])-$($matches[2])-$($matches[3])T$($matches[4]):$($matches[5]):$($matches[6])Z"
                $result.LastScheduledScanStarted = ([DateTime]::Parse($dateStr)).ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss")
            }
            
            if ($scanProps.System32LastCompletedTime -match '(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})Z') {
                $dateStr = "$($matches[1])-$($matches[2])-$($matches[3])T$($matches[4]):$($matches[5]):$($matches[6])Z"
                $result.LastScheduledScanCompleted = ([DateTime]::Parse($dateStr)).ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss")
            }
            
            if ($scanProps.BurndownLastCompletedTime -match '(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})Z') {
                $dateStr = "$($matches[1])-$($matches[2])-$($matches[3])T$($matches[4]):$($matches[5]):$($matches[6])Z"
                $result.LastBackgroundScanCompleted = ([DateTime]::Parse($dateStr)).ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss")
            }
        }
    } catch {}
    
    # --- 10. Get Update Times from Registry ---
    try {
        $updateStatusPath = "HKLM:\SOFTWARE\Sophos\AutoUpdate\UpdateStatus"
        if (Test-Path $updateStatusPath) {
            $updateProps = Get-ItemProperty -Path $updateStatusPath -ErrorAction SilentlyContinue
            
            # Convert Unix timestamp
            if ($updateProps.LastUpdateTime -gt 0) {
                $origin = New-Object DateTime 1970, 1, 1, 0, 0, 0, ([DateTimeKind]::Utc)
                $result.LastUpdateTime = $origin.AddSeconds($updateProps.LastUpdateTime).ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss")
            }
            
            if ($updateProps.LastSyncedTime -gt 0) {
                $origin = New-Object DateTime 1970, 1, 1, 0, 0, 0, ([DateTimeKind]::Utc)
                $result.LastSyncTime = $origin.AddSeconds($updateProps.LastSyncedTime).ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss")
            }
        }
    } catch {}
    
} catch {
    $result.Error = $_.Exception.Message
}

# --- Output for N-central (flatten arrays) ---
$outHealthStatus = $result.HealthStatusDescription
$outServiceHealth = $result.ServiceHealth
$outThreatHealth = $result.ThreatHealth
$outAdminIsolation = $result.AdminIsolation
$outRebootRequired = $result.RebootRequired
$outTamperProtectionEnabled = $result.TamperProtectionEnabled
$outEncryptionState = $result.EncryptionStateDescription
$outBitLockerError = $result.BitLockerError
$outTpmAvailable = $result.TpmAvailable
$outTpmReady = $result.TpmReady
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

# Display results
$result