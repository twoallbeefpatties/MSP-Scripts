#Requires -Version 5.1
<#
.SYNOPSIS
    N-Central Migration Prep Script - Maps customer/site IDs between two N-Central servers (bidirectional).

.DESCRIPTION
    This script prepares for a migration between two N-Central servers by creating a custom org property
    on each customer/site that stores the corresponding customer ID from the OTHER server.
    
    Both servers are updated:
    - Source server customers/sites get the destination server's customer IDs
    - Destination server customers/sites get the source server's customer IDs
    
    This allows you to see the corresponding customer ID from the other server regardless of which
    server you are currently working in.

.NOTES
    Author: theonlytruebigmac
    Version: 2.1
    Requires: PS-NCentral module
#>

#region Configuration
# ==============================================
# N-Central Server Configuration
# Fill in the connection details for both servers
# ==============================================

# Source N-Central Server (where devices currently are)
$sourceUrl = "sedemo.focusmsp.net"
$sourceUser = "mspsupport@n-able.com"
$sourceJWT = "eyJ0eXAiOiJKV1QiLCJhbGciOiJIUzI1NiJ9.eyJpc3MiOiJTb2xhcndpbmRzIE1TUCBOLWNlbnRyYWwiLCJ1c2VyaWQiOjUxLCJpYXQiOjE3NjgwNzIwNDd9.6WBB8kMGue4FN8TSeV6ZpH3uRuqHnpvSoJIAt0oAv94"
$sourceSOId = "630"  # Service Organization ID on source server (leave blank to process all SOs)

# Destination N-Central Server (where devices will migrate to)
$destUrl = "nfr.n-able.com"
$destUser = "zach.frazier@n-able.com"
$destJWT = "eyJ0eXAiOiJKV1QiLCJhbGciOiJIUzI1NiJ9.eyJpc3MiOiJTb2xhcndpbmRzIE1TUCBOLWNlbnRyYWwiLCJ1c2VyaWQiOjExMDYxNTc3OSwiaWF0IjoxNzY4MzU5MDk4fQ.nx8yKsmtWIgdN_7jr_0Nw_0n-ufFm4YVa3-0RYgFwBE"
$destSOId = "871"  # Service Organization ID on destination server (leave blank to process all SOs)

# Custom Property Label
$propertyLabel = "Migration Destination CustomerId"

#endregion Configuration

#region Initialization
# ==============================================
# Script Initialization
# ==============================================

# Start Logging Time for Debug
Write-Debug "$((Get-Date).ToString('yyyy-MM-dd HH:mm:ss')) - Starting script"

# TLS Mitigation for 1.2 if applicable
Write-Debug "Setting TLS 1.2 for script execution"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# Debugging Preference for troubleshooting outputs of script
$DebugPreference = "Continue"
Write-Debug "Setting DebugPreference to $DebugPreference to allow for troubleshooting"

# Loading Modules required for script
Write-Debug "Installing and/or loading PS-NCentral module"
if (!(Get-Module -Name "PS-NCentral" -ListAvailable)) {
    Write-Debug "Module not found, installing and importing"
    Install-Module -Name "PS-NCentral" -Force -Scope CurrentUser
}
Import-Module -Name "PS-NCentral" -ErrorAction Stop

#endregion Initialization

#region Functions
# ==============================================
# Helper Functions
# ==============================================

function Sanitize-Url {
    <#
    .SYNOPSIS
        Removes https:// prefix and trailing slashes from URL
    #>
    param (
        [string]$Url
    )
    
    $Url = $Url -replace "^https?://", ""
    $Url = $Url -replace "/$", ""
    return $Url
}

function Test-NCCustomProperty {
    <#
    .SYNOPSIS
        Checks if a custom org property exists on the N-Central server using REST API
    
    .DESCRIPTION
        Uses the N-Central REST API to query for custom properties and check if the specified
        property label exists.
    
    .PARAMETER PropertyLabel
        The label/name of the custom property to check for
    
    .PARAMETER ServerUrl
        The N-Central server URL
    
    .PARAMETER NcSession
        The N-Central session object (used to get auth token)
    
    .RETURNS
        $true if property exists, $false otherwise
    #>
    param (
        [string]$PropertyLabel,
        [string]$ServerUrl,
        [object]$NcSession
    )
    
    try {
        # Get a sample customer ID to query its properties via REST API
        $customerSample = Get-NCCustomerList -NcSession $NcSession | Where-Object { $_.customerid -gt 0 } | Select-Object -First 1
        
        if ($null -eq $customerSample -or $customerSample.customerid -eq 0) {
            Write-Warning "Could not retrieve a valid customer to check for custom properties."
            return $false
        }
        
        $customerId = $customerSample.customerid
        Write-Debug "Checking properties on customer ID: $customerId - $($customerSample.customername)"
        
        # Use REST API to get custom properties
        $apiUrl = "https://$ServerUrl/api/org-units/$customerId/custom-properties"
        
        # Get the access token from the session
        $accessToken = $NcSession.AccessToken
        
        if ([string]::IsNullOrWhiteSpace($accessToken)) {
            Write-Debug "No access token found in session, attempting to get from BindingInfo"
            # Try alternate ways to get the token
            if ($NcSession.BindingInfo) {
                $accessToken = $NcSession.BindingInfo.AccessToken
            }
        }
        
        if ([string]::IsNullOrWhiteSpace($accessToken)) {
            Write-Warning "Could not retrieve access token from session. Skipping REST API check."
            # Fall back to PS-NCentral method
            $customerProps = Get-NCCustomerPropertyList -CustomerIDs @($customerId) -Full -NcSession $NcSession
            
            if ($null -eq $customerProps -or $customerProps.Count -eq 0) {
                Write-Debug "No properties returned for customer via PS-NCentral"
                return $false
            }
            
            Write-Debug "Found $($customerProps.Count) properties via PS-NCentral"
            Write-Debug "First property: $($customerProps[0] | ConvertTo-Json -Compress -Depth 2)"
            
            # Check common field name patterns
            foreach ($prop in $customerProps) {
                $propName = $prop.PropertyLabel ?? $prop.propertylabel ?? $prop.Label ?? $prop.label ?? $prop.Name ?? $prop.name ?? ""
                if ($propName -ieq $PropertyLabel) {
                    Write-Debug "Property '$PropertyLabel' found!"
                    return $true
                }
            }
            return $false
        }
        
        # Make REST API call
        $headers = @{
            "Authorization" = "Bearer $accessToken"
            "Accept"        = "application/json"
        }
        
        Write-Debug "Calling REST API: $apiUrl"
        
        try {
            $response = Invoke-RestMethod -Uri $apiUrl -Headers $headers -Method Get -ErrorAction Stop
            
            Write-Debug "REST API response: $($response | ConvertTo-Json -Compress -Depth 2)"
            
            # Check if property exists in response
            if ($response.properties) {
                foreach ($prop in $response.properties) {
                    $propName = $prop.label ?? $prop.name ?? $prop.propertyLabel ?? ""
                    Write-Debug "Checking property: $propName"
                    if ($propName -ieq $PropertyLabel) {
                        Write-Debug "Property '$PropertyLabel' found via REST API!"
                        return $true
                    }
                }
            }
            elseif ($response -is [Array]) {
                foreach ($prop in $response) {
                    $propName = $prop.label ?? $prop.name ?? $prop.propertyLabel ?? ""
                    Write-Debug "Checking property: $propName"
                    if ($propName -ieq $PropertyLabel) {
                        Write-Debug "Property '$PropertyLabel' found via REST API!"
                        return $true
                    }
                }
            }
            
            Write-Debug "Property '$PropertyLabel' NOT found via REST API"
            return $false
        }
        catch {
            Write-Debug "REST API call failed: $_. Falling back to PS-NCentral method."
            # Fall back to original method if REST fails
            return $false
        }
    }
    catch {
        Write-Warning "Error checking for custom property: $_"
        return $false
    }
}

function Show-PropertyCreationInstructions {
    <#
    .SYNOPSIS
        Displays instructions for manually creating the custom org property in N-Central
    #>
    param (
        [string]$PropertyLabel,
        [string]$ServerUrl
    )
    
    Write-Host ""
    Write-Host ("=" * 80) -ForegroundColor Yellow
    Write-Host "CUSTOM PROPERTY NOT FOUND" -ForegroundColor Red
    Write-Host ("=" * 80) -ForegroundColor Yellow
    Write-Host ""
    Write-Host "The custom property '$PropertyLabel' does not exist on server: $ServerUrl" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "This property must be created on BOTH servers to store each other's customer IDs." -ForegroundColor Yellow
    Write-Host ""
    Write-Host "Please create it manually by following these steps:" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "1. Log into N-Central at: https://$ServerUrl" -ForegroundColor White
    Write-Host "2. Navigate to: Administration > Custom Properties" -ForegroundColor White
    Write-Host "3. Click 'Add' and select 'By Customers (Organization)'" -ForegroundColor White
    Write-Host "4. Configure the property:" -ForegroundColor White
    Write-Host "   - Name: $PropertyLabel" -ForegroundColor Green
    Write-Host "   - Data Type: Text" -ForegroundColor Green
    Write-Host "   - Default Value: (leave blank)" -ForegroundColor Green
    Write-Host "   - Apply to: All Customers and Sites" -ForegroundColor Green
    Write-Host "   - Check: 'Apply to future customers/sites'" -ForegroundColor Green
    Write-Host "5. Click 'Save'" -ForegroundColor White
    Write-Host ""
    Write-Host "NOTE: This property needs to exist on BOTH servers for bidirectional mapping." -ForegroundColor Cyan
    Write-Host ""
    Write-Host ("=" * 80) -ForegroundColor Yellow
    Write-Host ""
    
    return $false
}

function Process-CustomerList {
    <#
    .SYNOPSIS
        Processes a customer list to extract customer/site information with parent names
    #>
    param (
        [array]$CustomerList,
        [array]$SOList,
        [ref]$UpdatedCustomerList
    )

    foreach ($item in $CustomerList) {
        # Check if this item's parent is a Service Organization (making it a Customer)
        # or if the parent is a Customer (making this item a Site)
        # Use string comparison to avoid type mismatch issues
        $soIds = $SOList | ForEach-Object { [string]$_.customerid }
        $parentIsServiceOrg = $soIds -contains [string]$item.parentid
        
        Write-Debug "Item: $($item.customername), ParentID: $($item.parentid), ParentInSOList: $parentIsServiceOrg"
        
        if ($parentIsServiceOrg) {
            # This is a Customer (direct child of SO)
            $customer = $item.customername -replace "&", "and"
            $customerid = $item.customerid
            $site = ""
            $siteid = ""
            Write-Debug "  -> Processed as CUSTOMER: $customer (ID: $customerid)"
        }
        else {
            # This is a Site (child of a Customer)
            $customer = $item.parentname -replace "&", "and"
            $customerid = $item.parentid
            $site = $item.customername -replace "&", "and"
            $siteid = $item.customerid
            Write-Debug "Processed as SITE: $site under $customer (SiteID: $siteid)"
        }

        $customObject = [PSCustomObject]@{
            customer    = $customer
            customerid  = $customerid
            site        = $site
            siteid      = $siteid
            postalcode  = $item.postalcode
            street1     = $item.street1
            street2     = $item.street2
            city        = $item.city
            stateprov   = $item.stateprov
            country     = $item.county
            externalid  = $item.externalid
            externalid2 = $item.externalid2
            phone       = $item.phone
            ext         = $item.contactext
        }

        $UpdatedCustomerList.Value += $customObject
    }
}

function Add-ParentNameToCustomerList {
    <#
    .SYNOPSIS
        Adds parent name to each customer in the list for easier reference
    #>
    param (
        [array]$CustomerList,
        [array]$SOList
    )
    
    foreach ($item in $CustomerList) {
        if ($SOList.customerid -contains $item.parentid) {
            $ParentName = ($SOList | Where-Object { $_.customerid -eq $item.parentid } | Select-Object -ExpandProperty customername)
        }
        else {
            $ParentName = ($CustomerList | Where-Object { $_.customerid -eq $item.parentid } | Select-Object -ExpandProperty customername)
        }
        $item | Add-Member -MemberType NoteProperty -Name "parentname" -Value $ParentName -Force
    }
    
    return $CustomerList
}

function Update-CustomerProperties {
    <#
    .SYNOPSIS
        Updates customer properties with the other server's customer/site IDs
    .DESCRIPTION
        Matches customers by customer name and sites by site name (regardless of parent customer name).
        This handles cases where sites have the same names but different parent customers between servers.
    #>
    param (
        [array]$UpdatedCustomerList,
        [string]$SessionName,
        [object]$Session,
        [hashtable]$CustomerLookup,
        [hashtable]$SiteLookup,
        [string]$PropertyLabel
    )

    foreach ($customer in $UpdatedCustomerList) {
        $matchedId = $null

        # Replace & with "and" in customer and site names for matching
        $customerName = $customer.customer -replace "&", "and"
        $siteName = $customer.site -replace "&", "and"

        Write-Output ""
        Write-Output "[$SessionName] [TARGET]: CUSTOMER: $($customerName)"
        if ($customer.site) {
            Write-Output "[$SessionName] [TARGET]: SITE: $($siteName)"
        }

        # If this is a parent customer/SO (no site), match by customer name
        if (-not $customer.site) {
            if ($CustomerLookup.ContainsKey($customerName)) {
                $matchedId = $CustomerLookup[$customerName]
                Write-Output "[$SessionName] [MATCHED]: Customer '$customerName' -> ID: $matchedId"
            }
            else {
                Write-Output "[$SessionName] [NOT FOUND]: No matching customer '$customerName' on other server"
            }
            
            if ($matchedId) {
                Write-Output "[$SessionName] [PROCESSING]: [LABEL]: $PropertyLabel"
                Write-Output "[$SessionName] [PROCESSING]: [VALUE]: $matchedId"
                try {
                    Set-NCCustomerProperty -CustomerIDs $customer.customerid -PropertyLabel $PropertyLabel -PropertyValue ([string]$matchedId) -NcSession $Session
                    Write-Output "[$SessionName] [SUCCESS]: Property updated"
                }
                catch {
                    Write-Output "[$SessionName] [ERROR]: Failed to update property - $_"
                }
            }
        }
        # If this is a site, match by site name
        else {
            # 1. Try EXACT MATCH first (same customer name + site name)
            if ($SiteLookup.ContainsKey($customerName) -and $SiteLookup[$customerName].ContainsKey($siteName)) {
                $matchedId = $SiteLookup[$customerName][$siteName]
                Write-Output "[$SessionName] [MATCHED]: Site '$siteName' (under '$customerName') -> ID: $matchedId"
            }
            # 2. If no exact match, try LOOSE MATCH (search across all customers)
            else {
                foreach ($lookupCustomer in $SiteLookup.Keys) {
                    if ($SiteLookup[$lookupCustomer].ContainsKey($siteName)) {
                        $matchedId = $SiteLookup[$lookupCustomer][$siteName]
                        Write-Output "[$SessionName] [MATCHED-LOOSE]: Site '$siteName' (found under '$lookupCustomer') -> ID: $matchedId"
                        break
                    }
                }
            }
            
            if ($matchedId) {
                Write-Output "[$SessionName] [PROCESSING]: [LABEL]: $PropertyLabel"
                Write-Output "[$SessionName] [PROCESSING]: [VALUE]: $matchedId"
                try {
                    Set-NCCustomerProperty -CustomerIDs $customer.siteid -PropertyLabel $PropertyLabel -PropertyValue ([string]$matchedId) -NcSession $Session
                    Write-Output "[$SessionName] [SUCCESS]: Property updated"
                }
                catch {
                    Write-Output "[$SessionName] [ERROR]: Failed to update property - $_"
                }
            }
            else {
                Write-Output "[$SessionName] [NOT FOUND]: No matching site '$siteName' on other server"
            }
        }
    }
}

#endregion Functions

#region Main Execution
# ==============================================
# Main Script Execution
# ==============================================

# Validate configuration
if ([string]::IsNullOrWhiteSpace($sourceUrl) -or [string]::IsNullOrWhiteSpace($sourceJWT)) {
    Write-Error "Source server configuration is incomplete. Please fill in sourceUrl, sourceUser, and sourceJWT."
    exit 1
}

if ([string]::IsNullOrWhiteSpace($destUrl) -or [string]::IsNullOrWhiteSpace($destJWT)) {
    Write-Error "Destination server configuration is incomplete. Please fill in destUrl, destUser, and destJWT."
    exit 1
}

# Sanitize URLs
$sourceUrl = Sanitize-Url -Url $sourceUrl
$destUrl = Sanitize-Url -Url $destUrl

# Create secure credentials
$sourceSecurePass = ConvertTo-SecureString $sourceJWT -AsPlainText -Force
$SourceCred = New-Object PSCredential ($sourceUser, $sourceSecurePass)

$destSecurePass = ConvertTo-SecureString $destJWT -AsPlainText -Force
$DestCred = New-Object PSCredential ($destUser, $destSecurePass)

# Establish N-Central Connections
Write-Host "Connecting to Source server: $sourceUrl" -ForegroundColor Cyan
$SourceSession = New-NCentralConnection $sourceUrl $SourceCred
Write-Debug "SourceSession connection status is $($SourceSession.IsConnected)"

Write-Host "Connecting to Destination server: $destUrl" -ForegroundColor Cyan
$DestSession = New-NCentralConnection $destUrl $DestCred
Write-Debug "DestSession connection status is $($DestSession.IsConnected)"

# Note about custom property requirement
Write-Host ""
Write-Host ("=" * 80) -ForegroundColor Yellow
Write-Host "CUSTOM PROPERTY REQUIREMENT" -ForegroundColor Cyan
Write-Host ("=" * 80) -ForegroundColor Yellow
Write-Host ""
Write-Host "This script requires the custom property '$propertyLabel' to exist on BOTH servers." -ForegroundColor White
Write-Host ""
Write-Host "If the property doesn't exist, please create it on each server:" -ForegroundColor White
Write-Host "  1. Log into N-Central" -ForegroundColor Gray
Write-Host "  2. Navigate to: Administration > Custom Properties" -ForegroundColor Gray
Write-Host "  3. Click 'Add' > 'By Customers (Organization)'" -ForegroundColor Gray
Write-Host "  4. Name: $propertyLabel" -ForegroundColor Green
Write-Host "  5. Data Type: Text, Apply to: All Customers/Sites" -ForegroundColor Gray
Write-Host ""
Write-Host "Servers to check:" -ForegroundColor White
Write-Host "  - Source: https://$sourceUrl" -ForegroundColor Cyan
Write-Host "  - Destination: https://$destUrl" -ForegroundColor Cyan
Write-Host ""
Write-Host ("=" * 80) -ForegroundColor Yellow

$continue = Read-Host "Does the custom property exist on BOTH servers? (Y/N)"
if ($continue -ne "Y" -and $continue -ne "y") {
    Write-Host "Script aborted. Please create the custom property on both servers and run again." -ForegroundColor Yellow
    exit 0
}

# Gather SO information
Write-Host ""
Write-Host "Gathering Service Organization information..." -ForegroundColor Cyan
$sourceSoList = Get-NCServiceOrganizationList -NcSession $SourceSession | Select-Object customerid, customername
$destSoList = Get-NCServiceOrganizationList -NcSession $DestSession | Select-Object customerid, customername
Write-Debug "$($sourceSoList.count) SOs found on source, $($destSoList.count) SOs found on destination."

# Display SO targeting info
if (-not [string]::IsNullOrWhiteSpace($sourceSOId)) {
    $sourceSOName = ($sourceSoList | Where-Object { $_.customerid -eq $sourceSOId }).customername
    Write-Host "Targeting Source SO: $sourceSOName (ID: $sourceSOId)" -ForegroundColor Yellow
}
else {
    Write-Host "Targeting ALL Service Organizations on Source server" -ForegroundColor Yellow
}

if (-not [string]::IsNullOrWhiteSpace($destSOId)) {
    $destSOName = ($destSoList | Where-Object { $_.customerid -eq $destSOId }).customername
    Write-Host "Targeting Destination SO: $destSOName (ID: $destSOId)" -ForegroundColor Yellow
}
else {
    Write-Host "Targeting ALL Service Organizations on Destination server" -ForegroundColor Yellow
}

# Gather Customer/Site Information from both servers
# First get customers, then get sites under each customer
Write-Host ""
Write-Host "Gathering customer and site list from Source server..." -ForegroundColor Cyan
if (-not [string]::IsNullOrWhiteSpace($sourceSOId)) {
    # Get customers under the SO
    $sourceCustomerList = Get-NCCustomerList -CustomerID $sourceSOId -NcSession $SourceSession
    Write-Debug "$($sourceCustomerList.count) customers found under SO on source."
    
    # Get sites under each customer
    $sourceSiteList = @()
    foreach ($customer in $sourceCustomerList) {
        $sites = Get-NCCustomerList -CustomerID $customer.customerid -NcSession $SourceSession
        if ($sites) {
            $sourceSiteList += $sites
            Write-Debug "  Found $($sites.count) sites under customer $($customer.customername)"
        }
    }
    
    # Combine customers and sites
    $sourceCustomerList = $sourceCustomerList + $sourceSiteList
}
else {
    $sourceCustomerList = Get-NCCustomerList -NcSession $SourceSession
}
Write-Debug "$($sourceCustomerList.count) total customers/sites found on source."

Write-Host "Gathering customer and site list from Destination server..." -ForegroundColor Cyan
if (-not [string]::IsNullOrWhiteSpace($destSOId)) {
    # Get customers under the SO
    $destCustomerList = Get-NCCustomerList -CustomerID $destSOId -NcSession $DestSession
    Write-Debug "$($destCustomerList.count) customers found under SO on destination."
    
    # Get sites under each customer
    $destSiteList = @()
    foreach ($customer in $destCustomerList) {
        $sites = Get-NCCustomerList -CustomerID $customer.customerid -NcSession $DestSession
        if ($sites) {
            $destSiteList += $sites
            Write-Debug "  Found $($sites.count) sites under customer $($customer.customername)"
        }
    }
    
    # Combine customers and sites
    $destCustomerList = $destCustomerList + $destSiteList
}
else {
    $destCustomerList = Get-NCCustomerList -NcSession $DestSession
}
Write-Debug "$($destCustomerList.count) total customers/sites found on destination."

# Add parent names to customer lists
Write-Host "Processing customer hierarchies..." -ForegroundColor Cyan
$sourceCustomerList = Add-ParentNameToCustomerList -CustomerList $sourceCustomerList -SOList $sourceSoList
$destCustomerList = Add-ParentNameToCustomerList -CustomerList $destCustomerList -SOList $destSoList

# Process customer lists
$sourceUpdatedCustomerList = @()
$destUpdatedCustomerList = @()

Process-CustomerList -CustomerList $sourceCustomerList -SOList $sourceSoList -UpdatedCustomerList ([ref]$sourceUpdatedCustomerList)
Process-CustomerList -CustomerList $destCustomerList -SOList $destSoList -UpdatedCustomerList ([ref]$destUpdatedCustomerList)

# Create lookup tables from destination server data
Write-Host "Building lookup tables from destination server..." -ForegroundColor Cyan
$customerLookup = @{}
$siteLookup = @{}

foreach ($item in $destUpdatedCustomerList) {
    # Store customer lookup (for parent customers)
    $customerName = $item.customer -replace "&", "and"
    $customerLookup[$customerName] = $item.customerid

    # If the item has a site, store it under the correct customer
    if ($item.site) {
        $siteName = $item.site -replace "&", "and"
        if (-not $siteLookup.ContainsKey($customerName)) {
            $siteLookup[$customerName] = @{}
        }
        $siteLookup[$customerName][$siteName] = $item.siteid
    }
}

# Update customer properties on source server with destination IDs
Write-Host ""
Write-Host "Updating customer properties on SOURCE server with DESTINATION IDs..." -ForegroundColor Cyan
Update-CustomerProperties -UpdatedCustomerList $sourceUpdatedCustomerList `
    -SessionName "SOURCE" `
    -Session $SourceSession `
    -CustomerLookup $customerLookup `
    -SiteLookup $siteLookup `
    -PropertyLabel $propertyLabel

# Build lookup tables from SOURCE server for updating destination
Write-Host ""
Write-Host "Building lookup tables from source server..." -ForegroundColor Cyan
$sourceCustomerLookup = @{}
$sourceSiteLookup = @{}

foreach ($item in $sourceUpdatedCustomerList) {
    # Store customer lookup (for parent customers)
    $customerName = $item.customer -replace "&", "and"
    $sourceCustomerLookup[$customerName] = $item.customerid

    # If the item has a site, store it under the correct customer
    if ($item.site) {
        $siteName = $item.site -replace "&", "and"
        if (-not $sourceSiteLookup.ContainsKey($customerName)) {
            $sourceSiteLookup[$customerName] = @{}
        }
        $sourceSiteLookup[$customerName][$siteName] = $item.siteid
    }
}

# Update customer properties on destination server with source IDs
Write-Host ""
Write-Host "Updating customer properties on DESTINATION server with SOURCE IDs..." -ForegroundColor Cyan
Update-CustomerProperties -UpdatedCustomerList $destUpdatedCustomerList `
    -SessionName "DESTINATION" `
    -Session $DestSession `
    -CustomerLookup $sourceCustomerLookup `
    -SiteLookup $sourceSiteLookup `
    -PropertyLabel $propertyLabel

Write-Host ""
Write-Host ("=" * 80) -ForegroundColor Green
Write-Host "MIGRATION PREP COMPLETE" -ForegroundColor Green
Write-Host ("=" * 80) -ForegroundColor Green
Write-Host ""
Write-Host "Both servers have been updated with each other's customer IDs:" -ForegroundColor White
Write-Host "  - Source server ($sourceUrl) now has destination server customer IDs" -ForegroundColor White
Write-Host "  - Destination server ($destUrl) now has source server customer IDs" -ForegroundColor White
Write-Host ""
Write-Host "You can view the '$propertyLabel' property on any customer/site" -ForegroundColor White
Write-Host "to see the corresponding ID from the other server." -ForegroundColor White
Write-Host ""

#endregion Main Execution