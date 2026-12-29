# MS/TP

Part of the [README](../README.md). MS/TP is BACnet over an RS-485 trunk. The package `bacnet_mstp` (folder `mstp/`)
makes the program a master station of such a trunk, in plain Blood without `ffi` and without C, and gives the client
of the library a `bacnet.Wire` over it, so that search, read and write are called as over IP.

> **Do not try it on a plant.** It has only been run over pseudo-terminals, against simulators and other programs,
> never on a real trunk. A station that gets the timing wrong disturbs every station of the trunk. It was also written
> without the text of the standard at hand.

## Using it

The package depends on `bacnet` by path, so it cannot be added from the git repository: clone the repository into your
workspace, list both folders as members, and depend on `.Path { path: "DIR/mstp" }` with the caps
`[.Fs, .Net, .Clock, .Scheduler]` ([mstp/package.blood](../mstp/package.blood) says why).

The serial device must be **set before** to its speed and to raw mode with `clocal`: Blood 0.0.26 has no call for that
and this repository has no `ffi`. The planned package `serial` will do it. Until then it is for you to set.

```rust
/// The names of the devices on the trunk, read as station `station` through the serial device `path`.
fn names_on_the_trunk(path: str, station: u8) -> Vec<str> needs { std.sys.Threads, std.sys.Fs, std.sys.Net, std.sys.Poll, std.sys.Clock } fails { std.sys.IoError, bacnet.Error, bacnet_mstp.BadSettings } {
    let settings = bacnet_mstp.Settings { address: station, baud: 38400 }
    let port = bacnet_mstp.Port.descriptor(std.sys.Fs.open(path, .ReadWrite)?)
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
| settings out of range, a port that cannot be used | the layer fails at the start |
| the port fails, is unplugged or takes nothing | `send` and `receive` fail with `std.sys.IoError` |
| another station has the address | the station stops; `send` and `receive` fail with the kind `.Other { code: std.os.EADDRINUSE }`, `Monitor.trunk` is `.AddressInUse` |
| no other station has been heard for 2 s since the start | `Monitor.trunk` is `.NoOtherStation`: wrong speed or wiring, or an empty trunk |
| nobody answers | the client's `NoAnswer`, a search that finds nothing |

The end of the layer sends what waits and passes the token on, within a second, then closes the port and ends the
thread. It does not hang on a line that takes nothing: the port is made non-blocking, and a write that finds no room is
an error of the port.

## The port

`Port.descriptor` takes a serial device that is already open and set; `mstp/port.blood` is the only file that knows
what a port is. Over an adapter, three things matter that a pseudo-terminal does not have:

- **The latency timer of USB adapters.** An adapter may hold received octets back before it passes them on. FTDI
  chips wait 16 ms by default, which alone is more than the 15 ms a master has to use the token (T_usage_delay).
  Linux offers the timer as a file in `/sys` that root can set. Set it to 1 ms. Other chips differ; none was measured.
- **The direction switch of RS-485.** The adapter has to switch between sending and receiving by itself (`std` has no
  call for the kernel's RS-485 mode). Some echo what they send: use `echo`.
- **The controlling terminal.** `std` cannot open with `O_NOCTTY`, so a program that leads its session and has no
  terminal (a service) takes the port as its controlling terminal, and SIGHUP ends it when the line hangs up.

The speed and raw mode need the system call `ioctl` (`TCSETS2` with `BOTHER`, which takes any speed). The trial made
it from Blood on Linux x86-64 with 8 data bits, no parity and 1 stop bit: 1200, 9600, 19200, 38400, **76800**, 115200
and 250000 baud were set on a pseudo-terminal and read back. It needs `ffi`, so it belongs in `serial`.

## What was tried

`tests/mstp.sh` ([testing](testing.md)) runs `examples/mstp_check`, all over pseudo-terminals at 38400 baud:

- against `simulated_mstp` of [bacnetio](https://github.com/Wobi848/bacnetio): search and read, compared with what
  `bacnetio` reads over the same trunk; a write, read back by `bacnetio`, and its release; 4 s in which the program
  did nothing, with the station still in the ring;
- an echoing line, and a port that goes away;
- when they are built, with the MS/TP programs of bacnet-stack 1.8.0: `router-mstp` as a second master with a device
  behind it, and `mstpcap` recording the trunk of three stations: it counts **no invalid frame**, and at most 1 ms
  from a Poll For Master to this station's reply.

Neither of the other programs was seen to do something that the master node does not expect. Both take their time
after a station leaves: the simulator polls address after address for about 5 s before the token moves again, as the
standard has it.

**Not tried:** a real trunk, a USB adapter, any speed but 38400, COV and event notifications over MS/TP against another
implementation (the reply to them is tested in memory only), segmented answers over MS/TP. The speed of a line, the
collisions of two stations and T_turnaround (40 bit times after the last octet heard, which the station keeps) do not
show on a pseudo-terminal.
