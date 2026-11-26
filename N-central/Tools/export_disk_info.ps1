<#
.SYNOPSIS
Retrieves a specific custom device property from N-central and exports results to CSV.

.DESCRIPTION
Authenticates to an N-central API using a JWT (sent in the Authorization header),
retrieves customers and devices, queries each device's custom properties for a named property,
and writes matching results to a CSV file. The script includes per-customer and per-device logging
and is resilient to common response shapes from N-central.

.PARAMETER ApiUrl
The base URL of the N-central API (default: https://ncod472.n-able.com).

.PARAMETER Jwt
A valid JWT token used to authenticate to the N-central API.

.PARAMETER CustomerID
Optional. If provided only that customer will be processed; use `0` or omit to process all customers.

.PARAMETER CustomPropertyName
The name of the custom device property to search for.

.PARAMETER OutputCsv
Path to the CSV file to write results to.

.PARAMETER FilterId
Optional. The filter ID to use when querying devices.

.EXAMPLE
.\export_disk_info.ps1 -ApiUrl 'https://ncod472.n-able.com' -Jwt '<jwt>' -CustomerID 761 -CustomPropertyName 'Disk Used Space in GB' -OutputCsv results.csv

.NOTES
Run with `-Verbose` for per-device debug logging.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)]
    [string] $ApiUrl,

    [Parameter(Mandatory=$true)]
    [string] $Jwt,

    [Parameter()]
    [int] $CustomerID = 0,

    [Parameter(Mandatory=$true)]
    [string] $CustomPropertyName,

    [Parameter(Mandatory=$true)]
    [string] $OutputCsv,

    [Parameter(Mandatory=$false)]
    [int] $FilterId = 97
)

Write-Host "Starting export_disk_info.ps1"
Write-Host "ApiUrl: $ApiUrl; CustomerID: $CustomerID; Property: $CustomPropertyName; Output: $OutputCsv"

function Invoke-SafeRestMethod {
    param(
        [string] $Uri,
        [string] $Method = 'Get',
        [hashtable] $Headers = @{},
        [object] $Body = $null
    )
    try {
        if ($Body) {
            return Invoke-RestMethod -Uri $Uri -Method $Method -Headers $Headers -Body ($Body | ConvertTo-Json -Depth 10) -ContentType 'application/json' -ErrorAction Stop
        } else {
            return Invoke-RestMethod -Uri $Uri -Method $Method -Headers $Headers -ErrorAction Stop
        }
    } catch {
        Write-Warning ("Request to {0} failed: {1}" -f $Uri, $_.Exception.Message)
        return $null
    }
}

function Get-AccessToken {
    param([string] $ApiUrl, [string] $Jwt)
    Write-Host "Authenticating (JWT -> bearer)..." -ForegroundColor Cyan
    $uri = "$ApiUrl/api/auth/authenticate"
    $headers = @{ Accept = 'application/json'; Authorization = "Bearer $Jwt" }
    $resp = Invoke-SafeRestMethod -Uri $uri -Method Post -Headers $headers
    if (-not $resp) { throw 'Authentication failed' }

    $token = $null
    $bodyString = $null

    if ($resp -is [string]) {
        $bodyString = $resp
    } elseif ($resp -is [System.Management.Automation.PSCustomObject] -or $resp -is [hashtable]) {
        $token = $resp.access_token
        if (-not $token) { $token = $resp.accessToken }
        if (-not $token) { $token = $resp.token }
        if (-not $token) { $bodyString = $resp | ConvertTo-Json -Depth 10 }
    } else {
        $bodyString = ($resp | Out-String)
    }

    if (-not $token -and $bodyString) {
        try {
            $json = $bodyString | ConvertFrom-Json -ErrorAction Stop
            $token = $json.access_token
            if (-not $token) { $token = $json.accessToken }
            if (-not $token) { $token = $json.token }
        } catch { }
    }

    if (-not $token -and $bodyString) {
        $jwtRegex = '([A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+)'
        $m = [regex]::Match($bodyString, $jwtRegex)
        if ($m.Success) { $token = $m.Groups[1].Value }
        else {
            $m2 = [regex]::Match($bodyString, 'token"\s*:\s*"([^"]+)"')
            if ($m2.Success) { $token = $m2.Groups[1].Value }
            else {
                $m3 = [regex]::Match($bodyString, 'Bearer\s+([A-Za-z0-9\.\-_]+)')
                if ($m3.Success) { $token = $m3.Groups[1].Value }
            }
        }
    }

    if (-not $token) { throw 'No bearer token found in authentication response' }
    Write-Host "Authentication succeeded (token length: $($token.Length) characters)" -ForegroundColor Green
    return $token
}

function Get-NCCustomers {
    param([string] $ApiUrl, [string] $AccessToken)
    Write-Host "Fetching customers..." -ForegroundColor Cyan
    $uri = "$ApiUrl/api/customers"
    $headers = @{ Authorization = "Bearer $AccessToken" }
    $resp = Invoke-SafeRestMethod -Uri $uri -Headers $headers
    $customers = @()
    if ($resp -and $resp.data) { $customers = $resp.data }
    Write-Host "Fetched $($customers.Count) customers." -ForegroundColor Green
    return $customers
}

function Get-NCDeviceByCustomer {
    param([string] $ApiUrl, [string] $AccessToken, [int] $CustomerID)
    Write-Host "Fetching devices for customer $CustomerID..." -ForegroundColor Cyan
    $uri = "$ApiUrl/api/devices?filterId=$($filterId)&select=customerId%3D%3D$($CustomerID)"
    $headers = @{ Authorization = "Bearer $AccessToken" }
    $resp = Invoke-SafeRestMethod -Uri $uri -Headers $headers
    $devices = @()
    if ($resp -and $resp.data) { $devices = $resp.data }
    Write-Host "Fetched $($devices.Count) devices for customer $CustomerID." -ForegroundColor Green
    return $devices
}

function Get-NCDeviceCustomProperty {
    param([string] $ApiUrl, [string] $AccessToken, [string] $DeviceId)
    $uri = "$ApiUrl/api/devices/$DeviceId/custom-properties"
    $headers = @{ Authorization = "Bearer $AccessToken" }
    $resp = Invoke-SafeRestMethod -Uri $uri -Headers $headers
    $props = @()
    if ($resp -and $resp.data) { $props = $resp.data }
    return $props
}

# Main
if (-not $Jwt) { Write-Error 'No JWT provided. Set the $Jwt parameter.'; exit 1 }

try {
    $accessToken = Get-AccessToken -ApiUrl $ApiUrl -Jwt $Jwt
} catch {
    Write-Error "Authentication failed: $($_.Exception.Message)"
    exit 1
}

Write-Host "Retrieving customer list..."
$customers = Get-NCCustomers -ApiUrl $ApiUrl -AccessToken $accessToken
if (-not $customers -or $customers.Count -eq 0) { Write-Warning 'No customers found.' }

Write-Host "Preparing combined table..."
$combinedTable = New-Object System.Collections.Generic.List[PSObject]

foreach ($customer in $customers) {
    $customerId = $customer.customerId
    $customerName = $customer.customerName
    Write-Host "Processing customer: $customerName ($customerId)" -ForegroundColor Cyan

    $customerDevices = Get-NCDeviceByCustomer -ApiUrl $ApiUrl -AccessToken $accessToken -CustomerID $customerId
    Write-Host "  Found $($customerDevices.Count) devices for customer $customerId" -ForegroundColor Yellow

    foreach ($device in $customerDevices) {
        try {
            $deviceId = $device.deviceId
            $deviceName = $device.longName
            $siteName = $device.siteName
            Write-Verbose "  Processing device: $deviceName ($deviceId)"

            $deviceCustomProperties = Get-NCDeviceCustomProperty -ApiUrl $ApiUrl -AccessToken $accessToken -DeviceId $deviceId
            if (-not $deviceCustomProperties) { Write-Verbose "    No custom properties for device $deviceId"; continue }

            $filteredCustomProperties = $deviceCustomProperties | Where-Object { $_.propertyName -eq $CustomPropertyName }
            foreach ($customProperty in $filteredCustomProperties) {
                $propertyData = New-Object PSObject -Property @{
                    'Customer Name' = $customerName
                    'Site Name'     = $siteName
                    'Device Name'   = $deviceName
                    'Device ID'     = $deviceId
                    'Property Name' = $customProperty.propertyName
                    'Property ID'   = $customProperty.propertyId
                    'Property Type' = $customProperty.propertyType
                    'Value'         = $customProperty.value
                }
                $combinedTable.Add($propertyData)
                Write-Verbose ("    Added property for device {0}: {1} = {2}" -f $deviceId, $customProperty.propertyName, $customProperty.value)
            }
        } catch {
            Write-Warning ("Failed processing device $($device.deviceId): $($_.Exception.Message)")
            continue
        }
    }
}

Write-Host "Exporting $($combinedTable.Count) rows to $OutputCsv" -ForegroundColor Cyan
$combinedTable | Export-Csv -Path $OutputCsv -NoTypeInformation -Force
Write-Host "Export complete."