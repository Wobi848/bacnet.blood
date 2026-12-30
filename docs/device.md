# Being a device

Part of the [README](../README.md). **BACnet/IP has no authentication: whoever reaches the port can read the device,
subscribe to it and write what the program made writable.** Make nothing writable that must not be changed from the
network, and keep the port off networks you do not trust.

A program offers a device and a few values with `bacnet.Server`: others find it with Who-Is and Who-Has, read it with
ReadProperty and ReadPropertyMultiple, write it with WriteProperty and WritePropertyMultiple and follow it with
SubscribeCOV and SubscribeCOVProperty. `examples/device`
is a small program around it.

```rust
fn be_a_thermostat(own: std.sys.SocketAddr, everyone: std.sys.SocketAddr, vendor: u16, rounds: u64) -> Vec<bacnet.ServerWrite> needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error, bacnet.ObjectIdError } {
    let server = bacnet.Server.new(bacnet.ServerOptions { instance: 4321, name: "Boiler room", vendor_identifier: vendor, model_name: "Thermostat", firmware_revision: "1", application_software_version: "1", address: own, broadcast: everyone })?
    defer bacnet.Server.close(move server)
    let temperature = bacnet.ObjectId.new(0, 1)?
    server.add(bacnet.ServerObject { id: temperature, name: "Room temperature", present_value: .Real(21.5), units: 62, cov_increment: 0.5 })?
    server.add(bacnet.ServerObject { id: bacnet.ObjectId.new(2, 1)?, name: "Room setpoint", present_value: .Real(21.0), units: 62, writable: true, lowest: .Some(15.0), highest: .Some(25.0) })?
    server.announce()?
    let written: Vec<bacnet.ServerWrite> = []
    for _ in 0..rounds {
        if server.serve(1_000_000_000)? is .Some(write) { written.push(write.clone()) }
        server.set_value(temperature, .Real(21.7))?
    }
    written
}
```

The program provides the `Wire`: `bacnet.Wire.Udp(own, 47808, .Subnet(broadcast))` with the broadcast address of its
subnet, so that it hears Who-Is. The library has no thread: while nothing calls `serve`, nobody is answered and nobody
is notified, and a peer sends again or gives up. `serve` returns after its time, or sooner with a write. `vendor` is
the identifier ASHRAE assigned to you; there is no default. A `Server` is a handle that has to be closed.

## Objects

Analog Input, Output and Value take a `Value.Real`; Binary Input, Output and Value a `Value.Enumerated` of 0
(inactive) or 1 (active); Multi-State Input, Output and Value a `Value.Unsigned` from 1 to `number_of_states`, which is
1 to 255 and has to be given. `state_text` is empty (the object then has no State_Text) or one text of at most 255
octets for each state. A present value outside the states is refused by `add`, `set_value` and a write. `units` is the number of `unit_name` and matters for analog objects. `set_value` changes
the Present_Value of an input or a value, `present_value` reads it. The present value given for an output is its
Relinquish_Default; its priority array starts empty, and `set_value` refuses an output. A server holds 256 objects,
with names that are unique, the device's included.

Every object has Object_Identifier, Object_Name, Object_Type, Present_Value, Status_Flags (all false), Event_State
(normal), Out_Of_Service (false) and Property_List; analog ones Units and COV_Increment (`cov_increment`, 0 unless
said), binary inputs and outputs Polarity (normal), multi-state ones Number_Of_States and, with texts, State_Text, outputs Priority_Array and Relinquish_Default, and any with a
description Description. The device object has the properties the standard requires of it and
Active_COV_Subscriptions, with Protocol_Revision 14, Database_Revision growing with every object added and
Segmentation_Supported segmented-transmit, with APDU_Segment_Timeout and Max_Segments_Accepted 1 (with
`segmented_answers: 0` it is no-segmentation, and both are absent).

## Written

Only the Present_Value of an object with `writable: true` is taken, never of an input. An analog object may name a
`lowest` and a `highest` value; a write outside them is refused (they do not bind `set_value`). There is no way to
reject a write after the fact.

- An output is commanded at a priority from 1 to 16 (16 when the write names none); the highest one that holds a
  value decides, Null releases one, and with none the Relinquish_Default is the value. Priority 6 is reserved by the
  standard for minimum on and off times and refused.
- A multi-state value or output takes an unsigned number from 1 to the number of states.
- A value object has no priority array: the value is written, a priority is ignored and Null is refused.
- The errors are write-access-denied, value-out-of-range, invalid-data-type, unknown-object, unknown-property and
  property-is-not-an-array.

`serve` hands each accepted write to the program as a `ServerWrite`: the object, the value, the priority, what the
Present_Value is now and the address it came from (which can be forged). At most 64 wait; then the oldest is dropped,
and `present_value` still says what holds. A client that did not hear the answer writes again, and the program is told
again.

WritePropertyMultiple makes its writes one after the other, in the order of the request, each as a WriteProperty would.
**It is not all or nothing:** the first write that is refused ends the request, the error names it (object, property,
element), what came before stays written and is told to the program, and what comes after is not looked at. A request
that cannot be read to its end is rejected and writes nothing, one without a write is rejected (missing required
parameter). One with more than 64 writes is rejected whole (too many arguments).

## Followed

SubscribeCOV is taken for every object but the device, confirmed or unconfirmed, for 1 second to 8 hours; a subscription without an
end only with `ServerOptions.endless_subscriptions`. A subscriber is told the Present_Value and the Status_Flags at
once and then when the value changes, an analog one by at least its COV_Increment, **at most once a second** for one
subscription (a value that changes back within that second is not told). A confirmed notification is sent again three
times (`ServerOptions.apdu_retries`), 3 seconds apart, and then given up: **the subscriber then has an old value until the next change**; until its answer no further one is sent for that subscription.
Notifications go out in `serve` and, beside a client, while the client waits: a value that `set_value` changes is sent
then.

SubscribeCOVProperty follows the Present_Value or the Status_Flags of an object, with the same lifetimes, confirmed or
not. For the Present_Value of an analog object the increment of the subscriber counts, without one the object's
COV_Increment; a notification holds the Present_Value and the Status_Flags. A subscription to the Status_Flags, which
never change here, is told them once and again when renewed. It is a subscription of its own beside a SubscribeCOV of
the same process and object, ends on its own cancellation, and counts in the same table. Another property is refused
(not-cov-property or unknown-property), as are an element (property-is-not-an-array) and an increment that is negative
or not finite (value-out-of-range).

## Long answers

An answer to ReadProperty or ReadPropertyMultiple that is longer than the requester takes in one APDU (or than
`max_apdu`) goes out in segments (clause 5.4) when the request says that it takes them. One segment is sent at a time
and the next after its SegmentACK: the proposed window is 1. Without a SegmentACK the segment is sent again after
`segment_timeout_ms` (2000), `apdu_retries` times (3), and the answer is then given up without a word; an Abort of the
requester ends it at once, and so does a new request with the same invoke ID. A SegmentACK for another segment than
the one on its way changes nothing. Segments go out in `serve` and, beside a client, while the client waits.

An answer has at most 64 segments (fewer when the requester takes fewer) and 65,536 octets. At most
`segmented_answers` (4, up to 16; 0 turns segmentation off) are on their way at once, half of them to one IP address,
and at most 200 segments are sent again or after the first in a second. A request for one more, or an answer too long for the
segments, is aborted with buffer-overflow, so that a client can read a list by index. A segmented *request* is not
taken.

bacnetio and `bacnet_reader` read such answers. The client programs of bacnet-stack 1.8.0, as built by its makefile,
say that they take no segments and are told segmentation-not-supported.

## What is answered, and to whom

| Request | Answer |
|---|---|
| Who-Is, Who-Has that mean this device | I-Am, I-Have: broadcast when the request was broadcast, else to who asked; behind a router, to the router for that station |
| ReadProperty, ReadPropertyMultiple (ALL, REQUIRED, OPTIONAL) | the values, or the error of the object or property; the device's wildcard instance is taken |
| WriteProperty, WritePropertyMultiple | a SimpleACK, or the error ([written](#written)) |
| SubscribeCOV, SubscribeCOVProperty | a SimpleACK and a notification, or an error: the object or property, value-out-of-range for a lifetime or increment, resources for a full table |
| a reply longer than the requester takes (or `max_apdu`) | [segments](#long-answers); without them Abort, segmentation-not-supported, and a client then reads a list by index |
| any other confirmed service | Reject, unrecognized-service |
| a confirmed request whose parameters cannot be read | Reject, other |
| a segmented request | Abort, segmentation-not-supported |

ALL, REQUIRED and OPTIONAL do not return the Property_List. Nothing is sent unasked but the I-Am of `announce` and
the notifications somebody subscribed to.

## A client in the same program

`Wire.Serving(server)` goes between the client and the network: `provide { bacnet.Wire.Udp(..), bacnet.Wire.Serving(server) }`.
The server answers while the client waits, and every datagram goes on to the client. ConfirmedCOVNotification and
ConfirmedEventNotification are left to the client. A client cannot talk to the server of its own program.

## Limits and safety

Everything received is untrusted.
A datagram of more than 1500 octets is dropped, as are one from the server's own address or a broadcast address and one from a station behind a router whose
address is longer than 7 octets. A
confirmed request that was broadcast or forwarded by a BBMD is not answered. At most 100 answers are sent in a
second, ten of them I-Am and I-Have; the rest are dropped, and a write or subscription among them is not done. A server
holds 32 subscriptions, 8 of one IP address, and sends at most 32 notifications a second. Anyone can subscribe with a
forged source, so that the notifications go to someone else, and end
the subscription of another by forging its address: a subscriber should renew in good time. These bounds hold for all senders together: they keep the
server from flooding others, but **one sender that floods it can use them up**, and nobody else is answered then. Each request is answered before the next is read, and an answer
is given up as soon as it is too long; what is kept of one is the answer that is on its way in segments, within the
bounds [above](#long-answers). A forged request that says it takes segments has one segment sent to the forged address
up to `apdu_retries` + 1 times, and holds its place for that long.

No conformance is claimed: nothing is tested by a laboratory, and the lists of properties were not compared with
the text of the standard. It is tested against bacnetio and, where built, the client programs of bacnet-stack
([testing](testing.md)).
