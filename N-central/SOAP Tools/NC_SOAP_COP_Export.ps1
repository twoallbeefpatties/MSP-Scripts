# This script requires version 5 of PowerShell or lower as it uses the New-WebServiceProxy cmdlet,
# there are plans to make this work with powershell 5 and up including core at a later time
Write-Debug "Starting script at $((get-date).ToString('yyyy-MM-dd HH:mm:ss'))"
Write-Debug "Setting security protocol for TLS 1.2"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

## Setting this to 'Continue' will allow you to view the progress of the script
$DebugPreference = 'Continue'

## NC API Connection Details
$ServerURL = "" # Put the server URL here (minus including https://)
$UserName = "" # Put the username here
$JWT = "" # Put the JWT here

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
if ($ServerURL -like "https://*") {
    Write-Output "ServerURL contains https://, removing"
    $ServerURL = $ServerURL -replace "https://", ""
}

## Setting up API Credentials
$SecurePass = ConvertTo-SecureString $JWT -AsPlainText -Force
$PSUserCredential = New-Object PSCredential ($UserName, $SecurePass)

## Establishing a session to N-Central
$NCSession = New-NCentralConnection $ServerURL $PSUserCredential
Write-Output "NCSession connection status is $($NCSession.IsConnected)"

## Gathering SO information and Customer/Site Information
$solist = Get-NCServiceOrganizationList | Select-Object customerid, customername
Write-Output "$(@($SOList).count) SOs found."

## Gathering Customer/Site Information
$customerlist = Get-NCCustomerList | Select-Object customerid, customername, parentid
Write-Output "$(@($customerlist).count) customers found."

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

# Export Get-NCCustomPropertyList to a CSV
Write-Output "Exporting Get-NCCustomPropertyList to a CSV"
$coplist = Get-NCCustomerPropertyList

# Adding in Parent Name to Customer List from the Parent ID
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

# Adding customername and parentname columns to $coplist
foreach ($cop in $coplist) {
    $customer = $customerlist | Where-Object { $_.customerid -eq $cop.customerid }
    $cop | Add-Member -MemberType NoteProperty -Name "customername" -Value $customer.customername -Force
    $cop | Add-Member -MemberType NoteProperty -Name "parentname" -Value $customer.parentname -Force
}

# Exporting Get-NCCustomPropertyList to a CSV
Write-Output "Exporting Get-NCCustomPropertyList to a CSV"
$coplist | Export-Csv -Path "EST_customproperty.csv" -NoTypeInformation