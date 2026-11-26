Param (
    [Parameter(Mandatory=$true)]
    [string]$ServerURL,
    [Parameter(Mandatory=$true)]
    [string]$APIuser,
    [Parameter(Mandatory=$true)]
    [string]$APIUserJWT,
    [Parameter(Mandatory=$true)]
    [string]$Path #C:/temp
)

function RefreshToken($customer) {
    ## NC RegToken Refresh URI
    $RefTokenURI = "https://$ServerURL/dms/FileDownload?customerID=$($customer)&softwareID=101"
    $request = Invoke-WebRequest -Uri $RefTokenURI -UseBasicParsing -Credential $PSCred -Method 'HEAD'
    $request | out-null
}

#Start Logging Time for Debug
Write-Output "$((get-date).ToString('yyyy-MM-dd HH:mm:ss')) - Starting script"

## TLS Mitigation for 1.2 if applicable
Write-Output "Setting TLS 1.2 for script execution"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

## Debugging Preference for troubleshooting outputs of script
$DebugPreference = "Continue"
Write-Output "Setting DebugPreference to $DebugPreference to allow for troubleshooting"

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
    Write-Output "NCentralFQDN contains https://, removing"
    $ServerURL = $ServerURL -replace "https://", ""
}

## Setting up API Credentials
$SecurePass = ConvertTo-SecureString $APIUserJWT -AsPlainText -Force
$PSCred = New-Object PSCredential ($APIUser, $SecurePass)

## Establishing a session to N-Central
$NCSession = New-NCentralConnection $ServerURL $PSCred
Write-Output "NCSession connection status is $($NCSession.IsConnected)"
Write-Output ""

## Gathering SO information and Customer/Site Information
$solist = Get-NCServiceOrganizationList | Select-Object customerid, customername
Write-Output "Gathering topology structure..."
Write-Output "$(@($SOList).count) SOs found."

## Gathering Customer/Site Information
$customerlist = Get-NCCustomerList
Write-Output "$(@($customerlist).count) customers found."
Write-Output ""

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

#generate regtoken for all customers and sites and add token to the customer object
foreach ($customer in $customerlist) {
    Write-Output "Generating RegToken for $($customer.customername)"
    RefreshToken($customer.customerid)
}

## Gathering Customer/Site Information
$customerlist = Get-NCCustomerList
Write-Output "$(@($customerlist).count) customers found."
Write-Output ""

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

#export to csv
$filename = "RegTokenList.csv"
$Path = Join-Path -Path $Path -ChildPath $filename

Write-Output "Exporting to $Path"
$customerlist | Export-Csv -Path $Path -NoTypeInformation