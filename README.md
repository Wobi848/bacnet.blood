# bacnet-blood

A small BACnet/IP reader for the terminal, written entirely in [Blood](https://github.com/anomalyco/blood)
0.0.25 (pre-alpha), the command line included. It is a trial of the language: does Blood carry a tool
like [bacnetio](../bacnetio) (Rust)? That tool stays as it is and is the reference for correct answers.

The program only reads. There is no message in it that writes to a device.

## Build and run

```sh
export PATH="$HOME/.blood/bin:$PATH"
blood build            # writes ./bacnet_blood
```

```sh
# find devices (Who-Is; broadcast by default), one line per device: instance, name, address, network
bacnet_blood scan [--target IP] [--unicast] [--bind IP] [--port N] [--wait S]

# list the objects of one device: type and instance, name, present value
bacnet_blood read ADDRESS [--bind IP] [--port N]
```

- Output is tab-separated on stdout; counts and warnings go to stderr.
- `scan` ends with a column for the network number, empty unless the device sits behind a router.
  The Who-Is goes out as an "original broadcast" frame; with `--unicast` it goes as an "original
  unicast" frame instead, which is what to use with `--target` set to one device's address. The program
  does not guess from the look of the address (a `.255` need not be a broadcast address, and a broadcast
  address need not end in `.255`). `--wait` is at most 3600 seconds.
- With `--bind IP` the program also listens on all addresses of the same port, because Linux gives a
  socket bound to one address no broadcasts, and devices answer a Who-Is by broadcast.
- A device that answers the search but not the read of its name is listed with an empty name and a
  warning on stderr; the others follow.
- Control characters in names from devices are shown as spaces.
- `read` does not need an I-Am: it asks device instance 4194303 for its object identifier, then reads
  the object list index by index. An object without a present value shows an empty field. If the device
  refuses one object, a warning goes to stderr and the list goes on.
- `read` does not reach devices behind a router yet: it needs the device's own IP address.
- `--port` is both the UDP port of the target and the one the program binds to.
- A request that gets no answer is sent three times, a second apart. After that the program says that
  the device does not answer, and exits with code 1.
- Values are shown as the device sends them: binary and multi-state values are numbers (`0`, `1`),
  reals as `21.5` or `35.0`, no units.

## Test

```sh
blood check && blood lint && blood test     # unit tests, about 1.5 s cold
tests/simulators.sh                         # against the simulators, about 20 s
```

The unit tests cover tags, values, frames (byte sequences written out from ASHRAE 135), cut-off
frames, hostile lengths and random frames, and the client's search and read over an in-memory network:
a lost answer is asked for again, an answer with a foreign invoke ID or from a foreign address is
ignored, an answer for another property, object or index or from another station ignored, a late
second answer to an earlier request, an error answer, a reject, an answer that cannot be read (reported
for its property), no answer, and a device that answers a search but no read.

`tests/simulators.sh` builds the program, then starts `simulated_plant` (device 1001 AHU-01) and
`simulated_controller` (device 21) from `~/.cache/bacnet-blood-simulators/debug` in a network namespace
of its own (`unshare -Urn`, nothing reaches a real network) and compares what `scan` and `read` show with
what `bacnetio read --csv` shows, and that `scan --bind` hears a device that answers by a real broadcast
(sent with `socat`, which the script needs). How the values are compared is written at the top of the
script. It fails when the simulators are missing; `BACNET_SIMULATORS=DIR` points to another folder.

## Layout

| File | What it holds |
|---|---|
| `tag.blood` | BACnet's tagged encoding |
| `value.blood` | application values and their text |
| `message.blood` | frames, network header, Who-Is, I-Am, ReadProperty and its answers |
| `wire.blood` | the `Wire` service (send, receive, clock) and its UDP layer |
| `client.blood` | search, identify, read, object list entries, over any `Wire` |
| `main.blood` | the command line |
| `*_tests.blood`, `tests/` | tests; `memory_wire_tests.blood` and `simulated_device_tests.blood` are the in-memory network and its devices |

The protocol files know no sockets and no output. The client knows only the `Wire` service, so the
tests put a network in memory in place of UDP.

## Not supported

Shown as such (never guessed), or ignored:

- **Segmented answers**: the device's answer is reported as refused ("comes in segments").
- **Constructed values** (inside opening and closing tags): shown as `(not supported: constructed value)`.
  The same goes for dates, times, bit strings, octet strings, and texts in a character set other than
  UTF-8 and ISO 8859-1 (`(not supported: date)`, ...).
- **BBMDs and foreign devices**: a Forwarded-NPDU is understood (the device's address is the original
  source in the frame, not the BBMD that sent it), but the program does not register as a foreign
  device and BVLC management is ignored, so devices on other subnets are found only when a BBMD
  forwards their answers to this host, or when `scan --target` names a directed broadcast address.
- Network layer messages (Who-Is-Router-To-Network and the like), BACnet/SC and MS/TP.
- Object-list reading by index only; a device without array access to its object list is not handled.

## What Blood is like so far

Facts from building this with Blood 0.0.25 on Linux x86-64, about 2300 lines including tests.

- **Compile time**: cold build about 1.2 s (the standard library comes precompiled), 0.35 s when nothing
  changed; `blood check` and `blood lint` are instant on a warm store; the 82 tests run in 1.4 s cold.
- **Release binary**: 1.0 MB (1,034,648 bytes) (`blood build` optimizes by default).
- **Start-up**: about 1 ms for `--help` or a refused argument.
- **Compiler errors** are precise and nearly always name the fix. Ones I met: `catch` arms cannot name a
  type with a binder (`e: T =>`), every error type and enum variant needs its own arm; a layer's `let`
  needs its type written; `try` wraps exactly one failure type, so a call that fails with two needs a
  `catch`; a literal list needs an annotated binding (`untyped_literal`); a borrowed `catch` binding must
  be `.clone()`d before it is kept (`view_escapes`); there is no `type` alias for a function type.
  One refusal was not helpful: a layer taking a function pointer as constructor argument died with
  `[lower] unsupported construct: invalid_bir (rule 34)`; the in-memory network takes an enum instead.
- **Missing or awkward in the library**: no way to set `SO_REUSEADDR` on a UDP socket short of
  `std.os.Libc.setsockopt`, which makes the package declare `ffi: Ffi {}` (and every function that
  provides the UDP layer `needs { std.os.Libc }`); `std.os.Fd` is linear, so a list of sockets cannot be
  closed in a `for` loop (two named sockets are used); no UDP receive with a timeout (a poller is opened, registered and
  waited on for every datagram); no `to_str` on integers (interpolation does it); `Vec` has no
  non-failing `remove`; I found no way to let `std.sim.SimNet` answer a request from a scripted
  device in a single thread, so the tests use a layer of their own; `--help` prints
  `Usage: command <COMMAND>` instead of the program's name.
- **What worked well**: `@derive(cli.Command)` on an enum gives sub-commands, defaults and help from a few
  lines; services and layers (`Wire`) made the client testable without a mocking library; random
  tests with `std.Tape` run 2000 seeds of three tests in 1.5 s; bounds checks turn a missed length check into a trap
  at once, so the hostile-length tests mean something.
