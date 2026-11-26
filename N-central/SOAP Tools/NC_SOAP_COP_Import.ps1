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

$CSVPath = ''
Write-Debug "Importing CSV from $CSVPath"
$csvdata = Import-Csv -Path $CSVPath | Sort-Object -Property Customer

##N-Central Inputs
$User = ""
$Pass = ""
$NCFQDN = ""

##Loading Variables for script
$SecurePass = ConvertTo-SecureString $Pass -AsPlainText -Force
$PSCred = New-Object PSCredential ($User, $SecurePass)

##Initiating N-Central Connection
New-NCentralConnection $NCFQDN $PSCred

## Gathering Customer/Site Information
$customerlist = Get-NCCustomerList | Select-Object customerid, customername, parentid
Write-Debug "$($customerlist.count) customers and sites found."

## Gathering SO information and Customer/Site Information
$solist = Get-NCServiceOrganizationList | Select-Object customerid, customername
Write-Debug "$($SOList.count) SOs found."

## Adding in Parent Name to Customer List fromt he Parent ID
Write-Debug "Adding in Parent Name to the Customer List for easier reference."
foreach ($i in $customerlist) {
    if ($($solist.customerid) -contains $i.parentid) {
        $ParentName = ($solist | Where-Object { $_.customerid -eq $i.parentid } | Select-Object -ExpandProperty customername)
        $i | Add-Member -MemberType NoteProperty -Name "parentname" -Value $ParentName -Force
    }
    else {
        $ParentName = ($customerlist | Where-Object { $_.customerid -eq $i.parentid } | Select-Object -ExpandProperty customername)
        $i | Add-Member -MemberType NoteProperty -Name "parentname" -Value $ParentName -Force
    }
}

##Updating all Custom Properties for defined CPName in all Customers
Write-Debug "Getting CSVData count..."
$CTotal = $csvdata.count
$c = 1

foreach ($i in $csvdata) {
    $siteid = ($customerlist | Where-Object { ($_.parentname -like $($i.customer)) -and ($_.customername -like $($i.site)) }).CustomerID
    Write-Debug "[$c/$CTotal] Updating $($i.customer) / $($i.site) property $($i.propertyLabel) with value $($i.propertyValue)..."
    Set-NCCustomerProperty -CustomerIDs $siteid -PropertyLabel $($i.propertyLabel) -PropertyValue $($i.propertyValue)
    $c++
}