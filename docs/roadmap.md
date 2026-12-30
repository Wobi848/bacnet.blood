# bacnet.blood: concept and roadmap

Status: 0.7.0 is the newest version. What is left needs real equipment, or something Blood cannot do yet.

## Goal

A BACnet client library written entirely in [Blood](https://github.com/anomalyco/blood). Repository
`bacnet.blood`, package and namespace `bacnet`, MIT licence. A command line reader comes with it as
an example. In the long run a complete BACnet browser in Blood is to be built on it, using only the
public interface; that is not planned yet.

Not goals for now: a port of another library, use on real
plants while Blood is pre-alpha.

## Decisions

| Decision | Why |
|---|---|
| Written from the standard (ASHRAE 135), not translated | bacnet-stack is GPL, so a translation would be too; the Rust library is young, a translation would inherit its mistakes |
| Checked against two independent implementations | agreeing with both is better evidence than either alone |
| Encoding knows no network | every message can be tested as bytes in, values out |
| Network only through Blood's services | users and our tests replace it with one in memory |
| Reading first, writing last | a wrong read is a wrong number, a wrong write moves a plant; so writing came after reading was done, and only on the caller's call |
| Whatever is not supported says so | never a guessed value |

## Layers

Each layer knows only the ones above it in this table.

| Layer | Task |
|---|---|
| Values | tags, application types, constructed values, object IDs, errors |
| Messages | services, rejects and aborts; network header; BACnet/IP frame; what a search asks (no `Wire`, no `Client`) |
| Network | the `Wire` service (send, receive, clock) and its UDP layer |
| Client | invoke IDs, timeouts, retries, segments, routes to devices behind routers |
| Services | search, reading many properties, object lists, routers, Who-Has, foreign devices, several devices at once, trend logs and event logs, COV, alarms, setting the time |
| Example `reader` | command line; uses only what is public |

[layout.md](layout.md) has the files of each layer, and `tests/structure.sh` checks the rule.

## Roadmap

A version is done when its tests pass, the comparison with the reference devices passes, the README names what it can
and cannot do, and a review found nothing open. Dates are not promised; the order is.

| Version | Contents | State |
|---|---|---|
| 0.1.0 | Reading: search, all value types, many properties at once, segments, BBMD, routers, Who-Has, several devices at once | done |
| 0.2.0 | Writing, COV, alarms, logs, schedules, setting the time, names, `bacnet.Fake` | done |
| **0.3.0 Reach and follow** | an independent router in the tests; finding the router of a device; COV of one property; COV in `Fake` | done |
| **0.4.0 MS/TP, files, managing a device** | devices on an RS-485 trunk; reading and writing files; restart, silencing, backup and restore, creating and deleting objects, single list elements | done; [open points](#040-mstp-files-managing-a-device) |
| **0.5.0 Being a device** | offering values of one's own to the network: found, read, written where allowed, followed | done; [open points](#050-being-a-device) |
| **0.6.0 IPv6** | BACnet/IPv6 (annex U); more of being a device | done but for hearing a group; [open points](#060-ipv6) |
| **0.7.0 The example program over MS/TP** | `bacnet_reader --mstp` ([page](reader.md#over-mstp)); serial.blood 0.2.0 | done |
| 0.8.0 First real devices | `bacnet_reader report`, a read-only check of one device with a page on how to try one on a test bench; Blood 0.0.28 | built, no real device tried yet |
| 0.9.0 A fuller device | long answers in segments, alarms, schedules and calendars, trend logs of a device of one's own | planned |
| 0.10.0 BACnet/SC, prepared | a [plan](sc-plan.md), the frames, the connection to a hub, the network layer on loopback; no real hub before Blood has client certificates | planned |
| 1.0.0 | a stable public interface | a long way off: only when everything is finished and tested ([conditions](#before-100)) |

A try with **real devices** does not wait for a version: it comes as soon as there is a test setup
([issue 4](https://github.com/Wobi848/bacnet.blood/issues/4)), and what it finds goes before everything planned here.

### 0.3.0 Reach and follow

Nothing in it changes a value in a device. Done:

1. **An independent router in the tests**: the router program of bacnet-stack, run without reading its source, between the
   reader and a device (`tests/routers.sh`, optional). It has to be built without optimisation ([testing](testing.md)).
2. **Finding the router.** `find_router` asks which router leads to a network and says so when none or several answer;
   `search_remote_network` searches the network through the one.
3. **COV of one property** (SubscribeCOVProperty): a chosen property, with an increment of the caller's choice. The rules of
   `subscribe_cov` hold: only when called, never without an end.
4. **COV in `Fake`**, so that users can test a program that follows values.

### 0.4.0 MS/TP, files, managing a device

**MS/TP.** Many controllers are only on an RS-485 trunk, so this is needed. Everything is written in Blood: no C code, and no
outside program such as `stty`. The standard library of Blood 0.0.26 has no call for the speed of a serial port, so a small
package of its own makes it. The library `bacnet` stays without `ffi`.

Done, in the package `bacnet_mstp` ([MS/TP](mstp.md)):

1. **The frames** (clause 9.3) with both checksums.
2. **The master node** (clause 9.5): token, poll for master, lost token, a second station with the same address. It listens
   first and joins only when the caller asks.
3. **`Wire` over MS/TP**, with the station in a thread of its own: search, read and write work as over IP. Checked over
   pseudo-terminals against `simulated_mstp` of bacnetio and the MS/TP programs of bacnet-stack.

4. **The port**: [serial.blood](https://github.com/Wobi848/serial.blood), a library of its own that knows nothing of BACnet,
   opens it and sets its speed, also 76800 baud.
5. **A real line**: two USB adapters joined by a short cable ([what was tried](mstp.md#what-was-tried)).

Users add `bacnet_mstp` from [bacnet-mstp.blood](https://github.com/Wobi848/bacnet-mstp.blood).

Open:

6. **A real controller** on the trunk.

**Files:**

1. **Reading** (AtomicReadFile), by position and by record, piece by piece within the APDU of the device.
2. **Writing** (AtomicWriteFile), under the rules of [writing](writing.md): sent once, and an answer that did not come is
   `Unconfirmed`, not a failure.

**Managing a device.** The calls that disturb a device most, so each says in its name what it does, goes to one named device, and is sent once.

1. **Restart and silencing** (ReinitializeDevice, DeviceCommunicationControl), silencing always with a time limit.
2. **Backup and restore** of a device's configuration, made of the restart service and the file services.
3. **Creating and deleting objects** (CreateObject, DeleteObject).
4. **Single list elements** (AddListElement, RemoveListElement).

### 0.5.0 Being a device

Done ([being a device](device.md); the [plan](device-plan.md) has the reasons): a device object and analog and binary points that others find,
read, write only where the program allows it, and follow. `bacnet.Fake` is not that: it is test equipment in memory.

Open: comparing the lists of properties with the text of clause 12. Multi-state objects, WritePropertyMultiple and SubscribeCOVProperty
came with 0.6.0.

### 0.6.0 IPv6

Done ([BACnet/IPv6](ipv6.md); the [plan](ipv6-plan.md) has the reasons): a second network layer beside `Wire.Udp`, with search, reading,
writing, COV and foreign devices; the last were tried against no BBMD. Blood
0.0.28 cannot join an IPv6 multicast group, so what a device sends to a group is not heard until Blood can.

### Before 1.0.0

Not soon. All of this holds first; versions below 1.0.0 go on for as long as it takes.

- Everything planned here is finished, BACnet/SC too, and nothing in it is marked as open or not tried.
- Every service and every network layer was tested on real equipment, MS/TP on a trunk with real controllers.
- Real devices of at least two makers were read, and what was found is fixed.
- Blood itself promises compatibility, or the library says which compiler versions it holds for.
- Every public name was looked at once more; what is deprecated by then is removed only in this step.

### What each step can be checked against

What the reference devices say they support (`Protocol_Services_Supported`), asked on 2026-12-29. It is what they claim;
whether it works shows when the tests are written.

| Service | bacnetio's simulators | server of bacnet-stack 1.8.0 |
|---|---|---|
| SubscribeCOVProperty | yes | no |
| AtomicReadFile, AtomicWriteFile | yes | yes |
| ReinitializeDevice, DeviceCommunicationControl | yes | yes |
| CreateObject, DeleteObject | yes | yes |
| AddListElement, RemoveListElement | yes | no |

Where only one answers, the page of the feature says so.

### Without a version

- **Left for contributors**: the [first issues](first-issues.md).
- **Small gaps**, taken along when their file is open anyway: reading the state texts of a device, List_Of_Object_Property_References
  and Priority_For_Writing of a schedule, SubscribeCOVPropertyMultiple, GetEnrollmentSummary, the Audit Log.
- **Open: BACnet/SC.** Every hub demands a client certificate, and the TLS of Blood 0.0.26 names it as not supported (it
  answers with an empty certificate). Blood's pull request [#4854](https://github.com/anomalyco/blood/pull/4854) adds it for client and
  server (open on 2026-12-29). Blood 0.0.28 has none either, and its WebSocket
  client takes no client identity, so the [plan](sc-plan.md) builds on the parts below it. What does not need a certificate is prepared in 0.10.0; a real hub
  can be used when Blood has it. The library stays plain Blood, without C.
- **Left out on purpose**: setting the time of many devices at once ([time](time.md)), and a fallback of `write_many` to single writes (the caller decides).

## Tests

- Unit tests with byte sequences from the standard, cut-off, hostile and random input. A frame from
  the network must never crash the program.
- An in-memory network for lost, late, repeated and foreign answers.
- Reference devices in a network namespace, never a real network:
  1. bacnetio's simulators (Rust, rusty-bacnet)
  2. the server of bacnet-stack (C), run as a program. Its code is not read into ours.

## Risks

- **Blood changes without backward compatibility.** The compiler version is pinned; moving to a new one is a
  task of its own, between milestones.
- **The compiler has mistakes of its own**, known gaps in the ownership check among them. A
  suspicious result is reduced to a small example and noted in the README.
- **Simulators are more polite than real controllers.** A try with a real device, reading only,
  needs the explicit OK of the person responsible for the device.
