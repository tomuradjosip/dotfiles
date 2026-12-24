# Windows backups with Restic

By default, Restic backs up **Documents, Desktop and Pictures** over SFTP.
The task checks at sign-in and hourly while signed in. It starts on AC power
once `IntervalHours` has elapsed since the last successful backup.

## 1. Install prerequisites

Enable Windows OpenSSH Client. In **Administrator PowerShell**, run

```powershell
winget install --exact --id restic.restic --scope Machine
Set-Service ssh-agent -StartupType Automatic
Start-Service ssh-agent
```

## 2. Configure each machine

Open **regular PowerShell** in this folder as the backup user. Copy the
[template](backup-config.template.psd1) once. Git ignores the local copy.

```powershell
if (!(Test-Path .\backup-config.psd1)) { Copy-Item .\backup-config.template.psd1 .\backup-config.psd1 }
notepad .\backup-config.psd1
```

Set `Repository` to `sftp:user@host:/repo` using your account and server.
Choose a unique, stable `Tag` such as `laptop-01`. It names the task and
local state folder. Review `SshKeyFile`, `Paths` and retention, then save.
Keep cloud files available locally.

## 3. Connect to the server

If Windows PowerShell reports that running scripts is disabled, run
`Get-ExecutionPolicy -List`. On a personal PC with the default `Restricted`
policy and no Group Policy, run this once as the backup user to allow local
scripts in this session and future scheduled runs.

```powershell
Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned
```

Load the settings. **Stop if you see an error or no key filename appears.**

```powershell
. .\settings.ps1
$config.SshKeyFile
```

Once you see the filename, prepare the SSH key.

```powershell
$key = Join-Path "$HOME\.ssh" $config.SshKeyFile
New-Item -ItemType Directory -Force "$HOME\.ssh" | Out-Null
if (!(Test-Path $key)) { ssh-keygen -t ed25519 -f $key -C backup }
ssh-add $key
Get-Content "$key.pub"
```

Send **only the public key** to the server administrator. The server's
`nixosconfig` repository manages the restricted SFTP account.

Verify the host fingerprint with the administrator before accepting it.

```powershell
$target = $config.Repository -replace '^sftp:', '' -replace ':/.*$', ''
sftp -F none -i $key -o IdentitiesOnly=yes $target
```

Run `ls -la /`. Only `repo` should appear besides dot entries. If you see
anything else, stop. Type `bye` to exit.

## 4. Schedule backups

Task Scheduler runs `backup.ps1` directly from this checkout. Keep it in a
trusted location. Script and config edits take effect on the next run.
AppData stores the password, logs, lock and last success time.

| Situation | Run |
|---|---|
| New, empty repository | `.\install.ps1 -InitializeRepository` |
| Existing repository or moved checkout | `.\install.ps1` once |

Save the repository password in a password manager for recovery.

**Upgrading an existing task?** Wait for any backup to finish. Run
`.\backup.ps1 -Mode PreviewRetention` before reinstalling to see which
current snapshots would expire. Backups with the same host and tags now
share one retention policy across folder changes. The next backup can
expire older snapshots, including the last copy of a removed folder.

## 5. Run manually, verify and restore

Run `.\backup.ps1` to respect the interval or `.\backup.ps1 -Force` to back up
now. Both can run on battery. A successful run restarts the interval.
If a backup is already running, both commands skip it. Check progress with
`.\backup.ps1 -Mode Status`.

Keep the laptop plugged in. The first check starts after about a minute.
Confirm a recent snapshot before testing a restore to a new folder.

```powershell
.\backup.ps1 -Mode Status
.\backup.ps1 -Mode Snapshots
.\backup.ps1 -Mode Check
.\backup.ps1 -Mode Restore -RestoreTo "$HOME\Restore-Test"
```

Run `.\uninstall.ps1` to remove the schedule. Credentials and backups remain.
