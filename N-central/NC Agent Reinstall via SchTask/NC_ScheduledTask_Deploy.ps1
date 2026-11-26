$AgentDeployScript64 = "" ## Base64 encoded script content for installAgent.ps1
$md5Hash = "" ## MD5 hash of the installAgent.ps1 script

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
		"F"  {
			$state = "FAILURE"
        }
        "C"  {
			$state = "COMPLETE"
        }
        "V"  {
            If ($verboseMode -eq $true) {
                $state = "VERBOSE"
            } Else {
                return
            }
		}
		""  {
			$state = "INFO"
		}
		Default {
			$state = "INFO"
		}
     }

    Write-Host "$($timeStamp) - [$state]: $message"
    Write-Output "$($timeStamp) - [$state]: $message" | Out-file $logFilePath -Append
}

# Check PowerShell Version
$PSVersion = $PSVersionTable.PSVersion.Major

if ($PSVersion -lt 5) {
    Write-Output "Powershell version is less than 5.0. Please upgrade to version 5.0 or higher."
    Exit 1  # Exit script with an error code
}
else {
    Write-Output "Powershell Version: $PSVersion | Powershell is supported version"
}

## TLS Mitigation for 1.2 if applicable
Write-Output "Setting TLS 1.2 for script execution"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

## Define Temp Migration Folder
$logFolder = "C:\NableMigrationTemp"
$script:logFilePath = "$logFolder\schTaskDebug.txt"

# Ensure the migration folder exists before proceeding
If (-not (Test-Path $logFolder)) {
    Write-Output "Creating migration folder"
    New-Item -ItemType Directory -Path $logFolder -Force | Out-Null
}
else {
    Write-Output "Log Folder already exists"
}

$script:logFolder = Split-Path $logFilePath
$script:logFile = Split-Path $logFilePath -Leaf

If (-not (Test-Path $script:logFilePath)) {
    Write-Output "Creating log file"
    New-Item -ItemType File -Path $script:logFilePath -Force | Out-Null
}
Else {
    Write-Output "Log file already exists"
}

## Debug: Check if logFilePath is correctly set before writing logs
If (-not $script:logFilePath) {
    writetoLog E "ERROR: logFilePath is null. Ensure setupLogging is called."
} Else {
    writetoLog E "Logging to: $script:logFilePath"
}

# Check if installAgent.ps1 exists and if it does then check if the md5 matches the staticmd5
$scriptToExecutePath = "C:\NableMigrationTemp\installAgent.ps1"

if (Test-Path $scriptToExecutePath) {
    $md5Hash = (Get-FileHash -Path $scriptToExecutePath -Algorithm MD5).Hash
    writeToLog I "MD5 hash of installAgent.ps1 is $($md5Hash)"
    $StaticMD5 = $md5Hash

    if ($md5Hash -eq $StaticMD5) {
        writeToLog I "installAgent.ps1 exists and MD5 matches"
    }
    else {
        writeToLog I "installAgent.ps1 exists but MD5 does not match"
        Remove-Item $scriptToExecutePath
        $bytes = [Convert]::FromBase64String($AgentDeployScript64)
        [IO.File]::WriteAllBytes($scriptToExecutePath, $bytes)
    }
}
else {
    writeToLog I "installAgent.ps1 does not exist"
    $bytes = [Convert]::FromBase64String($AgentDeployScript64)
    [IO.File]::WriteAllBytes($scriptToExecutePath, $bytes)
}

writeToLog I "Setting up access control for the migration folder"

# Define the access control entry for "Everyone" with full control
$accessRule = New-Object System.Security.AccessControl.FileSystemAccessRule("Everyone", "FullControl", "ContainerInherit, ObjectInherit", "None", "Allow")

# Get the current ACL of the folder
$acl = Get-Acl $logFolder

# Add the access rule to the ACL
$acl.SetAccessRule($accessRule)

# Set the modified ACL back to the folder
Set-Acl $logFolder $acl

# Build scheduled task to run deploy script
$action = New-ScheduledTaskAction -Execute 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' -Argument "-NoProfile -NoLogo -NonInteractive -ExecutionPolicy Bypass -File $scriptToExecutePath -specifiedCustomerID $inCustomerID -apiUser $inapiUser -serverAddress $inserverAddress -jwtToken $injwtToken"
$runLevel = "Highest"
$taskName = "N-able Migration Agent Deployment"
$taskDescription = "N-able Migration Agent Deployment"

# Check for existing task and handle appropriately
writeToLog I "Checking for existing scheduled task: $taskName"
$existingTask = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue

if ($existingTask) {
    writeToLog W "Scheduled task '$taskName' already exists"

    try {
        $taskInfo = Get-ScheduledTaskInfo -TaskName $taskName
        writeToLog I "Last run: $($taskInfo.LastRunTime)"
        writeToLog I "Last result: $($taskInfo.LastTaskResult)"
        writeToLog I "Next run: $($taskInfo.NextRunTime)"

        writeToLog I "Unregistering existing task..."
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
        writeToLog I "Existing task removed"
    }
    catch {
        writeToLog E "Error handling existing task: $($_.Exception.Message)"
    }
}

writeToLog I "Creating scheduled task to run agent deployment script"

# Create a trigger that runs the task every 2 hours with a 1-hour timeout
$trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(2) -RepetitionInterval (New-TimeSpan -Minutes 15) -RepetitionDuration (New-TimeSpan -Days 9999)
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 1) -RunOnlyIfNetworkAvailable

try {
    Register-ScheduledTask -Action $action -Trigger $trigger -TaskName $taskName -Description $taskDescription -Settings $settings -User "System" -RunLevel $runLevel -ErrorAction Stop
    writeToLog I "Scheduled task created successfully"

    # Verify creation
    $newTask = Get-ScheduledTask -TaskName $taskName -ErrorAction Stop
    $newTaskInfo = Get-ScheduledTaskInfo -TaskName $taskName
    writeToLog I "Task state: $($newTask.State)"
    writeToLog I "Next run scheduled: $($newTaskInfo.NextRunTime)"
}
catch {
    writeToLog F "Failed to create scheduled task: $($_.Exception.Message)"
    Exit 1
}