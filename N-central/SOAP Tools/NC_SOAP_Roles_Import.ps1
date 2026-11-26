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
$CustomerID = "100" # Put the Customer ID here

## CSV Data for automation
$csvfilepath = "c:\temp\roles.csv" # Put the path to your CSV file here
$csvList = Import-Csv $csvfilepath

# Import User Role PermissionIds
$PermIdCSV = "c:\temp\rolePermissionIds.csv"
$PermIds = Import-Csv $PermIdCSV

Write-Debug "Starting script at $((get-date).ToString('yyyy-MM-dd HH:mm:ss'))"
Write-Debug "Setting security protocol for TLS 1.2"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

## Get Web Proxy Connection
$proxyUrl = "https://{0}/dms2/services2/ServerEI2?wsdl" -f $ServerURL
$NWS = New-WebServiceProxy -Uri $proxyUrl -Namespace $NWSNameSpace

# Iterate through the CSV list
foreach ($i in $csvList) {
    # Split the permissions column into an array of names
    $permissionsArray = $i.permissions -split ',' | ForEach-Object { $_.Trim() }

    # Match permission names and retrieve corresponding IDs from $PermIds
    $matchedPermissionIds = @()
    foreach ($permissionName in $permissionsArray) {
        $matchedId = $PermIds | Where-Object { $_.permissionName.Trim() -eq $permissionName } | Select-Object -ExpandProperty permissionID
        if ($matchedId) {
            # Trim and add matched IDs
            $matchedPermissionIds += $matchedId.Trim()
        } else {
            Write-Warning "Permission '$permissionName' not found in $PermIds"
        }
    }

    # Validate matched permission IDs
    $matchedPermissionIds = $matchedPermissionIds | Where-Object { $_ -match '^\d+$' }  # Only allow numeric values

    if (-not $matchedPermissionIds -or $matchedPermissionIds -contains "") {
        Write-Warning "Invalid or empty permission IDs detected for role '$($i.roleName)'. Skipping this role."
        continue
    }

    # Initialize a list to store EiKeyValue objects
    $settingsList = @()

    # Add mandatory fields
    $settingsList += [PSCustomObject]@{ key = "roleName"; value = $($i.rolename.Trim()) }
    $settingsList += [PSCustomObject]@{ key = "roleDescription"; value = if ($i.description) { $i.description.Trim() } else { $i.rolename.Trim() } }
    $settingsList += [PSCustomObject]@{ key = "customerID"; value = $($i.customerId) }

    # Add each permissionID as a separate EiKeyValue object
    foreach ($permissionID in $matchedPermissionIds) {
        $settingsList += [PSCustomObject]@{ key = "permissionID"; value = $permissionID }
    }

    # Debugging output
    Write-Debug "Role Data for '$($i.roleName)': $($settingsList | Out-String)"

    # Send the SOAP request
    try {
        # Initialize an empty list to hold the key-value pairs for the SOAP request
        $DataList = @()

        # Process each key-value pair in the settings list
        foreach ($entry in $settingsList) {
            if ($entry.Key -eq "permissionID") {
                # For permissionID, we need to add each permissionID as an individual EiKeyValue
                $DataList += [PSCustomObject]@{ key = "permissionID"; value = $entry.Value }
            } else {
                # For all other keys, just add them as normal
                $DataList += [PSCustomObject]@{ key = $entry.Key; value = $entry.Value }
            }
        }

        # Debugging output
        Write-Debug "SOAP Request Data: $($DataList | Out-String)"

        # Call the SOAP method with the final DataList
        $RoleId = $NWS.userRoleAdd($UserName, $JWT, $DataList)

        Write-Output "ACCESS GROUP CREATION: $($i.roleName) | GROUP ID: $RoleId"
    } catch {
        Write-Error "Failed to create role '$($i.roleName)'. Error: $($_.Exception.Message)"
    }
}