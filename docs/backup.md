# Backup and restore

Part of the [README](../README.md). A backup holds the configuration of a device as the device itself writes it into its
configuration files (ASHRAE 135, clause 19.1); a restore writes those files back. **Both put the device into a mode of its
own, and a restore replaces its configuration.** Nothing is sent unless you call `Client.backup_device` or
`Client.restore_device`. Ask the person responsible for the plant first.

```rust
fn keep_a_backup(mut client: bacnet.Client, device: bacnet.Device, password: str) -> Vec<u8> needs { bacnet.Wire } fails { bacnet.BackupError } {
    let made = client.backup_device(device, .Some(password.clone()), bacnet.BackupLimits.default())?
    made.backup.encode()
}

fn put_it_back(mut client: bacnet.Client, device: bacnet.Device, stored: Vec<u8>, password: str) -> bacnet.DeviceMode needs { bacnet.Wire } fails { bacnet.BackupError, bacnet.Error } {
    let backup = bacnet.Backup.decode(stored.view_of())?
    client.restore_device(device, backup, .Some(password.clone()), bacnet.RestoreTarget.SameDevice, bacnet.BackupLimits.default())?
}
```

## The value

A `Backup` holds the device identifier, Vendor_Identifier, Model_Name and, for every file of Configuration_Files in that
order, its octets (stream access) or records (record access). `Backup.encode` gives the octets to store, `Backup.decode`
reads them; damaged or foreign octets are `Error.BadMessage`. **A backup may hold passwords and other secrets of the
device.** What the files mean is the device's own matter: a backup of one firmware need not fit another.

## What happens

| | Backup | Restore |
|---|---|---|
| before | reads the vendor and model | reads them and compares them with the backup; compares how each file is accessed |
| start | ReinitializeDevice `StartBackup` | ReinitializeDevice `StartRestore` |
| wait | while Backup_And_Restore_State says preparing | the same |
| files | reads Configuration_Files and each file whole | creates a File object that is missing, empties each file (File_Size or Record_Count 0) if it holds something, writes it whole unless it stayed longer than the backup's, and compares its size |
| end | `EndBackup` | `EndRestore` |

A device without Backup_And_Restore_State is waited for as long as its Backup_Preparation_Time or
Restore_Preparation_Time says. `BackupLimits.max_wait_seconds` (300) bounds the waiting: a device that needs longer is
taken out of the mode again (`BackupCause.NotReady`). `BackupLimits.max_octets`
(16 MiB) bounds what a backup may hold; there are at most `MAX_BACKUP_FILES` (1024) files.

The rules of [writing](writing.md) hold: the one device you name (never the wildcard, never a broadcast), no segmented
request, one attempt for each write and each ReinitializeDevice unless `Options.write_attempts` says more.

## Another device

With `RestoreTarget.SameDevice` a restore changes nothing unless the device identifier, the vendor identifier and the
model name are those of the backup; the failure (`BackupCause.OtherDevice`) says what the device is.
`RestoreTarget.AnyDevice` is your plain yes to write the backup into it all the same.

## When it fails

Both fail with a `BackupError`: the `step`, the `file` if it was with one, the `cause`, and the `mode` the device was
left in. Every failure after the start ends the backup (`EndBackup`) or aborts the restore (`AbortRestore`). A device that
refuses the start is sent nothing more.

| `DeviceMode` | |
|---|---|
| `NotStarted` | the call did not put the device into the mode |
| `Left` | the device accepted the end or abort, or says it is idle |
| `Unknown` | **nothing confirmed that the device left the mode** |

What cannot be promised: **when the network or the device goes away in the middle, or your program is stopped, no end
reaches the device.** It then stays in backup or restore mode until its Backup_Failure_Timeout runs out, where it has
that property, or until it is restarted or told `EndBackup` or `AbortRestore` (`Client.reinitialize_device`). What an
aborted restore leaves in the device is the device's matter: files may be empty or half written. Restore again, or check the
device, before you rely on it.

An `EndRestore` that nothing answers is not a failure but `DeviceMode.Unknown`: the device may be restarting with the new
configuration. An accepted one does not say that the device has finished taking it over.

## From the command line

```sh
bacnet_reader backup save ADDRESS --output FILE [--overwrite] [--password P] [--max-octets N] [--yes] [--bind IP] [--port N]
bacnet_reader backup restore ADDRESS FILE [--password P] [--other-device] [--yes] [--bind IP] [--port N]
```

Without `--yes` they say what they would do and leave the device alone. The backup file gets the ordinary permissions of a
new file, so other users of the machine can often read it, and with it the secrets of the device: set `umask 077` first. A password on the command line is visible to
other users of the machine in its list of processes, and stays in the history of the shell.

## Tests

Backup and restore are tried only on simulators. In memory the device refuses, ignores and loses the answers of each
step, goes away after any number of requests, prepares for a while, and its answers are changed
(`backup_tests.blood`, `restore_tests.blood`, `backup_mutation_tests.blood`); `bacnet.Fake` does not simulate these
services. `tests/backup.sh` uses the two reference devices in a network namespace:

| | bacnetio's simulated plant | server of bacnet-stack 1.8.0 |
|---|---|---|
| backup | refused (service-request-denied) | one configuration file, with its password |
| restore | refused (service-request-denied) | done: an object created after the backup is gone; its load control object gets another present value |

A device that prepares for long, one without Backup_And_Restore_State, a file by record, more than one file and a missing
File object are tested in memory only.
