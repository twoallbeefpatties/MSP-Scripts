#requires -version 5

<#
.SYNOPSIS
    Converting CSV files with Custom Device, Custom Organization propperties, Customers and Sites and creating them in N-Central
.DESCRIPTION
    This script is designed to be ran from a single folder called "N-Central Customer Migration" within C:\Temp
.INPUTS
    $ServerFQDN - The FQDN of the N-Central server
    $JWT - The JWT token for the N-Central server
.OUTPUTS
    N/A
.NOTES
    Version:        1.0.2
    Lead Author:    Zachery Frazier | N-Able Technologies
    Contributors:   Luis Santos | N-Able Technologies
    Publish Date:   10/06/2022

    Change Log:     10/06/2022 - Initial script development
                    10/13/2022 - Added in handling for & by converting it to &amp;

    To Do:

#>

#Setting this to 'Continue' will allow you to view the progress of the script
$DebugPreference = 'Continue'

Write-Debug "Starting script at $((get-date).ToString('yyyy-MM-dd HH:mm:ss'))"
Write-Debug "Setting security protocol for TLS 1.2"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12


Write-Debug "Installing and/or loading PS-NCentral module"
Import-Module -Name "PS-NCentral" -ErrorAction Stop
# Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
# "E:\Projects\NCOnboarding\Modules\PS-NCentral\*.psm1" | Get-ChildItem -include '*.psm1', '*.ps1' | Import-Module

##N-Central Inputs
$NCentralFQDN = ""
$user = ""
$pass = ""
$SecurePass = ConvertTo-SecureString $pass -AsPlainText -Force
$PSUserCredential = New-Object PSCredential ($user, $SecurePass)
Write-Debug "Creating N-Central session to $NCentralFQDN"

##Initiating N-Central Connection
$NCSession = New-NCentralConnection $NCentralFQDN $PSUserCredential
Write-Debug "N-Central Session Status is $($NCSession.IsConnected)"

$customers = Get-NCCustomerList
$date = Get-Date
$expirationTolerance = 2 #Days before regenration of registration token

function RefreshToken($customer) {
    $uri = "https://$NCentralFQDN/dms/FileDownload?customerID=$($customer.customerid)&softwareID=101"
    $request = Invoke-WebRequest -Uri $uri -UseBasicParsing -Credential $PSUserCredential
    $request | out-null
}

foreach ($customer in $customers) {
    if (-not ($customer.registrationtokenexpirydate)) {
        RefreshToken($customer)
    }
    else {
        $expirationdate = ($customer.registrationtokenexpirydate).tostring("yyyy-MM-dd")
        if ($expirationdate -lt $date.AddDays($expirationTolerance)) {
            RefreshToken($customer)
        }
    }
}

# #Optional - Uncomment to send registration token to Custom Property named in $regcdpname
# $upcustomers = Get-NCCustomerList
# $regcdpname = ""
# $c = 1
# $ctotal = ($upcustomers.registrationtoken).count
# foreach ($i in $upcustomers) {
#     Write-Debug "[$c/$ctotal] | Updating RegToken CDP name field for $($i.customerid)."
#     Set-NCCustomerProperty -CustomerIDs $($i.customerid) -PropertyLabel $regcdpname -PropertyValue $($i.registrationtoken)
#     $c++
# }