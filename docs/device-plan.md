# Being a device: the plan (0.5.0)

Part of the [README](../README.md); the order of versions is in the [roadmap](roadmap.md). The [tasks](#tasks) are done: a device is found, read, written
and followed ([being a device](device.md)). It says how a program is to offer a device object and a few values that others can find, read and follow.

## Decisions

| Question | Decision | Why |
|---|---|---|
| Own package or part of `bacnet` | part of `bacnet` | Blood 0.0.26 cannot fetch a second package from a subfolder of this repository (`mstp/package.blood` says why). It needs only `.Net` and `.Clock`, as the client does, and shares the encoders |
| Public names | only new ones: `Server`, `ServerOptions`, `ServerObject`, `ServerWrite`, the layer `Wire.Serving` | `Device` already means a device somewhere else; nothing published changes |
| Thread | none; the program drives it | a thread would add `.Scheduler` to the caps of `bacnet` |
| Port | server and client use the same `Wire` | `Wire.Udp` does not share a port, and there is no `SO_REUSEADDR` |

## How a program uses it

A `Server` is a handle, closed like `Fake`. It is built with the device instance, the name, the **vendor identifier**
(ASHRAE assigns them, so there is no default), the model and software texts, its own address and the broadcast address for
I-Am. The program adds objects (a `ServerObject` is a struct literal; the device object is made from the options), and then:

- `serve(timeout_ns)` receives and answers until the time is up, or returns earlier with a `ServerWrite` that the server
  accepted. Between two calls the program reads its sensors and sets values (`set_value`), and reads what was written.
- `set_value` changes an input or a value; for an output it is refused, because its value is the Relinquish_Default and
  the priority array.
- `announce()` sends one I-Am. Nothing is sent unasked except answers and the notifications somebody subscribed to.

While nothing calls `serve`, nobody is answered; a peer sends again or gives up. A program that must do other long work
starts its own thread.

**With a client in the same program** the layer `Wire.Serving(server)` goes between the client and `Wire.Udp`. It hands
every datagram to the server, which answers what is a request to it, and passes the datagram on unchanged; the client
already skips what is not an answer to its own request (it also checks the service of a SimpleACK). So the device stays
answering while the client waits, and `serve` covers the rest of the time. In this layer the server leaves
ConfirmedCOVNotification and ConfirmedEventNotification alone, because they are meant for the client. A trial with Blood
0.0.26 showed that a layer of `Wire` can sit on a layer of `Wire`. A client cannot talk to the server of its own program.

To hear Who-Is the socket needs `Broadcasts.Subnet` with the subnet's broadcast address, named by the caller. The server
ignores datagrams from its own address. Over MS/TP the same server works on the `Mstp` layer, with its smaller APDU.

## The first step

Objects: the device, Analog Input, Value and Output, Binary Input, Value and Output. Multi-state objects come later.

| Service | What is answered |
|---|---|
| Who-Is, Who-Has | I-Am, I-Have, broadcast when the request was broadcast and else to who asked; also behind a router (the answer goes back to the source network and address) |
| ReadProperty | every property of its objects; arrays by index; the device's wildcard instance |
| ReadPropertyMultiple | the same, with ALL, REQUIRED and OPTIONAL |
| SubscribeCOV | confirmed and unconfirmed, with a lifetime; COV_Increment of analog objects; Active_COV_Subscriptions |
| WriteProperty | only Present_Value of an object the program made writable; outputs have the priority array, Null releases |
| anything else confirmed | Reject, unrecognized-service |

Not in the first step: segmentation in either direction (Segmentation_Supported says none; a reply too long is aborted and
a client reads a list by index), WritePropertyMultiple, SubscribeCOVProperty, DeviceCommunicationControl,
ReinitializeDevice, events, registering as a foreign device, being a router.

A writable object may name a lowest and highest value; a write outside them is refused. There is no callback to reject a
write after the fact. **BACnet/IP has no authentication: whoever reaches the port can write what was made writable.**

The server computes the properties the standard requires of the device object and of the others; [being a
device](device.md#objects) lists them. It claims Protocol_Revision 14, the first that requires Property_List. Out_Of_Service
is false and not writable. **The lists were written without the text of the standard at hand**: whether they are complete,
and whether an input may stay without a writable Out_Of_Service, is still to be checked against clause 12. ALL, REQUIRED
and OPTIONAL do not return Property_List.

## The profile B-SA

B-SA (BACnet Smart Actuator, annex L) asks for DS-RP-B, DS-WP-B, DM-DDB-B (Who-Is, I-Am) and DM-DOB-B (Who-Has, I-Have).
This is taken from [a public summary](https://docs.chipkin.com/protocols/bacnet/profiles/b-sa/), not from the standard
itself. The first step covers it when the program makes at least one value writable; a server with nothing writable is at
most a smart sensor (B-SS). ReadPropertyMultiple and COV go beyond the profile. No conformance is claimed: nothing is
tested by a laboratory.

## Limits against floods

Everything received is untrusted. The bounds are fixed in the library.

| What | Bound |
|---|---|
| Datagram, request | 1500 octets and APDU 1476, as now; a segmented request is aborted, so nothing is put together |
| Open requests | none are kept: each is answered before the next is read |
| Objects | 256; names unique |
| Reply | building stops at the requester's APDU size and the reply is aborted, so ALL many times over costs no memory |
| Replies | 100 a second in all, I-Am and I-Have among them; more are dropped (a small request can ask for a large reply to a forged source) |
| I-Am, I-Have | 10 a second in all |
| Subscriptions | 32, at most 8 for one IP address; a full table answers with an Error (resources) |
| Lifetime | 1 s to 8 h; without an end it is refused unless the program allows it |
| Notifications | at most one a second for one subscription and 32 a second in all; a confirmed one is sent again 3 times, then given up, with one waiting per subscription |
| Writes not yet taken by the program | 64; the oldest is dropped (the value is in the object already) |

A forwarded frame (from a BBMD) is answered for Who-Is and Who-Has only: a confirmed request is never forwarded. A
confirmed request sent by broadcast is not answered. A web search gave summaries of ASHRAE interpretations: a server
may refuse a subscription without an end (Error, services, value-out-of-range, as built), and DS-COV-B asks for at least
5 subscriptions and one for each object that can be followed. The second is **not** kept by a server with more than 32
objects. Neither the interpretations nor the standard were read, and the 8 hours are still unchecked.

## What is reused of Fake

| File | For the server |
|---|---|
| `served_request.blood` | the parsers that were `Fake`'s. A request also says the source behind a router (network 1 to 65,534 and an address, else the frame is dropped), how it arrived (unicast, broadcast, forwarded with the origin, or another BVLC function), and Who-Has |
| `served_answer.blood` | the frames for I-Am, I-Have, Error, Reject, Abort, the acknowledgements, read results (built a piece at a time) and COV notifications, each with a destination station |
| `fake_answer.blood` | stays: what is only `Fake`'s, among it the segments (the server sends none) |
| `fake_cov.blood` | not the code (one client, no subscriber address); its rule of what a notification holds |
| `fake_device.blood` | not the code (stored values, chosen misbehaviour); the server computes its properties and has its own priority array |
| `fake_service.blood`, `fake_clock.blood`, `fake.blood` | nothing |

`Fake` behaves as before; its tests are the proof of the move.

The parsers read more than the server may act on, so the server has to check: it drops a frame of another BVLC
function (`Fake` does not); it leaves a confirmed notification alone by the service number of a request that is not
read; it aborts a segmented request by its invoke ID. The origin of a forwarded frame is whatever its sender wrote.

## How it is tested

- Frames in and out without a network, hostile and changed frames included, and the limits with a clock of the test.
- `Client` against `Server` in memory: search, read, read many, subscribe, write and release.
- `tests/serving.sh`, in two network namespaces joined by a veth pair as in `tests/devices.sh`: the example
  `examples/device` on one side, the clients on the other.

| Client | What it checks |
|---|---|
| bacnetio `scan`, `read`, `write`, `release` | found by broadcast; the object list, names and values; the priority array takes and releases. Its command line has no COV |
| bacnet-stack's client programs (Who-Is, Who-Has, ReadProperty, ReadPropertyMultiple, WriteProperty, SubscribeCOV) | the same from a second implementation, and Who-Has and COV |

The test machine of the maintainer has only the server of bacnet-stack built. Its client programs have to be built the same
way (`make` in its `apps` folder; the sources are not read); the part says what it skips when they are missing.

## Tasks

1. **Shared parsers and frames.** Done: `served_request.blood`, `served_answer.blood`, their tests and
   `served_mutation_tests.blood`.
2. **A device that is found and read.** Done, with `server_dispatch.blood` beside the files named: Who-Is, Who-Has, ReadProperty, ReadPropertyMultiple, the limits on
   replies, `Wire.Serving`. Files: `server.blood`, `server_object.blood`, `server_read.blood`, `server_discovery.blood`,
   `server_limits.blood`, `server_wire.blood` and their tests, `server_mutation_tests.blood`, `examples/device`,
   `workspace.blood`, `tests/serving.sh`, `tests/simulators.sh`, `tests/structure.sh`, `docs/device.md`,
   `docs/layout.md`, `docs/testing.md`, `readme_server_tests.blood`, `readme_tests.blood`.
3. **Written and followed.** Done: WriteProperty with the priority array, SubscribeCOV, `ServerWrite`,
   `server_write.blood`, `server_cov.blood`, their tests and `server_cov_mutation_tests.blood`. The plan missed that
   sending notifications (pace, repeats, the next time to wake) is a job of its own (`server_notify.blood`), that a
   program needs `Server.present_value` when a write was dropped from the queue, that notifications need a bound in
   all, and that a subscriber's Error, Reject or Abort has to be read to end the repeats (`served_request.blood`).

The layer of the server sits beside the network layer's files and below the client: the server and the client do not use
each other.
