<#!
Bulk updates N-central device custom properties from a CSV using the REST API.
#>

[CmdletBinding()]
param(
	[Parameter(Mandatory = $true)]
	[ValidateNotNullOrEmpty()]
	[string]$BaseUrl,

	[Parameter(Mandatory = $true)]
	[ValidateNotNullOrEmpty()]
	[Alias('ApiToken')]
	[string]$Jwt,

	[Parameter(Mandatory = $true)]
	[ValidateNotNullOrEmpty()]
	[string]$CsvPath,

	[ValidateNotNullOrEmpty()]
	[string]$AccessTokenExpiryOverride,

	[ValidateNotNullOrEmpty()]
	[string]$RefreshTokenExpiryOverride,

	[ValidateRange(1, 10)]
	[int]$MaxRetries = 4,

	[ValidateRange(1, 120)]
	[int]$InitialDelaySeconds = 2,

	[switch]$DryRun,

	[switch]$SkipCertificateCheck
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not (Test-Path -Path $CsvPath -PathType Leaf)) {
	throw "CSV file not found at path '$CsvPath'."
}

$csvRows = Import-Csv -Path $CsvPath
if (-not $csvRows) {
	Write-Warning "CSV '$CsvPath' does not contain any data rows."
	return
}

$sanitizedBaseUrl = $BaseUrl.TrimEnd('/')

if ($SkipCertificateCheck -and -not (Get-Command Invoke-RestMethod -ParameterName SkipCertificateCheck -ErrorAction SilentlyContinue)) {
	Add-Type @"
using System.Net;
using System.Security.Cryptography.X509Certificates;
public class TrustAllCertsPolicy : ICertificatePolicy
{
	public bool CheckValidationResult(ServicePoint srvPoint, X509Certificate certificate, WebRequest request, int certificateProblem)
	{
		return true;
	}
}
"@ -ErrorAction SilentlyContinue

	[System.Net.ServicePointManager]::CertificatePolicy = New-Object TrustAllCertsPolicy
}

$script:AccessToken = $null
$script:AccessTokenExpiryUtc = $null
$script:RefreshToken = $null
$script:RefreshTokenExpiryUtc = $null

function ConvertTo-DateTimeUtc {
	param(
		[Parameter(Mandatory = $false)]
		$Value
	)

	if (-not $Value) {
		return $null
	}

	if ($Value -is [int] -or $Value -is [long] -or $Value -is [double]) {
		$epochValue = [double]$Value
		if ($epochValue -gt 1e12) {
			$epochValue /= 1000
		}

		$epochValue = [Math]::Floor($epochValue)
		try {
			return [DateTimeOffset]::FromUnixTimeSeconds($epochValue).UtcDateTime
		}
		catch {
			return $null
		}
	}

	if ($Value -is [datetime]) {
		return $Value.ToUniversalTime()
	}

	if ($Value -is [datetimeoffset]) {
		return $Value.UtcDateTime
	}

	$parsed = [datetime]::MinValue
	if ([datetime]::TryParse($Value, [ref]$parsed)) {
		return $parsed.ToUniversalTime()
	}

	try {
		return ([datetimeoffset]::Parse($Value)).UtcDateTime
	}
	catch {
		return $null
	}
}

function Get-TokenData {
	param(
		[Parameter(Mandatory = $true)]
		$TokenNode
	)

	if ($null -eq $TokenNode) {
		return $null
	}

	$tokenValue = $null
	$expiryValue = $null
	$candidateProperties = @('expiry', 'expires', 'expiresAt', 'expiration', 'expirationUtc', 'exp', 'expiresUtc', 'expiresOn')

	if ($TokenNode -is [string]) {
		$tokenValue = $TokenNode
	}
	elseif ($TokenNode -is [System.Collections.IDictionary]) {
		if ($TokenNode.Contains('token')) {
			$tokenValue = $TokenNode['token']
		}
		elseif ($TokenNode.Contains('value')) {
			$tokenValue = $TokenNode['value']
		}
		elseif ($TokenNode.Contains('accessToken')) {
			$tokenValue = $TokenNode['accessToken']
		}
		elseif ($TokenNode.Contains('refreshToken')) {
			$tokenValue = $TokenNode['refreshToken']
		}
		else {
			$tokenValue = $TokenNode.Values | Select-Object -First 1
		}

		foreach ($candidate in $candidateProperties) {
			if ($TokenNode.Contains($candidate)) {
				$expiryValue = $TokenNode[$candidate]
				break
			}
		}
	}
	else {
		$properties = $TokenNode.PSObject.Properties
		if ($properties['token']) {
			$tokenValue = $properties['token'].Value
		}
		elseif ($properties['value']) {
			$tokenValue = $properties['value'].Value
		}
		elseif ($properties['accessToken']) {
			$tokenValue = $properties['accessToken'].Value
		}
		elseif ($properties['refreshToken']) {
			$tokenValue = $properties['refreshToken'].Value
		}
		else {
			$tokenValue = $TokenNode.ToString()
		}

		foreach ($candidate in $candidateProperties) {
			if ($properties[$candidate]) {
				$expiryValue = $properties[$candidate].Value
				break
			}
		}
	}

	if (-not $tokenValue) {
		return $null
	}

	return [pscustomobject]@{
		Token    = [string]$tokenValue
		ExpiryRaw = $expiryValue
	}
}

function Resolve-TokenNode {
	param(
		[Parameter(Mandatory = $true)]
		$Tokens,

		[Parameter(Mandatory = $true)]
		[string[]]$CandidateNames
	)

	if ($null -eq $Tokens) {
		return $null
	}

	foreach ($name in $CandidateNames) {
		if ($Tokens -is [System.Collections.IDictionary] -and $Tokens.Contains($name)) {
			return $Tokens[$name]
		}

		if ($Tokens.PSObject -and $Tokens.PSObject.Properties[$name]) {
			return $Tokens.$name
		}
	}

	return $null
}

function Invoke-NCRequest {
	param(
		[Parameter(Mandatory = $true)]
		[string]$Uri,

		[Parameter(Mandatory = $true)]
		[ValidateSet('Get', 'Post', 'Put', 'Delete', 'Patch')]
		[string]$Method,

		[hashtable]$Headers,

		$Body,

		[string]$ContentType
	)

	$invokeParams = @{
		Uri    = $Uri
		Method = $Method
	}

	if ($Headers) {
		$invokeParams.Headers = $Headers
	}

	if ($PSBoundParameters.ContainsKey('Body')) {
		$invokeParams.Body = $Body
	}

	if ($ContentType) {
		$invokeParams.ContentType = $ContentType
	}

	if ($SkipCertificateCheck -and (Get-Command Invoke-RestMethod -ParameterName SkipCertificateCheck -ErrorAction SilentlyContinue)) {
		$invokeParams.SkipCertificateCheck = $true
	}

	Invoke-RestMethod @invokeParams
}

function Update-AuthState {
	param(
		[Parameter(Mandatory = $true)]
		$Tokens
	)

	if (-not $Tokens) {
		throw 'Authentication response did not include a tokens object.'
	}

	$accessNode = Resolve-TokenNode -Tokens $Tokens -CandidateNames @('access', 'accessToken', 'access_token')
	$refreshNode = Resolve-TokenNode -Tokens $Tokens -CandidateNames @('refresh', 'refreshToken', 'refresh_token')

	$accessData = Get-TokenData -TokenNode $accessNode
	if (-not $accessData) {
		throw 'Authentication response did not include an access token.'
	}

	$refreshData = Get-TokenData -TokenNode $refreshNode
	if (-not $refreshData) {
		throw 'Authentication response did not include a refresh token.'
	}

	$script:AccessToken = $accessData.Token
	$script:AccessTokenExpiryUtc = ConvertTo-DateTimeUtc $accessData.ExpiryRaw
	$script:RefreshToken = $refreshData.Token
	$script:RefreshTokenExpiryUtc = ConvertTo-DateTimeUtc $refreshData.ExpiryRaw
}

function Request-Authorization {
	$headers = @{
		Accept        = '*/*'
		Authorization = "Bearer $Jwt"
	}

	if ($AccessTokenExpiryOverride) {
		$headers['X-ACCESS-EXPIRY-OVERRIDE'] = $AccessTokenExpiryOverride
	}

	if ($RefreshTokenExpiryOverride) {
		$headers['X-REFRESH-EXPIRY-OVERRIDE'] = $RefreshTokenExpiryOverride
	}

	$response = Invoke-NCRequest -Uri "$sanitizedBaseUrl/api/auth/authenticate" -Method Post -Headers $headers -Body ''

	if (-not $response.tokens) {
		throw 'Authentication response did not contain a tokens object.'
	}

	Update-AuthState -Tokens $response.tokens
}

function Refresh-Authorization {
	if (-not $script:RefreshToken) {
		Request-Authorization
		return
	}

	$nowUtc = (Get-Date).ToUniversalTime()
	if ($script:RefreshTokenExpiryUtc -and $nowUtc -ge $script:RefreshTokenExpiryUtc.AddSeconds(-30)) {
		Request-Authorization
		return
	}

	$headers = @{
		Accept        = '*/*'
		Authorization = "Bearer $script:RefreshToken"
		'Content-Type' = 'text/plain'
	}

	$response = Invoke-NCRequest -Uri "$sanitizedBaseUrl/api/auth/refresh" -Method Post -Headers $headers -Body $script:RefreshToken

	if (-not $response.tokens) {
		throw 'Refresh response did not contain a tokens object.'
	}

	Update-AuthState -Tokens $response.tokens
}

function Ensure-AccessToken {
	$nowUtc = (Get-Date).ToUniversalTime()

	if (-not $script:AccessToken) {
		Request-Authorization
		return
	}

	if ($script:AccessTokenExpiryUtc -and $nowUtc -lt $script:AccessTokenExpiryUtc.AddSeconds(-60)) {
		return
	}

	if (-not $script:AccessTokenExpiryUtc) {
		return
	}

	try {
		Refresh-Authorization
	}
	catch {
		Request-Authorization
	}
}

function Resolve-IntValue {
    param(
        [Parameter(Mandatory = $true)]
        $Value,

        [Parameter(Mandatory = $true)]
        [string]$FieldName,

        [Parameter(Mandatory = $true)]
        [int]$RowNumber
    )

    $parsed = 0
    if (-not [int]::TryParse("$Value", [ref]$parsed)) {
		throw "Row ${RowNumber}: Column '$FieldName' with value '$Value' is not a valid integer."
    }

    return $parsed
}

function Get-StatusCode {
	param(
		[Parameter(Mandatory = $true)]
		[System.Management.Automation.ErrorRecord]$ErrorRecord
	)

	$exception = $ErrorRecord.Exception
	if ($exception -is [System.Net.Http.HttpRequestException] -and $exception.StatusCode) {
		return [int][System.Net.HttpStatusCode]$exception.StatusCode
	}

	if ($exception.PSObject.Properties['Response']) {
		$response = $exception.Response
		if ($response -and $response.PSObject.Properties['StatusCode']) {
			return [int]$response.StatusCode
		}
	}

	return $null
}

function Get-ErrorMessage {
	param(
		[Parameter(Mandatory = $true)]
		[System.Management.Automation.ErrorRecord]$ErrorRecord
	)

	if ($ErrorRecord.ErrorDetails -and $ErrorRecord.ErrorDetails.Message) {
		return $ErrorRecord.ErrorDetails.Message
	}

	$exception = $ErrorRecord.Exception
	if ($exception.PSObject.Properties['Response']) {
		$response = $exception.Response
		if ($null -ne $response) {
			try {
				$stream = $response.GetResponseStream()
				if ($stream) {
					$reader = New-Object System.IO.StreamReader($stream)
					$content = $reader.ReadToEnd()
					$reader.Dispose()
					if (-not [string]::IsNullOrWhiteSpace($content)) {
						try {
							$json = $content | ConvertFrom-Json -ErrorAction Stop
							if ($json.PSObject.Properties['message']) {
								return $json.message
							}
							return $content
						}
						catch {
							return $content
						}
					}
				}
			}
			catch {
				# Swallow secondary errors while extracting details.
			}
		}
	}

	return $exception.Message
}

function Invoke-WithRetry {
	param(
		[Parameter(Mandatory = $true)]
		[scriptblock]$Action,

		[Parameter(Mandatory = $true)]
		[int]$RowNumber
	)

	$attempt = 0
	$delay = $InitialDelaySeconds

	while ($true) {
		try {
			$attempt++
			return & $Action
		}
		catch {
			$statusCode = Get-StatusCode -ErrorRecord $_
			$shouldRetry = $statusCode -eq 429 -or ($statusCode -ge 500 -and $statusCode -lt 600)

			if (-not $shouldRetry -or $attempt -ge $MaxRetries) {
				$message = Get-ErrorMessage -ErrorRecord $_
				throw "Row ${RowNumber}: API call failed after $attempt attempt(s): $message"
			}

			Write-Warning ("Row {0}: Received HTTP {1}. Retrying in {2} second(s)..." -f $RowNumber, $statusCode, $delay)
			Start-Sleep -Seconds $delay
			$delay = [Math]::Min($delay * 2, 120)
		}
	}
}

function Invoke-AuthorizedRequest {
	param(
		[Parameter(Mandatory = $true)]
		[string]$Method,

		[Parameter(Mandatory = $true)]
		[string]$Uri,

		$Body,

		[string]$ContentType,

		[Parameter(Mandatory = $true)]
		[int]$RowNumber
	)

	$authAttempt = 0

	while ($authAttempt -lt 2) {
		$authAttempt++
		Ensure-AccessToken

		$headers = @{
			Authorization = "Bearer $script:AccessToken"
			Accept        = '*/*'
		}

		if ($ContentType) {
			$headers['Content-Type'] = $ContentType
		}

		try {
			Invoke-NCRequest -Uri $Uri -Method $Method -Headers $headers -Body $Body -ContentType $ContentType | Out-Null
			return
		}
		catch {
			$statusCode = Get-StatusCode -ErrorRecord $_
			if (($statusCode -eq 401 -or $statusCode -eq 403) -and $authAttempt -lt 2) {
				Write-Warning ("Row {0}: Access token rejected (HTTP {1}); refreshing credentials." -f $RowNumber, $statusCode)
				try {
					Refresh-Authorization
				}
				catch {
					Write-Warning ("Row {0}: Refresh failed, re-authenticating." -f $RowNumber)
					Request-Authorization
				}
				continue
			}

			throw
		}
	}

	throw "Row ${RowNumber}: Authorization failed after refresh attempt."
}

$results = [System.Collections.Generic.List[pscustomobject]]::new()
$totalRows = $csvRows.Count
$rowIndex = 0

foreach ($row in $csvRows) {
    $rowIndex++
    Write-Progress -Activity 'Updating N-central custom properties' -Status "Processing row $rowIndex of $totalRows" -PercentComplete (($rowIndex / $totalRows) * 100)

    $deviceId = Resolve-IntValue -Value $row.deviceId -FieldName 'deviceId' -RowNumber $rowIndex
    $propertyId = Resolve-IntValue -Value $row.propertyId -FieldName 'propertyId' -RowNumber $rowIndex
    $value = if ($null -ne $row.value) { [string]$row.value } else { '' }

    $uri = "{0}/api/devices/{1}/custom-properties/{2}" -f $sanitizedBaseUrl, $deviceId, $propertyId
    $body = @{ value = $value } | ConvertTo-Json -Depth 4

    if ($DryRun) {
        $results.Add([pscustomobject]@{
                Row        = $rowIndex
                DeviceId   = $deviceId
                PropertyId = $propertyId
                Value      = $value
                Status     = 'Skipped (DryRun)'
                Details    = 'No API call sent.'
            })
        continue
    }

    try {
        Invoke-WithRetry -RowNumber $rowIndex -Action {
            Invoke-AuthorizedRequest -Method 'Put' -Uri $uri -Body $body -ContentType 'application/json' -RowNumber $rowIndex
        }

        $results.Add([pscustomobject]@{
                Row        = $rowIndex
                DeviceId   = $deviceId
                PropertyId = $propertyId
                Value      = $value
                Status     = 'Success'
                Details    = 'Property updated.'
            })
    }
    catch {
        $errorRecord = $_
        $detailMessage = if ($errorRecord -is [System.Management.Automation.ErrorRecord]) {
            Get-ErrorMessage -ErrorRecord $errorRecord
        }
        else {
            $errorRecord.ToString()
        }

        $results.Add([pscustomobject]@{
                Row        = $rowIndex
                DeviceId   = $deviceId
                PropertyId = $propertyId
                Value      = $value
                Status     = 'Failed'
                Details    = $detailMessage
            })
    }
}

Write-Progress -Activity 'Updating N-central custom properties' -Completed

$results

Write-Host ''
Write-Host "Completed processing $totalRows row(s)." -ForegroundColor Cyan
Write-Host ("  Success: {0}" -f (($results | Where-Object Status -eq 'Success' | Measure-Object).Count))
Write-Host ("  Failed : {0}" -f (($results | Where-Object Status -eq 'Failed' | Measure-Object).Count))
if ($DryRun) {
	Write-Host ("  DryRun : {0}" -f (($results | Where-Object Status -eq 'Skipped (DryRun)' | Measure-Object).Count))
}
