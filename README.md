# bacnet.blood

A BACnet/IP client library for [Blood](https://github.com/anomalyco/blood) 0.0.26, written entirely in
Blood. Package and namespace: `bacnet`. It searches for devices and reads from them; it does not write.
`examples/reader` is a small command line program built on it.

> Not published yet: the repository `Wobi848/bacnet.blood` named below does not exist until the first release. <!-- remove this line at the release -->

> [!WARNING]
> **Not for production yet.** Blood is early pre-alpha and changes without backward compatibility, and so may this
> library. It has been checked only against simulators and bacnet-stack, **never on real equipment**. Do not point
> it at a building you depend on.
>
> Built and tested with Blood 0.0.26, which the repository pins.

## What it can do

- Search for devices (Who-Is, I-Am): on this network, behind routers, forwarded by a BBMD, limited to a
  range of instances or one remote network, and from another subnet as a foreign device ([other subnets](docs/other-subnets.md)).
- Ask which routers there are, and which device has an object by its identifier or name (Who-Has).
- Read one property, many properties of many objects in one request, the object list of a device with
  the names and present values of its objects, and read from many devices at once, over the one
  socket and without threads ([reading](docs/reading.md), [several devices](docs/several-devices.md)).
- Put together answers that come in segments, and read every application type (also as a tree).
- Retry with a timeout and a count you choose; report failures as values you can match on (`Error`).
- Encode and decode messages with no socket at all, and run the client over any network you provide,
  such as one in memory.

The full list is in [docs/features.md](docs/features.md).

## What it cannot do

Shown as such (never guessed), or ignored:

- **Anything that writes.** There is no WriteProperty and no message that changes a device.
- **Sending segments.** Requests are never segmented; an answer in segments is put together.
- **Character sets** other than UTF-8, ISO 8859-1, UCS-2 and UCS-4 (IBM/Microsoft DBCS, JIS X 0208)
  are `Value.Unsupported`, and so is an application tag number this library does not know.
- **Naming the properties of a structure**: a value with context tags is a `Tagged` or `Constructed`
  value that says its tag number, not what the standard calls the field.
- **COV, alarms, trend logs, schedules.**
- **Being a BBMD, and writing a BBMD's tables.** A BBMD's Broadcast Distribution Table is only read, never
  written; there is no Write-Broadcast-Distribution-Table. Distribute-Broadcast-To-Network is sent for a search
  only. A Forwarded-NPDU is understood (the device's address is the original source, not the BBMD), from any
  sender, as before.
- **A search of a remote network does not pick a router for you.** It sends a Who-Is for the network to the
  address you give (a router, or a broadcast address a router hears); `search_routers` tells you which routers there
  are. All of it was checked as bytes, in memory, as the frame that arrives, and against a router made of `socat` and a
  shell script in `tests/subnets.sh`; the installed bacnet-stack 1.8.0 has no router program built (only its server),
  so **no independent BACnet router has answered this library yet.**
- **Anything that changes a router or a BBMD.** No Initialize-Routing-Table, Establish-Connection-To-Network or
  Disconnect-Connection-To-Network; a router's own questions to us are not answered. BACnet/SC and MS/TP are not
  supported either.
- A device that can send its object list neither whole nor by index is not handled.
- ALL, REQUIRED and OPTIONAL (the special property identifiers of ReadPropertyMultiple) are asked for as
  they are and their long answers are put together from segments, but they are never read one by one (the
  standard allows only ReadPropertyMultiple for them): a device that cannot answer them gives a failed
  `Outcome` for them, and an answer of more than `MAX_ANSWER_OCTETS` is `TooLarge`.
- IPv6.

## Add it

```sh
blood pkg add github:Wobi848/bacnet.blood@v0.3.0 --name bacnet --caps Net,Clock
```

`--name bacnet` is needed: `blood pkg add` names the dependency after the repository, and the package is
called `bacnet` (its `package.blood` says so); there are no aliases. In `package.blood`, the package needs the
capabilities of the UDP layer, and nothing else; there is no `ffi`:

```text
Dep { name: "bacnet", source: .Git { url: "https://github.com/Wobi848/bacnet.blood.git", tag: "v0.3.0" }, caps: [.Net, .Clock] }
```

`blood pkg add` prints the line to use. Code that only encodes and decodes needs no capability at all.

Only a local Git repository was tried (with an earlier version of this library, a tag in a clone and
`BLOOD_PKG_ALLOW_LOCAL=1`), never the `github:` form or a repository on a server: the package is found at the
repository root, `blood check` and `blood build` work, and the capabilities are enforced: an app whose own
`caps` lack `.Clock` is refused with "cannot grant 'bacnet' capability .Clock: exceeds own caps ceiling".
The dependant needs `.Net` and `.Clock`; `std.sys.Poll` is not a capability. The compiler pin (`toolchain: "0.0.26"`)
is in this repository's `workspace.blood`, which only applies when you work in this repository: a dependant
chooses its own compiler, and nothing makes it use 0.0.26. Only 0.0.26 was tried, so on another version the
library may not compile. The workspace's example `bacnet_reader` is not built by the dependant; whether it
is fetched along with the dependency was not looked at.

## Search for devices

`search` sends a Who-Is and collects the devices that answer within the time you give, ordered by
instance. It needs the service `Wire`, so it works over any network.

```blood
fn find_devices(target: std.sys.SocketAddr) -> Vec<bacnet.Device> needs { bacnet.Wire } fails { std.sys.IoError } {
    bacnet.search(target, .Broadcast, 3_000_000_000)?
}
```

`.Broadcast` says the Who-Is goes out as a broadcast frame; `.Direct` asks one device by its address.
The caller says which: the address says nothing about the network's mask, so the library never guesses
from the look of an address. A device may answer a broadcast search by broadcast, so a `.Broadcast`
search wants a network that hears broadcasts (below); over one that hears none it finds only the devices
that answer the sender directly, and nothing tells you about the others.

To use the real network, provide the UDP layer. It is given the address to send from, the port, and
which broadcasts to hear:

```blood
fn find_devices_on_the_network(own_address: std.sys.Ipv4Addr, subnet_broadcast: std.sys.Ipv4Addr) -> Vec<bacnet.Device> needs { std.sys.Net, std.sys.Poll, std.sys.Clock } fails { std.sys.IoError } {
    provide { bacnet.Wire.Udp(own_address, 47808, .Subnet(subnet_broadcast)) } {
        find_devices(std.sys.SocketAddr.v4(subnet_broadcast, 47808))?
    }
}
```

Devices in other subnets, behind routers or a BBMD, are in [docs/other-subnets.md](docs/other-subnets.md).

## Read from a device

A `Client` numbers the requests of one `Wire`; create it once (inside the `provide` block, because the first
invoke ID comes from the `Wire`'s clock) and pass it on as `mut client` to everything that asks. Timeout and attempts
are in `client.options` (default: one second, three attempts). A caller writes only what differs:
`Options { attempts: 5 }` has the defaults for the rest. While an answer comes in segments,
`Options.segment_timeout_ns` (Tseg of clause 5.4, default two seconds) says how long the next segment is
waited for (four times it) and how long the whole answer may take (64 times it).

```blood
fn describe(mut client: bacnet.Client, device: bacnet.Device, object: bacnet.ObjectId) -> str needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let name = client.read_name(device, object)?
    let values = client.read(device, object, bacnet.PROPERTY_PRESENT_VALUE, .None)?
    "$name = ${bacnet.Value.show_list(values)}"
}
```

An object is named with `bacnet.ObjectId.new(kind, instance)`, which fails for numbers that do not fit in the
10 and 22 bits of the wire format (so none can silently become another object); `id.kind()` and
`id.instance()` read them back. Many properties of many objects in one request (`read_many`), the object list
and the entries of a device, and reading that shows its progress and can be stopped are in
[docs/reading.md](docs/reading.md). Many devices at the same time are in [docs/several-devices.md](docs/several-devices.md).

## Errors

A request fails with `bacnet.Error` (or with `std.sys.IoError` when a socket breaks), so a caller can
match on it:

| Variant | Meaning |
|---|---|
| `NoAnswer` | every attempt went unanswered |
| `Device { class, code }` | the device understood and refused (Error PDU); `is_unknown_property()` tells a missing property |
| `Rejected { reason }`, `Aborted { reason }` | Reject and Abort PDUs; `is_too_large()` tells the Aborts for a buffer overflow and for no segmentation |
| `Segmented` | the segments of an answer contradict each other |
| `TooLarge` | a table of a BBMD that does not fit one frame (over 149 entries); the answer is more than `MAX_ANSWER_OCTETS`, or the device cannot send it; a request that names `PROPERTY_ALL` and the like among more properties than one APDU holds; an object list of more than `MAX_LISTED_OBJECTS` objects; a station address of more than 255 octets (nothing is sent) |
| `Unreachable` | the socket refuses to send to the device's address (no route, port 0): only the reading of that device fails; an error of the socket itself is an `std.sys.IoError` |
| `BadMessage { why }` | the answer cannot be read, or does not say what was asked |
| `OutOfRange` | a range of instances, a network, a hop count or a time to live that cannot be used, or an address that is not IPv4 where one is needed; nothing is sent |
| `BbmdRefused { code }` | a BBMD answered with a BVLC-Result that is not a success; `code` is one of the `RESULT_...` constants |
| `Expired` | the time to live of a foreign device registration has passed ([other subnets](docs/other-subnets.md)); nothing is sent |

`error.show()` gives a sentence for a person. `parse` fails with `BadMessage` (a struct) for a frame that
breaks the encoding; input from the network never crashes the program.

## Test without a network

The network is the service `Wire` (send, receive, clock). Write a layer that answers from memory and
`provide` it in a test; the tests of this repository do that, including lost, late, repeated and foreign
answers. Time can be virtual too, since `Wire.now()` is part of the service.

Encoding and decoding need no `Wire` at all: `who_is(.Broadcast)` and `read_property(...)` give the bytes,
`parse(frame)` reads what came back. The rest of the raw frames (ReadPropertyMultiple, the BBMD functions, the
network layer) is private on purpose: the client builds them for you.

```sh
blood check && blood lint && blood test     # unit tests, a few seconds, nothing else needed
tests/simulators.sh                         # against real implementations, about 45 s
```

What the second line needs, and how to get it, is in [docs/testing.md](docs/testing.md).

## The network layer

`Wire.Udp(bind, port, broadcasts)` opens one socket on `bind`:`port` to send from and receive answers.
Linux gives a socket bound to one address no broadcasts, and devices may answer a search by
broadcast, so for a search the layer opens more sockets bound to the broadcast addresses themselves:
`.Limited` hears 255.255.255.255, `.Subnet(address)` also the subnet's broadcast address, which
**you** give. `.Unheard` opens none and is enough for reading from known devices. The port is not shared
(no `SO_REUSEADDR`). More, such as what a broadcast socket hears and the limits of two searches at once, is in
[docs/network-layer.md](docs/network-layer.md).

## More

- [docs/features.md](docs/features.md): the full list of what it can do
- [docs/reading.md](docs/reading.md), [docs/several-devices.md](docs/several-devices.md), [docs/other-subnets.md](docs/other-subnets.md)
- [docs/network-layer.md](docs/network-layer.md)
- [docs/reader.md](docs/reader.md): the example program `examples/reader`
- [docs/testing.md](docs/testing.md): the tests, and what they need
- [docs/layout.md](docs/layout.md): the files, and the rules that keep the structure
- [docs/blood-notes.md](docs/blood-notes.md): what Blood is like so far
- [docs/roadmap.md](docs/roadmap.md): the concept and the roadmap
- [CHANGELOG.md](CHANGELOG.md), [CONTRIBUTING.md](CONTRIBUTING.md), [SECURITY.md](SECURITY.md)
