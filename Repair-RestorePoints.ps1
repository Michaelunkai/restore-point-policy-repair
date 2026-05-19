<#
.SYNOPSIS
  Repairs Windows System Restore/System Protection policy so restore points are not greyed out.

.DESCRIPTION
  This single script removes the local policy values that grey out System Restore/System Protection,
  enables protection for C:, configures shadow storage, starts required services, and can create/delete
  restore points on demand.

.USAGE
  Admin PowerShell:
    powershell -ExecutionPolicy Bypass -File F:\Downloads\respo\Repair-RestorePoints.ps1
    powershell -ExecutionPolicy Bypass -File F:\Downloads\respo\Repair-RestorePoints.ps1 -Create "Before install"
    powershell -ExecutionPolicy Bypass -File F:\Downloads\respo\Repair-RestorePoints.ps1 -List
    powershell -ExecutionPolicy Bypass -File F:\Downloads\respo\Repair-RestorePoints.ps1 -DeleteSequence 123
    powershell -ExecutionPolicy Bypass -File F:\Downloads\respo\Repair-RestorePoints.ps1 -SelfTest
#>
[CmdletBinding(DefaultParameterSetName='Repair')]
param(
  [Parameter(ParameterSetName='Repair')]
  [switch]$Repair,

  [Parameter(ParameterSetName='SelfTest')]
  [switch]$SelfTest,

  [Parameter(ParameterSetName='Create')]
  [string]$Create,

  [Parameter(ParameterSetName='Delete')]
  [int]$DeleteSequence,

  [Parameter(ParameterSetName='List')]
  [switch]$List,

  [string]$Drive = 'C:\',
  [string]$MaxShadowStorage = '10%',
  [switch]$NoPause
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$Script:Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$Script:LogDir = Join-Path $Script:Root 'RestorePointRepairLogs'
New-Item -ItemType Directory -Force -Path $Script:LogDir | Out-Null
$Script:Stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$Script:LogPath = Join-Path $Script:LogDir "restore_point_repair_$Script:Stamp.log"
$Script:ReportPath = Join-Path $Script:LogDir "restore_point_repair_$Script:Stamp.json"

function Write-Step {
  param([string]$Message)
  $line = '[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'), $Message
  Write-Host $line
  Add-Content -LiteralPath $Script:LogPath -Value $line
}

function Assert-Admin {
  $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
  if(-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this script from an Administrator PowerShell window.'
  }
}

function Backup-RegistryKey {
  param([string]$RegExePath, [string]$Name)
  $safe = $RegExePath -replace '[\\/:*?"<>| ]','_'
  $dest = Join-Path $Script:LogDir "backup_${safe}_$Script:Stamp.reg"
  & reg.exe export $RegExePath $dest /y | Out-Null
  Write-Step "Backed up $RegExePath to $dest"
}

function Remove-SystemRestoreDisablePolicies {
  Write-Step 'Removing System Restore disable/configuration policy values.'
  $policyKeys = @(
    @{ Ps='HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\SystemRestore'; Reg='HKLM\SOFTWARE\Policies\Microsoft\Windows NT\SystemRestore' },
    @{ Ps='HKCU:\SOFTWARE\Policies\Microsoft\Windows NT\SystemRestore'; Reg='HKCU\SOFTWARE\Policies\Microsoft\Windows NT\SystemRestore' },
    @{ Ps='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'; Reg='HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' }
  )
  foreach($k in $policyKeys) {
    if(Test-Path $k.Ps) {
      Backup-RegistryKey -RegExePath $k.Reg -Name 'SystemRestore'
      foreach($value in @('DisableSR','DisableConfig','DisableSystemRestore')) {
        try {
          Remove-ItemProperty -Path $k.Ps -Name $value -ErrorAction Stop
          Write-Step "Removed $($k.Ps)\$value"
        } catch [System.Management.Automation.PSArgumentException] {
          Write-Step "Not present: $($k.Ps)\$value"
        } catch {
          if($_.Exception.Message -match 'Cannot find path|does not exist|Cannot find property') { Write-Step "Not present: $($k.Ps)\$value" } else { throw }
        }
      }
    } else {
      Write-Step "Policy key missing, OK: $($k.Ps)"
    }
  }
  $srKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
  if(-not (Test-Path $srKey)) { New-Item -Path $srKey -Force | Out-Null }
  New-ItemProperty -Path $srKey -Name 'SystemRestorePointCreationFrequency' -PropertyType DWord -Value 0 -Force | Out-Null
  New-ItemProperty -Path $srKey -Name 'RPSessionInterval' -PropertyType DWord -Value 0 -Force | Out-Null
  Write-Step 'Set restore point creation throttles to 0 for on-demand creation.'
}

function Ensure-Services {
  Write-Step 'Checking Volume Shadow Copy services.'
  foreach($svcName in @('VSS','swprv')) {
    $svc = Get-Service -Name $svcName -ErrorAction SilentlyContinue
    if($null -eq $svc) { Write-Step "Service not found: $svcName"; continue }
    try { Set-Service -Name $svcName -StartupType Manual -ErrorAction Stop } catch { Write-Step "Could not set startup type for ${svcName}: $($_.Exception.Message)" }
    if($svc.Status -ne 'Running') {
      try { Start-Service -Name $svcName -ErrorAction Stop; Write-Step "Started service $svcName" }
      catch { Write-Step "Service $svcName not started now; VSS can still start on demand. $($_.Exception.Message)" }
    } else { Write-Step "Service already running: $svcName" }
  }
}

function Enable-Protection {
  param([string]$TargetDrive)
  Write-Step "Enabling System Protection for $TargetDrive"
  try {
    Enable-ComputerRestore -Drive $TargetDrive -ErrorAction Stop
    Write-Step "Enable-ComputerRestore succeeded for $TargetDrive"
  } catch {
    Write-Step "Enable-ComputerRestore reported: $($_.Exception.Message)"
    $wmi = Get-CimClass -Namespace root/default -ClassName SystemRestore -ErrorAction SilentlyContinue
    if($null -ne $wmi) {
      Invoke-CimMethod -Namespace root/default -ClassName SystemRestore -MethodName Enable -Arguments @{ Drive=$TargetDrive } | Out-Null
      Write-Step "WMI SystemRestore.Enable invoked for $TargetDrive"
    } else { throw }
  }
  $driveLetter = $TargetDrive.TrimEnd('\')
  Write-Step "Configuring shadow storage: For=$driveLetter On=$driveLetter MaxSize=$MaxShadowStorage"
  & vssadmin.exe Resize ShadowStorage /For=$driveLetter /On=$driveLetter /MaxSize=$MaxShadowStorage 2>&1 | ForEach-Object { Write-Step $_.ToString() }
}

function Get-RestorePointList {
  $points = @()
  try { $points = @(Get-ComputerRestorePoint -ErrorAction Stop) } catch { Write-Step "Get-ComputerRestorePoint failed: $($_.Exception.Message)" }
  return $points
}

function New-HermesRestorePoint {
  param([string]$Description)
  if([string]::IsNullOrWhiteSpace($Description)) { $Description = 'Hermes manual restore point' }
  Write-Step "Creating restore point: $Description"
  try {
    Checkpoint-Computer -Description $Description -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
  } catch {
    Write-Step "Checkpoint-Computer failed, trying WMI CreateRestorePoint: $($_.Exception.Message)"
    Invoke-CimMethod -Namespace root/default -ClassName SystemRestore -MethodName CreateRestorePoint -Arguments @{ Description=$Description; RestorePointType=12; EventType=100 } | Out-Null
  }
  Start-Sleep -Seconds 3
  $latest = Get-RestorePointList | Sort-Object SequenceNumber -Descending | Select-Object -First 1
  if($null -eq $latest -or $latest.Description -ne $Description) {
    Write-Step 'Latest restore point after create:'
    Get-RestorePointList | Sort-Object SequenceNumber -Descending | Select-Object -First 5 | ForEach-Object { Write-Step ("  #{0} {1} {2}" -f $_.SequenceNumber,$_.CreationTime,$_.Description) }
  } else {
    Write-Step ("Created restore point #{0}: {1}" -f $latest.SequenceNumber,$latest.Description)
  }
  return $latest
}

function Ensure-SrClientRemoveType {
  if(-not ('Hermes.SrClient' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace Hermes {
  public static class SrClient {
    [DllImport("SrClient.dll", SetLastError=true)]
    public static extern int SRRemoveRestorePoint(int dwRPNum);
  }
}
'@
  }
}

function Remove-HermesRestorePoint {
  param([int]$SequenceNumber)
  Ensure-SrClientRemoveType
  Write-Step "Deleting restore point sequence #$SequenceNumber through SrClient.dll"
  $rc = [Hermes.SrClient]::SRRemoveRestorePoint($SequenceNumber)
  if($rc -ne 0) { throw "SRRemoveRestorePoint($SequenceNumber) failed with code $rc" }
  Write-Step "Deleted restore point sequence #$SequenceNumber"
}

function Test-RestorePointPolicyState {
  $failures = New-Object System.Collections.Generic.List[string]
  $checks = @(
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\SystemRestore',
    'HKCU:\SOFTWARE\Policies\Microsoft\Windows NT\SystemRestore',
    'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
  )
  foreach($k in $checks) {
    if(Test-Path $k) {
      $props = Get-ItemProperty -Path $k
      $propNames = @($props.PSObject.Properties | ForEach-Object { $_.Name })
      foreach($value in @('DisableSR','DisableConfig','DisableSystemRestore')) {
        if($propNames -contains $value) {
          $v = (Get-ItemProperty -Path $k -Name $value).$value
          if([int]$v -ne 0) { $failures.Add("$k\$value=$v") }
        }
      }
    }
  }
  return $failures
}

function Write-Report {
  param([string]$Status, [string[]]$Failures)
  $points = @(Get-RestorePointList | Sort-Object SequenceNumber -Descending | Select-Object -First 10 | ForEach-Object {
    [pscustomobject]@{ SequenceNumber=$_.SequenceNumber; Description=$_.Description; CreationTime=$_.CreationTime }
  })
  $svc = @(Get-Service VSS,swprv -ErrorAction SilentlyContinue | Select-Object Name,Status,StartType)
  $report = [pscustomobject]@{
    Status=$Status
    Failures=$Failures
    Drive=$Drive
    LogPath=$Script:LogPath
    RestorePoints=$points
    Services=$svc
    Time=(Get-Date).ToString('o')
  }
  $report | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $Script:ReportPath -Encoding UTF8
  Write-Step "Report: $Script:ReportPath"
}

try {
  Assert-Admin
  if($List) {
    Write-Step 'Listing restore points.'
    $pts = @(Get-RestorePointList | Sort-Object SequenceNumber -Descending)
    if($pts.Count -eq 0) { Write-Step 'No restore points found.' }
    foreach($p in $pts) { Write-Step ("#{0} {1} {2}" -f $p.SequenceNumber,$p.CreationTime,$p.Description) }
    Write-Report -Status 'LISTED' -Failures @()
    exit 0
  }
  if($DeleteSequence -gt 0) {
    Remove-HermesRestorePoint -SequenceNumber $DeleteSequence
    Write-Report -Status 'DELETE_OK' -Failures @()
    exit 0
  }
  if($PSCmdlet.ParameterSetName -eq 'Create') {
    Remove-SystemRestoreDisablePolicies
    Ensure-Services
    Enable-Protection -TargetDrive $Drive
    $rp = New-HermesRestorePoint -Description $Create
    if($null -eq $rp) { throw 'Restore point creation did not return a restore point.' }
    Write-Report -Status 'CREATE_OK' -Failures @()
    exit 0
  }

  Write-Step 'Starting System Restore/System Protection repair.'
  Remove-SystemRestoreDisablePolicies
  Ensure-Services
  Enable-Protection -TargetDrive $Drive
  $policyFailures = @(Test-RestorePointPolicyState)
  if($policyFailures.Count -gt 0) { throw ('Policy still disables System Restore: ' + ($policyFailures -join '; ')) }

  if($SelfTest) {
    $description = 'Hermes restore-point self-test ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    $before = @(Get-RestorePointList | Sort-Object SequenceNumber -Descending)
    $rp = New-HermesRestorePoint -Description $description
    if($null -eq $rp) { throw 'Self-test create failed: no restore point returned.' }
    Remove-HermesRestorePoint -SequenceNumber ([int]$rp.SequenceNumber)
    Start-Sleep -Seconds 2
    $after = @(Get-RestorePointList | Sort-Object SequenceNumber -Descending)
    $stillThere = @($after | Where-Object { $_.SequenceNumber -eq $rp.SequenceNumber })
    if($stillThere.Count -gt 0) { throw "Self-test delete failed: restore point #$($rp.SequenceNumber) still exists." }
    Write-Step ("Self-test create/delete passed with temporary restore point #{0}." -f $rp.SequenceNumber)
    Write-Report -Status 'SELFTEST_OK' -Failures @()
  } else {
    Write-Step 'Repair completed. Run with -SelfTest to verify create/delete, or -Create/-DeleteSequence for manual use.'
    Write-Report -Status 'REPAIR_OK' -Failures @()
  }
  exit 0
} catch {
  Write-Step ('ERROR: ' + $_.Exception.Message)
  Write-Report -Status 'FAILED' -Failures @($_.Exception.Message)
  exit 1
} finally {
  if(-not $NoPause -and $Host.Name -like '*ConsoleHost*' -and [Environment]::UserInteractive) {
    Write-Host ''
  }
}
