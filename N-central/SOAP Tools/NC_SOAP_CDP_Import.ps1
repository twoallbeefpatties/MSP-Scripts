## Debugging Preference for troubleshooting outputs of script
$DebugPreference = "Continue"
Write-SysLog -message "Setting DebugPreference to $DebugPreference to allow for troubleshooting"

##Loading Modules required for script
Write-SysLog -message "Installing and/or loading PS-NCentral module"
if (!(Get-Module -Name "PS-NCentral")) {
    Write-SysLog -message "Module not found, installing and importing"
    Install-Module -Name "PS-NCentral" -Force
    Import-Module -Name "PS-NCentral" -ErrorAction Stop
}
else {
    Write-SysLog -message "Module found, importing"
    Import-Module -Name "PS-NCentral" -ErrorAction Stop
}

#$CSVPath = ''
#Write-SysLog -message "Importing CSV from $CSVPath"
#$csvdata = Import-Csv -Path $CSVPath | Sort-Object -Property Customer

##N-Central Inputs
$User = ""
$Pass = ""
$NCFQDN = ""

##Loading Variables for script
$SecurePass = ConvertTo-SecureString $Pass -AsPlainText -Force
$PSCred = New-Object PSCredential ($User, $SecurePass)

##Initiating N-Central Connection
$NCWS = New-NCentralConnection $NCFQDN $PSCred

## Gathering Customer/Site Information
$customerlist = Get-NCCustomerList | Select-Object customerid, customername, parentid
Write-SysLog -message "$($customerlist.count) customers and sites found."

## Gathering SO information and Customer/Site Information
$solist = Get-NCServiceOrganizationList | Select-Object customerid, customername
Write-SysLog -message "$($SOList.count) SOs found."

## Adding in Parent Name to Customer List fromt he Parent ID
Write-SysLog -message "Adding in Parent Name to the Customer List for easier reference."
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

## Getting All Devices within the Defaul SO Level
$devicedata = (Get-NCDeviceList -CustomerIDs $solist.customerid)

$dd = 1
$ddct = $(@($devicedata).count)

Write-SysLog -message "$ddct devices found."

##Updating all Custom Properties for defined CPName in all Customers
Write-SysLog -message "Getting CSVData count..."
$CTotal = $csvdata.count
$c = 1

foreach ($i in $csvdata) {
    $deviceid = ($devicedata | Where-Object { $_.longname -eq $i.devicename }).DeviceId
    Write-SysLog -message "[$c/$CTotal] Updating $($i.devicename) property $($i.propertyName) with value $($i.propertyValue)..."
    Set-NCDeviceProperty -DeviceIDs $deviceid -PropertyLabel $($i.propertyName) -PropertyValue $($i.propertyValue)
    $c++
}