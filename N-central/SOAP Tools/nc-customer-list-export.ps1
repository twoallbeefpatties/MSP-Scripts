[CmdletBinding()]
Param(
    [Parameter(Mandatory = $true)]$serverUrl,
    [Parameter(Mandatory = $true)]$APIUser,
    [Parameter(Mandatory = $true)]$JWT,
    [Parameter(Mandatory = $true)]$OutputPath
)

#Start Logging Time for Debug
Write-Debug "$((get-date).ToString('yyyy-MM-dd HH:mm:ss')) - Starting script"

## TLS Mitigation for 1.2 if applicable
Write-Debug "Setting TLS 1.2 for script execution"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

## Debugging Preference for troubleshooting outputs of script
$DebugPreference = "Continue"
Write-Debug "Setting DebugPreference to $DebugPreference to allow for troubleshooting"

##Loading Modules required for script
Write-Debug "Installing and/or loading PS-NCentral module"
if (!(Get-Module -Name "PS-NCentral")) {
    Write-Debug "Module not found, installing and importing"
    Install-Module -Name "PS-NCentral" -Force
    Import-Module -Name "PS-NCentral" -ErrorAction Stop
}
else {
    Write-Debug "Module found, importing"
    Import-Module -Name "PS-NCentral" -ErrorAction Stop
}

##Loading Variables for script
$SecurePass = ConvertTo-SecureString $JWT -AsPlainText -Force
$PSCred = New-Object PSCredential ($APIUser, $SecurePass)

# check if $serverurl has https:// or a trialing / and remove it if it does
if ($serverUrl -like "https://*") {
    $serverUrl = $serverUrl -replace "https://", ""
}

if ($serverUrl -like "*/") {
    $serverUrl = $serverUrl -replace "/", ""
}

##Initiating N-Central Connection
$NCSession = New-NCentralConnection $serverUrl $PSCred

Write-Debug "NCSession connection status is $($NCSession.IsConnected)"

## Gathering SO information and Customer/Site Information
$solist = Get-NCServiceOrganizationList | Select-Object customerid, customername
Write-Debug "$($SOList.count) SOs found."

## Gathering Customer/Site Information
$customerlist = Get-NCCustomerList
Write-Debug "$($customerlist.count) customers found."

## Adding in Parent Name to Customer List fromt he Parent ID
Write-Debug "Adding in Parent Name to the Customer List for easier reference."
foreach ($i in $customerlist) {
    if ($($solist.customerid) -contains $($i.parentid)) {
        $ParentName = ($solist | Where-Object { $_.customerid -eq $i.parentid } | Select-Object -ExpandProperty customername)
        $i | Add-Member -MemberType NoteProperty -Name "parentname" -Value $ParentName -Force
    }
    else {
        $ParentName = ($customerlist | Where-Object { $_.customerid -eq $i.parentid } | Select-Object -ExpandProperty customername)
        $i | Add-Member -MemberType NoteProperty -Name "parentname" -Value $ParentName -Force
    }
}

$updatedCustomerList = @()

foreach ($i in $customerlist) {
    if ($i.parentid -eq "50") {
        $customer = $i.customername
        $customerid = $i.customerid
        $site = ""
        $siteid = ""
    }
    else {
        $customer = $i.parentname
        $customerid = $i.parentid
        $site = $i.customername
        $siteid = $i.customerid
    }

    # Extract values from the current customer object
    $postalcode = $i.postalcode
    $street1 = $i.street1
    $street2 = $i.street2
    $city = $i.city
    $stateprov = $i.stateprov
    $country = $i.county
    $externalid = $i.externalid
    $externalid2 = $i.externalid2
    $regtoken = $i.registrationtoken
    $phone = $i.phone
    $ext = $i.contactext

    # Create a custom object with the desired properties
    $customObject = [PSCustomObject]@{
        customer    = $customer
        customerid  = $customerid
        site        = $site
        siteid      = $siteid
        postalcode  = $postalcode
        street1     = $street1
        street2     = $street2
        city        = $city
        stateprov   = $stateprov
        country     = $country
        externalid  = $externalid
        externalid2 = $externalid2
        regtoken    = $regtoken
        phone       = $phone
        ext         = $ext
        licensetype = "Professional"
    }

    $updatedCustomerList += $customObject
}

$updatedCustomerList | Sort-Object -Property customer | Export-Csv -Path $OutputPath -NoTypeInformation