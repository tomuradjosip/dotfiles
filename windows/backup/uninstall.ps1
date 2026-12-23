#requires -Version 5.1
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\settings.ps1"
$task = Get-ScheduledTask -TaskName $taskName
if ($task.State -eq 'Running') { throw 'Wait for the current backup to finish.' }
$task | Unregister-ScheduledTask -Confirm:$false
'Removed the schedule. Local files, credentials and server snapshots were retained.'
