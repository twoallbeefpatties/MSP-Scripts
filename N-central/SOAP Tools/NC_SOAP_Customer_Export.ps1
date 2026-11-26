# This script requires version 5 of PowerShell or lower as it uses the New-WebServiceProxy cmdlet,
# there are plans to make this work with powershell 5 and up including core at a later time

#requires -version 5

## Setting this to 'Continue' will allow you to view the progress of the script
$DebugPreference = 'Continue'

## NC API Connection Details
$ServerURL = "" # Put the server URL here (minus including https://)
$UserName = "" # Put the username here
$JWT = "" # Put the JWT here

## Powershell Web Proxy Namespace
$NWSNameSpace = "NAbleAPI"

## Target Customer for Creation
$CustomerID = "50" # Put the Customer ID here

## CSV Data for automation
$csvfilepath = "C:\Temp\customers.csv" # Put the path to your CSV file here

Write-Debug "Starting script at $((get-date).ToString('yyyy-MM-dd HH:mm:ss'))"
Write-Debug "Setting security protocol for TLS 1.2"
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
            stateprov                   = $_.'customer.stateprov'
            country                     = $_.'customer.country'
            city                        = $_.'customer.city'
            street1                     = $_.'customer.street1'
            street2                     = $_.'customer.street2'
            postalcode                  = $_.'customer.postalcode'
            customerid                  = $_.'customer.customerid'
            customername                = $_.'customer.customername'
            parentid                    = $_.'customer.parentid'
            parentcustomername          = $_.'customer.parentcustomername'
            isserviceorg                = $_.'customer.isserviceorg'
            issystem                    = $_.'customer.issystem'
            registrationtoken           = $_.'customer.registrationtoken'
            registrationtokenexpirydate = $_.'customer.registrationtokenexpirydate'
            contactemail                = $_.'customer.contactemail'
            contactext                  = $_.'customer.contactext'
            phone                       = $_.'customer.phone'
            county                      = $_.'customer.county'
            contacttitle                = $_.'customer.contacttitle'
            contactdepartment           = $_.'customer.contactdepartment'
            contactfirstname            = $_.'customer.contactfirstname'
            contactlastname             = $_.'customer.contactlastname'
            contactphonenumber          = $_.'customer.contactphonenumber'
            externalid                  = $_.'customer.externalid'
            externalid2                 = $_.'customer.externalid2'
            maintenancewindowduration   = $_.'customer.maintenancewindowduration'
            maintenancewindowstart      = $_.'customer.maintenancewindowstart'
            programlevelid              = $_.'customer.programlevelid'
        }
        $forres += $result
    }
    return $forres
}

$NWS = Get-NCAPIWebProxy -Namespace $NWSNameSpace -Url $ServerURL