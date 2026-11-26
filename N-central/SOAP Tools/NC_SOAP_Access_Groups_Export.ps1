# This script requires version 5 of PowerShell or lower as it uses the New-WebServiceProxy cmdlet,
# there are plans to make this work with powershell 5 and up including core at a later time

#requires -version 5

## Setting this to 'Continue' will allow you to view the progress of the script
$DebugPreference = 'Continue'

## NC API Connection Details
$ServerURL = "" # Put the server URL here (minus including https://)
$UserName = "" # Put the username here
$JWT = "" # Put the JWT here

## CSV Output
$CSVOutput = "AccessGroups.csv"

## Customer ID
$customerID = 50

## Powershell Web Proxy Namespace
$NWSNameSpace = "NAbleAPI"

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

function Get-NCSOAPAccessGroups {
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

$NWS = Get-NCAPIWebProxy -Namespace $NWSNameSpace -Url $ServerURL
$result = Get-NCSOAPAccessGroups
$result | Export-Csv -Path $CSVOutput -Append -NoTypeInformation