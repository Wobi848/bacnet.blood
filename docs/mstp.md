# MS/TP

Part of the [README](../README.md). MS/TP is BACnet over an RS-485 trunk. The package `bacnet_mstp` (folder `mstp/`)
makes the program a master station of such a trunk, written in Blood without any C (only `serial` makes system calls), and gives the client
of the library a `bacnet.Wire` over it, so that search, read and write are called as over IP.

> **Do not try it on a plant.** It has only been run against simulators and other programs, over pseudo-terminals and
> a short line between two adapters, never with a real controller. A station that gets the timing wrong disturbs every station of the trunk. It was also written
> without the text of the standard at hand.

`bacnet_reader`, the example program, goes over MS/TP with `--mstp PORT --station N` ([the example program](reader.md#over-mstp)).

## Using it

Add it from its own repository, [bacnet-mstp.blood](https://github.com/Wobi848/bacnet-mstp.blood), whose README has the whole
`package.blood`. A package that uses it needs `bacnet` at the version that goes with it (a program has one version of `bacnet`), and:

- `Dep { name: "bacnet_mstp", source: .Git { url: "https://github.com/Wobi848/bacnet-mstp.blood.git", tag: "v0.1.0" }, caps: [.Fs, .Net, .Clock, .Scheduler], allow_ffi: true }`
- `Dep { name: "serial", source: .Git { url: "https://github.com/Wobi848/serial.blood.git", tag: "v0.2.0" }, caps: [.Fs], allow_ffi: true }`
  ([serial.blood](https://github.com/Wobi848/serial.blood)), to name `serial.System`, and `blood pkg lock` to fetch it
- `provide { serial.System }` around the code that runs the station, once
- `ffi: Ffi {}` in its own `package.blood`, unless it provides the layer in the body of `main` or of a test

This is so also with `Port.descriptor`. The library cannot provide `serial.System` for you: Blood refuses that.

The function below is called inside `provide { serial.System }`. `Port.serial` names a port by its path and speed;
the station's thread opens it and sets it to that speed and 8N1, raw.

```rust
/// The names of the devices on the trunk, read as station `station` through the serial device `path`.
fn names_on_the_trunk(path: str, station: u8) -> Vec<str> needs { serial.System, std.sys.Threads, std.sys.Fs, std.sys.Net, std.sys.Poll, std.sys.Clock } fails { std.sys.IoError, bacnet.Error, bacnet_mstp.BadSettings } {
    let settings = bacnet_mstp.Settings { address: station, baud: 38400 }
    let port = bacnet_mstp.Port.serial(path, settings.baud)
    let monitor = bacnet_mstp.Monitor.new()
    defer monitor.release()
    let names: Vec<str> = []
    provide { bacnet_mstp.Mstp(move port, settings, bacnet_mstp.StationOptions {}, monitor) } {
        if monitor.wait_joined(10_000_000_000) == .Joined {
            let client = bacnet.Client.new()
            client.options.max_apdu = 480
            let everyone = bacnet_mstp.address_of(bacnet_mstp.BROADCAST)
            for device in bacnet.search(everyone, .Broadcast, 3_000_000_000)? {
                names.push(client.read_name(device, device.id)?)
            }
        }
    }
    names
}
```

- **Settings:** the address of the station (0 to `max_master`), the speed (9600 to 115200) and `max_master`, the
  highest address that is polled for new masters (127 if not said).
- **Options:** `listen_only` never joins the ring and sends nothing (`send` fails). `echo` takes out what an adapter
  gives back of the station's own frames; without it such an adapter looks like a second station with the address.
- **A station of the trunk as an address:** `address_of(station)`, and `address_of(BROADCAST)` for all of them.
  Sending to any other address (IPv6, the address of a host, `LIMITED_BROADCAST`) fails with the kind `.Invalid`.
- **APDU size:** an MS/TP frame carries at most 480 octets of APDU, so set `client.options.max_apdu` to 480.

## What a program has to know

**Wait until the station is in the ring** (`Monitor.wait_joined`). It first listens for half a second, is then polled
by another master, and has to poll the addresses upwards from its own until it finds the next one. Each address that
nobody has costs some 30 ms, so this can take 5 s or more. What is sent before waits for the token and is **dropped
after 2 s**, so that a write that the client gave up on long ago does not reach a device later.

The same holds when a station leaves the trunk: the others poll for a new next one, and nothing moves for seconds. A
low `max_master`, the highest address in use, makes both shorter.

The station runs in an OS thread of its own and keeps its place in the ring while the program does anything else. An
NPDU that expects a reply goes as "data expecting reply", any other as "data not expecting reply". An answer of the
client to a request of another station (the SimpleACK of a confirmed notification) goes as the reply when it is in
time (230 ms), else with the next token. Both queues between the program and the thread hold 16 NPDUs; a full one
drops the newest on the way out and the **oldest** on the way in. `Monitor.dropped` counts them.

| What happens | How it is told |
|---|---|
| settings out of range, a `Port.serial` of another speed than the settings | the layer fails at the start with `BadSettings` |
| a port that cannot be opened or used | the layer fails at the start with `std.sys.IoError`, the kind tells why (below) |
| the port fails, is unplugged or takes nothing | `send` and `receive` fail with `std.sys.IoError` |
| another station has the address | the station stops; `send` and `receive` fail with the kind `.Other { code: std.os.EADDRINUSE }`, `Monitor.trunk` is `.AddressInUse` |
| no other station has been heard for 2 s since the start | `Monitor.trunk` is `.NoOtherStation`: wrong speed or wiring, or an empty trunk |
| nobody answers | the client's `NoAnswer`, a search that finds nothing |

## The end of the layer

The end of the layer sends what waits and passes the token on, within a second. Then the station's thread closes the
port and ends. A write never waits long for a line that takes nothing: 10 ms without progress on a `Port.serial`, and
not at all on a descriptor; then it is an error of the port.

A `Port.serial` is closed once the last frame has had its time (its length at the speed, and 100 ms for what an adapter
holds back); what the driver still has is then thrown away. It is **not** `drain` that waits, which returns early with
real adapters and has no limit. So a program ends within about 1.2 s of the end of the layer, **except** when the
adapter takes nothing more and its driver cannot throw the rest away: `close` then waits for the kernel's own limit,
`closing_wait`, which is usually 30 s (a default that was not measured). `serial` measured that `cdc_acm` throws the
rest away and `ch341` does not. A descriptor is closed as it is and can wait for that limit too. This cannot be bounded
from here for every driver.

## The port

`mstp/port.blood` is the only file that knows what a port is. There are two kinds:

- `Port.serial(path, baud)`: opened and set by the station through `serial`, which locks it against other programs
  and never makes it the controlling terminal. `baud` is the speed of the `Settings`.
- `Port.descriptor(fd)`: a serial device that you have opened and set yourself to its speed, raw mode and `clocal`.
  The station makes it non-blocking and closes it.

A `Port.serial` that cannot be opened fails the start with a `std.sys.IoError` that has the path and one of these kinds:

| Kind | Why |
|---|---|
| `.NotFound` | no such port |
| `.Denied` | not allowed: the group `dialout` or `uucp` |
| `.Other { code: std.os.EBUSY }` | another program has the port |
| `.Other { code: std.os.ENOTTY }` | not a serial port |
| `.Invalid` | the driver does not take the speed |
| `.UnexpectedEof` | the port is gone (also later, when it is unplugged) |

The same kinds tell the faults of a port that is open; `.WouldBlock` is a line that takes nothing.

Octets that a port passes on when it is plugged in, or characters read with the wrong parity, are no frame: the CRC
drops them.

Over an adapter, three things matter that a pseudo-terminal does not have:

- **The latency timer of USB adapters.** An adapter may hold received octets back before it passes them on. FTDI
  chips wait 16 ms by default, which alone is more than the 15 ms a master has to use the token (T_usage_delay).
  Linux offers the timer as a file in `/sys` that root can set. Set it to 1 ms. No FTDI chip was measured.
- **Octets that come in one piece.** Two adapters were measured: a CH343 passed a frame of up to 60 octets on only when
  its last octet was there, a CH340 after 32 octets or at its end. At 9600 baud that is more than 60 ms and 33 ms. So the
  station waits for the next station to use the token for 30 ms **and the time of 64 octets** (97 ms at 9600 baud, 47 ms at
  38400): longer than the 35 ms of the standard, but a second token would destroy the frame that is on its way.
- **The direction switch of RS-485.** The adapter has to switch between sending and receiving by itself (there is no
  use of the kernel's RS-485 mode). Some echo what they send: use `echo`.

With `Port.descriptor` there is a fourth: `std` cannot open with `O_NOCTTY`, so a program that leads its session and has
no terminal (a service) takes the port as its controlling terminal, and SIGHUP ends it when the line hangs up.

## What was tried

`tests/mstp.sh` ([testing](testing.md)) runs `examples/mstp_check`, which opens its port with `Port.serial`, all over
pseudo-terminals. **A pseudo-terminal has no real speed**: the octets arrive at once, and the speed only changes the
times the station counts.

- against `simulated_mstp` of [bacnetio](https://github.com/Wobi848/bacnetio) at 38400: search and read, compared with
  what `bacnetio` reads over the same trunk; a write, read back by `bacnetio`, and its release; 4 s in which the program
  did nothing, with the station still in the ring;
- `bacnet_reader --mstp` against the same simulator at 38400: scan; read, compared with `bacnetio`; a write only with
  `--yes`, read back by `bacnetio`, and its release; `watch`, ended by Ctrl-C with the subscription cancelled; a port
  that is not there or not a serial one, a trunk with nobody else, and a taken address;
- an echoing line, and a port that goes away;
- search and read with the station at 76800 and 115200 against the same simulator, which stays at 38400. At 9600 the
  station did not get into the ring with it (also with a port set by `stty` and without `serial`); why is not known;
- when they are built, with the MS/TP programs of bacnet-stack 1.8.0 at 9600, 38400, 76800 and 115200: `router-mstp`
  as a second master with a device behind it, and `mstpcap` recording the trunk of three stations: it counts **no
  invalid frame**. At 38400 it saw at most 1 ms from a Poll For Master to this station's reply (measured with a
  descriptor, before `serial`).

Neither of the other programs was seen to do something that the master node does not expect. Both take their time
after a station leaves: the simulator polls address after address for about 5 s before the token moves again, as the
standard has it.

**On a real line** (by hand on 2026-12-29, not part of the tests): two USB adapters, a CH343 and a CH340, joined by a short
cable, this station on one and the other program on the other, then the other way round:

- `router-mstp` at 38400, 76800 and 115200: the device behind it is found and its name read;
- `simulated_mstp` at 38400 (its pseudo-terminal joined to the adapter by `socat`): search, read, write, release;
- `router-mstp` at 9600: the device is found, but **its name cannot be read**. The recorded line shows why: that program
  sits on an adapter too, hears the first octet of a request of 33 octets too late, and sends the token again into it. A
  device whose UART gives it each octet should not do that, but none was tried.

**Not tried:** a real controller, a long line or one with more than two stations, an adapter of another kind, COV and event notifications over MS/TP against another
implementation (the reply to them is tested in memory only), segmented answers over MS/TP. T_turnaround (40
bit times after the last octet heard, which the station keeps) was not measured on the line.
