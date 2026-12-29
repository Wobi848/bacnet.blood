# Restarting and silencing a device

Part of the [README](../README.md). These calls disturb a device more than a write does: a restart stops its control programs for a
while, a silenced device reports no alarm. Nothing is sent unless you call `Client.reinitialize_device`,
`Client.disable_communication`, `Client.disable_initiation` or `Client.enable_communication`. Ask the person responsible for the
plant first.

```rust
fn quiet_for_ten_minutes(mut client: bacnet.Client, device: bacnet.Device, password: str) -> bacnet.WriteOutcome needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    client.disable_initiation(device, 10, .Some(password.clone()))?
}

fn wake_and_restart(mut client: bacnet.Client, device: bacnet.Device, password: str) -> bacnet.WriteOutcome needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let _ = client.enable_communication(device, .Some(password.clone()))?
    client.reinitialize_device(device, bacnet.ReinitializedState.Warmstart, .Some(password.clone()))?
}
```

## Restart

`Client.reinitialize_device(device, state, password)` is ReinitializeDevice (ASHRAE 135, clause 16.4). `ReinitializedState.Coldstart`
and `Warmstart` restart the device. `StartBackup`, `EndBackup`, `StartRestore`, `EndRestore` and `AbortRestore` are the states of the
backup and restore procedure (clause 19.1); this library has no backup or restore of its own, so who uses them follows that
procedure themselves. `Accepted` says the device will do it, not that it has finished: how long it is away is the device's matter.

## Silencing

| Call | What the device then does |
|---|---|
| `Client.disable_initiation(device, minutes, password)` | sends nothing of its own (no notifications of a subscription or an alarm, no I-Am nobody asked for). It **still answers** requests (reads, writes, new subscriptions) and may answer Who-Is and Who-Has |
| `Client.disable_communication(device, minutes, password)` | answers **only** DeviceCommunicationControl and ReinitializeDevice. The standard has withdrawn this since 2020: newer devices refuse it |
| `Client.enable_communication(device, password)` | talks again |

`minutes` is 1 to 65535 and has to be given: there is no way to ask for a silence without an end, and 0, which a device may take
for one, is refused. A silenced device is woken by

- `Client.enable_communication`, with the password if the device asks for one,
- the end of its `minutes`,
- a restart it accepts (`Coldstart` or `Warmstart`), as the standard says; what a device keeps over a loss of power is its own matter.

A device that was silenced altogether does not answer `Client.identify`: keep the `Device` you silenced it with.

## The password

`password` is `.None` or 1 to 20 characters. It is sent as it is, **not encrypted**, so whoever sees the network sees it. The library
puts it into the request and nowhere else: no error and no answer holds it. A wrong or missing password is the device's refusal
(`Error.Device`, usually class security, code password-failure).

## What is checked and what comes back

As for [a write](writing.md): the request is one frame to the one device, never a broadcast, never to the wildcard device and never
in segments; it is sent `Options.write_attempts` times, once unless you say more. `Error.OutOfRange` (the device, the password, the
minutes) and `Error.TooLarge` mean that nothing was sent. `WriteOutcome.Accepted` is a SimpleACK. `WriteOutcome.Unconfirmed` means
nothing came: the device may have done it (one that restarts at once may never answer). A refusal fails as `Error.Device`,
`Error.Rejected` or `Error.Aborted`.

## From the command line

```sh
bacnet_reader restart ADDRESS coldstart|warmstart [--password P] [--yes]
bacnet_reader silence ADDRESS --minutes N [--all] [--password P] [--yes]
bacnet_reader wake ADDRESS [--password P] [--yes]
```

Without `--yes` they print `will send`, the address and what, and change nothing. `silence` is `disable_initiation`, with `--all`
`disable_communication`. A password on the command line is visible to other users of the machine in its list of processes, and stays
in the history of the shell.

## Tests

The tests restart and silence only simulators. In memory the device accepts, refuses, rejects, aborts, stays silent, answers with
the wrong invoke ID, address or service, and its answers are cut and changed. `bacnet.Fake` does not simulate these services.
`tests/managing.sh` uses the two reference devices in a network namespace ([testing](testing.md)). What they did there:

| | bacnetio's simulated plant | server of bacnet-stack 1.8.0 |
|---|---|---|
| `disable_initiation`, `enable_communication` | accepted, without a password | accepted with its password |
| `disable_communication` | refused (service-request-denied) | refused (service-request-denied) |
| `Coldstart`, `Warmstart` | refused (service-request-denied) | accepted with its password |

So `disable_communication` is checked in memory only, and the backup and restore states were sent to no device.
