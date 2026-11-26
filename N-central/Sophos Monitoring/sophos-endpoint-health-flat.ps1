<#
.SYNOPSIS
  Sophos Endpoint Health Monitor (N-central Flat JSON)
.DESCRIPTION
  Runs SophosInterceptXCLI and outputs a flattened JSON summary (depth 1).
  Designed for N-central custom service monitors.
  Only shows Sophos Intercept X and Windows Defender products.
#>

$timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
$cliPath = "C:\Program Files\Sophos\Endpoint Defense\SophosInterceptXCLI.exe"

if (-not (Test-Path $cliPath)) {
    Write-Host "{""Error"":""SophosInterceptXCLI not found"",""Timestamp"":""$timestamp""}"
    exit 3
}

try {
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
    
    if (-not $json -or $process.ExitCode -ne 0) { throw "No data returned or CLI error" }
    $data = $json | ConvertFrom-Json
} catch {
    Write-Host "{""Error"":""Failed to query SophosInterceptXCLI"",""Timestamp"":""$timestamp""}"
    exit 3
}

$sm       = $data.SoftwareMonitoring
$software = $sm.software_details
$threat   = $sm.threat_details
$system   = $sm.system_details
$syncsec  = $sm.syncsec_details

# --- Set default AV/Firewall states ---
$AVSophosInterceptX = "off"
$AVWindowsDefender  = "off"
$FWSophosInterceptX = "off"
$FWWindowsFirewall  = "off"

# --- Map detected antivirus products ---
if ($system.security_products.antivirus_details) {
    foreach ($av in $system.security_products.antivirus_details) {
        switch -Regex ($av.name) {
            "Intercept" { $AVSophosInterceptX = $av.state }
            "Defender"  { $AVWindowsDefender  = $av.state }
        }
    }
}

# --- Map detected firewall products ---
if ($system.security_products.firewall_details) {
    foreach ($fw in $system.security_products.firewall_details) {
        switch -Regex ($fw.name) {
            "Intercept" { $FWSophosInterceptX = $fw.state }
            "Windows"   { $FWWindowsFirewall  = $fw.state }
        }
    }
}

# --- Calculate days since last system update ---
$daysSinceUpdate = $null
if ($system.os_assessment.last_system_update) {
    try {
        $lastUpdateDate = [DateTime]::Parse($system.os_assessment.last_system_update)
        $daysSinceUpdate = [Math]::Round(((Get-Date) - $lastUpdateDate).TotalDays, 0)
    } catch {
        $daysSinceUpdate = $null
    }
}

# --- Build flat result object ---
$result = [ordered]@{
    EndpointHealthStatus     = $sm.overall_endpoint_assessment
    ThreatProtectionStatus   = $threat.overall_threat_assessment
    ThreatCount              = $threat.threat
    AdminIsolation           = $threat.admin_isolation
    AdaptiveAttackProtection = $threat.adaptive_attack_protection
    BehavioralIsolation      = $threat.behavioral_isolation
    SyncSecStatus            = $syncsec.overall_syncsec_assessment
    SoftwareStatus           = $software.overall_software_assessment
    CommunicationStatus      = $software.communication_details.communication_assessment
    OperationalStatus        = $software.operational_details.operational_assessment
    UpdatingStatus           = $software.updating_details.updating_assessment
    DownloadStatus           = $software.updating_details.download_state
    InstallStatus            = $software.updating_details.install_state
    RebootRequired           = $software.updating_details.reboot_required
    SystemHealthStatus       = $system.system_assessment
    HardwareStatus           = $system.hardware_specs_assessment
    SecurityProductsStatus   = $system.security_products_assessment
    LastSystemUpdate         = $system.os_assessment.last_system_update
    DaysSinceLastUpdate      = $daysSinceUpdate
    CoreAgentVersion         = ($software.updating_details.VersionInfo | Where-Object { $_.name -eq "Core Agent" } | Select-Object -ExpandProperty Version -ErrorAction SilentlyContinue)
    InterceptXVersion        = ($software.updating_details.VersionInfo | Where-Object { $_.name -like "*Intercept*" } | Select-Object -ExpandProperty Version -ErrorAction SilentlyContinue)
    DeviceEncryptionVersion  = ($software.updating_details.VersionInfo | Where-Object { $_.name -like "*Encryption*" } | Select-Object -ExpandProperty Version -ErrorAction SilentlyContinue)
    AVSophosInterceptX       = $AVSophosInterceptX
    AVWindowsDefender        = $AVWindowsDefender
    FWSophosInterceptX       = $FWSophosInterceptX
    FWWindowsFirewall        = $FWWindowsFirewall
    DriverStatus             = $software.running_details.driver_assessment
    ProcessStatus            = $software.running_details.process_assessment
    ServiceStatus            = $software.running_details.service_assessment
    RunningDrivers           = ($software.running_details.driver_details | Where-Object { $_.running_state -eq "running" }).Count
    RunningProcesses         = ($software.running_details.process_details | Where-Object { $_.running_state -eq "running" }).Count
    RunningServices          = ($software.running_details.service_details | Where-Object { $_.running_state -eq "running" }).Count
    CentralPollServerStatus  = ($software.communication_details.channels | Where-Object { $_.name -eq "Central Poll Server" } | Select-Object -ExpandProperty state -ErrorAction SilentlyContinue)
    CentralPushServerStatus  = ($software.communication_details.channels | Where-Object { $_.name -eq "Central Push Server" } | Select-Object -ExpandProperty state -ErrorAction SilentlyContinue)
}

$outEndpointHealthStatus = $result.EndpointHealthStatus
$outThreatProtectionStatus = $result.ThreatProtectionStatus
$outThreatCount = $result.ThreatCount
$outAdminIsolation = $result.AdminIsolation
$outAdaptiveAttackProtection = $result.AdaptiveAttackProtection
$outBehavioralIsolation = $result.BehavioralIsolation
$outSyncSecStatus = $result.SyncSecStatus
$outSoftwareStatus = $result.SoftwareStatus
$outCommunicationStatus = $result.CommunicationStatus
$outOperationalStatus = $result.OperationalStatus
$outUpdatingStatus = $result.UpdatingStatus
$outDownloadStatus = $result.DownloadStatus
$outInstallStatus = $result.InstallStatus
$outRebootRequired = $result.RebootRequired
$outSystemHealthStatus = $result.SystemHealthStatus
$outHardwareStatus = $result.HardwareStatus
$outSecurityProductsStatus = $result.SecurityProductsStatus
$outLastSystemUpdate = $result.LastSystemUpdate
$outDaysSinceLastUpdate = $result.DaysSinceLastUpdate
$outCoreAgentVersion = $result.CoreAgentVersion
$outInterceptXVersion = $result.InterceptXVersion
$outDeviceEncryptionVersion = $result.DeviceEncryptionVersion
$outAVSophosInterceptX = $result.AVSophosInterceptX
$outAVWindowsDefender = $result.AVWindowsDefender
$outFWSophosInterceptX = $result.FWSophosInterceptX
$outFWWindowsFirewall = $result.FWWindowsFirewall
$outDriverStatus = $result.DriverStatus
$outProcessStatus = $result.ProcessStatus
$outServiceStatus = $result.ServiceStatus
$outRunningDrivers = $result.RunningDrivers
$outRunningProcesses = $result.RunningProcesses
$outRunningServices = $result.RunningServices
$outCentralPollServerStatus = $result.CentralPollServerStatus
$outCentralPushServerStatus = $result.CentralPushServerStatus
