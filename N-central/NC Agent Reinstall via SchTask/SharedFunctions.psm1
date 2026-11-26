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
    Shared Functions Module for N-central Agent Deployment

.DESCRIPTION
    Provides common functionality including logging, credential redaction, and utility functions
    for N-central agent deployment scripts.

.VERSION
    2.0.0

.AUTHOR
    Zach Frazier (zach.frazier@n-able.com)
#>

<#
.SYNOPSIS
    Writes formatted log messages to console and file

.DESCRIPTION
    Logs messages with timestamp and severity level to both console output and log file.
    Supports verbose mode filtering.

.PARAMETER State
    Log level: I (Info), E (Error), W (Warning), F (Failure), C (Complete), V (Verbose)

.PARAMETER Message
    The message to log

.PARAMETER LogPath
    Optional path to log file. If not specified, uses script-level variable

.EXAMPLE
    Write-DeploymentLog -State I -Message "Starting installation"
    Write-DeploymentLog -State V -Message "Detailed debug information"
#>
function Write-DeploymentLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$false)]
        [ValidateSet('I','E','W','F','C','V','')]
        [string]$State = 'I',

        [Parameter(Mandatory=$true)]
        [string]$Message,

        [Parameter(Mandatory=$false)]
        [string]$LogPath
    )

    $timestamp = "[{0:dd/MM/yy} {0:HH:mm:ss}]" -f (Get-Date)

    $stateMap = @{
        'I' = 'INFO'
        'E' = 'ERROR'
        'W' = 'WARNING'
        'F' = 'FAILURE'
        'C' = 'COMPLETE'
        'V' = 'VERBOSE'
        ''  = 'INFO'
    }

    $stateName = $stateMap[$State]

    # Check verbose mode - use script-level variable if available
    if ($State -eq 'V') {
        if (-not $script:verboseMode) {
            return
        }
    }

    $logMessage = "$timestamp - [$stateName]: $Message"
    Write-Host $logMessage

    # Write to log file if path is provided or script variable exists
    $logFilePath = if ($LogPath) {
        $LogPath
    } elseif ($script:logFilePath) {
        $script:logFilePath
    } else {
        $null
    }

    if ($logFilePath) {
        try {
            $logMessage | Out-File $logFilePath -Append -ErrorAction SilentlyContinue
        }
        catch {
            # Silently fail if unable to write to log file
        }
    }
}

<#
.SYNOPSIS
    Redacts sensitive information from strings for safe logging

.DESCRIPTION
    Masks sensitive data like tokens and passwords, showing only first and last few characters

.PARAMETER Value
    The sensitive string to redact

.EXAMPLE
    $safeToken = Get-RedactedString -Value $jwtToken
    # Returns: "eyJ0...Xz8Y" instead of full token
#>
function Get-RedactedString {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)]
        [AllowEmptyString()]
        [string]$Value
    )

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return "***"
    }

    if ($Value.Length -le 8) {
        return "***"
    }

    return $Value.Substring(0, 4) + "..." + $Value.Substring($Value.Length - 4)
}

<#
.SYNOPSIS
    Redacts sensitive installation arguments for logging

.DESCRIPTION
    Masks registration tokens and other sensitive parameters in installation command lines

.PARAMETER Arguments
    The installation arguments string to redact

.EXAMPLE
    $safeArgs = Get-RedactedArguments -Arguments $installArgs
#>
function Get-RedactedArguments {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)]
        [string]$Arguments
    )

    # Redact registration tokens
    $redacted = $Arguments -replace '(REGISTRATION_TOKEN=)[^\s"]+', '$1***REDACTED***'

    # Redact other potentially sensitive parameters
    $redacted = $redacted -replace '(PASSWORD=)[^\s"]+', '$1***REDACTED***'
    $redacted = $redacted -replace '(TOKEN=)[^\s"]+', '$1***REDACTED***'

    return $redacted
}

<#
.SYNOPSIS
    Initializes timestamped log file

.DESCRIPTION
    Creates a timestamped log file to avoid race conditions and preserve history

.PARAMETER LogFolder
    Folder path for log files

.PARAMETER LogNamePrefix
    Prefix for log file name (default: "deployment")

.PARAMETER MaxLogFiles
    Maximum number of log files to retain (default: 10)

.EXAMPLE
    Initialize-TimestampedLog -LogFolder "C:\Logs" -LogNamePrefix "agentInstall"
#>
function Initialize-TimestampedLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)]
        [string]$LogFolder,

        [Parameter(Mandatory=$false)]
        [string]$LogNamePrefix = "deployment",

        [Parameter(Mandatory=$false)]
        [int]$MaxLogFiles = 10
    )

    $timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $script:logFilePath = Join-Path $LogFolder "${LogNamePrefix}_$timestamp.log"

    if (-not (Test-Path $LogFolder)) {
        New-Item -ItemType Directory -Path $LogFolder -Force | Out-Null
    }

    New-Item -ItemType File -Path $script:logFilePath -Force | Out-Null

    # Clean up old logs (keep last N)
    try {
        Get-ChildItem $LogFolder -Filter "${LogNamePrefix}_*.log" -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending |
            Select-Object -Skip $MaxLogFiles |
            Remove-Item -Force -ErrorAction SilentlyContinue
    }
    catch {
        # Silently continue if cleanup fails
    }

    # Set script-level variable for log folder
    if ($LogFolder -match '.+?\\$') {
        $script:logFolder = $LogFolder
    }
    else {
        $script:logFolder = $LogFolder + "\"
    }

    return $script:logFilePath
}

# Export module members
Export-ModuleMember -Function Write-DeploymentLog, Get-RedactedString, Get-RedactedArguments, Initialize-TimestampedLog
