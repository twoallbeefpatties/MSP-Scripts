<#
.SYNOPSIS
    Script gather all devices within N-Central and export data to CSV file.

.DESCRIPTION
    Script will connect to N-Central via API (PSNCentral module) and go through all customers within the server,
    dump out the device data and format it into a CSV file.

.INPUTS
    #define params
    $NCentralFQDN = N-Central Servers FQDN without https:// or http://
    $APIUser = N-Central API User
    $APIUserJWT = N-Central API User JWT
    $CSVOutput = Path where you want the CSV to go

.OUTPUTS
    $CSVOutput = Path where you want the CSV to go

.NOTES
    Current Version:    1.0.0
    Authors:            Zachery Frazier
    Publish Date:       11/17/2022
    Change Log:         11/17/2022 - Initial script development and internal testing
                        03/22/2023 - added param so script can be ran from host
    To Do:              N/A
#>

Param (
    [Parameter(Mandatory=$true)]
    [string]$NCentralFQDN,
    [Parameter(Mandatory=$true)]
    [string]$APIuser,
    [Parameter(Mandatory=$true)]
    [string]$APIUserJWT,
    [Parameter(Mandatory=$true)]
    [string]$CustomerID = 50,
    [Parameter(Mandatory=$true)]
    [string]$CSVOutput
)
#Start Logging Time for Debug
Write-Output "$((get-date).ToString('yyyy-MM-dd HH:mm:ss')) - Starting script"

## TLS Mitigation for 1.2 if applicable
Write-Output "Setting TLS 1.2 for script execution"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

## Debugging Preference for troubleshooting outputs of script
$DebugPreference = "Continue"
Write-Output "Setting DebugPreference to $DebugPreference to allow for troubleshooting"

##Loading Modules required for script
Write-Output "Installing and/or loading PS-NCentral module"
if (!(Get-Module -Name "PS-NCentral")) {
    Write-Output "Module not found, installing and importing"
    Install-Module -Name "PS-NCentral" -Force
    Import-Module -Name "PS-NCentral" -ErrorAction Stop
}
else {
    Write-Output "Module found, importing"
    Import-Module -Name "PS-NCentral" -ErrorAction Stop
}

## Validate NCentralFQDN so that it doesn't contain http:// or https://
if ($NCentralFQDN -like "https://*") {
    Write-Output "NCentralFQDN contains https://, removing"
    $NCentralFQDN = $NCentralFQDN -replace "https://", ""
}

## Setting up API Credentials
$SecurePass = ConvertTo-SecureString $APIUserJWT -AsPlainText -Force
$PSUserCredential = New-Object PSCredential ($APIUser, $SecurePass)

## Clearing Content of CSV without deleting file
if (Test-Path $CSVOutput) {
    Write-Output "CSV file found, clearing content"
    Clear-Content -Path $CSVOutput
}
else {
    Write-Output "CSV file not found, creating file"
    New-Item -Path $CSVOutput -ItemType File -Force
}

Write-Output "Clearing content of $CSVOutput"
Clear-Content -Path $CSVOutput

## Establishing a session to N-Central
$NCSession = New-NCentralConnection $NCentralFQDN $PSUserCredential
Write-Output "NCSession connection status is $($NCSession.IsConnected)"
Write-Output ""

## Gathering SO information and Customer/Site Information
$solist = Get-NCServiceOrganizationList | Select-Object customerid, customername
Write-Output "Gathering topology structure..."
Write-Output "$(@($SOList).count) SOs found."

## Gathering Customer/Site Information
$customerlist = Get-NCCustomerList | Select-Object customerid, customername, parentid
Write-Output "$(@($customerlist).count) customers found."
Write-Output ""

## Adding in Parent Name to Customer List fromt he Parent ID
Write-Output "Adding in Parent Name to the Customer List for easier reference."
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

if ([string]::IsNullOrEmpty($CustomerID)) {
    ## Gathering All Devices within the Default SO Level
    $devicedata = Get-NCDeviceList -CustomerIDs $solist.customerid | Where-Object { $_.deviceclass -like "*windows*" }
} else {
    ## Gathering Device Information for a Specific Customer
    $devicedata = Get-NCDeviceList -CustomerIDs $CustomerID | Where-Object { $_.deviceclass -like "*windows*" }
}

$dd = 1
$ddct = $(@($devicedata).count)

Write-Output ""
Write-Output "$ddct devices found."
Write-Output ""

## Building the out the important info for the CSV
$col = @()
foreach ($d in $devicedata) {
    Write-Output "[$dd/$ddct] | Gathering device data from $($d.longname) with DeviceID $($d.deviceid)"
    $devinfodata = Get-NCDeviceInfo -DeviceIDs $d
    $devobjdata = Get-NCDeviceObject -DeviceIDs $d

    $storSizeInGB = $devobjdata.physicaldrive.'capacity' | ForEach-Object {
        [math]::Round([double]$_ / 1GB, 2)
    }
    $storSizeFormatted = $storSizeInGB | ForEach-Object {
        "$_ GB"
    }
    
    $memorySizeInGB = $devobjdata.memory.'capacity' | ForEach-Object {
        [math]::Round([double]$_ / 1GB, 2)
    }
    $memorySizeFormatted = $memorySizeInGB | ForEach-Object {
        "$_ GB"
    }

    $CustName = ($customerlist | Where-Object { $_.customerid -like $($devinfodata.customerid) } | Select-Object -ExpandProperty parentname)
    $SiteName = ($customerlist | Where-Object { $_.customerid -like $($devinfodata.customerid) } | Select-Object -ExpandProperty customername)
    
    if ($solist.customername -contains $CustName) {
        $CustName = $SiteName
        $SiteName = $null
    }

    $res = [PSCustomObject]@{
        CustomerId       = $($devinfodata.customerid) #customerid
        CustomerName     = $CustName
        SiteName         = $SiteName
        DeviceId         = $($devinfodata.deviceid) #deviceid
        DeviceName       = $($devinfodata.longname) #longname
        DeviceClass      = $($devinfodata.deviceclass) #deviceclass
        DeviceUri        = $($devinfodata.uri) #uri
        OSLabel          = $($devinfodata.supportedoslabel) #supportedoslabel
        Manufacturer     = $($devobjdata.computersystem.'manufacturer')
        Model            = $($devobjdata.computersystem.'model')
        Serial           = $($devobjdata.computersystem.'serialnumber')
        MemorySlotsTotal = $($devobjdata.computersystem.'totalmemory_slots')
        MemorySlotsUsed  = $($devobjdata.computersystem.'populatedmemory_slots')
        MemorySize       = $memorySizeFormatted -join ', '
        MemoryType       = $($devobjdata.memory.'type') -join ', '
        MemorySpeed      = $($devobjdata.memory.'speed') -join ', '
        MemoryPartNum    = $($devobjdata.memory.'partnumber') -join ', '
        ProcName         = $($devobjdata.processor.'name') -join ', '
        ProcClockSpeed   = $($devobjdata.processor.'maxclockspeed') -join ', '
        ProcCPUCount     = $($devobjdata.processor.'numberofcpus') -join ', '
        ProcCoreCount    = $($devobjdata.processor.'numberofcores') -join ', '
        ProcDesc         = $($devobjdata.processor.'description') -join ', '
        StorSize         = $storSizeFormatted -join ', '
        StorSerial       = $($devobjdata.physicaldrive.'serialnumber') -join ', '
        StorModel        = $($devobjdata.physicaldrive.'modelnumber') -join ', '
        LicenseType      = $($devinfodata.licensemode) #licensemode
        LastLoggedInUser = $($d.lastloggedinuser) #lastloggedinuser
        CreatedOn        = if ($($devinfodata.createdon) -eq "") { "No Data" } else { $($devinfodata.createdon) } #createdon
        PurchaseDate     = if ($($devinfodata.purchasedate) -eq "") { "No Data" } else { $($devinfodata.purchaseDate) } #purchaseDate
        WarrantyExp      = if ($($devinfodata.warrantyexpirydate) -eq "") { "No Data" } else { $($devinfodata.warrantyexpirydate) } #warrantyexpirydata
    }
    $col += $res
    $dd++
}

## Exporting the data to the CSV File
Write-Output "Exporting the data to the CSV file."
$col | Export-Csv -Path $CSVOutput -Append -NoTypeInformation