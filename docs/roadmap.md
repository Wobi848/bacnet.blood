# bacnet.blood: concept and roadmap

Status: version 0.1.0 is the first public release. The question below is open.

## Goal

A BACnet client library written entirely in [Blood](https://github.com/anomalyco/blood). Repository
`bacnet.blood`, package and namespace `bacnet`, MIT licence. A command line reader comes with it as
an example. In the long run a complete BACnet browser in Blood is to be built on it, using only the
public interface; that is not planned yet.

Not goals for now: being a BACnet device (server objects), a port of another library, use on real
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

A milestone is done when its tests pass, the comparison with the reference devices passes, the
README names what it can and cannot do, and a review found nothing open.

| Milestone | Contents | State |
|---|---|---|
| 1 Core | Who-Is, I-Am, ReadProperty, simple values, devices behind routers | done |
| 2 Library | package `bacnet`, deliberate public interface, typed errors, docs, licence | done |
| 3 Reading well | all value types, constructed values, ReadPropertyMultiple, segmented answers, second reference device | done |
| 4 Whole networks | BBMD and foreign device, Who-Is ranges, Who-Has, routers, several requests at once | done |
| 5 Writing | WriteProperty with priority, and release (Null); only what the caller asks for, never by itself | done |
| 7 Living data | ReadRange for trend logs, COV subscriptions, alarms and events (read, receive, acknowledge), reading schedules and calendars (done) | done |
| 6 A simulated device for your tests | `bacnet.Fake`: a public simulated network with devices that users put under their own tests (search, read, ReadPropertyMultiple, writes with a priority array, silent, late, refusing, small APDU; no COV, alarms, trend logs or schedules yet) | done |
| Open | MS/TP (serial port, exact timing); BACnet/SC (Blood's TLS has no client certificates) | - |

Milestones 1 to 4 are in version 0.1.0; milestone 5, milestone 6 and milestone 7 (trend logs, COV, alarms, reading schedules) are in the next one. The controller of bacnetio and the server of bacnet-stack answer
Who-Has as independent checks. No independent router was at hand: the installed bacnet-stack 1.8.0 has only its
server built, so the reader's `routers` is checked against a router made of `socat` and a shell script, and the
standard's bytes in the unit tests. Building the router program of bacnet-stack (run only, its source not read)
is a task for whoever has the build.

## After these milestones

In this order, after the milestones of the table above:

1. **Names instead of numbers** (done, [names](names.md)): the properties of the standard by name, engineering units and the states of the standard,
   so that a program shows `°C` and not `62`. Not yet: reading the state texts and the active and inactive texts from the device.
2. **Writing schedules** and calendars (done, [schedules](schedules.md#writing)): the week, the exceptions, the effective period, the default value and the dates of a Calendar. Not yet: List_Of_Object_Property_References, Priority_For_Writing, segmented requests, AddListElement and RemoveListElement. `Schedule.value_at` is unchanged.
3. **WritePropertyMultiple** (done, [writing](writing.md#several-writes-in-one-request)): several values in one request, with a state for each write. Not yet: a fallback to single writes (the caller decides), a Fake device without the service.
4. **Setting the time** of devices (done, [time](time.md)): `send_local_time` and `send_utc_time` to one device, no answer pretended. Not: to many devices at once (left out on purpose, the reason is on that page), a check helper beyond reading the clock back.
5. **Event logs** (done, [trend logs](trend-logs.md#event-logs)), read like trend logs with the same cursor. Not: setting up a log, the Audit Log.

All five points of this list are done.

A try with **real devices** on a test setup comes as soon as there is one, whatever is being built then: so far
everything has been checked against simulators only.

Later, in no order yet:

- restarting a device and silencing it (ReinitializeDevice, DeviceCommunicationControl)
- creating and deleting objects
- reading and writing files (AtomicReadFile, AtomicWriteFile), which the backup of a controller needs
- COV of a single property (SubscribeCOVProperty)
- reaching a device behind a router without naming the router
- IPv6

Big pieces, each with a plan of its own first:

- **Being a device**: offering values of one's own to the network (a server). `bacnet.Fake` is not that: it answers only what a client of this library asks, in memory, and opens nothing.
- **MS/TP** over a serial port: whether plain Blood is exact enough in time has to be tried first.
- **BACnet/SC**: waits until Blood's TLS takes client certificates. The library stays plain Blood, without C.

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
