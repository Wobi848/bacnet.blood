# Being a device

Part of the [README](../README.md). **BACnet/IP has no authentication: whoever reaches the port can read the device,
subscribe to it and write what the program made writable.** Make nothing writable that must not be changed from the
network, and keep the port off networks you do not trust.

A program offers a device and a few values with `bacnet.Server`: others find it with Who-Is and Who-Has, read it with
ReadProperty and ReadPropertyMultiple, write it with WriteProperty and follow it with SubscribeCOV. `examples/device`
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
(inactive) or 1 (active). `units` is the number of `unit_name` and matters for analog objects. `set_value` changes
the Present_Value of an input or a value, `present_value` reads it. The present value given for an output is its
Relinquish_Default; its priority array starts empty, and `set_value` refuses an output. A server holds 256 objects,
with names that are unique, the device's included.

Every object has Object_Identifier, Object_Name, Object_Type, Present_Value, Status_Flags (all false), Event_State
(normal), Out_Of_Service (false) and Property_List; analog ones Units and COV_Increment (`cov_increment`, 0 unless
said), binary inputs and outputs Polarity (normal), outputs Priority_Array and Relinquish_Default, and any with a
description Description. The device object has the properties the standard requires of it and
Active_COV_Subscriptions, with Protocol_Revision 14, Segmentation_Supported none and Database_Revision growing with
every object added.

## Written

Only the Present_Value of an object with `writable: true` is taken, never of an input. An analog object may name a
`lowest` and a `highest` value; a write outside them is refused (they do not bind `set_value`). There is no way to
reject a write after the fact.

- An output is commanded at a priority from 1 to 16 (16 when the write names none); the highest one that holds a
  value decides, Null releases one, and with none the Relinquish_Default is the value. Priority 6 is reserved by the
  standard for minimum on and off times and refused.
- A value object has no priority array: the value is written, a priority is ignored and Null is refused.
- The errors are write-access-denied, value-out-of-range, invalid-data-type, unknown-object, unknown-property and
  property-is-not-an-array.

`serve` hands each accepted write to the program as a `ServerWrite`: the object, the value, the priority, what the
Present_Value is now and the address it came from (which can be forged). At most 64 wait; then the oldest is dropped,
and `present_value` still says what holds. A client that did not hear the answer writes again, and the program is told
again.

## Followed

SubscribeCOV is taken for every object but the device, confirmed or unconfirmed, for 1 second to 8 hours; a subscription without an
end only with `ServerOptions.endless_subscriptions`. A subscriber is told the Present_Value and the Status_Flags at
once and then when the value changes, an analog one by at least its COV_Increment, **at most once a second** for one
subscription (a value that changes back within that second is not told). A confirmed notification is sent again three
times, 3 seconds apart, and then given up: **the subscriber then has an old value until the next change**; until its answer no further one is sent for that subscription.
Notifications go out in `serve` and, beside a client, while the client waits: a value that `set_value` changes is sent
then. SubscribeCOVProperty is not served.

## What is answered, and to whom

| Request | Answer |
|---|---|
| Who-Is, Who-Has that mean this device | I-Am, I-Have: broadcast when the request was broadcast, else to who asked; behind a router, to the router for that station |
| ReadProperty, ReadPropertyMultiple (ALL, REQUIRED, OPTIONAL) | the values, or the error of the object or property; the device's wildcard instance is taken |
| WriteProperty | a SimpleACK, or the error ([written](#written)) |
| SubscribeCOV | a SimpleACK and a notification, or an error: the object, value-out-of-range for a lifetime, resources for a full table |
| a reply longer than the requester takes (or `max_apdu`) | Abort, segmentation-not-supported; a client then reads a list by index |
| any other confirmed service, WritePropertyMultiple among them | Reject, unrecognized-service |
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
server from flooding others, but **one sender that floods it can use them up**, and nobody else is answered then. No request is kept: each is answered before the next is
read, and an answer is given up as soon as it is too long.

No conformance is claimed: nothing is tested by a laboratory, and the lists of properties were not compared with
the text of the standard. It is tested against bacnetio and, where built, the client programs of bacnet-stack
([testing](testing.md)).
