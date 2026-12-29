# Being a device

Part of the [README](../README.md). A program offers a device and a few values with `bacnet.Server`: others find it
with Who-Is and Who-Has and read it with ReadProperty and ReadPropertyMultiple. **Nothing can be written or subscribed
yet** (the [plan](device-plan.md) says what comes next). `examples/device` is a small program around it.

```rust
fn be_a_sensor(own: std.sys.SocketAddr, everyone: std.sys.SocketAddr, vendor: u16, rounds: u64) needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error, bacnet.ObjectIdError } {
    let server = bacnet.Server.new(bacnet.ServerOptions { instance: 4321, name: "Boiler room", vendor_identifier: vendor, model_name: "Sensor", firmware_revision: "1", application_software_version: "1", address: own, broadcast: everyone })?
    defer bacnet.Server.close(move server)
    let temperature = bacnet.ObjectId.new(0, 1)?
    server.add(bacnet.ServerObject { id: temperature, name: "Room temperature", present_value: .Real(21.5), units: 62 })?
    server.announce()?
    for _ in 0..rounds {
        server.serve(1_000_000_000)?
        server.set_value(temperature, .Real(21.7))?
    }
}
```

The program provides the `Wire`: `bacnet.Wire.Udp(own, 47808, .Subnet(broadcast))` with the broadcast address of its
subnet, so that it hears Who-Is. The library has no thread: while nothing calls `serve`, nobody is answered, and a
peer sends again or gives up. `vendor` is the identifier ASHRAE assigned to you; there is no default. A `Server` is a
handle that has to be closed.

## Objects

Analog Input, Output and Value take a `Value.Real`; Binary Input, Output and Value a `Value.Enumerated` of 0
(inactive) or 1 (active). `units` is the number of `unit_name` and matters for analog objects. `set_value` changes
the Present_Value of an input or a value. The present value of an output is its Relinquish_Default, given when it is
added; its priority array is empty. A server holds 256 objects, with names that are unique, the device's included.

Every object has Object_Identifier, Object_Name, Object_Type, Present_Value, Status_Flags (all false), Event_State
(normal), Out_Of_Service (false) and Property_List; analog ones Units, binary inputs and outputs Polarity (normal),
outputs Priority_Array and Relinquish_Default, and any with a description Description. The device object has the
properties the standard requires of it, with Protocol_Revision 14, Segmentation_Supported none and Database_Revision
growing with every object added.

## What is answered, and to whom

| Request | Answer |
|---|---|
| Who-Is, Who-Has that mean this device | I-Am, I-Have: broadcast when the request was broadcast, else to who asked; behind a router, to the router for that station |
| ReadProperty, ReadPropertyMultiple (ALL, REQUIRED, OPTIONAL) | the values, or the error of the object or property; the device's wildcard instance is taken |
| a reply longer than the requester takes (or `max_apdu`) | Abort, segmentation-not-supported; a client then reads a list by index |
| any other confirmed service, WriteProperty among them | Reject, unrecognized-service |
| a segmented request | Abort, segmentation-not-supported |

ALL, REQUIRED and OPTIONAL do not return the Property_List. Nothing is sent unasked but the I-Am of `announce`.

## A client in the same program

`Wire.Serving(server)` goes between the client and the network: `provide { bacnet.Wire.Udp(..), bacnet.Wire.Serving(server) }`.
The server answers while the client waits, and every datagram goes on to the client. ConfirmedCOVNotification and
ConfirmedEventNotification are left to the client. A client cannot talk to the server of its own program.

## Limits and safety

**BACnet/IP has no authentication: whoever reaches the port can read the device.** Everything received is untrusted.
A datagram of more than 1500 octets is dropped, as are one from the server's own address or a broadcast address and one from a station behind a router whose
address is longer than 7 octets. A
confirmed request that was broadcast or forwarded by a BBMD is not answered. At most 100 datagrams are sent in a
second, ten of them I-Am and I-Have; the rest are dropped. These bounds hold for all senders together: they keep the
server from flooding others, but **one sender that floods it can use them up**, and nobody else is answered then. No request is kept: each is answered before the next is
read, and an answer is given up as soon as it is too long.

No conformance is claimed: nothing is tested by a laboratory, and the lists of properties were not compared with
the text of the standard. It is tested against bacnetio and, where built, the client programs of bacnet-stack
([testing](testing.md)).
