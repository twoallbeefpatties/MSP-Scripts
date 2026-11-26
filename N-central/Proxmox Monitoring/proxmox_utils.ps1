# ==========================================
# Proxmox API Utility Functions
# ==========================================

$script:ProxmoxCurlCommand = $null
$script:InvokeRestMethodSupportsSkipCert = $null
$script:ProxmoxTlsConfigured = $false

function Get-ProxmoxCurlCommand {
    if (-not $script:ProxmoxCurlCommand) {
        foreach ($candidate in 'curl.exe', 'curl') {
            $command = Get-Command -Name $candidate -CommandType Application -ErrorAction SilentlyContinue
            if ($command) {
                $script:ProxmoxCurlCommand = $command.Definition
                break
            }
        }
    }

    return $script:ProxmoxCurlCommand
}

function Test-ProxmoxSkipCertificateSupport {
    if ($null -eq $script:InvokeRestMethodSupportsSkipCert) {
        try {
            $script:InvokeRestMethodSupportsSkipCert = ((Get-Command Invoke-RestMethod).Parameters.Keys -contains 'SkipCertificateCheck')
        } catch {
            $script:InvokeRestMethodSupportsSkipCert = $false
        }
    }

    return $script:InvokeRestMethodSupportsSkipCert
}

function Invoke-ProxmoxRestFallback {
    param(
        [Parameter(Mandatory=$true)]
        [string]$Uri,

        [string]$Method = 'Get',

        [hashtable]$Headers = @{},

        [Object]$Body = $null,

        [switch]$SkipCertificateCheck
    )

    if (-not $script:ProxmoxTlsConfigured -and $PSVersionTable.PSVersion.Major -lt 6) {
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
        $script:ProxmoxTlsConfigured = $true
    }

    $invokeParams = @{
        Uri         = $Uri
        Method      = $Method
        Headers     = $Headers
        ErrorAction = 'Stop'
    }

    if ($null -ne $Body) {
        $invokeParams.Body = $Body
        if ($Body -is [string]) {
            $invokeParams.ContentType = 'application/json'
        }
    }

    $restoreValidation = $false
    $originalCallback = $null

    if ($SkipCertificateCheck) {
        if (Test-ProxmoxSkipCertificateSupport) {
            $invokeParams.SkipCertificateCheck = $true
        } else {
            $restoreValidation = $true
            $originalCallback = [System.Net.ServicePointManager]::ServerCertificateValidationCallback
            [System.Net.ServicePointManager]::ServerCertificateValidationCallback = { $true }
        }
    }

    try {
        return Invoke-RestMethod @invokeParams
    } finally {
        if ($restoreValidation) {
            [System.Net.ServicePointManager]::ServerCertificateValidationCallback = $originalCallback
        }
    }
}

function Invoke-ProxmoxRequest {
    <#
    .SYNOPSIS
        Executes a request to the Proxmox API using curl.exe to handle custom headers and avoid PS HttpClient issues.
    #>
    param(
        [Parameter(Mandatory=$true)]
        [string]$Uri,

        [string]$Method = "Get",

        [hashtable]$Headers = @{},

        [Object]$Body = $null,

        [switch]$SkipCertificateCheck
    )

    $curlCommand = Get-ProxmoxCurlCommand

    if (-not $curlCommand) {
        try {
            return Invoke-ProxmoxRestFallback @PSBoundParameters
        } catch {
            throw "Failed to execute Invoke-RestMethod fallback: $_"
        }
    }

    # Build curl command arguments
    $curlArgs = @()

    if ($SkipCertificateCheck) {
        $curlArgs += "-k"
    }

    $curlArgs += "-X", $Method.ToUpper()

    # Add Headers
    if ($Headers) {
        foreach ($key in $Headers.Keys) {
            $val = $Headers[$key]
            $curlArgs += "-H", "$($key): $val"
        }
    }

    # Handle Body
    if ($Body) {
        if ($Body -is [hashtable]) {
            foreach ($key in $Body.Keys) {
                $val = $Body[$key]
                $curlArgs += "-d", "$key=$val"
            }
        } elseif ($Body -is [string]) {
            $curlArgs += "-H", "Content-Type: application/json"
            $curlArgs += "-d", $Body
        }
    }

    $curlArgs += $Uri

    try {
        $output = & $curlCommand @curlArgs 2>&1

        $jsonOutput = $output | Where-Object { $_ -match "^\s*\{" } | Out-String

        if (-not $jsonOutput) {
            $silentArgs = $curlArgs + '-s'
            $output = & $curlCommand @silentArgs
            $jsonOutput = $output | Out-String
        }

        if (-not $jsonOutput) {
            throw "curl returned no JSON output. Raw: $($output | Out-String)"
        }

        return ($jsonOutput | ConvertFrom-Json)

    } catch {
        throw "Failed to execute curl ($curlCommand): $_"
    }
}

function Connect-Proxmox {
    <#
    .SYNOPSIS
        Authenticates with the Proxmox API.
    .DESCRIPTION
        Establishes a session with the Proxmox API, retrieving the authentication ticket and CSRF token.
    .PARAMETER ProxmoxURL
        The base URL of the Proxmox API (e.g., "https://pve.example.com/api2/json").
    .PARAMETER Username
        The username to authenticate as (e.g., "root@pam").
    .PARAMETER Password
        The password for the user.
    .PARAMETER SkipCertificateCheck
        If set, bypasses SSL certificate validation.
    .EXAMPLE
        $session = Connect-Proxmox -ProxmoxURL "https://192.168.1.100/api2/json" -Username "root@pam" -Password "secret" -SkipCertificateCheck
    #>
    param (
        [Parameter(Mandatory=$true)]
        [string]$ProxmoxURL,

        [Parameter(Mandatory=$true)]
        [string]$Username,

        [Parameter(Mandatory=$true)]
        [string]$Password,

        [switch]$SkipCertificateCheck
    )

    # Check if using API Token (User@Realm!TokenID)
    if ($Username -match "!") {
        Write-Host "Detected API Token ID in Username. Using API Token authentication." -ForegroundColor Cyan
        
        # Construct the Authorization header for API Token
        # Format: PVEAPIToken=USER@REALM!TOKENID=UUID
        $authHeader = "PVEAPIToken=$Username=$Password"
        
        return @{
            Headers = @{
                "Authorization" = $authHeader
            }
            BaseURL              = $ProxmoxURL
            SkipCertificateCheck = $SkipCertificateCheck.IsPresent
        }
    }

    $loginBody = @{
        username = $Username
        password = $Password
    }

    $params = @{
        Uri                 = "$ProxmoxURL/access/ticket"
        Method              = "Post"
        Body                = $loginBody
        SkipCertificateCheck = $SkipCertificateCheck
    }

    try {
        $loginResponse = Invoke-ProxmoxRequest @params
        $ticket = $loginResponse.data.ticket
        $csrf   = $loginResponse.data.CSRFPreventionToken

        if (-not $ticket) {
            throw "Authentication failed: No ticket received."
        }

        return @{
            Headers = @{
                "Cookie"              = "PVEAuthCookie=$ticket"
                "CSRFPreventionToken" = $csrf
            }
            BaseURL              = $ProxmoxURL
            SkipCertificateCheck = $SkipCertificateCheck.IsPresent
        }
    } catch {
        Write-Error "Failed to authenticate to Proxmox API: $_"
        throw $_
    }
}

function Get-ProxmoxVersion {
    param (
        [Parameter(Mandatory=$true)]
        [hashtable]$Session
    )

    $params = @{
        Uri     = "$($Session.BaseURL)/version"
        Method  = "Get"
        Headers = $Session.Headers
        SkipCertificateCheck = $Session.SkipCertificateCheck
    }

    try {
        $result = Invoke-ProxmoxRequest @params
        return $result.data
    } catch {
        Write-Error "Failed to retrieve version: $_"
        return $null
    }
}

function Get-ProxmoxClusterStatus {
    param (
        [Parameter(Mandatory=$true)]
        [hashtable]$Session
    )

    $params = @{
        Uri     = "$($Session.BaseURL)/cluster/status"
        Method  = "Get"
        Headers = $Session.Headers
        SkipCertificateCheck = $Session.SkipCertificateCheck
    }

    try {
        $result = Invoke-ProxmoxRequest @params
        return $result.data
    } catch {
        Write-Error "Failed to retrieve cluster status: $_"
        return $null
    }
}

function Get-ProxmoxPools {
    param (
        [Parameter(Mandatory=$true)]
        [hashtable]$Session
    )

    $params = @{
        Uri     = "$($Session.BaseURL)/pools"
        Method  = "Get"
        Headers = $Session.Headers
        SkipCertificateCheck = $Session.SkipCertificateCheck
    }

    try {
        $result = Invoke-ProxmoxRequest @params
        return $result.data
    } catch {
        Write-Error "Failed to retrieve pools: $_"
        return $null
    }
}

function Get-ProxmoxNodeStatus {
    param (
        [Parameter(Mandatory=$true)]
        [hashtable]$Session,

        [Parameter(Mandatory=$true)]
        [string]$NodeName
    )

    $params = @{
        Uri     = "$($Session.BaseURL)/nodes/$NodeName/status"
        Method  = "Get"
        Headers = $Session.Headers
        SkipCertificateCheck = $Session.SkipCertificateCheck
    }

    try {
        $nodeStatus = Invoke-ProxmoxRequest @params
        
        return [PSCustomObject]@{
            NodeName    = $NodeName
            CPUUsage    = if ($nodeStatus.data.cpu -ne $null) { $nodeStatus.data.cpu } else { $null }
            MemoryUsed  = if ($nodeStatus.data.memory.used -ne $null) { $nodeStatus.data.memory.used } elseif ($nodeStatus.data.mem -ne $null) { $nodeStatus.data.mem } else { $null }
            MemoryTotal = if ($nodeStatus.data.memory.total -ne $null) { $nodeStatus.data.memory.total } elseif ($nodeStatus.data.maxmem -ne $null) { $nodeStatus.data.maxmem } else { $null }
            Uptime      = if ($nodeStatus.data.uptime -ne $null) { $nodeStatus.data.uptime } else { $null }
        }
    } catch {
        Write-Error "Failed to retrieve status for node '$NodeName': $_"
        return $null
    }
}

function Get-ProxmoxNodeStorage {
    param (
        [Parameter(Mandatory=$true)]
        [hashtable]$Session,

        [Parameter(Mandatory=$true)]
        [string]$NodeName
    )

    $params = @{
        Uri     = "$($Session.BaseURL)/nodes/$NodeName/storage"
        Method  = "Get"
        Headers = $Session.Headers
        SkipCertificateCheck = $Session.SkipCertificateCheck
    }

    try {
        $result = Invoke-ProxmoxRequest @params
        return $result.data
    } catch {
        Write-Error "Failed to retrieve storage for node '$NodeName': $_"
        return $null
    }
}

function Get-ProxmoxNodeNetwork {
    param (
        [Parameter(Mandatory=$true)]
        [hashtable]$Session,

        [Parameter(Mandatory=$true)]
        [string]$NodeName
    )

    $params = @{
        Uri     = "$($Session.BaseURL)/nodes/$NodeName/network"
        Method  = "Get"
        Headers = $Session.Headers
        SkipCertificateCheck = $Session.SkipCertificateCheck
    }

    try {
        $result = Invoke-ProxmoxRequest @params
        return $result.data
    } catch {
        Write-Error "Failed to retrieve network for node '$NodeName': $_"
        return $null
    }
}

function Get-ProxmoxVMs {
    param (
        [Parameter(Mandatory=$true)]
        [hashtable]$Session,

        [Parameter(Mandatory=$true)]
        [string]$NodeName
    )

    $params = @{
        Uri     = "$($Session.BaseURL)/nodes/$NodeName/qemu"
        Method  = "Get"
        Headers = $Session.Headers
        SkipCertificateCheck = $Session.SkipCertificateCheck
    }

    $vmStats = @()

    try {
        $vms = Invoke-ProxmoxRequest @params
        
        foreach ($vm in $vms.data) {
            # Get detailed status for each VM
            $statusParams = @{
                Uri     = "$($Session.BaseURL)/nodes/$NodeName/qemu/$($vm.vmid)/status/current"
                Method  = "Get"
                Headers = $Session.Headers
                SkipCertificateCheck = $Session.SkipCertificateCheck
            }

            try {
                $vmStatus = Invoke-ProxmoxRequest @statusParams
                
                $vmStats += [PSCustomObject]@{
                    VMID       = $vm.vmid
                    Name       = $vm.name
                    Status     = $vmStatus.data.status
                    CPUUsage   = if ($vmStatus.data.cpu -ne $null) { $vmStatus.data.cpu } else { $null }
                    MemoryUsed = if ($vmStatus.data.mem -ne $null) { $vmStatus.data.mem } else { $null }
                    MemoryMax  = if ($vmStatus.data.maxmem -ne $null) { $vmStatus.data.maxmem } else { $null }
                }
            } catch {
                Write-Warning "Failed to get status for VM $($vm.vmid): $_"
            }
        }
        
        return $vmStats
    } catch {
        Write-Error "Failed to retrieve VM list for node '$NodeName': $_"
        return @()
    }
}

function Get-ProxmoxContainers {
    param (
        [Parameter(Mandatory=$true)]
        [hashtable]$Session,

        [Parameter(Mandatory=$true)]
        [string]$NodeName
    )

    $params = @{
        Uri     = "$($Session.BaseURL)/nodes/$NodeName/lxc"
        Method  = "Get"
        Headers = $Session.Headers
        SkipCertificateCheck = $Session.SkipCertificateCheck
    }

    try {
        $result = Invoke-ProxmoxRequest @params
        return $result.data
    } catch {
        Write-Error "Failed to retrieve LXC containers for node '$NodeName': $_"
        return @()
    }
}
