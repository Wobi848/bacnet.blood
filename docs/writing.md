# Writing to a device

Part of the [README](../README.md). A wrong write moves a valve: this page says what the library does to keep that in
the caller's hands. Nothing is written unless you call `Client.write`, `Client.write_many` or `Client.release`, or one of the functions
that [write a file](files.md#writing-a-file) (`Client.write_file` and its neighbours), which follow the same rules, as does
`Client.restore_device` ([backup and restore](backup.md)).

```rust
fn hold_the_valve_at_half(mut client: bacnet.Client, device: bacnet.Device, valve: bacnet.ObjectId) -> bacnet.WriteOutcome needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    client.write(device, valve, bacnet.PROPERTY_PRESENT_VALUE, .None, [bacnet.Value.Real(50.0)], .Some(8))?
}
```

`Client.write(device, object, property, index, values, priority)` is WriteProperty (ASHRAE 135, clause 15.9). `index` is
the element of an array property, `.None` for the property as a whole. `priority` is `.Some(1)` to `.Some(16)`, 1 the
highest, for an object that has a priority array, and `.None` for one that has not. A write with `.None` to an
object that does have one is taken by the device as priority 16, the lowest. `Client.release(device, object,
priority)` writes Null to the present value at that priority, which takes it back: the device uses the next priority
that holds a value, or the relinquish default. The priority of a release has no default and is not optional.

Schedules and calendars are written by `Client.write_schedule` and `Client.write_calendar` ([schedules](schedules.md#writing)): the
same rules (one attempt, `Unconfirmed` when nothing came, nothing sent that is known to be wrong, no segments), and a report for each request when a write goes in pieces.

## What is written

Null, boolean, unsigned, signed, real, double, octet string, character string (always as UTF-8), bit string, enumerated,
date, time and object identifier: the application types that `Value` reads, in the form the standard gives them, with as
few octets as a number needs. `Value.Tagged`, `Value.Constructed` and `Value.Unsupported` are refused (`Error.Unwritable`):
a context tag says nothing of its type, and what this library does not interpret it does not write. A bit string with more than
7 unused bits, a date with a month, a day or a weekday that does not exist, a time with an hour of 24 or more an empty
list of values and a real or double that is not a number or is infinite are refused too. An octet of a date or time may be 255, "unspecified", and a month 13 or 14 and a day 32, 33 or 34
are the standard's "odd", "even" and "last". Nothing is rounded or cut: a `Real` is written as the 32 bits it is.

## What is refused before anything is sent

| What | The error |
|---|---|
| a priority below 1 or above 16 | `Error.OutOfRange` |
| the wildcard device (instance 4194303) as the object | `Error.OutOfRange` |
| a device at 255.255.255.255, at a multicast or an unspecified address, at an IPv4-mapped or IPv4-compatible IPv6 address (`::ffff:…`, `::a.b.c.d`), at a link-local one without its interface (the scope id), or with a station of the network 65535 or of no address (a whole network) | `Error.OutOfRange` |
| a value that cannot be written as it is, or no value | `Error.Unwritable { what }` |
| a request that does not fit the largest APDU of the device (`Device.max_apdu`, 480 octets if not known) | `Error.TooLarge` |

A write is always one frame to one device (an Original-Unicast-NPDU), never a broadcast and never in segments. Over IPv6
([`Wire.Udp6`](ipv6.md)) the same holds; a node whose virtual address cannot be resolved gets nothing, and the write is
`Unconfirmed` although nothing was sent. The library
cannot tell the directed broadcast of a subnet (192.168.1.255) from the address of a device, because it does not know the mask:
the caller names the device.

## What a write comes to

`Client.write` returns a `WriteOutcome`, or fails:

- `WriteOutcome.Accepted`: the device answered with a SimpleACK for this request, from its address.
- `WriteOutcome.Unconfirmed`: nothing came. **The write is not known to have failed**: the request may have arrived and been
  done, and only the answer been lost. Read the property back before you write again.
- `Error.Device { class, code }`, `Error.Rejected { reason }`, `Error.Aborted { reason }`: the device says it did not write. (An Abort ends the transaction; the standard does not promise for every reason that nothing was done first.)
- `Error.BadMessage { why }`: an answer for this request that cannot be read. It is not taken for an acceptance, and it does not say that nothing was written.

```rust
fn set_and_check(mut client: bacnet.Client, device: bacnet.Device, object: bacnet.ObjectId, setpoint: f32) -> str needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    match client.write(device, object, bacnet.PROPERTY_PRESENT_VALUE, .None, [bacnet.Value.Real(setpoint)], .Some(8))? {
        .Accepted => "accepted"
        .Unconfirmed => "no answer; the property holds ${bacnet.Value.show_list(client.read(device, object, bacnet.PROPERTY_PRESENT_VALUE, .None)?)}"
    }
}
```

## Several writes in one request

`Client.write_many(device, writes)` is WritePropertyMultiple (clause 15.10). `writes` is a list of `PropertyWrite` (object, property, index, values, priority:
the arguments of `Client.write`, and Null at a priority a release), and the answer has one `WriteState` for each, in the order given.
The list goes in as few requests as the largest APDU of the device holds, split between writes and never within one.

```rust
fn set_the_valves(mut client: bacnet.Client, device: bacnet.Device, valves: Vec<bacnet.ObjectId>) -> Vec<bacnet.WriteState> needs { bacnet.Wire } fails { bacnet.Error } {
    let writes = [bacnet.PropertyWrite { object: valve, property: bacnet.PROPERTY_PRESENT_VALUE, index: .None, values: [bacnet.Value.Real(50.0)], priority: .Some(8) } for valve in valves]
    client.write_many(device, writes)?
}

fn has_no_multiple_write(states: Vec<bacnet.WriteState>) -> bool {
    states.len() > 0 && states[0] is .Refused(bacnet.Error.Rejected { reason: 9 })
}
```

A device works through the writes of a request in order and **stops at the first that fails**; its Error PDU names that write (object, property
and element) and the error. So what is known is exactly this:

| `WriteState` | What it says |
|---|---|
| `Accepted` | written: it stands before the write the device named, or the whole request got a SimpleACK |
| `Refused(error)` | not written: the device named this write (`Error.Device`), or rejected the request (`Error.Rejected`: nothing of it was done) |
| `NotDone` | in a request, but the device had stopped at an earlier write: not written |
| `Unconfirmed` | not known, and **not repeated by the library**: no answer, an Abort (the standard does not say that nothing was done first), an answer that cannot be read, a socket that failed, or a first failed write that is not in the request or stands twice in it |
| `NotSent` | never sent, because an earlier request did not end with all its writes accepted |

After such a request nothing more is sent, because the list is in the order the writes have to be done in and a later write may rest on an earlier one; the
rest is `NotSent`. A request is sent `Options.write_attempts` times, as `Client.write` does, and `Unconfirmed` is settled by reading back.
Everything `Client.write` checks before it sends (the priority, the wildcard device, a broadcast address, a value that cannot be written) is checked for **all** writes, by the same
functions, before the first request goes out, and one write that does not fit the APDU alone is `Error.TooLarge` before anything is sent. An empty list sends nothing.

A device that does not have the service rejects it as unrecognized (reason 9), and then every write of that request is `Refused(Error.Rejected { reason: 9 })`, as
`has_no_multiple_write` above tells. The library does not fall back to single writes by itself: a half-done series of requests is something only the caller can judge, so it is the caller who decides.

## Sending again

The standard's client repeats a request that gets no answer (three times, as `Options.attempts` does for reads), always with the same
invoke ID. For a write the default here is **one attempt** (`Options.write_attempts`, 1): a device that did the write and lost the
answer would do it again, and the second write could undo what another writer set in between. The cost of one attempt is an
`Unconfirmed` more often, which the read-back above settles. A caller who knows that nothing else writes there can set
`client.options.write_attempts = 3`. The attempts of a write keep the same invoke ID, and a late answer to an earlier write is never
taken for the answer to the next one, because every request has an invoke ID of its own.

## Tests

The tests write only to simulators. In memory the plant accepts, refuses, rejects, aborts, loses, answers late, answers with the wrong
invoke ID, address or service, and cuts the answer off; `tests/writes.sh` writes to the plant of bacnetio and the server of bacnet-stack
in a network namespace (real, binary and multi-state values), reads the result with `bacnetio` and takes it back ([testing](testing.md));
`tests/ipv6.sh` writes to the server of bacnet-stack over BACnet/IPv6 and releases it. Never try a write on a real device without the OK of the
person responsible for it.
