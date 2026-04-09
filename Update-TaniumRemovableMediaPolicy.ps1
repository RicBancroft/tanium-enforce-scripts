<#
.SYNOPSIS
    Adds a USB mass storage device entry ("Cruzer") to Tanium Enforce Policy ID 5.

.PARAMETER TaniumHost
    Your Tanium Cloud FQDN, e.g. "yourinstance.cloud.tanium.com"

.PARAMETER ApiToken
    API token generated from Tanium Console > Administration > API Tokens

.EXAMPLE
    .\Update-TaniumRemovableMediaPolicy.ps1 -TaniumHost "corp.cloud.tanium.com" -ApiToken "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"
#>

param(
    [Parameter(Mandatory=$true)]
    [string]$TaniumHost,

    [Parameter(Mandatory=$true)]
    [string]$ApiToken,

    [int]$PolicyId = 5,

    # Set to $true on first run to inspect the raw policy JSON before patching
    [switch]$DiagnosticOnly
)

$ErrorActionPreference = "Stop"

$BaseUrl  = "https://$TaniumHost"
$Headers  = @{
    "session"      = $ApiToken
    "Content-Type" = "application/json"
    "Accept"       = "application/json"
}

# ---------------------------------------------------------------------------
# Step 1 — Retrieve the current policy
# ---------------------------------------------------------------------------
$PolicyUrl = "$BaseUrl/plugin/products/enforce/api/v1/windows-enforcement-policies/$PolicyId"

Write-Host "[*] GET $PolicyUrl"

try {
    $Response = Invoke-RestMethod -Uri $PolicyUrl `
                                  -Method GET `
                                  -Headers $Headers `
                                  -UseBasicParsing
}
catch {
    $StatusCode = $_.Exception.Response.StatusCode.value__
    Write-Error "Failed to GET policy $PolicyId (HTTP $StatusCode): $_"
    exit 1
}

# ---------------------------------------------------------------------------
# Step 2 — (Optional) Print raw policy JSON so you can verify property paths
# ---------------------------------------------------------------------------
if ($DiagnosticOnly) {
    Write-Host "`n[*] Raw policy JSON (DiagnosticOnly mode):"
    $Response | ConvertTo-Json -Depth 20
    Write-Host "`nRe-run without -DiagnosticOnly once you've confirmed the property path."
    exit 0
}

# ---------------------------------------------------------------------------
# Step 3 — Build the new device entry
#
#   Adjust property names below to match what you saw in diagnostic output.
#   Common Enforce structures:
#     $Response.config.deviceControl.removableMedia.allowedDevices
#     $Response.settings.removableStorage.exemptions
#     $Response.policy.removableMedia.devices
# ---------------------------------------------------------------------------
$NewDevice = [PSCustomObject]@{
    friendlyName          = "Cruzer"
    friendlyNameMatchType = "Contains"   # "Exact" | "Contains" | "StartsWith"
    enabled               = $true
    access                = "ReadWrite"  # "ReadOnly" | "ReadWrite" | "None"
}

# Locate the devices array — try common paths, fall back with a clear error
$DeviceList = $null

if ($null -ne $Response.config.deviceControl.removableMedia.allowedDevices) {
    $DeviceList = $Response.config.deviceControl.removableMedia.allowedDevices
    $DevicePath = "config.deviceControl.removableMedia.allowedDevices"
}
elseif ($null -ne $Response.settings.removableStorage.exemptions) {
    $DeviceList = $Response.settings.removableStorage.exemptions
    $DevicePath = "settings.removableStorage.exemptions"
}
elseif ($null -ne $Response.policy.removableMedia.devices) {
    $DeviceList = $Response.policy.removableMedia.devices
    $DevicePath = "policy.removableMedia.devices"
}
else {
    Write-Warning "Could not auto-detect the device list path."
    Write-Warning "Run with -DiagnosticOnly to inspect the raw JSON, then update the script."
    exit 1
}

Write-Host "[*] Using device list path: $DevicePath (current count: $($DeviceList.Count))"

# Guard: skip if "Cruzer" already exists
$AlreadyPresent = $DeviceList | Where-Object { $_.friendlyName -ieq "Cruzer" }
if ($AlreadyPresent) {
    Write-Host "[!] A device with friendlyName 'Cruzer' already exists in policy $PolicyId. No changes made."
    exit 0
}

# Append the new device
$UpdatedList = @($DeviceList) + $NewDevice

# Write the updated list back into the response object at the detected path
switch ($DevicePath) {
    "config.deviceControl.removableMedia.allowedDevices" {
        $Response.config.deviceControl.removableMedia.allowedDevices = $UpdatedList
    }
    "settings.removableStorage.exemptions" {
        $Response.settings.removableStorage.exemptions = $UpdatedList
    }
    "policy.removableMedia.devices" {
        $Response.policy.removableMedia.devices = $UpdatedList
    }
}

# ---------------------------------------------------------------------------
# Step 4 — PATCH (or PUT) the updated policy back
# ---------------------------------------------------------------------------
$Body = $Response | ConvertTo-Json -Depth 20

Write-Host "[*] PATCH $PolicyUrl"

try {
    $Result = Invoke-RestMethod -Uri $PolicyUrl `
                                -Method PATCH `
                                -Headers $Headers `
                                -Body $Body `
                                -UseBasicParsing

    Write-Host "[+] Policy $PolicyId updated successfully."
    Write-Host "[+] 'Cruzer' USB mass storage device added to $DevicePath."
    $Result | ConvertTo-Json -Depth 10
}
catch {
    $StatusCode = $_.Exception.Response.StatusCode.value__
    # Some Enforce versions require PUT instead of PATCH
    if ($StatusCode -eq 405) {
        Write-Warning "PATCH returned 405. Retrying with PUT..."
        $Result = Invoke-RestMethod -Uri $PolicyUrl `
                                    -Method PUT `
                                    -Headers $Headers `
                                    -Body $Body `
                                    -UseBasicParsing
        Write-Host "[+] Policy $PolicyId updated (via PUT)."
        $Result | ConvertTo-Json -Depth 10
    }
    else {
        Write-Error "Failed to update policy $PolicyId (HTTP $StatusCode): $_"
        exit 1
    }
}
