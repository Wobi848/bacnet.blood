# Reading from a device

Part of the [README](../README.md).

A `Client` numbers the requests of one `Wire`; create it once (inside the `provide` block, because the first
invoke ID comes from the `Wire`'s clock) and pass it on as `mut client` to everything that asks. Timeout and attempts
are in `client.options` (default: one second, three attempts). A caller writes only what differs:
`Options { attempts: 5 }` has the defaults for the rest. While an answer comes in segments,
`Options.segment_timeout_ns` (Tseg of clause 5.4, default two seconds) says how long the next segment is
waited for (four times it) and how long the whole answer may take (64 times it).

```rust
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

```rust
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
| `TooLarge` | a table of a BBMD that does not fit one frame (over 149 entries); the answer is more than `MAX_ANSWER_OCTETS`, or the device cannot send it; a request that names `PROPERTY_ALL` and the like among more properties than one APDU holds; an object list of more than `MAX_LISTED_OBJECTS` objects; a station address of more than 255 octets (nothing is sent); a write that does not fit the device's APDU (nothing is sent) |
| `Unreachable` | the socket refuses to send to the device's address (no route, port 0): only the reading of that device fails; an error of the socket itself is an `std.sys.IoError` |
| `BadMessage { why }` | the answer cannot be read, or does not say what was asked |
| `OutOfRange` | a range of instances, a network, a hop count or a time to live that cannot be used, or an address that is not IPv4 where one is needed; for a write also a priority outside 1 to 16, the wildcard device as the object, and a device that is a broadcast, a multicast, an unspecified address or a whole network; nothing is sent |
| `Unwritable { what }` | a value that cannot be written as it is ([writing](writing.md#what-is-written)); nothing is sent |
| `BbmdRefused { code }` | a BBMD answered with a BVLC-Result that is not a success; `code` is one of the `RESULT_...` constants |
| `Expired` | the time to live of a foreign device registration has passed ([other subnets](other-subnets.md)); nothing is sent |

`error.show()` gives a sentence for a person. `parse` fails with `BadMessage` (a struct) for a frame that
breaks the encoding; input from the network never crashes the program.

