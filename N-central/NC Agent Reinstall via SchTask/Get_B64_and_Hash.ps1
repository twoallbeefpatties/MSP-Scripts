<#
.SYNOPSIS
    Generates Base64 encoding and MD5 hash for installAgent.ps1 script

.DESCRIPTION
    This utility script encodes the installAgent.ps1 PowerShell script to Base64
    and generates its MD5 hash. These values are required for the NC_ScheduledTask_Deploy.ps1
    script to deploy the agent installer.

.PARAMETER ScriptPath
    Path to the installAgent.ps1 script. If not specified, auto-detects in current directory.

.PARAMETER OutputToConsole
    Displays the Base64 and hash values in the console for easy copying

.PARAMETER CopyToClipboard
    Copies the hash value to clipboard (requires PowerShell 5.0+)

.EXAMPLE
    .\Get_B64_and_Hash.ps1
    Auto-detects installAgent.ps1 in current directory and generates files

.EXAMPLE
    .\Get_B64_and_Hash.ps1 -ScriptPath "C:\Scripts\installAgent.ps1"
    Generates Base64 and hash for specific script path

.EXAMPLE
    .\Get_B64_and_Hash.ps1 -OutputToConsole
    Displays values in console for easy copying

.EXAMPLE
    .\Get_B64_and_Hash.ps1 -CopyToClipboard
    Copies the MD5 hash to clipboard

.NOTES
    Version: 2.0.0
    Author: Zach Frazier (zach.frazier@n-able.com)

    Output Files:
    - installAgent.b64  - Base64 encoded script (for $AgentDeployScript64 variable)
    - installAgent.hash - MD5 hash (for $md5Hash variable)
#>

[CmdletBinding()]
param (
    [Parameter(Mandatory=$false, HelpMessage="Path to installAgent.ps1 script")]
    [string]$ScriptPath,

    [Parameter(Mandatory=$false)]
    [switch]$OutputToConsole,

    [Parameter(Mandatory=$false)]
    [switch]$CopyToClipboard
)

# Script version
$ScriptVersion = "2.0.0"

Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host "  Base64 & Hash Generator v$ScriptVersion" -ForegroundColor Cyan
Write-Host "========================================`n" -ForegroundColor Cyan

# Auto-detect script path if not provided
if ([string]::IsNullOrWhiteSpace($ScriptPath)) {
    $scriptDir = $PSScriptRoot
    $ScriptPath = Join-Path -Path $scriptDir -ChildPath "installAgent.ps1"
    Write-Host "[INFO] Auto-detected script path: $ScriptPath" -ForegroundColor Yellow
}

# Validate script path exists
if (-not (Test-Path $ScriptPath)) {
    Write-Host "[ERROR] Script not found at: $ScriptPath" -ForegroundColor Red
    Write-Host "[ERROR] Please specify a valid path using -ScriptPath parameter" -ForegroundColor Red
    Exit 1
}

# Validate it's a PowerShell script
if (-not $ScriptPath.EndsWith('.ps1')) {
    Write-Host "[WARNING] File does not have .ps1 extension" -ForegroundColor Yellow
    $continue = Read-Host "Continue anyway? (Y/N)"
    if ($continue -ne 'Y') {
        Write-Host "[INFO] Operation cancelled" -ForegroundColor Yellow
        Exit 0
    }
}

# Get file info
$scriptFile = Get-Item $ScriptPath
$scriptDir = $scriptFile.Directory.FullName
$scriptSize = [math]::Round($scriptFile.Length / 1KB, 2)

Write-Host "[INFO] Processing: $($scriptFile.Name)" -ForegroundColor Green
Write-Host "[INFO] File size: $scriptSize KB" -ForegroundColor Green
Write-Host "[INFO] Last modified: $($scriptFile.LastWriteTime)" -ForegroundColor Green

# Define output paths
$outputBase64Path = Join-Path -Path $scriptDir -ChildPath "installAgent.b64"
$outputHashPath = Join-Path -Path $scriptDir -ChildPath "installAgent.hash"

Write-Host "`n[STEP 1/3] Generating Base64 encoding..." -ForegroundColor Cyan

try {
    # Generate Base64
    $base64Script = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($ScriptPath))
    $base64Length = $base64Script.Length

    Write-Host "[SUCCESS] Base64 generated ($base64Length characters)" -ForegroundColor Green

    # Save Base64 to file
    $base64Script | Set-Content -Path $outputBase64Path -NoNewline
    Write-Host "[SUCCESS] Saved to: installAgent.b64" -ForegroundColor Green
}
catch {
    Write-Host "[ERROR] Failed to generate Base64: $($_.Exception.Message)" -ForegroundColor Red
    Exit 1
}

Write-Host "`n[STEP 2/3] Generating MD5 hash..." -ForegroundColor Cyan

try {
    # Generate MD5 hash
    $hash = (Get-FileHash -Path $ScriptPath -Algorithm MD5).Hash

    Write-Host "[SUCCESS] MD5 hash generated: $hash" -ForegroundColor Green

    # Save hash to file
    $hash | Set-Content -Path $outputHashPath -NoNewline
    Write-Host "[SUCCESS] Saved to: installAgent.hash" -ForegroundColor Green
}
catch {
    Write-Host "[ERROR] Failed to generate MD5 hash: $($_.Exception.Message)" -ForegroundColor Red
    Exit 1
}

Write-Host "`n[STEP 3/3] Verification..." -ForegroundColor Cyan

# Verify output files exist
$base64Exists = Test-Path $outputBase64Path
$hashExists = Test-Path $outputHashPath

if ($base64Exists -and $hashExists) {
    Write-Host "[SUCCESS] All files generated successfully!" -ForegroundColor Green
}
else {
    Write-Host "[WARNING] Some output files may be missing" -ForegroundColor Yellow
    if (-not $base64Exists) {
        Write-Host "[WARNING] Missing: installAgent.b64" -ForegroundColor Yellow
    }
    if (-not $hashExists) {
        Write-Host "[WARNING] Missing: installAgent.hash" -ForegroundColor Yellow
    }
}

# Display summary
Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host "  Generation Summary" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "Source Script:     $($scriptFile.Name)" -ForegroundColor White
Write-Host "Source Size:       $scriptSize KB" -ForegroundColor White
Write-Host "Base64 Length:     $base64Length characters" -ForegroundColor White
Write-Host "MD5 Hash:          $hash" -ForegroundColor White
Write-Host "Output Directory:  $scriptDir" -ForegroundColor White
Write-Host "----------------------------------------" -ForegroundColor Cyan

# Output to console if requested
if ($OutputToConsole) {
    Write-Host "`n[CONSOLE OUTPUT - Ready to Copy]" -ForegroundColor Yellow
    Write-Host "`nMD5 Hash (for `$md5Hash variable):" -ForegroundColor Yellow
    Write-Host $hash -ForegroundColor White

    Write-Host "`nBase64 (for `$AgentDeployScript64 variable):" -ForegroundColor Yellow
    Write-Host "First 100 characters: $($base64Script.Substring(0, [Math]::Min(100, $base64Script.Length)))..." -ForegroundColor White
    Write-Host "`nFull Base64 content saved to: installAgent.b64" -ForegroundColor Yellow
    Write-Host "(Open the file to copy the complete Base64 string)" -ForegroundColor Yellow
}

# Copy hash to clipboard if requested (Windows only)
if ($CopyToClipboard) {
    try {
        if ($PSVersionTable.PSVersion.Major -ge 5 -and $IsWindows -ne $false) {
            $hash | Set-Clipboard
            Write-Host "`n[SUCCESS] MD5 hash copied to clipboard!" -ForegroundColor Green
        }
        else {
            Write-Host "`n[WARNING] Clipboard feature requires Windows PowerShell 5.0+" -ForegroundColor Yellow
        }
    }
    catch {
        Write-Host "`n[WARNING] Could not copy to clipboard: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

# Next steps guidance
Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host "  Next Steps" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "1. Open NC_ScheduledTask_Deploy.ps1" -ForegroundColor White
Write-Host "2. Update `$md5Hash variable with:" -ForegroundColor White
Write-Host "   $hash" -ForegroundColor Yellow
Write-Host "3. Update `$AgentDeployScript64 with content from:" -ForegroundColor White
Write-Host "   installAgent.b64" -ForegroundColor Yellow
Write-Host "4. Save and deploy the updated script" -ForegroundColor White
Write-Host "========================================`n" -ForegroundColor Cyan

# Offer to open files
if ($PSVersionTable.PSVersion.Major -ge 5) {
    $openFiles = Read-Host "Open output folder? (Y/N)"
    if ($openFiles -eq 'Y') {
        try {
            Invoke-Item $scriptDir
            Write-Host "[INFO] Output folder opened" -ForegroundColor Green
        }
        catch {
            Write-Host "[WARNING] Could not open folder: $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }
}

Write-Host "[COMPLETE] Script execution finished successfully`n" -ForegroundColor Green
Exit 0
