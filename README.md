# blood-bacnet

A BACnet/IP client library for [Blood](https://github.com/anomalyco/blood) 0.0.25, written entirely in
Blood. Package and namespace: `bacnet`. It searches for devices and reads from them; it does not write.
`examples/reader` is a small command line program built on it.

**State: pre-alpha, not for real plants.** Blood itself is pre-alpha and changes without
backward compatibility; the library is checked only against simulators (bacnetio's, in a network
namespace). Do not point it at a building you depend on. The version is pinned to Blood 0.0.25.

## What it can do

- Search for devices (Who-Is, I-Am), on this network, behind routers, and forwarded by a BBMD; only a range of
  device instances, or one remote network; and from another subnet as a foreign device registered with a BBMD
  (annex J), with a renewal you call yourself. Read a BBMD's two tables for diagnosis.
- Ask which routers there are and which networks each reaches (Who-Is-Router-To-Network, I-Am-Router-To-Network;
  a refusal of a router, Reject-Message-To-Network, is a result), and which device has an object, by its identifier or its
  name (Who-Has, I-Have), with the range and the network of a `Query`.
- Read from many devices at the same time over the one socket (no threads): one request open per device, at most eight
  devices at once (you can change that), and a silent device holds up only itself. Naming the devices of a search
  uses it: twenty silent devices no longer cost a minute.
- Read one property of one object (ReadProperty), many properties of many objects in one request
  (ReadPropertyMultiple, with an error of its own for each property), the list of a device's objects, and
  their names and present values; devices behind a router are asked through the router.
- Take the whole answer when a device sends it in segments (SegmentACK, window, repeated and missing
  segments, at most 65,536 octets), and read an object list index by index from a device that cannot
  segment it.
- Read every application type: null, boolean, unsigned, signed, real, double, character strings
  (UTF-8, ISO 8859-1, UCS-2, UCS-4), enumerated, object identifiers, octet strings, bit strings, dates
  and times, and values with context tags as a tree (a priority array, a structure), up to 16 levels deep.
- Retries with a timeout and a count you choose; one invoke ID counter per `Client`, so late or stray
  answers are not taken for the answer to the next request.
- Encode and decode messages with no socket at all (`who_is`, `read_property`, `parse`), and run the
  client over any network you provide, such as one in memory.
- Report failures as values you can match on (`Error`), never as texts.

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
blood pkg add github:OWNER/blood-bacnet@v0.1.0 --name bacnet --caps Net,Clock    # replace OWNER by where the repository lives
```

`--name bacnet` is needed: `blood pkg add` takes the dependency's name from the repository's name
(`blood-bacnet`), refuses the package because its `package.blood` says `bacnet`, and does not support aliases.

In `package.blood`, the package needs the capabilities of the UDP layer, and nothing else; there is
no `ffi`:

```text
Dep { name: "bacnet", source: .Git { url: "https://github.com/OWNER/blood-bacnet.git", tag: "v0.1.0" }, caps: [.Net, .Clock] }
```

`blood pkg add` prints the line to use. Code that only encodes and decodes needs no capability at all.

Only a local Git repository was tried, never the `github:` form or a repository on a server: a clone of
this repository (`BLOOD_PKG_ALLOW_LOCAL=1`, a tag `v0.1.0`) and a small program of its own that encodes a Who-Is and runs a search over `Wire.Udp`: the package is found at the
repository root, `blood check` and `blood build` work, and the capabilities are enforced: an app whose own
`caps` lack `.Clock` is refused with "cannot grant 'bacnet' capability .Clock: exceeds own caps ceiling".
The dependant needs `.Net` and `.Clock`; `std.sys.Poll` is not a capability. The compiler pin (`toolchain: "0.0.25"`)
is in this repository's `workspace.blood`, which only applies when you work in this repository: a dependant
chooses its own compiler, and nothing makes it use 0.0.25. Only 0.0.25 was tried, so on another version the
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

## Find devices in other subnets

A search can ask for less, and reach further. `bacnet.Query` says what: `Query.everyone()` is the search above,
`.in_range(InstanceRange.new(low, high)?)` asks only the devices from `low` to `high` (0 to 4,194,303, `low` not above
`high`), and `.in_network(RemoteNetwork.new(number, hops)?)` directs the Who-Is at one network (1 to 65,534) behind a
router, across at most `hops` routers (`DEFAULT_HOPS`, 255, is the usual). Out-of-range values fail with
`Error.OutOfRange` and nothing is sent. `bacnet.search_for(target, delivery, query, wait_ns)` sends it; `search` is
`search_for` with `Query.everyone()`. A device that answers although its instance is outside the range, or that is not on the network asked for
(a search for every network lists all), is not listed.
A router adds the network of a device to its answer, so `Device.station` says where it sits; the search goes to the
address you give, which is a router's (with `.Direct`) or a broadcast address that a router hears.

```blood
fn find_devices_of_one_network(router: std.sys.SocketAddr) -> Vec<bacnet.Device> needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let query = bacnet.Query.everyone().in_network(bacnet.RemoteNetwork.new(42, bacnet.DEFAULT_HOPS)?)
    bacnet.search_for(router, .Direct, query, 3_000_000_000)?
}
```

Routers do not forward broadcasts, so a host on a subnet without a router to the devices cannot find them this way. A
BBMD (annex J) can: a host that is **registered with a BBMD as a foreign device** sends its Who-Is to the BBMD
(Distribute-Broadcast-To-Network), which broadcasts it in its own network and to the other BBMDs; the answers come back
as Forwarded-NPDUs, or direct, and `search_through` lists them as `search_for` does.

```blood
fn find_devices_through_a_bbmd(mut client: bacnet.Client, own: std.sys.SocketAddr, bbmd: std.sys.SocketAddr) -> Vec<bacnet.Device> needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let registration = client.register_foreign_device(own, bbmd, 60)?
    let query = bacnet.Query.everyone().in_range(bacnet.InstanceRange.new(1000, 2000)?)
    let devices = bacnet.search_through(mut registration, query, 3_000_000_000)?
    client.unregister(registration)?
    devices
}
```

- `register_foreign_device(own, bbmd, time_to_live)` asks the BBMD to forward broadcasts to `own`, which is this
  host's address **as the BBMD sees it** (after a NAT, the outside address). A time to live is 1 to 65,535 seconds.
  The BBMD may refuse (`Error.BbmdRefused { code: RESULT_REGISTER_REFUSED }`: it takes no foreign devices, or its table is
  full) or stay silent (`NoAnswer`). A result counts only when it comes from the BBMD that was asked, from that
  address; anything else is ignored. Registration is made only when you call it.
- **Renewal is a step you call.** There is no thread. `client.keep_registered(mut registration)` registers again when
  half of the time to live has passed (`registration.is_due()`) and says whether it did; call it between other work
  at least that often. A renewal that fails leaves the registration as it was.
- **When the renewal is missed:** the BBMD forgets the host once the time to live and its grace period of 30 seconds
  are over, and then forwards no broadcast to it. `search_through` does not wait for that: once the time to live has
  passed it fails with `Error.Expired` and sends nothing (`registration.remaining_ns()` is 0). If the BBMD has
  forgotten the host earlier (a restart), the search fails with `Error.BbmdRefused { code: RESULT_DISTRIBUTE_REFUSED }`
  and marks the registration as forgotten (`search_through` takes it as `mut`), so the next `keep_registered` registers
  again at once, however much of the time to live is left.
- `client.unregister(registration)` deletes the host's own entry (Delete-Foreign-Device-Table-Entry) when the program
  is done. If the BBMD has no such entry it refuses with `RESULT_DELETE_ENTRY_REFUSED`.
- `client.read_broadcast_table(bbmd)` and `client.read_foreign_table(bbmd)` give a BBMD's two tables, for diagnosis. A BBMD may
  keep them to itself (`BbmdRefused`). Nothing writes a table. A table of more than 149 entries does not fit the 1500
  octets that are received; it fails with `Error.TooLarge`.
- What arrives from the network stays untrusted: the length of every frame and of every table entry is checked, a
  broken frame is ignored, and a BVLC-Result counts only from the BBMD asked and only if it is an answer to the
  request in hand.

## Which routers, and which device has an object

`bacnet.search_routers(target, delivery, network, wait_ns)` sends a Who-Is-Router-To-Network (a local broadcast with
`.Broadcast`, a frame to one router's address with `.Direct`) for every network, or for the one `network` you name
(1 to 65,534; another number fails with `Error.OutOfRange` and nothing is sent). It collects the I-Am-Router-To-Network
answers within `wait_ns`: each router once, in the order of its first answer, with all the networks it named
(ascending, each once). A search for one network lists only the routers that name it. A router that could not pass a
message on says so with Reject-Message-To-Network; that is a result, `Routers.rejections` (`Rejection.show()` says it in
words), not an error.

```blood
fn list_routers(wait_ns: u64) -> bacnet.Routers needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    bacnet.search_routers(std.sys.SocketAddr.v4(bacnet.LIMITED_BROADCAST, 47808), .Broadcast, .None, wait_ns)?
}
```

`bacnet.find_object(target, delivery, query, sought, wait_ns)` is Who-Has: `Sought.Object(id)` asks for an object by its
identifier, `Sought.Named(name)` by its name (not empty, at most `MAX_SEARCH_NAME_OCTETS`, 255). The `Query` is the one of
a search for devices: a range of instances, and one remote network. The result is each device that answers with an
I-Have, once for each object, ordered by instance, with the object and the name the device gives it. An answer for
something else than was asked, or from a device outside the range or the network, is not listed. A device often answers
by broadcast (as with a search), so the `Wire` has to hear broadcasts.

```blood
fn who_has_this_name(target: std.sys.SocketAddr, name: str) -> Vec<bacnet.Holder> needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    bacnet.find_object(target, .Broadcast, bacnet.Query.everyone(), bacnet.Sought.Named(name.clone()), 3_000_000_000)?
}
```

Answers are untrusted: at most 1,024 routers (and as many rejections), 65,534 networks of one router, and 4,096 holders are
kept, and a frame that cannot be read is skipped. `bacnet.ObjectId.parse` reads "analog-input,1", "analog-input 1" and
"0,1" (and gives `.None` for any other text), which is how the example tells an object from a name.

## Several devices at once

A request after the other is slow when devices are silent: a search that lists twenty devices of which every one
is silent when asked for its name took three attempts of a second each, twenty times. `Client.name_devices`,
`Client.read_at_once` and `Client.read_next_entries_at_once` ask many devices at the same time over the one `Wire`:

- **One request open per device.** A controller is weak; it is never asked a second thing before it answered the first
  (or its attempts ran out). Several reads of one device go one after the other, beside the reads of the others. Devices
  behind one router share its address and are told apart by their station.
- **At most `client.devices_at_once` devices at the same time**, 8 unless you change it (`DEFAULT_DEVICES_AT_ONCE`; 0 is
  taken as 1). A device with a request open, silent ones included, counts.
- **A silent device holds up only itself.** Its attempts (`Options`) run beside the others; the others are answered
  while it is waited for. The twenty silent devices cost three waves of three seconds (8 + 8 + 4), not a minute.
- **Each answer goes to the request it belongs to**, matched by the address, the station and the invoke ID (and, as
  before, by what was asked); a stray, late or foreign datagram is dropped. Segmented answers are put together as before.
- A device that refuses, is silent or cannot be sent to fails only its own reading (`Outcome.Failed`, `Problem`,
  `DeviceEntries.interrupted`); only a broken socket fails the call.

```blood
fn name_many_devices(mut client: bacnet.Client, devices: Vec<bacnet.Device>) -> Vec<bacnet.Named> needs { bacnet.Wire } fails { std.sys.IoError } {
    client.devices_at_once = 4
    client.name_devices(devices)?
}

fn read_entries_of_many_devices(mut client: bacnet.Client, mut jobs: Vec<bacnet.DeviceEntries>) needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let finished = false
    while !finished {
        client.read_next_entries_at_once(mut jobs, bacnet.OBJECTS_PER_REQUEST)?
        finished = true
        for job in jobs { if !job.is_finished() { finished = false } }
    }
}
```

`read_at_once(reads)` gives the `Outcome` of each `DeviceRead` in order. `read_next_entries_at_once(mut jobs, per_request)` is one step: it
asks every unfinished `DeviceEntries` for its next `per_request` objects with one ReadPropertyMultiple, and adds the
entries to the job, so the caller can show them as they come and stop between steps. A device that stays silent is
`interrupted` with `Error.NoAnswer`; one that refuses, is known to take no ReadPropertyMultiple, or whose request does not
fit its APDU is read by `read_entry_batch` after the others have been asked. That fallback is one device after the other, and the
one-device functions are also the ones that find out whether a silent device merely drops ReadPropertyMultiple.

**Why this design.** There is no thread and no task: one loop in the caller's call holds the open requests (at most the
limit), waits for the next datagram or for the nearest end of an attempt, and hands the datagram to the request that waits for
that sender. It is the simplest thing that works over any `Wire`, also the in-memory one with its virtual clock (so the tests
are exact: they check how many devices were open at once and that no device was asked twice), because the only
thing it needs from the network is `receive` with a timeout. Tasks sharing one socket would need an
arrival to be routed to the right task, which is this loop, plus a socket layer that can be shared. The request after the other of today's
functions and the loop use the same code for one open request (the segments, the acknowledgements, the times), and
nothing about the functions of today changed. What is not done at once is whatever needs a decision in the middle (the
halving and the single reads of `read_many`): re-writing those as steps would have been a second implementation of the
same rules, so they stay with the one-device functions.

## Read from a device

A `Client` numbers the requests of one `Wire`; create it once (inside the `provide` block, because the first
invoke ID comes from the `Wire`'s clock) and pass it on as `mut client` to everything that asks. Timeout and attempts
are in `client.options` (default: one second, three attempts). While an answer comes in segments,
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
`id.instance()` read them back.

Many properties of many objects go in one request with `client.read_many`, which gives, for each object and
property, either the values or the error the device refused with; one refused property does not spoil the others.

```blood
fn read_name_and_value(mut client: bacnet.Client, device: bacnet.Device, object: bacnet.ObjectId) -> Vec<bacnet.ObjectResult> needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let properties: Vec<bacnet.PropertyRef> = [bacnet.PropertyRef { property: bacnet.PROPERTY_OBJECT_NAME, index: .None }, bacnet.PropertyRef { property: bacnet.PROPERTY_PRESENT_VALUE, index: .None }]
    client.read_many(device, [bacnet.ReadSpec { object, properties }])?
}
```

`read_many` adapts to the device: when it rejects ReadPropertyMultiple as an unrecognized service, or refuses it
with the error "service request denied" of the class services, the properties are read one by one, and the
device is not asked for it again by this `Client`; after any other refusal they are read one by one this
time, and the next request asks for ReadPropertyMultiple again; when the answer
does not fit in one APDU and the device cannot segment it (an Abort for a buffer overflow or for
segmentation not supported), or is more than `MAX_ANSWER_OCTETS`, the request is halved again and again. `PROPERTY_ALL`, `PROPERTY_REQUIRED` and
`PROPERTY_OPTIONAL` are never read one by one (the standard allows only ReadPropertyMultiple for them): when
that is not possible, they fail in their `Outcome`, with `TooLarge` when the answer is too large. When a device does not answer a ReadPropertyMultiple, has not answered one before, and does answer a read
of one of the properties, it is taken as one that drops the service (or the large request) and is read one by one,
and not asked for the service again, as after a reject; a silent device costs that one read more. One lost
answer of a device that has answered ReadPropertyMultiple before does not count against it. `read_many` fails
only with `NoAnswer` (or an `IoError`).

For a device whose I-Am you do not receive, `client.identify(address)` asks it which device it is. To list a
device, `client.list_objects(device)` reads the object list (whole, or index by index when the device
cannot send it in one piece or fails otherwise) and `client.read_entries(device, objects, per_request)` gives each
object with its name and present value, `per_request` objects in a request (`OBJECTS_PER_REQUEST` is a good
start); `client.read_next_entries(device, mut cursor, per_request)` with an `EntryCursor` does it batch by batch, so a
program can show lines as they come; requests are kept within the device's maximum APDU (`Device.max_apdu`, 480
octets when unknown) and `Options.max_apdu` says how large an answer may be before the device segments it. A
refusal of one object is kept in the entry's `problems` and the list goes on. `client.count_objects(device)`
and `client.read_entry(device, index)` (index from 1) do the same one object at a time.

Reading that shows its progress and can be stopped: `list_objects` and `read_entries` are loops over steps that
a program can run itself. `client.read_next_objects(device, mut cursor)` with a `ListCursor` does the next piece of
the object list: first the whole list in one request, and when the device cannot give that, the length and then
32 indexes at a time with ReadPropertyMultiple (one index at a time when the device does not take it), so a long
list takes few requests. After each step `cursor.objects` holds the objects known so far, `cursor.total` the length
once the device has told it, and `cursor.problems` the refused indexes, each with its index. A program stops by not
calling again; when a call fails, the cursor keeps what it has, and calling again goes on from there. For the
entries, `client.read_entry_batch(device, mut cursor, per_request)` gives an `EntryBatch`: the entries read and,
when the device stopped answering in the middle of the batch, `interrupted` (the entries before it are in
`entries`, the cursor stands behind them, and the next call goes on without a gap or a repeat). A device without
ReadPropertyMultiple is read one object at a time after the first batch, so a program can stop after each object.
A step is mostly one request, but not always: a device whose maximum APDU is small gets the 32 indexes split
into several requests, an answer that is too large for the device is halved again and again, the first step of a
device that turns out not to take ReadPropertyMultiple reads up to 32 indexes (or `per_request` objects, two
reads each) one by one, and a silent device gets the second try of the length. A device that refuses
ReadPropertyMultiple with an error that is not taken as "unsupported service" (see `read_many`) costs 1 + 32
requests in every step, because it is asked for the service again each time. The example `read` shows the progress of the list on stderr.
`client.name_devices(devices)` names the result of a search.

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
| `BadMessage { why }` | the answer cannot be read, or does not say what was asked |
| `OutOfRange` | a range of instances, a network, a hop count or a time to live that cannot be used, or an address that is not IPv4 where one is needed; nothing is sent |
| `BbmdRefused { code }` | a BBMD answered with a BVLC-Result that is not a success; `code` is one of the `RESULT_...` constants |
| `Expired` | the time to live of a foreign device registration has passed (see above); nothing is sent |

`error.show()` gives a sentence for a person. `parse` fails with `BadMessage` (a struct) for a frame that
breaks the encoding; input from the network never crashes the program.

## Test without a network

The network is the service `Wire` (send, receive, clock). Write a layer that answers from memory and
`provide` it in a test; the tests of this repository do that (`memory_wire_tests.blood`, with devices in
`simulated_device_tests.blood`), including lost, late, repeated and foreign answers. Time can be
virtual too, since `Wire.now()` is part of the service.

Encoding and decoding need no `Wire` at all: `who_is(.Broadcast)` and `read_property(...)` give the bytes,
`parse(frame)` reads what came back.

## The network layer

`Wire.Udp(bind, port, broadcasts)` opens one socket on `bind`:`port` to send from and receive answers.
Linux gives a socket bound to one address no broadcasts, and devices may answer a search by
broadcast, so for a search the layer opens more sockets bound to the broadcast addresses themselves:
`.Limited` hears 255.255.255.255, `.Subnet(address)` also the subnet's broadcast address, which
**you** give. `.Unheard` opens none and is enough for reading from known devices.

- The port is not shared (no `SO_REUSEADDR`). A second program, or a second layer, on the same address and
  port fails to open with an `std.sys.IoError` of kind `.Other { code: std.os.EADDRINUSE }`.
- A broadcast socket hears only broadcasts to its address, so a search does not list devices of other
  networks reached through the subnet's broadcast address. A broadcast to 255.255.255.255 is heard whichever
  interface it came in on; use the subnet's address to be sure.
- Every layer that hears broadcasts listens on 255.255.255.255, so two searches of one host on the same port
  collide there even from different own addresses: the second fails like a port in use, and the example says
  so. Run searches one after the other. Reading (`.Unheard`) does not collide.
- With `bind` set to 0.0.0.0 the socket hears everything already, from every interface, and
  `broadcasts` has no effect.

## The example program

`examples/reader` is a workspace member that uses only the public functions:

```sh
export PATH="$HOME/.blood/bin:$PATH"
blood build bacnet_reader.main -o bacnet_reader

# find devices (Who-Is; broadcast by default), one line per device: instance, name, address, network
bacnet_reader scan [--target IP] [--unicast] [--bind IP] [--broadcast IP] [--port N] [--wait S]
                   [--from N] [--to N] [--network N [--hops N]] [--bbmd ADDRESS [--ttl S]]

# list the routers that answer, one line per router: address, the networks it reaches (a rejection is a line on stderr)
bacnet_reader routers [--target IP] [--unicast] [--bind IP] [--broadcast IP] [--port N] [--wait S] [--network N]

# find the devices that have an object (Who-Has), one line per device: instance, address, network, object, name
bacnet_reader find NAME|TYPE,INSTANCE [--target IP] [--unicast] [--bind IP] [--broadcast IP] [--port N] [--wait S]
                   [--from N] [--to N] [--network N [--hops N]]

# show a BBMD's tables, one line per entry: "bdt" address mask, "fdt" address time-to-live seconds-left
bacnet_reader bbmd ADDRESS [--bind IP] [--port N]

# list the objects of one device: type and instance, name, present value
bacnet_reader read ADDRESS [--bind IP] [--port N] [--batch N] [--one-by-one] [--max-apdu N]
```

- Output is tab-separated on stdout; counts and warnings go to stderr.
- `scan` ends with a column for the network number, empty unless the device sits behind a router.
  With `--unicast` the Who-Is goes as a frame to one device (use it with `--target` set to a device's address).
  Without `--bind` (0.0.0.0) the scan hears everything that reaches the port. With `--bind` it hears only
  what is sent to the own address and broadcasts to 255.255.255.255 and to the address of `--broadcast`, which
  is the subnet's broadcast address (never guessed) and also the default `--target`. Many real devices
  answer to the subnet's broadcast address, so `scan --bind IP --broadcast IP` is the usual form; without
  `--broadcast` the program says on stderr that those answers are not heard. `--target` only says where
  the search goes (a device, or a directed broadcast into another subnet) and never changes what is heard;
  `--unicast --broadcast` sends to one device and still hears broadcast answers. `--wait` is at most 3600 seconds.
- `--from` and `--to` ask only the devices of that range of instances (the one left out is the end of all instances).
  `--network N` directs the search at the network N behind a router (`--target` says where it goes: the router's
  address with `--unicast`, or a broadcast address the router hears); `--hops` is how many routers it may cross.
  `--bbmd ADDRESS` (or `ADDRESS:PORT`) searches as a foreign device: it registers with the BBMD, searches through it for
  `--wait` seconds, and deletes its entry again. It needs `--bind` with this host's address as the BBMD sees it, and
  hears nothing else; `--ttl` (60 s) only matters when the entry cannot be deleted. The search is one request, so
  the registration is not renewed. `bbmd` prints a BBMD's tables; a table the BBMD does not give is said on stderr
  and makes the exit code 1.
- `routers` and `find` take the options of `scan` that say where the question goes and what is heard (`--target`, `--unicast`,
  `--bind`, `--broadcast`, `--port`, `--wait`). `find` reads its argument as an object when it is `TYPE,INSTANCE` with a
  type name (`analog-input,1`) or a number (`0,1`), else as a name. `routers --network N` asks for one network. A router
  that refuses is said on stderr in words. `scan` names the devices of its search many at a time.
- A device that answers the search but not the read of its name is listed with an empty name and a
  warning on stderr; the others follow. Control characters in names from devices are shown as spaces.
- `read` asks device instance 4194303 for its object identifier, reads the object list (index by index
  if the device cannot send it whole), then asks for the names and present values 20 objects at a time
  with ReadPropertyMultiple (`--batch N` for another number). An object without a present value shows an
  empty field. `--one-by-one` reads as the first version did: the length, each index, and each
  property in a request of its own. `--max-apdu N` is the largest answer in octets that the device may send
  in one piece (`Options.max_apdu`, default 1476); a device with more to say sends segments. `--bind` and
  `--port` are as for `scan`.
- Requests for one read of the same device (counted as packets sent, in `tests/simulators.sh`):

  | Device | Objects | `read` | `read --one-by-one` |
  |---|---|---|---|
  | bacnetio plant | 26 | 4 | 80 |
  | bacnetio controller | 181 | 12 | 545 |
  | bacnet-stack server | 72 | 6 | 218 |

  Each count includes the request that asks the device which one it is.
- `read` does not reach devices behind a router yet: it needs the device's own IP address.
- A request without an answer is sent three times, a second apart; then the program says so and exits
  with code 1. A port in use is reported in plain words, also with code 1.
- Values are shown as the device sends them: binary and multi-state values are numbers, reals as
  `21.5` or `35.0`, no units.

## Test

```sh
blood check && blood lint && blood test     # unit tests, about 1.5 s cold
tests/simulators.sh                         # against the simulators, about 45 s
```

The unit tests cover tags, values, frames (byte sequences written out from ASHRAE 135), cut-off
frames, hostile lengths and random frames, the client's search and read over an in-memory network, and
the examples of this README, which a test compares with the code here word for word.

`tests/simulators.sh` builds the example and runs two parts side by side, each in a network namespace of its own:
`tests/devices.sh` and `tests/subnets.sh`. The first starts `simulated_plant` (device 1001 AHU-01) and
`simulated_controller` (device 21) from `~/.cache/bacnet-blood-simulators/debug`, and the server of
bacnet-stack 1.8.0 (C, device 3001, `~/.cache/bacnet-stack/bin/bacserv`, run as a program; `BACNET_STACK=DIR`
points to another folder), in a network namespace of its own (`unshare -Urn`, nothing reaches a real
network) and compares what `scan` and `read` show with what `bacnetio read --csv` shows. The checks of the
three devices run side by side. `read` is also run with `--batch 1`, `--batch 500` and `--one-by-one`, which
must list the same objects, and its requests are counted. It also checks a real broadcast I-Am sent with `socat` (which the
script needs), that a second program on the same port fails in plain words, that a device on another
network is not listed, and that `read` works while another program holds the broadcast address. How the
values are compared is written at the top of that script. It fails when the simulators are missing;
`BACNET_SIMULATORS=DIR` points to another folder.

`tests/subnets.sh` builds three subnets joined by a router (`ip_forward`, which does not forward broadcasts) and runs
two servers of bacnet-stack 1.8.0, the first of which is a BBMD as well (it was built with BBMD support; no
source was read): devices 3003 (the BBMD) and 3004 in the far subnet. It checks that a plain search from the host's
subnet finds nothing (and that the same search from the router, in the far subnet, finds both devices, so the silence is
not a broken search), that `scan --bbmd` finds both, with and without a range, that the entry is deleted at the end,
that `bbmd` shows an entry registered by hand with its time to live (the BBMD counts 30 seconds of grace more) and the
Broadcast Distribution Table, that a silent BBMD is reported, that out-of-range input is refused, and that the frame of
a search of one remote network, with hops and a range, the question for routers to one network and the Who-Has for a name arrive as the
standard encodes them, and that the reader deletes its entry at the BBMD right after the search, also when its output cannot be
written (`/dev/full`) and when the search fails (a BBMD of `socat` and a shell script that registers the host and refuses to
distribute). The router program of bacnet-stack is not built here (only its server), so there is no independent BACnet router: `routers` is checked against a
router made of `socat` and a shell script, which proves what the reader sends, hears and shows, not that the standard is read right;
that is for the unit tests with the bytes of the standard. Who-Has is checked against the independent implementations: the controller of
bacnetio and the server of bacnet-stack answer `find` by name and by identifier. Answers from behind a router are covered by the unit tests only. Both servers answered the search
directly, not as Forwarded-NPDU: the relaying of an answer by the BBMD is covered by the BBMD in memory
(`memory_bbmd_tests.blood`), which accepts, refuses, stays silent, forgets and lets a registration run out.

The bacnet-stack server does not send segments: it answers a request that does not fit one APDU with an Abort
for "segmentation not supported", also when built with `make server-segmentation`, so against it the reader
meets the fallbacks (the request halved, the object list index by index, single reads). The bacnetio plant
(device 1001, Segmentation::BOTH) does send them, with a window of 1, as soon as an answer is larger than the maximum APDU
the request names: the script reads it with `read --max-apdu 50`, compares the objects with the unsegmented
read and checks on the interface that segments and SegmentACKs went to and fro. Losing, repeating and never
ending segments is covered by the unit tests (`segment_tests.blood`, and the in-memory plant of
`simulated_multiple_tests.blood`).

## Layout

| File | What it holds |
|---|---|
| `tag.blood` | BACnet's tagged encoding (private) |
| `value.blood` | `ObjectId`, `Value`, and their text |
| `message.blood` | frames, network header, Who-Is, I-Am, ReadProperty, SegmentACK and the answers |
| `multiple.blood` | ReadPropertyMultiple: the request and its answer |
| `segment.blood` | putting the segments of an answer together |
| `error.blood` | `Error` |
| `wire.blood` | the `Wire` service and its UDP layer `Wire.Udp` |
| `query.blood` | `Query`, `InstanceRange`, `RemoteNetwork`: what a search asks |
| `bvlc.blood` | the BACnet/IP functions of a BBMD and a foreign device, as bytes |
| `foreign.blood` | `Registration`, `search_through`, the BBMD tables |
| `client.blood` | `Client`, `Options`, `search`, reading one property and many |
| `entries.blood` | the object list and a line for each object |
| `router.blood` | routers: Who-Is-Router-To-Network and its answers |
| `who_has.blood` | Who-Has and I-Have |
| `several.blood` | reading from several devices at once |
| `examples/reader` | the command line |
| `*_tests.blood`, `tests/` | tests; `memory_wire_tests.blood`, `simulated_device_tests.blood` and `simulated_multiple_tests.blood` are the in-memory network and its devices, `memory_bbmd_tests.blood` a BBMD in memory, `memory_crowd_tests.blood` many devices that answer in their own time (or not) and a record of what the client did, `memory_heard_tests.blood` a fixed list of answers; `readme_tests.blood` holds the README's code |

The protocol files know no sockets and no output. The client knows only the `Wire` service.

## What Blood is like so far

Facts from building this with Blood 0.0.25 on Linux x86-64, about 2900 lines including tests and the example.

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
- **Missing or awkward in the library**: `SO_REUSEADDR` can only be set through `std.os.Libc.setsockopt`,
  which forces `ffi: Ffi {}` on the package and on everyone who adds it. That was the way the first
  version listened for broadcasts; it also shared the port with other programs. Binding the second
  socket to the broadcast addresses needs neither (see below); `std.os.Fd` is linear, so a list of sockets cannot be
  closed in a `for` loop (two named sockets are used); no UDP receive with a timeout (a poller is opened, registered and
  waited on for every datagram); no `to_str` on integers (interpolation does it); `Vec` has no
  non-failing `remove`; I found no way to let `std.sim.SimNet` answer a request from a scripted
  device in a single thread, so the tests use a layer of their own; `--help` prints
  `Usage: command <COMMAND>` instead of the program's name.
- **Library packages**: a repository can be a workspace and its root package at once
  (`workspace.blood` with `members: [".", "examples/reader"]`); `caps` in `package.blood` bound what the
  package may provide, and a dependent names them again in `Dep { caps }`. Fields can be
  marked `pub` or `priv` one by one, so `Client` keeps its invoke counter to itself. A struct with a
  counter must not be `@derive(Copy)`: list it under `"affine"` in `blood-lint.json`. A layer's `let`
  needs a type, and a call argument inside a layer must be a parameter or an earlier `let`, so
  `limited_address(broadcasts)` has to be bound to a name first. A test that reads a file needs
  `test_caps: [.Fs]`. There is no constant for 255.255.255.255; `std.sys.Ipv4Addr { addr: 0xffff_ffff }`
  does it.
- **Sockets**: on Linux a socket bound to 255.255.255.255 or to a subnet's broadcast address hears only
  broadcasts sent to that address and shares nothing with a socket bound to a unicast address on
  the same port, so no `SO_REUSEADDR` is needed. A socket bound to 0.0.0.0 would clash with
  both. One limit: a broadcast to 255.255.255.255 is heard whichever interface it arrived on (there is no
  `SO_BINDTODEVICE` in `std`), so a search on a host with several networks can still hear a limited
  broadcast of another network; use the subnet's broadcast address to be sure. A port in use shows as
  `IoKind.Other { code: std.os.EADDRINUSE }`.
- **What worked well**: `@derive(cli.Command)` on an enum gives sub-commands, defaults and help from a few
  lines; services and layers (`Wire`) made the client testable without a mocking library; random
  tests with `std.Tape` run 2000 seeds of three tests in 1.5 s; bounds checks turn a missed length check into a trap
  at once, so the hostile-length tests mean something.
