#requires -version 5

## Setting this to 'Continue' will allow you to view the progress of the script
$DebugPreference = 'Continue'

## NC API Connection Details
$ServerURL = "" # Put the server URL here (minus including https://)
$UserName = "" # Put the username here
$JWT = "" # Put the JWT here

## Powershell Web Proxy Namespace
$NWSNameSpace = "NAbleAPI"

## CSV Data for automation
$csvfilepath = "c:\temp\accessgroups.csv" # Put the path to your CSV file here
$csvList = Import-Csv $CSVFilePath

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

function Add-NCSOAPAddAccessGroup {
    $customerList = Get-NCSOAPCustomers
    Write-Debug "Retrieved $(($customerList | Measure-Object).Count) customers."

    foreach ($i in $csvList) {
        try {
            # Find the parent customer ID from the csv under ParentName
            $ParentIdMatch = ($customerList | Where-Object {$_.customername.Trim().ToLower() -like "*$($i.ParentName.Trim().ToLower())*"}).customerid
            Write-Output "Matching $($i.parentName) with $ParentIdMatch for $($i.groupName)"

            # take list of customer names from orgunitnames column and match their customerids then combine these into a comma separated string
            $custIdArray = ($i.orgUnitNames -split "," | ForEach-Object {
                $CustomerMatch = ($customerList | Where-Object {$_.customername.Trim().ToLower() -like "*$($_.Trim().ToLower())*"}).customerid
                Write-Output "Matching $_ with $CustomerMatch for $($i.groupName)"
                $CustomerMatch
            }) -join ","

            # Prepare access group data
            $AccessGroup = [ordered]@{
                groupName               = $($i.groupName)
                groupDescription        = $($i.groupDescription)
                groupCustomerID         = "100"
                groupType               = $($i.groupType)
                customerId              = $custIdArray
                autoIncludeNewCustomers = $($i.AutoIncludeNewOrgUnits)
            }

            # Create access group
            $GroupId = Invoke-NCSOAPRequest -UserName $UserName -NcData $AccessGroup -Method "accessGroupAdd" -JWT $JWT -NcConnection $NWS
            Write-Output "ACCESS GROUP CREATION: $($i.groupName) | GROUP ID: $GroupId"
        }
        catch {
            Write-Error "Failed to process entry for groupName '$($i.groupName)'. Error: $_"
        }
    }
}

$NWS = Get-NCAPIWebProxy -Namespace $NWSNameSpace -Url $ServerURL

Add-NCSOAPAddAccessGroup