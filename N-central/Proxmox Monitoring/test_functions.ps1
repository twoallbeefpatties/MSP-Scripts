# ==========================
# Test Script for Proxmox Functions
# ==========================

# 1. Load the functions
. (Join-Path -Path $PSScriptRoot -ChildPath 'proxmox_utils.ps1')

# 2. Configuration
$ProxmoxURL = ""
$Username   = ""
$Password   = ""
$NodeName   = ""

Write-Host "Testing Proxmox Functions..." -ForegroundColor Cyan

# 3. Test Connect-Proxmox
try {
    Write-Host "Connecting to Proxmox..." -NoNewline
    $session = Connect-Proxmox -ProxmoxURL $ProxmoxURL -Username $Username -Password $Password -SkipCertificateCheck
    Write-Host " [OK]" -ForegroundColor Green
} catch {
    Write-Host " [FAILED]" -ForegroundColor Red
    Write-Error $_
    exit
}

# --- New Tests ---

# Test Get-ProxmoxVersion
try {
    Write-Host "Getting Version..." -NoNewline
    $version = Get-ProxmoxVersion -Session $session
    Write-Host " [OK]" -ForegroundColor Green
    Write-Host "Version: $($version.version) (Release: $($version.release))"
} catch {
    Write-Host " [FAILED]" -ForegroundColor Red
    Write-Error $_
}

# Test Get-ProxmoxClusterStatus
try {
    Write-Host "Getting Cluster Status..." -NoNewline
    $cluster = Get-ProxmoxClusterStatus -Session $session
    Write-Host " [OK]" -ForegroundColor Green
    $cluster | Format-Table -AutoSize
} catch {
    Write-Host " [FAILED]" -ForegroundColor Red
    Write-Error $_
}

# Test Get-ProxmoxPools
try {
    Write-Host "Getting Pools..." -NoNewline
    $pools = Get-ProxmoxPools -Session $session
    Write-Host " [OK]" -ForegroundColor Green
    if ($pools) { $pools | Format-Table -AutoSize } else { Write-Warning "No pools found." }
} catch {
    Write-Host " [FAILED]" -ForegroundColor Red
    Write-Error $_
}

# Test Get-ProxmoxNodeStorage
try {
    Write-Host "Getting Node Storage..." -NoNewline
    $storage = Get-ProxmoxNodeStorage -Session $session -NodeName $NodeName
    Write-Host " [OK]" -ForegroundColor Green
    $storage | Select-Object storage, type, @{N='Used';E={"{0:N2} GB" -f ($_.used/1GB)}}, @{N='Total';E={"{0:N2} GB" -f ($_.total/1GB)}} | Format-Table -AutoSize
} catch {
    Write-Host " [FAILED]" -ForegroundColor Red
    Write-Error $_
}

# Test Get-ProxmoxNodeNetwork
try {
    Write-Host "Getting Node Network..." -NoNewline
    $network = Get-ProxmoxNodeNetwork -Session $session -NodeName $NodeName
    Write-Host " [OK]" -ForegroundColor Green
    $network | Select-Object iface, type, active, address, cidr | Format-Table -AutoSize
} catch {
    Write-Host " [FAILED]" -ForegroundColor Red
    Write-Error $_
}

# Test Get-ProxmoxContainers
try {
    Write-Host "Getting LXC Containers..." -NoNewline
    $lxc = Get-ProxmoxContainers -Session $session -NodeName $NodeName
    Write-Host " [OK]" -ForegroundColor Green
    if ($lxc) { $lxc | Format-Table -AutoSize } else { Write-Warning "No LXC containers found." }
} catch {
    Write-Host " [FAILED]" -ForegroundColor Red
    Write-Error $_
}

# --- Existing Tests ---

# 4. Test Get-ProxmoxNodeStatus
try {
    Write-Host "Getting Node Status..." -NoNewline
    $nodeStatus = Get-ProxmoxNodeStatus -Session $session -NodeName $NodeName

    if ($nodeStatus) {
        Write-Host " [OK]" -ForegroundColor Green
        Write-Host "Node: $($nodeStatus.NodeName)"
        Write-Host "CPU: $(if ($nodeStatus.CPUUsage) { "{0:P1}" -f $nodeStatus.CPUUsage } else { "N/A" })"
        Write-Host "Mem: $(if ($nodeStatus.MemoryUsed) { "{0:N0} MB" -f ($nodeStatus.MemoryUsed / 1MB) } else { "N/A" })"
        Write-Host "Uptime: $(if ($nodeStatus.Uptime) { "{0:N0} sec" -f $nodeStatus.Uptime } else { "N/A" })"
    } else {
        Write-Host " [FAILED] (Returned null)" -ForegroundColor Red
    }
} catch {
    Write-Host " [FAILED]" -ForegroundColor Red
    Write-Error $_
}

Write-Host ""

# 5. Test Get-ProxmoxVMs
try {
    Write-Host "Getting VM List..." -NoNewline
    $vms = Get-ProxmoxVMs -Session $session -NodeName $NodeName
    Write-Host " [OK]" -ForegroundColor Green

    if ($vms.Count -gt 0) {
        $vms | Select-Object VMID, Name, Status,
            @{N='CPU';E={if ($_.CPUUsage) { "{0:P1}" -f $_.CPUUsage } else { "N/A" }}},
            @{N='Memory';E={if ($_.MemoryUsed) { "{0:N0} MB" -f ($_.MemoryUsed / 1MB) } else { "N/A" }}} |
            Format-Table -AutoSize
    } else {
        Write-Warning "No VMs found."
    }
} catch {
    Write-Host " [FAILED]" -ForegroundColor Red
    Write-Error $_
}

Write-Host "Test Complete." -ForegroundColor Cyan
