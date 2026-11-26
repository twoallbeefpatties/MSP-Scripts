#requires -version 5

## Setting this to 'Continue' will allow you to view the progress of the script
$DebugPreference = 'Continue'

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

## NC API Connection Details
$ServerURL = "" # Put the server URL here (minus including https://)
$UserName = "" # Put the username here
$JWT = "" # Put the JWT here

## Setup PSCred
$SecurePass = ConvertTo-SecureString $JWT -AsPlainText -Force
$PSCred = New-Object PSCredential ($UserName, $SecurePass)

## Establishing a session to N-Central
$NCSession = New-NCentralConnection $ServerURL $PSCred
Write-Output "NCSession connection status is $($NCSession.IsConnected)"

## Powershell Web Proxy Namespace
$NWSNameSpace = "NAbleAPI"

## Target Service Organization
$SOid = "100" # Put the Service Organization ID here
$licenseType = "Professional"

## NC API Method
$APIMethod = "customerAdd"

## CSV Data for automation
$csvfilepath = "" # Put the path to your CSV file here
$csvList = Import-Csv $CSVFilePath

##
## No editing below here unless required
##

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

    # Filter out empty/null values - API rejects empty strings for optional fields
    $FilteredData = [ordered]@{}
    foreach ($key in $NcData.Keys) {
        $value = $NcData[$key]
        if (($null -ne $value) -and ($value -ne "")) {
            # Convert country name to ISO 2-letter code if needed
            if ($key -eq "country") {
                $value = Convert-CountryToISO $value
            }
            $FilteredData[$key] = $value
        }
    }

    $DataList = $FilteredData.GetEnumerator() | ForEach-Object {
        [PSCustomObject]@{
            key   = $_.Key
            value = $_.Value
        }
    }

    Write-Host $DataList
    $NcConnection.$Method($UserName, $JWT, $DataList)
}

function Convert-CountryToISO {
    param ([string]$CountryName)
    
    # Common country name to ISO 3166-1 alpha-2 code mapping
    $countryMap = @{
        "United States"       = "US"
        "USA"                 = "US"
        "U.S.A."              = "US"
        "United States of America" = "US"
        "Canada"              = "CA"
        "United Kingdom"      = "GB"
        "UK"                  = "GB"
        "Australia"           = "AU"
        "Germany"             = "DE"
        "France"              = "FR"
        "Japan"               = "JP"
        "China"               = "CN"
        "India"               = "IN"
        "Brazil"              = "BR"
        "Mexico"              = "MX"
        "Spain"               = "ES"
        "Italy"               = "IT"
        "Netherlands"         = "NL"
        "Switzerland"         = "CH"
        "Sweden"              = "SE"
        "Norway"              = "NO"
        "Denmark"             = "DK"
        "Finland"             = "FI"
        "Ireland"             = "IE"
        "New Zealand"         = "NZ"
        "Singapore"           = "SG"
        "Hong Kong"           = "HK"
        "South Korea"         = "KR"
        "Taiwan"              = "TW"
        "Israel"              = "IL"
        "South Africa"        = "ZA"
        "Belgium"             = "BE"
        "Austria"             = "AT"
        "Poland"              = "PL"
        "Portugal"            = "PT"
        "Czech Republic"      = "CZ"
        "Hungary"             = "HU"
        "Malaysia"            = "MY"
        "Philippines"         = "PH"
        "Thailand"            = "TH"
        "Vietnam"             = "VN"
        "Indonesia"           = "ID"
        "Argentina"           = "AR"
        "Chile"               = "CL"
        "Colombia"            = "CO"
        "Peru"                = "PE"
        "Puerto Rico"         = "PR"
    }
    
    # If already a 2-letter code, return as-is
    if ($CountryName.Length -eq 2) {
        return $CountryName.ToUpper()
    }
    
    # Look up in map
    if ($countryMap.ContainsKey($CountryName)) {
        return $countryMap[$CountryName]
    }
    
    # Return original if no match found (API will validate)
    Write-Warning "Unknown country: '$CountryName' - passing as-is"
    return $CountryName
}

function RefreshToken($customer) {

    ## NC RegToken Refresh URI
    $RefTokenURI = "https://$ServerURL/dms/FileDownload?customerID=$($customer)&softwareID=101"
    $request = Invoke-WebRequest -Uri $RefTokenURI -UseBasicParsing -Credential $PSCred -Method 'HEAD'
    $request | out-null
}

function Import-NCSOAPAddCustomer {
    $maxAttempts = 10

    # Extract unique customer names from the CSV (works whether or not there are rows with empty site fields)
    $uniqueCustomerNames = $csvlist | Select-Object -ExpandProperty customer -Unique

    # Hashtable to store customer name -> customer ID mapping
    $customerIDMap = @{}

    Write-Output "=========================================="
    Write-Output "PHASE 1: Creating/Verifying Parent Customers"
    Write-Output "=========================================="
    Write-Output "Found $($uniqueCustomerNames.Count) unique customers"
    Write-Output ""

    foreach ($customerName in $uniqueCustomerNames) {
        $attempt = 0
        $customerID = $null

        # Get first row for this customer to grab any address info
        $customerRow = $csvlist | Where-Object { $_.customer -eq $customerName } | Select-Object -First 1

        $cust = [ordered]@{
            customername      = $customerName
            parentid          = $SOid
            externalid        = $customerRow.externalid
            externalid2       = $customerRow.externalid2
            licensetype       = $licenseType
            street1           = $customerRow.street1
            street2           = $customerRow.Street2
            city              = $customerRow.city
            'state/province'  = $customerRow.stateProv
            country           = $customerRow.country
            'zip/postalcode'  = $customerRow.postalcode
            telephone         = $customerRow.phone
            firstname         = $customerRow.contactFirstName
            lastname          = $customerRow.contactLastName
            email             = $customerRow.contactEmail
            contact_telephone = $customerRow.contactPhone
            ext               = $customerRow.contactPhoneExt
            title             = $customerRow.contactTitle
            department        = $customerRow.contactDepartment
        }        

        $custCheck = Get-NCCustomerList
        $match = ($custCheck | Where-Object { $_.customername -eq $customerName })
        
        if ($customerName -eq $match.customername) {
            Write-Output "CUSTOMER EXISTS: $customerName | CUSTOMER ID: $($match.customerid)"
            $customerID = $match.customerid

            if (($null -eq $Match.registrationtoken) -or ($Match.registrationtoken -eq "")) {
                Write-Output "TOKEN CREATION: CUSTOMER ID: $($match.customerid)"
                RefreshToken($($match.customerid))    
            }
            else {
                Write-Output "TOKEN CREATION: Already Created"
            }
        }
        else {
            # Create customer
            $CustResult = Invoke-NCSOAPRequest -UserName $UserName -NcData $cust -Method $APIMethod -JWT $JWT -NcConnection $NWS
            Write-Output "CUSTOMER CREATION: $customerName | CUSTOMER ID: $CustResult"
            $customerID = $CustResult

            # Wait until customer is built
            while ($null -eq $customerID -and $attempt -le $maxAttempts) {
                Start-Sleep -Seconds 1
                $customerID = $CustResult
                $attempt++
            }

            if ($null -ne $customerID) {
                Write-Output "TOKEN CREATION: CUSTOMER ID: $customerID"
                RefreshToken($customerID)
            }
        }

        if ($null -eq $customerID) {
            Write-Error "Failed to retrieve customer ID for '$customerName' after $maxAttempts attempts"
            continue
        }

        # Store mapping of customer name to ID
        $customerIDMap[$customerName] = $customerID
        Write-Output ""
    }

    Write-Output "=========================================="
    Write-Output "PHASE 2: Creating/Verifying Sites"
    Write-Output "=========================================="
    Write-Output ""

    # Create sites for each row that has a site value
    foreach ($i in $csvlist) {
        if ($i.site -ne "") {
            $parentID = $customerIDMap[$i.customer]

            if ($null -eq $parentID) {
                Write-Error "No parent ID found for customer '$($i.customer)' - skipping site '$($i.site)'"
                continue
            }

            $site = [ordered]@{
                customername      = $i.site
                parentid          = $parentID
                externalid        = $i.externalid
                externalid2       = $i.externalid2
                licensetype       = $licenseType
                street1           = $i.street1
                street2           = $i.Street2
                city              = $i.city
                'state/province'  = $i.stateProv
                country           = $i.country
                'zip/postalcode'  = $i.postalcode
                telephone         = $i.phone
                firstname         = $i.contactFirstName
                lastname          = $i.contactLastName
                email             = $i.contactEmail
                contact_telephone = $i.contactPhone
                ext               = $i.contactPhoneExt
                title             = $i.contactTitle
                department        = $i.contactDepartment
            }    

            $siteCheck = Get-NCCustomerList
            $match = ($siteCheck | Where-Object { ($_.customername -eq $i.site) -and ($_.parentid -eq $parentID) })

            if ($i.site -eq $match.customername) {
                Write-Output "SITE EXISTS: $($i.customer) / $($i.site) | SITE ID: $($match.customerid)"
                $CustResult = $match.customerid
                
                if (($null -eq $Match.registrationtoken) -or ($Match.registrationtoken -eq "")) {
                    Write-Output "TOKEN CREATION: CUSTOMER ID: $CustResult"
                    #RefreshToken($CustResult)    
                }
                else {
                    Write-Output "TOKEN ALREADY EXISTS"
                }
            }
            else {
                # Create site
                $SiteResult = Invoke-NCSOAPRequest -UserName $UserName -NcData $site -Method $APIMethod -JWT $JWT -NcConnection $NWS
                Write-Output "SITE CREATION: $($i.customer) / $($i.site) | SITE ID: $SiteResult"
                Write-Output "TOKEN CREATION: CUSTOMER ID: $SiteResult"
                RefreshToken($SiteResult)    
            }
            Write-Output ""
        }
    }
}

$NWS = Get-NCAPIWebProxy -Namespace $NWSNameSpace -Url $ServerURL -Verbose
Import-NCSOAPAddCustomer

## Timestamp to end script
Write-Debug "Ending script at $((get-date).ToString('yyyy-MM-dd HH:mm:ss'))"
