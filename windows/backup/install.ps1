#requires -Version 5.1
[CmdletBinding()]
param([switch]$InitializeRepository)

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Run this installer as the Windows backup user.' }
. "$PSScriptRoot\settings.ps1"
$null = Get-Command restic.exe, ssh.exe, Register-ScheduledTask
$null = New-Item -ItemType Directory -Path $state -Force
$passwordFile = Join-Path $state 'password.xml'

if (!(Test-Path -LiteralPath $passwordFile)) {
    $password = Read-Host 'Restic repository password (save a recovery copy separately)' -AsSecureString
    if (!$password.Length) { throw 'The repository password cannot be empty.' }
    $password | Export-Clixml -LiteralPath $passwordFile
}

# Check credentials and server access before replacing an installed task.
if ($InitializeRepository) { & "$PSScriptRoot\backup.ps1" -Mode Init }
& "$PSScriptRoot\backup.ps1" -Mode Snapshots
Copy-Item -LiteralPath "$PSScriptRoot\backup.ps1", "$PSScriptRoot\settings.ps1", $configPath -Destination $state -Force

$user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
$triggers = @(
    New-ScheduledTaskTrigger -AtLogOn -User $user
    New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Hours 1)
)
# Task Scheduler disallows starting on battery by default. Let a running backup finish.
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew `
    -DontStopIfGoingOnBatteries
$settings.DisallowStartIfOnBatteries = $true
$action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
    -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -File `"$state\backup.ps1`""
Register-ScheduledTask -TaskName $taskName -Principal $principal -Action $action `
    -Trigger $triggers -Settings $settings -Force
