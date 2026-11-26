# This script uses the New-WebServiceProxy cmdlet, requiring PowerShell 5 or lower.
# Plans to upgrade compatibility for PowerShell Core and newer versions are in progress.

#requires -version 5

## Enable debug output for better tracking
$DebugPreference = 'Continue'

## NC API Connection Details
$ServerURL = ""     # Add the server URL (e.g., "your-server.com") here
$UserName = ""      # Add your username here
$JWT = ""           # Add your JWT token here

## Powershell Web Proxy Namespace
$NWSNameSpace = "NAbleAPI"

## CSV Data File Path
$csvfilepath = "\\Mac\Home\Downloads\users.csv"   # Add the path to your CSV file here

Write-Debug "Initializing script at $((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))"
Write-Debug "Configuring security protocol for TLS 1.2"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Get-NCAPIWebProxy {
    param (
        [Parameter(Mandatory)]
        [string]$Namespace,

        [Parameter(Mandatory)]
        [string]$Url
    )

    $proxyUrl = "https://{0}/dms2/services2/ServerEI2?wsdl" -f $Url
    New-WebServiceProxy -Uri $proxyUrl -Namespace $Namespace
}

function Invoke-NCSOAPRequest {
    param (
        [Parameter(Mandatory)]
        [string]$UserName,

        [Parameter(Mandatory)]
        [Hashtable]$NcData,

        [Parameter(Mandatory)]
        [string]$Method,

        [Parameter(Mandatory)]
        [string]$JWT,

        [Parameter(Mandatory)]
        [System.Web.Services.Protocols.SoapHttpClientProtocol]$NcConnection
    )

    $DataList = $NcData.GetEnumerator() | ForEach-Object {
        [PSCustomObject]@{
            key   = $_.Key
            value = $_.Value
        }
    }

    $NcConnection.$Method($UserName, $JWT, $DataList)
}

function Get-NCSOAPCustomers {
    $custList = @{
        listSOs = "false"
    }

    $coll = @()
    $cl = Invoke-NCSOAPRequest -UserName $UserName -NcData $custList -Method "customerList" -JWT $JWT -NcConnection $NWS
    foreach ($c in $cl) {
        $custInfo = @{}
        foreach ($e in $c.items) {
            $custInfo[$e.key] = $e.Value
        }
        $object = New-Object psobject -Property $custInfo
        $coll += $object
    }

    $forres = @()
    $coll | ForEach-Object {
        $result = [PSCustomObject]@{
            customerid   = $_.'customer.customerid'
            customername = $_.'customer.customername'
        }
        $forres += $result
    }
    return $forres
}

function Get-NCSOAPRoleList ($customerId) {
    $roleListData = @{
        CustomerID = $CustomerID
    }

    $rl = Invoke-NCSOAPRequest -UserName $UserName -NcData $roleListData -Method "userRoleList" -JWT $JWT -NcConnection $NWS

    $coll = @()
    foreach ($r in $rl) {
        $rlInfo = @{}
        foreach ($e in $r.info) {
            $rlInfo[$e.key] = $e.Value
        }
        $object = New-Object psobject -Property $rlInfo
        $coll += $object
    }

    $forres = @()
    $coll | ForEach-Object {
        $res = [PSCustomObject]@{
            roleid      = ((($_.'userrole.roleid').replace("{}", "")).replace("[", "")).replace("]", "")
            permissions = ((($_.'userrole.permissions').replace("{}", "")).replace("[", "")).replace("]", "")
            cloneable   = ((($_.'userrole.cloneable').replace("{}", "")).replace("[", "")).replace("]", "")
            readonly    = ((($_.'userrole.readonly').replace("{}", "")).replace("[", "")).replace("]", "")
            rolename    = ((($_.'userrole.rolename').replace("{}", "")).replace("[", "")).replace("]", "")
            description = ((($_.'userrole.description').replace("{}", "")).replace("[", "")).replace("]", "")
        }
        $forres += $res
    }
    return $forres
}

function Get-NCSOAPAccessGroups ($customerId) {
    $agList = @{
        customerID = $CustomerID
    }

    $coll = @()
    $ag = Invoke-NCSOAPRequest -UserName $UserName -NcData $agList -Method "accessGroupList" -JWT $JWT -NcConnection $NWS
    foreach ($a in $ag) {
        $agInfo = @{}
        foreach ($e in $a.info) {
            $agInfo[$e.key] = $e.Value
        }
        $agInfo.Remove("accessgroup.readonly")
        $agInfo.Remove("accessgroup.cloneable")
        $object = New-Object psobject -Property $agInfo
        $coll += $object
    }

    $forres = @()
    $coll | ForEach-Object {
        $result = [PSCustomObject]@{
            customerid  = ($_.'accessgroup.customerid').replace("{}", "")
            grouptype   = ($_.'accessgroup.grouptype').replace("{}", "")
            description = ($_.'accessgroup.description').replace("{}", "")
            groupid     = ($_.'accessgroup.groupid').replace("{}", "")
            groupname   = ($_.'accessgroup.groupname').replace("{}", "")
            usernames  = ($_.'accessgroup.usernames').replace("{}", "")
        }
        $forres += $result
    }
    return $forres
}

function Get-RandomPassword {
    param (
        [Parameter(Mandatory)]
        [ValidateRange(4, [int]::MaxValue)]
        [int] $length,
        [int] $upper = 1,
        [int] $lower = 1,
        [int] $numeric = 1,
        [int] $special = 1
    )

    if ($upper + $lower + $numeric + $special -gt $length) {
        throw "number of upper/lower/numeric/special char must be lower or equal to length"
    }

    $uCharSet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    $lCharSet = "abcdefghijklmnopqrstuvwxyz"
    $nCharSet = "0123456789"
    $sCharSet = "/*-+,!?=()@;:._"
    $charSet = ""

    if ($upper -gt 0) { $charSet += $uCharSet }
    if ($lower -gt 0) { $charSet += $lCharSet }
    if ($numeric -gt 0) { $charSet += $nCharSet }
    if ($special -gt 0) { $charSet += $sCharSet }

    $charSet = $charSet.ToCharArray()

    $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
    $bytes = New-Object byte[]($length)
    $rng.GetBytes($bytes)

    $result = New-Object char[]($length)
    for ($i = 0 ; $i -lt $length ; $i++) {
        $result[$i] = $charSet[$bytes[$i] % $charSet.Length]
    }
    $password = (-join $result)

    $valid = $true
    if ($upper -gt ($password.ToCharArray() | Where-Object { $_ -cin $uCharSet.ToCharArray() }).Count) { $valid = $false }
    if ($lower -gt ($password.ToCharArray() | Where-Object { $_ -cin $lCharSet.ToCharArray() }).Count) { $valid = $false }
    if ($numeric -gt ($password.ToCharArray() | Where-Object { $_ -cin $nCharSet.ToCharArray() }).Count) { $valid = $false }
    if ($special -gt ($password.ToCharArray() | Where-Object { $_ -cin $sCharSet.ToCharArray() }).Count) { $valid = $false }

    if (!$valid) {
        $password = Get-RandomPassword $length $upper $lower $numeric $special
    }

    return $password
}

function New-NCSOAPUser {
    Write-Debug "Executing New-NCSOAPUser function"

    $CSVList = Import-Csv -Path $csvfilepath
    if (-not $CSVList) {
        Write-Error "CSV file not found or empty at $csvfilepath"
    }

    $customerList = Get-NCSOAPCustomers
    $accessgroups = $customerlist | foreach-object { Get-NCSOAPAccessGroups -customerId $_.customerid}

    #get role list for each customer and add property of customerid to each role
    $roles = $customerlist | foreach-object { Get-NCSOAPRoleList -customerId $_.customerid | Select-Object *, @{Name="customerid";Expression={$_.customerid}}}

    foreach ($i in $CSVList) {
        Write-Debug "Processing $($i.username)"

        # Match the customer ID
        $MatchCustomerId = ($customerList | Where-Object { $_.customerName -eq $($i.customerName) }).customerid
        if ($null -eq $MatchCustomerId -or $MatchCustomerId -eq "") {
            $MatchCustomerId = "50"
        }


        # build array of role ids from comman separated string from role column
        $roleNames = ($i.roles -split ",").trim()
        $roleIds = @()
        foreach ($roleName in $roleNames) {
            $roleIds += ($rolelist | Where-Object { $_.rolename -eq $roleName}).roleid
        }

        # build array of access group ids from comman separated string from access group column
        $accessGroupNames = ($i.accessgroups -split ",").trim()
        $accessGroupNames
        $accessGroupIds = @()
        foreach ($accessGroupName in $accessGroupNames) {
            $accessGroupIds += ($accesslist | Where-Object { $_.groupname -eq $accessGroupName -and $_.customerid -eq $MatchCustomerId }).groupid
        }

        # Build user data
        $userData = [ordered]@{
            email         = $i.Username
            password      = Get-RandomPassword -length 15 -upper 1 -numeric 1 -special 3
            customerID    = $MatchCustomerId
            firstName     = $i.firstName
            lastName      = $i.lastName
            roleID        = $roleIds
            accessGroupID = $accessGroupIds
        }

        # Debug Output of userData object
        Write-Debug "userData: $($userData | ConvertTo-Json)"

        # Send the API request for user creation
        try {
            $data = Invoke-NCSOAPRequest -UserName $UserName -NcData $userData -Method "userAdd" -JWT $JWT -NcConnection $NWS
            Write-Debug "Response from API for user $($i.username): $data"

            if ($data -eq "-1") {
                Write-Debug "User $($i.username) already exists"
            }
            elseif ($data) {
                Write-Debug "User $($i.username) created successfully"
            }
            else {
                Write-Error "Failed to create user $($i.username). Response: $data"
            }
        }
        catch {
            Write-Error "Failed to create user '$($i.UserName)' for customer '$($i.customerName)': $_"
        }
    }
}

# Establish the connection to the API
$NWS = Get-NCAPIWebProxy -Namespace $NWSNameSpace -Url $ServerURL

# Call the main function
New-NCSOAPUser