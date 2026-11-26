<#
.SYNOPSIS
    Script will update a custom org property with the customer ID.

.DESCRIPTION
    Script will accept a Custom Org Property Input and then utilize the NC API to add the Customer ID/Access Code
    to each organization so that other scripts that might need the customer ID can use it.

.INPUTS
    $inUser - NCentral API User
    $inPass - NCentral API Password
    $inCPName - NCentral Custom Org Property Name
    $inNCFQDN - NCentral FQDN

.OUTPUTS
    No ouputs required

.NOTES
    Current Version:    1.0.0

    Authors:            Zachery Frazier
                        Luis Santos

    Publish Date:       11/08/2022

    Purpose/Change:     Initial script development and internal testing

    Change Log:         11/08/2022 - Initial script development and internal testing

    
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

##N-Central Inputs
$User = ""
$Pass = ""
$CPName = ""
$NCFQDN = ""

##Loading Variables for script
$SecurePass = ConvertTo-SecureString $Pass -AsPlainText -Force
$PSCred = New-Object PSCredential ($User, $SecurePass)

##Initiating N-Central Connection
New-NCentralConnection $NCFQDN $PSCred

##Gathing all Customers and Sites
$CList = Get-NCCustomerList

##Updating all Custom Properties for defined CPName in all Customers
Write-Debug "Gathering customer list..."
$CTotal = ($CustomerList.CustomerName).Count
$c = 1

Write-Debug "$CTotal customers and sites found..."
foreach ($i in $CList) {
    Write-Debug "[$c/$CTotal] | Updating $($i.customername) `"$CPName`" property to $($i.customerid)."
    Set-NCCustomerProperty -CustomerIDs $i.customerid -PropertyLabel $CPName -PropertyValue $i.customerid
    $c++
}