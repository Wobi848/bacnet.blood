# Setting the time of a device

Part of the [README](../README.md). Schedules, trend logs and alarms go by the clock of the device, so a wrong clock is
a wrong building. This page says how a clock is set, which is by two unconfirmed services (ASHRAE 135, clause 16):
TimeSynchronization (16.7) and UTCTimeSynchronization (16.8). Nothing is sent unless you call `send_local_time` or `send_utc_time`;
the library never takes the time from the clock of this machine and never sends by itself.

```rust
fn set_the_clock(device: bacnet.Device, local: bacnet.DateTime) -> bacnet.TimeSent needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    bacnet.send_local_time(device, local)?
}

fn clock_shows_the_minute(mut client: bacnet.Client, device: bacnet.Device, sent: bacnet.DateTime) -> bool needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let clock = client.read_local_time(device)?
    clock.year == sent.year && clock.month == sent.month && clock.day == sent.day && clock.hour == sent.hour && clock.minute == sent.minute
}
```

## Local time and UTC

| Call | Service | The time is |
|---|---|---|
| `send_local_time(device, local)` | TimeSynchronization | the time of the device's own clock, whatever its time zone: the time a schedule of the device goes by |
| `send_utc_time(device, utc)` | UTCTimeSynchronization | Coordinated Universal Time; the device turns it into its local time with its `UTC_Offset` and its daylight saving rules |

**A UTC time sent as local time shifts every schedule of the device** by the offset of its zone (an hour and more), and the other way round.
The names say which is which, and there is no call that takes "now" from this machine: you give a `DateTime`, so you have said which zone it is in.
A device may not have the second service; there is no fallback from one to the other.

## Checked before anything is sent

The date and time must be whole and exist: no field `UNSPECIFIED`, a month of 1 to 12, a day the month has in that year (29 February only in a leap year; the
rules of the Gregorian calendar, so 2100 has none), an hour below 24, a minute and a second below 60 and hundredths below 100.
The weekday is worked out when it is `UNSPECIFIED` and sent; when you give one it has to be that of the date. Anything else fails with `Error.OutOfRange` and
nothing is sent; `moment.exists()` says it beforehand (the reader's dry run asks it). The device must be one device: a broadcast, multicast or unspecified address, the wildcard device or a whole network is `Error.OutOfRange`, a station address of more than
255 octets `Error.TooLarge`; a socket that refuses the address is `Error.Unreachable`.

## There is no answer

An unconfirmed service gets no answer, not even a refusal. So the call returns `TimeSent.Unconfirmed`, which says that the datagram was handed to the network and nothing more: it is
**not** a success. A device may not have received it (UDP), may not have the service, or may ignore it on purpose (a device often takes its time from one trusted source only, or only
within a window around its own time). The only way to know is to read the clock back, as `clock_shows_the_minute` above does with `Client.read_local_time`, a moment after the call. It
compares to the minute, because the clock runs on while it is read; a device that rounds, or a minute that turns between the two calls, needs a look at the two times and not a `false`.
For a UTC time the clock to expect depends on the device's offset, which you read from its `UTC_Offset` (`bacnet.PROPERTY_UTC_OFFSET`) and daylight saving status.

## Not to many at once

The library has **no call that sets the clock of every device it reaches**, neither by broadcast nor for a numbered network. A broadcast
cannot be limited to the devices you mean (the library does not know the mask of a subnet) and nothing is answered, so one mistake in the time or in the zone
would change every clock, and so every schedule, of a building without a trace of what it did. The safer way is the slower one and it is yours to take: search
for the devices (`search`), look at the list, and call `send_local_time` or `send_utc_time` for each device you want, then read the clocks back.

## Reader

```
bacnet_reader clock 192.0.2.10                                  # shows the clock of the device
bacnet_reader clock 192.0.2.10 --set "2026-11-02 06:30"         # says what it would send as the device's own time; sends nothing
bacnet_reader clock 192.0.2.10 --set "2026-11-02 06:30" --yes   # sends it, and shows the clock before and after
bacnet_reader clock 192.0.2.10 --set-utc "2026-11-02 05:30" --yes
```

As `write` does, it shows `will send` and sends nothing without `--yes`; with it, `before`, `sent` (this service has no answer) and `after`, the clock as read back. `--set` is the
device's local time and `--set-utc` UTC; both together are refused, and there is no option that takes the time of this machine.

## Tests

`Fake` has a clock for the devices that have `PROPERTY_LOCAL_DATE` and `PROPERTY_LOCAL_TIME` (set them with `Fake.set_property`): it takes both services, turns UTC into local
time with the device's `PROPERTY_UTC_OFFSET` (daylight saving is not known to it), and ignores the request when it has no clock or is silent ([fake](fake.md)). `tests/clock.sh` sends the time to the
simulated plant of bacnetio and to the server of bacnet-stack, in a network namespace, and bacnetio reads their clocks back as the independent witness: both take both services, and the
server of bacnet-stack, whose `UTC_Offset` is not 0, shows that the two are not mixed up. Neither reference device ignores the request, so a device that does is tested in memory only.
Never try it on a real device without the OK of the person responsible for it: a wrong clock moves every schedule.
