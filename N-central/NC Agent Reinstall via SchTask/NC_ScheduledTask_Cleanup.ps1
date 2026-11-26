# Enhanced cleanup script with comprehensive error handling and logging
$ErrorActionPreference = "Stop"
$cleanFolder = "C:\NableMigrationTemp"
$taskName = "N-able Migration Agent Deployment"
$logPath = "C:\Windows\Temp\NCMigrationCleanup_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"

function Write-CleanupLog {
    param([string]$Message)
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    "$timestamp - $Message" | Tee-Object -FilePath $logPath -Append
}

Write-CleanupLog "=== N-central Migration Cleanup Started ==="

# Remove scheduled task
try {
    Write-CleanupLog "Checking for scheduled task: $taskName"
    $task = Get-ScheduledTask -TaskName $taskName -ErrorAction Stop

    if ($task) {
        Write-CleanupLog "Task found, current state: $($task.State)"

        # Stop task if running
        if ($task.State -eq 'Running') {
            Write-CleanupLog "Stopping running task..."
            Stop-ScheduledTask -TaskName $taskName -ErrorAction Stop
            Start-Sleep -Seconds 2
        }

        Write-CleanupLog "Unregistering task..."
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction Stop
        Write-CleanupLog "Task removed successfully"
    }
}
catch [Microsoft.PowerShell.Cmdletization.Cim.CimJobException] {
    Write-CleanupLog "Task does not exist (already cleaned up)"
}
catch {
    Write-CleanupLog "ERROR removing task: $($_.Exception.Message)"
    Write-CleanupLog "Task may need manual removal"
}

# Remove temporary folder
try {
    Write-CleanupLog "Checking for temporary folder: $cleanFolder"

    if (Test-Path $cleanFolder) {
        $folderSize = (Get-ChildItem $cleanFolder -Recurse -File |
            Measure-Object -Property Length -Sum).Sum / 1MB
        Write-CleanupLog "Folder exists, size: $([math]::Round($folderSize, 2)) MB"

        # List contents
        $fileCount = (Get-ChildItem $cleanFolder -Recurse -File).Count
        Write-CleanupLog "Files to remove: $fileCount"

        Write-CleanupLog "Removing folder and contents..."
        Remove-Item -Path $cleanFolder -Recurse -Force -ErrorAction Stop
        Write-CleanupLog "Folder removed successfully"
    }
    else {
        Write-CleanupLog "Folder does not exist (already cleaned up)"
    }
}
catch {
    Write-CleanupLog "ERROR removing folder: $($_.Exception.Message)"
    Write-CleanupLog "Manual cleanup may be required at: $cleanFolder"
}

Write-CleanupLog "=== Cleanup Complete ==="
Write-CleanupLog "Log saved to: $logPath"

# Return results to N-central
if (Test-Path $cleanFolder) {
    Write-Output "WARNING: Cleanup incomplete - folder still exists"
    Exit 1
}

$taskExists = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
if ($taskExists) {
    Write-Output "WARNING: Cleanup incomplete - scheduled task still exists"
    Exit 1
}

Write-Output "SUCCESS: All components cleaned up successfully"
Exit 0
