<#
.SYNOPSIS
    Script will check for installed applications via the NC API and output to a CSV

.DESCRIPTION
    Script will connect to N-Central via API (PSNCentral module) and go through all customers within the server,
    dump out application if found for all devices within N-Central

.INPUTS
    $NCentralFQDN = N-Central Servers FQDN without https:// or http://
    $user = N-Central API User
    $userJWT = N-Central API User JWT

.OUTPUTS
    $CSVOutput = Path where you want the CSV to go

.NOTES
    Current Version:    1.1.1
    Authors:            Zachery Frazier
    Publish Date:       02/13/2023
    Change Log:         11/17/2022 - Initial script development and internal testing
                        02/13/2023 - revised script to review application data and format the date so it appears correctly on CSV
    To Do:              N/A
#>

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

## Setting Up Variables
$NCentralFQDN = '' #N-central FQDN Here
$user = '' # N-Central API User email here
$userJWT = ''# N-Central JWT here
$SecurePass = ConvertTo-SecureString $userJWT -AsPlainText -Force
$PSUserCredential = New-Object PSCredential ($user, $SecurePass)
$appnames = @("chrome", "3cx", "adobe acrobat", "7zip") # list of applications you want to check for
$CSVOutput = '// CSV STORED PATH' # where you want to output the data


## Clearing Content of CSV without deleting file
if (Test-Path $CSVOutput) {
    Write-Debug "CSV file found, clearing content"
    Clear-Content -Path $CSVOutput
}
else {
    Write-Debug "CSV file not found, creating file"
    New-Item -Path $CSVOutput -ItemType File -Force
}

Write-Debug "Clearing content of $CSVOutput"
Clear-Content -Path $CSVOutput

## Establishing a session to N-Central
$NCSession = New-NCentralConnection $NCentralFQDN $PSUserCredential
Write-Debug "NCSession connection status is $($NCSession.IsConnected)"

## Gathering SO information and Customer/Site Information
$solist = Get-NCServiceOrganizationList | Select-Object customerid, customername
Write-Debug "$($SOList.count) SOs found."

## Gathering SO information and Customer/Site Information
$solist = Get-NCServiceOrganizationList | Select-Object customerid, customername
Write-Debug "$($SOList.count) SOs found."

## Gathering Customer/Site Information
$customerlist = Get-NCCustomerList | Select-Object customerid, customername, parentid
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

## Getting All Devices within the Defaul SO Level
$devicedata = (Get-NCDeviceList -CustomerIDs $solist.customerid) | Where-Object { ($_.deviceclass -eq "Laptop - Windows") -or ($_.deviceclass -eq "Workstations - Windows") -or ($_.deviceclass -eq "Servers - Windows") }
Write-Debug "$($devicedata.count) devices found."

$apparr = @()
$dc = 1
$devtotal = $devicedata.count
foreach ($d in $devicedata) {
    Write-Debug "[$dc/$devtotal] Getting application data for $($d.longname)."
    foreach ($a in $appnames) {
        Write-Debug "Checking for $($a)."
        $appdata = (Get-NCDeviceObject -DeviceIDs $($d.deviceid) -include "application").application | Where-Object { $_.displayname -like "*$a*" }
        if ($null -eq $appdata) {
            Write-Debug "No $($a) found."
        }
        else {
            if ($appdata.count -gt 0) {
                Write-Debug "Found and instance of $($a)."
                $appdata | ForEach-Object {
                    $data = [PSCustomObject]@{
                        AppName     = $_.displayname
                        Version     = $_.version
                        Publisher   = $_.publisher
                        InstallDate = [datetime]::ParseExact($($_.installationdate), "yyyy-MM-dd HH:mm:ss.F", $null)
                        DeviceName  = $d.longname
                        Customer    = if (($($d.customername) -eq "") -or ($null -eq $($d.customername))) { "--" } else { $($d.customername) }
                        Site        = if (($($d.sitename) -eq "") -or ($null -eq $($d.sitename))) { "--" } else { $($d.sitename) }
                    }
                    $apparr += $data
                }
            }
        }
    }
    $dc++
}

$apparr | export-csv $CSVOutput -NoTypeInformation