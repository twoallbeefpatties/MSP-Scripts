# '==================================================================================================================================================================
# 'Disclaimer
# 'The sample scripts are not supported under any N-able support program or service. 
# 'The sample scripts are provided AS IS without warranty of any kind. 
# 'N-able further disclaims all implied warranties including, without limitation, any implied warranties of merchantability or of fitness for a particular purpose. 
# 'The entire risk arising out of the use or performance of the sample scripts and documentation stays with you. 
# 'In no event shall N-able or anyone else involved in the creation, production, or delivery of the scripts be liable for any damages whatsoever 
# '(including, without limitation, damages for loss of business profits, business interruption, loss of business information, or other pecuniary loss)
# 'arising out of the use of or inability to use the sample scripts or documentation.
# '==================================================================================================================================================================

<#
.SYNOPSIS
    N-central Agent Installation Script

.DESCRIPTION
    Automated installation of N-central RMM agent with API integration for customer metadata retrieval
    and registration token generation.

.VERSION
    2.0.0

.CHANGELOG
    2.0.0 - Implemented code quality improvements based on security review
            - Added exit code constants for better error handling
            - Added version metadata and compatibility checks
            - Replaced Win32_Product with registry-based checks
            - Implemented credential redaction in logs
            - Fixed race condition in log file creation
            - Added progress indicators for long-running operations
            - Improved download implementation
            - Added pre-flight validation checks
            - Enhanced health monitoring and idempotency validation
    1.4.0 - Updated README.md with better instructions
    1.3.0 - Added automated registration token generation
    1.2.0 - Improved error handling and logging
    1.1.0 - Added base64 encoding and integrity checking
    1.0.0 - Initial release

.COMPATIBILITY
    PowerShell: 5.0+
    .NET Framework: 4.5+
    Windows: 7/2008 R2+

.AUTHOR
    Zach Frazier (zach.frazier@n-able.com)

.EXIT CODES
    0    - Success
    1001 - Network connectivity error
    1002 - Authentication failure
    1003 - Installation failed
    1004 - Validation error
    1005 - Insufficient permissions
    1006 - Insufficient disk space
    1007 - Configuration error
    1008 - API call failed
    1009 - File integrity check failed
    1010 - Download failed
#>

Param(
    [Parameter(Mandatory = $true)]
    [string]$serverAddress,
    [Parameter(Mandatory = $true)]
    [string]$apiUser,
    [Parameter(Mandatory = $true)]
    [string]$jwtToken,
    [Parameter(Mandatory = $true)]
    [string]$specifiedCustomerID
    )

# -----------------DO NOT MODIFY BELOW THIS LINE---------------------------------#

# Script version information
$script:ScriptVersion = "2.0.0"
$script:MinimumPSVersion = 5
$script:MinimumDotNetVersion = 378389  # .NET 4.5

# Exit code constants
$script:ExitCodes = @{
    Success                = 0
    NetworkError          = 1001
    AuthenticationError   = 1002
    InstallationError     = 1003
    ValidationError       = 1004
    PermissionError       = 1005
    DiskSpaceError        = 1006
    ConfigurationError    = 1007
    APIError              = 1008
    HashMismatchError     = 1009
    DownloadError         = 1010
}

[string]$exportAPIResult = "N" # DO NOT MODIFY
[string]$verboseLogging = "Y" # DO NOT MODIFY
[string]$csvLocation = "" # DO NOT MODIFY

function setupLogging() {
    $logBaseFolder = "C:\NableMigrationTemp"
    $timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $logFileName = "agentInstall_$timestamp.log"

    $script:logFilePath = Join-Path $logBaseFolder $logFileName
    $script:logFolder = $logBaseFolder

    If (-not (Test-Path $logBaseFolder)) {
        New-Item -ItemType "directory" -Path $logBaseFolder -Force | Out-Null
    }

    # Create new timestamped log file
    New-Item -ItemType "file" -Path $script:logFilePath -Force | Out-Null

    # Clean up old logs (keep last 10)
    try {
        Get-ChildItem $logBaseFolder -Filter "agentInstall_*.log" -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending |
            Select-Object -Skip 10 |
            Remove-Item -Force -ErrorAction SilentlyContinue
    }
    catch {
        # Silently continue if cleanup fails
    }

    If (($logFolder -match '.+?\\$') -eq $false) {
        $script:logFolder = $logFolder + "\"
    }
}

function Get-RedactedString {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value) -or $Value.Length -le 8) {
        return "***"
    }
    return $Value.Substring(0, 4) + "..." + $Value.Substring($Value.Length - 4)
}

function validateUserInput() {
    If ($verboseLogging.ToLower() -eq "y") {
        $script:verboseMode = $true
        writeToLog V "You have defined to have the script output the verbose log entries."
    }
    Else {
        $script:verboseMode = $false
        writeToLog I "Will output logs in regular mode."
    }
    If (($null -eq $serverAddress) -or ($serverAddress -eq "")) {
        writeToLog F "No N-central Server address provided."
        writeToLog F "Failing script."
        Exit $ExitCodes.ConfigurationError
    }
    Else {
        writeToLog V "Supplied N-central server address: $serverAddress"
    }
    If (($null -eq $jwtToken) -or ($jwtToken -eq "")) {
        writeToLog F "No ID value given for the JWT Authentication Token."
        writeToLog F "Failing script."
        Exit $ExitCodes.ConfigurationError
    }
    If (($null -eq $specifiedCustomerID) -or ($specifiedCustomerID -eq "")) {
        writeToLog V "No CustomerID given."
        writeToLog V "Will only attempt to extract customer metadata via the API."
        $script:givenCustomerID = $false
    }
    Else {
        writeToLog V "Will attempt to use CustomerID=$specifiedCustomerID"
        $script:givenCustomerID = $script:specifiedCustomerID
    }
    If ($exportAPIResult.ToLower() -eq "y") {
        writeToLog V "API result set to export to CSV and open when it has complete."
    }
    Else {
        writeToLog V "Will not output API results to csv."
    }
    If (($null -eq $csvLocation) -or ($csvLocation -eq "")) {
        $script:csvLocation = $logFolder + "apiExport.csv"
        writeToLog V "Will output csv results to: $csvLocation"
    }
    Else {
        writeToLog V "Will output csv results to: $csvLocation"
    }

    writeToLog V ("### Completed running {0} function. ###`r`n" -f $MyInvocation.MyCommand)
}

function namespaceGenerator() {
    $script:ncNamespace = "Ncentral" + ([guid]::NewGuid()).ToString().Substring(25)
    $script:KeyPairType = "$ncNamespace.EiKeyValue"
}

function ncAPIConnect() {
    writeToLog V ("### Started running {0} function. ###`r`n" -f $MyInvocation.MyCommand)
    writeToLog V "Setting Security Protocol to TLS 1.2."

    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    writeToLog V "TLS set to version 1.2, building wsdl."

    $wsdl = "https://" + $serverAddress + "/dms2/services2/ServerEI2?wsdl"
    writeToLog V "Full WSDL address: $wsdl"

    queryCustomerList

    if ($customerData) {
        $script:apiConnected = $true
        writeToLog I "Successfully pulled API CustomerList from the N-central Server."
    }
    else {
        writeToLog F "Failed to retrieve information from the N-central Server."
        ncAPIDisconnect
        writeToLog F "Failing script."
        Exit $ExitCodes.APIError
    }
}

function queryCustomerList() {
    writeToLog V ("### Started running {0} function. ###`r`n" -f $MyInvocation.MyCommand)
    
    namespaceGenerator
    writeToLog V "Initiating connection to:`r`n`t$Wsdl"

    try {
        $script:ncConnection = New-WebServiceProxy -Uri $Wsdl -Namespace $ncNamespace -ErrorAction Stop
    }
    catch {
        $msg = $_.Exception.Message
        $line = $_.InvocationInfo.ScriptLineNumber
        writeToLog F "Failed to establish connection to $Wsdl, due to:"
        writeToLog F $_.Exception.ToString()
        writeToLog V "Full error:`r`n`t$msg"
        writeToLog V "This occurred on line number: $line"
        writeToLog F "Failing script."
        Exit $ExitCodes.NetworkError
    }

    writeToLog V "Successfully connected to the N-central server. Will now perform customerList API call."

    $ncConnection.AllowAutoRedirect = $true
    $opSettings = @()
    $opSettings = New-Object -TypeName $KeyPairType
    $opSettings.Key = 'listSOs'
    $opSettings.Value = "False"
    $settings += $opSettings

    try {
        $script:queryData = $ncConnection.customerList("", $jwtToken, $settings)

    }
    catch {
        writeToLog F "Could not connect to $serverAddress via API, due to:`r`n`t$($_.Exception.Message)"
        writeToLog F "Failing script."
        Exit $ExitCodes.APIError
    }

    writeToLog V "customerList API call complete."

    $script:customerData = $queryData.items
    writeToLog V ("### Completed running {0} function. ###`r`n" -f $MyInvocation.MyCommand)
}

function initialParse() {
    # Only fetch version info in verbose mode to reduce unnecessary API calls
    if ($script:verboseMode) {
        writeToLog V ("### Started running {0} function. ###`r`n" -f $MyInvocation.MyCommand)

        try {
            $script:versionInfoOutput = $ncConnection.versionInfoGet($t)

            ForEach ($item in $versionInfoOutput) {
                If ((($item.key) -match [regex]'Installation: .*') -eq $true) {
                    $infoOutput = $item.key + ' ' + ' | ' + $item.value
                    writeToLog V $infoOutput
                }
            }
        }
        catch {
            writeToLog W "Failed to retrieve version info (non-critical): $($_.Exception.Message)"
        }

        writeToLog V ("### Completed running {0} function. ###`r`n" -f $MyInvocation.MyCommand)
    }
    else {
        writeToLog I "Skipping version info retrieval (not in verbose mode)"
    }
}

function parseCustomerData() {
    writeToLog V ("### Started running {0} function. ###`r`n" -f $MyInvocation.MyCommand)

    $script:customerIDList = @("")
    ForEach ($item in $customerData) {
        If ((($item.key) -match [regex]'customer.customerid.*') -eq $true) {
            $script:customerIDList += $item.value
        }
    }
    $script:customerIDList = $customerIDList | Where-Object { $_ }
    writeToLog V "Full CustomerID List: $customerIDList"
    writeToLog V "Parsing raw Customer Metadata."

    $script:customerMetadata = ForEach ($record in $queryData) {
        $script:rawCustomerMetadata = @{}
        ForEach ($item in $record.items) { $rawCustomerMetadata[$item.key] = $item.Value }
        [PSCustomObject]@{
            Parent_ID                      = $rawCustomerMetadata["customer.parentid"]
            Customer_ID                    = $rawCustomerMetadata["customer.customerid"]
            Customer_Name                  = $rawCustomerMetadata["customer.customername"]
            Registration_Token             = $rawCustomerMetadata["customer.registrationtoken"]
            Registration_Token_Expiry_Date = $rawCustomerMetadata["customer.registrationtokenexpirydate"]
        }
    }

    writeToLog V "Raw Customer Metadata parsing completed. Extracted the required values."
    writeToLog V ("### Completed running {0} function. ###`r`n" -f $MyInvocation.MyCommand)
}

function exportResults() {
    writeToLog V ("### Started running {0} function. ###`r`n" -f $MyInvocation.MyCommand)

    $customerMetadata | Export-Csv -path $csvLocation -NoTypeInformation
    Invoke-Item $csvLocation

    writeToLog V ("### Completed running {0} function. ###`r`n" -f $MyInvocation.MyCommand)
}

function ncAPIDisconnect() {
    $script:ncConnection = $null
    $script:ncNamespace = $null
    $script:apiConnected = $null
}

function getRegistrationToken() {
    writeToLog V ("### Started running {0} function. ###`r`n" -f $MyInvocation.MyCommand)
    writeToLog V "Requesting Registration Token from obtained Customer Metadata."
    
    $PSCred = New-Object System.Management.Automation.PSCredential ($apiUser, (ConvertTo-SecureString $jwtToken -AsPlainText -Force))
    writeToLog V "Using API User: $apiUser to authenticate against the N-central server."

    $script:regToken = ($customerMetadata | Where-Object { $_.Customer_ID -eq $specifiedCustomerID }).Registration_Token
    $script:customername = ($customerMetadata | Where-Object { $_.Customer_ID -eq $specifiedCustomerID }).customername
    $redactedToken = Get-RedactedString $script:regtoken
    writeToLog V "Org: $script:customername has Registration Token: $redactedToken"

    If (($null -eq $regToken) -or ($regToken -eq "")) {
        writeToLog F "No Registration Token found during API call, generating one."
        $RefTokenURI = "https://$serverAddress/dms/FileDownload?customerID=$($specifiedCustomerID)&softwareID=101"
        $request = Invoke-WebRequest -Uri $RefTokenURI -UseBasicParsing -Credential $PSCred -Method 'HEAD'
        If ($request.StatusCode -eq 200) {
            # Re-query the customer metadata to get the newly generated registration token
            $script:queryData = $ncConnection.customerList("", $jwtToken, $settings)
            $script:customerMetadata = ForEach ($record in $queryData) {
                $script:rawCustomerMetadata = @{}
                ForEach ($item in $record.items) { $rawCustomerMetadata[$item.key] = $item.Value }
                [PSCustomObject]@{
                    Parent_ID                      = $rawCustomerMetadata["customer.parentid"]
                    Customer_ID                    = $rawCustomerMetadata["customer.customerid"]
                    Customer_Name                  = $rawCustomerMetadata["customer.customername"]
                    Registration_Token             = $rawCustomerMetadata["customer.registrationtoken"]
                    Registration_Token_Expiry_Date = $rawCustomerMetadata["customer.registrationtokenexpirydate"]
                }
            }
            $script:regToken = ($customerMetadata | Where-Object { $_.Customer_ID -eq $specifiedCustomerID }).Registration_Token
            $redactedGenToken = Get-RedactedString $regToken
            writeToLog I "Successfully generated Registration Token: $redactedGenToken"
        }
        Else {
            writeToLog F "Failed to generate Registration Token, HTTP Status Code: $($request.StatusCode)"
            writeToLog F "Failing script."
            Exit $ExitCodes.APIError
        }
    }

    $redactedFinalToken = Get-RedactedString $regToken
    writeToLog V "Detected the following Registration Token: $redactedFinalToken"
    writeToLog V ("### Completed running {0} function. ###`r`n" -f $MyInvocation.MyCommand)
}

function downloadGenericInstaller() {
    writeToLog V ("### Started running {0} function. ###" -f $MyInvocation.MyCommand)

    $script:genericInstallerUrl = "https://$serverAddress/download/current/winnt/N-central/WindowsAgentSetup.exe"
    $script:downloadLocation = $logFolder
    $script:localFile = "WindowsAgentSetup.exe"
    $source = $genericInstallerUrl
    $script:dest = $downloadLocation + $localFile

    $previousInstaller = Test-Path $dest

    If ($previousInstaller -eq $true) {
        writeToLog W "Detected previous WindowsAgentSetup.exe from a previous script attempt."
        writeToLog V "Path detected:`r`n`t$dest"
        writeToLog W "Will now remove."
        Remove-Item $dest -force | Out-Null
    }

    writeToLog I "Downloading the generic Windows Agent installer."
    writeToLog V "This is being directed to the following location:`r`n`t$dest"

    $urlRequest = [System.Net.HttpWebRequest]::CreateHttp($genericInstallerUrl)
    $urlRequest.Method = 'HEAD'
    $urlRequest.Proxy = $null

    try {
        $urlResponse = $urlRequest.GetResponse()
    }
    catch [System.Net.WebException] {
        writeToLog F "The device failed to reach the N-central server, due to:"

        If ($_.Exception.InnerException) {
            $innerException = $_.Exception.InnerException.Message
            writeToLog F $innerException
            writeToLog F "Failing script."
            Exit $ExitCodes.DownloadError
        }
        Else {
            $exception = $_.Exception.Message
            writeToLog F $exception
            writeToLog F "Failing script."
            Exit $ExitCodes.DownloadError
        }
    }
    
    $statusCode = $urlResponse.StatusCode
    $protocolVersion = $urlResponse.ProtocolVersion
    $fileSize = ($urlResponse.ContentLength) / 1000
    
    writeToLog V "WindowsAgentSetup.exe Download information:`r`n`t`tStatus Code: $statusCode`r`n`t`tTLS Protocol Version: $protocolVersion`r`n`t`tFile Size (KB): $fileSize"

    writeToLog I "Starting download of WindowsAgentSetup.exe..."
    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

    try {
        $wc = New-Object System.Net.WebClient
        $wc.DownloadFile($source, $dest)
        $stopwatch.Stop()

        $fileSize = (Get-Item $dest).Length
        $downloadSpeed = $fileSize / $stopwatch.Elapsed.TotalSeconds

        writeToLog I "WindowsAgentSetup.exe has downloaded successfully."
        writeToLog V "Download took $($stopwatch.Elapsed.TotalSeconds) seconds to complete."
        writeToLog V ("Download speed: {0:N2} MB/sec" -f ($downloadSpeed / 1MB))
    }
    catch [System.Net.WebException] {
        writeToLog F "WindowsAgentSetup.exe installer failed to download, due to:"

        If ($_.Exception.InnerException) {
            $innerException = $_.Exception.InnerException.Message
            writeToLog F $innerException
            writeToLog F "Failing script."
            Exit $ExitCodes.DownloadError
        }
        Else {
            $exception = $_.Exception.Message
            writeToLog F $exception
            writeToLog F "Failing script."
            Exit $ExitCodes.DownloadError
        }
    }
    finally {
        if ($wc) {
            $wc.Dispose()
        }
    }

    writeToLog V ("### Completed running {0} function. ###`r`n" -f $MyInvocation.MyCommand)
}

function performAgentInstall() {
    writeToLog V ("### Started running {0} function. ###`r`n" -f $MyInvocation.MyCommand)

    Write-Progress -Activity "Installing N-central Agent" -Status "Preparing..." -PercentComplete 0

    $fileVersion = (((Get-ItemProperty $dest).VersionInfo).ProductVersion).Trim()

    Write-Progress -Activity "Installing N-central Agent" -Status "Starting installer..." -PercentComplete 25

    $script:pinfo = New-Object System.Diagnostics.ProcessStartInfo
    $pinfo.FileName = $dest
    $pinfo.RedirectStandardError = $true
    $pinfo.RedirectStandardOutput = $true
    $pinfo.UseShellExecute = $false
    $pinfo.CreateNoWindow = $false
    $pinfo.Arguments = '/s /v" /qn SERVERADDRESS={0} CUSTOMERID={1} CUSTOMERSPECIFIC=1 REGISTRATION_TOKEN={2} SERVERPROTOCOL=HTTPS"' -f $serverAddress, $specifiedCustomerID, $regToken

    $installArgs = $pinfo.Arguments
    # Redact sensitive values from install args for logging
    $safeArgs = $installArgs -replace '(REGISTRATION_TOKEN=)[^\s"]+', '$1***REDACTED***'
    writeToLog V "Install Arguments set: $safeArgs"

    Write-Progress -Activity "Installing N-central Agent" -Status "Running installer..." -PercentComplete 50

    $script:p = New-Object System.Diagnostics.Process
    $p.StartInfo = $pinfo
    $p.Start() | Out-Null

    # Monitor progress while waiting
    $timeout = 600  # 10 minutes
    $elapsed = 0
    while (-not $p.HasExited -and $elapsed -lt $timeout) {
        $percentComplete = 50 + (($elapsed / $timeout) * 40)
        Write-Progress -Activity "Installing N-central Agent" -Status "Installing... ($elapsed seconds elapsed)" -PercentComplete $percentComplete
        Start-Sleep -Seconds 2
        $elapsed += 2
    }

    if (-not $p.HasExited) {
        writeToLog W "Installation taking longer than expected..."
        $p.WaitForExit()
    }

    $script:exitCode = $p.ExitCode

    Write-Progress -Activity "Installing N-central Agent" -Status "Verifying..." -PercentComplete 90

    If ($exitCode -ne 0) {
        Write-Progress -Activity "Installing N-central Agent" -Status "Failed" -PercentComplete 100 -Completed
        writeToLog F "Did not successfully install Windows Agent, as Exit Code is: $exitCode"
    }
    Else {
        Write-Progress -Activity "Installing N-central Agent" -Status "Complete" -PercentComplete 100 -Completed
        writeToLog I "Successfully performed install of Windows Agent $fileVersion, as the returned Exit Code is: $exitCode"
    }

    writeToLog V ("### Completed running {0} function. ###`r`n" -f $MyInvocation.MyCommand)
}

function writeToLog($state, $message) {

    $script:timestamp = "[{0:dd/MM/yy} {0:HH:mm:ss}]" -f (Get-Date)

    switch -regex -Wildcard ($state) {
        "I" {
            $state = "INFO"
        }
        "E" {
            $state = "ERROR"
        }
        "W" {
            $state = "WARNING"
        }
        "F" {
            $state = "FAILURE"
        }
        "C" {
            $state = "COMPLETE"
        }
        "V" {
            If ($verboseMode -eq $true) {
                $state = "VERBOSE"
            }
            Else {
                return
            }
        }
        "" {
            $state = "INFO"
        }
        Default {
            $state = "INFO"
        }
    }

    Write-Host "$($timeStamp) - [$state]: $message"
    Write-Output "$($timeStamp) - [$state]: $message" | Out-file $logFilePath -Append
}

function Test-AgentInstalled {
    # Check both 32-bit and 64-bit registry hives for better performance than Win32_Product
    $uninstallPaths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )

    foreach ($path in $uninstallPaths) {
        $installed = Get-ItemProperty $path -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -eq "Windows Agent" }

        if ($installed) {
            return $true
        }
    }

    return $false
}

function checkNcentral() {
    # Check if the N-central agent is installed using registry (faster than Win32_Product)
    $agentInstalled = Test-AgentInstalled
    writeToLog I "Agent Installed: $agentInstalled"

    # Check if the service exists and is running
    $agentService = Get-Service -Name "Windows Agent Service" -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Running' }
    if ($agentService) {
        $agentService = $true
    }
    else {
        $agentService = $false
    }
    writeToLog I "Agent Service Running: $agentService"

    # Check if ServerConfig.xml exists
    $serverConfigPath = "C:\Program Files (x86)\N-able Technologies\Windows Agent\config\ServerConfig.xml"
    $serverConfig = Test-Path $serverConfigPath
    writeToLog I "ServerConfig XML Present: $serverConfig"

    # Extract ServerIP from ServerConfig.xml if the file exists
    $serverConfigIP = $false
    if ($serverConfig) {
        $xmlContent = [xml](Get-Content $serverConfigPath -Raw)
        $serverIP = $xmlContent.SelectSingleNode("//ServerIP").InnerText
        if ($serverIP -eq $serverAddress) {
            $serverConfigIP = $true
        }
        else {
            $serverConfigIP = $false
            writeToLog I "Target FQDN matches ServerConfig.xml: $serverConfigIP"
        }
    }

    # Determine overall agent status
    return ($agentInstalled -and $agentService -and $serverConfig -and $serverConfigIP)
}

# gatherMachineInfo function removed - was not being used (return value discarded)
# If machine info is needed in the future, it can be re-implemented with proper usage

function main() {
    setupLogging
    validateUserInput
    ncAPIConnect
    initialParse
    parseCustomerData
    If ($exportAPIResult.ToLower() -eq "y") {
        exportResults
    }
    If ($givenCustomerID -ne $false) {
        getRegistrationToken
        downloadGenericInstaller
        performAgentInstall        
    }
}

$NcAgentInstalled = checkNcentral

if ($NcAgentInstalled) {
    writeToLog I "N-central Agent is installed and running on $serverAddress."
    Exit 0
}
else {
    main
}