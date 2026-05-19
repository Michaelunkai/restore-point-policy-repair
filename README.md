# Restore Point Policy Repair

A Windows PowerShell 5.1 utility that repairs the common policy state where **System Restore**, **Configure...**, and **Create...** are greyed out in the Windows **System Protection** dialog with messages such as:

- `System Restore is disabled by your system administrator.`
- `Configuration is disabled by your system administrator.`
- `Restore point creation is disabled by your system administrator.`

The script is designed for an administrator-owned Windows machine where local policy or registry values accidentally disabled System Restore/System Protection.

## What it fixes

`Repair-RestorePoints.ps1` removes or neutralizes the local policy values that disable System Restore:

- `HKLM\SOFTWARE\Policies\Microsoft\Windows NT\SystemRestore\DisableSR`
- `HKLM\SOFTWARE\Policies\Microsoft\Windows NT\SystemRestore\DisableConfig`
- matching current-user policy values when present
- legacy/current-version disable values when present

It then:

- enables System Protection for `C:\` by default
- configures Volume Shadow Copy storage for the target drive
- starts/verifies `VSS` and `swprv`
- sets restore-point creation throttles for on-demand creation
- can create restore points from the command line
- can list restore points
- can delete a restore point by sequence number through `SrClient.dll`
- can run a full `-SelfTest` that creates a temporary restore point and deletes the same point

## Requirements

- Windows 10 or Windows 11
- Windows PowerShell 5.1
- Administrator PowerShell window
- System Restore support available on the target Windows edition

## Quick start

Run from an **Administrator Windows PowerShell** window:

```powershell
powershell -ExecutionPolicy Bypass -File F:\study\Windows\System\Administration\Recovery\SystemRestore\RestorePointPolicyRepair\Repair-RestorePoints.ps1
```

Run the full create/delete verification:

```powershell
powershell -ExecutionPolicy Bypass -File F:\study\Windows\System\Administration\Recovery\SystemRestore\RestorePointPolicyRepair\Repair-RestorePoints.ps1 -SelfTest
```

Create a restore point:

```powershell
powershell -ExecutionPolicy Bypass -File F:\study\Windows\System\Administration\Recovery\SystemRestore\RestorePointPolicyRepair\Repair-RestorePoints.ps1 -Create "Before install"
```

List restore points:

```powershell
powershell -ExecutionPolicy Bypass -File F:\study\Windows\System\Administration\Recovery\SystemRestore\RestorePointPolicyRepair\Repair-RestorePoints.ps1 -List
```

Delete a restore point by sequence number:

```powershell
powershell -ExecutionPolicy Bypass -File F:\study\Windows\System\Administration\Recovery\SystemRestore\RestorePointPolicyRepair\Repair-RestorePoints.ps1 -DeleteSequence 123
```

## Parameters

- `-SelfTest` — repairs System Restore, creates a temporary restore point, deletes that exact restore point, and writes a JSON report.
- `-Create "description"` — repairs/enables protection and creates a restore point with the given description.
- `-List` — lists existing restore points.
- `-DeleteSequence <number>` — deletes one restore point by sequence number.
- `-Drive C:\` — target drive for System Protection. Default: `C:\`.
- `-MaxShadowStorage 10%` — maximum shadow storage size. Default: `10%`.
- `-NoPause` — suppresses the final console pause/newline behavior for automation.

## Logs and reports

Each run writes logs beside the script under:

```text
RestorePointRepairLogs\
```

The JSON report includes status, failures, service state, restore-point list, and log path.

## Verification history

This project was originally created to repair a machine where the live policy state contained:

```text
DisableSR=1
DisableConfig=1
```

The repair was verified by:

1. parsing the final script with Windows PowerShell 5.1
2. removing the disabling policies
3. enabling System Protection for `C:\`
4. resizing shadow storage to `10%`
5. creating a temporary restore point
6. deleting that exact restore point with `SrClient.dll`
7. confirming the System Protection dialog controls were enabled through UI Automation

## Safety notes

The script does **not** reboot the machine, format disks, reset Windows, delete user files, or disable security software.

It does intentionally remove System Restore disabling policy values and can intentionally delete a restore point only when you pass `-DeleteSequence` or run `-SelfTest` for the temporary self-test restore point.

Always review scripts before running them as Administrator.

## License

MIT License. See `LICENSE`.
