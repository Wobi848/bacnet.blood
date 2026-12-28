# bacnet.blood: concept and roadmap

Status: agreed on 28 December 2026 as the way to start; the open questions below are still open.

## Goal

A BACnet client library written entirely in [Blood](https://github.com/anomalyco/blood). Repository
`bacnet.blood`, package and namespace `bacnet`, MIT licence. A command line reader comes with it as
an example. In the long run a complete BACnet browser in Blood is to be built on it, using only the
public interface; that is not planned yet and depends on the decision after milestone 3.

Not goals for now: being a BACnet device (server objects), a port of another library, use on real
plants while Blood is pre-alpha.

## Decisions

| Decision | Why |
|---|---|
| Written from the standard (ASHRAE 135), not translated | bacnet-stack is GPL, so a translation would be too; the Rust library is young, a translation would inherit its mistakes |
| Checked against two independent implementations | agreeing with both is better evidence than either alone |
| Encoding knows no network | every message can be tested as bytes in, values out |
| Network only through Blood's services | users and our tests replace it with one in memory |
| Reading first, writing last | a wrong read is a wrong number, a wrong write moves a plant |
| Whatever is not supported says so | never a guessed value |

## Layers

Each layer knows only the ones above it in this table.

| Layer | Task |
|---|---|
| Values | tags, application types, constructed values, object IDs, errors |
| Messages | services, rejects and aborts; network header; BACnet/IP frame; what a search asks (no `Wire`, no `Client`) |
| Network | the `Wire` service (send, receive, clock) and its UDP layer |
| Client | invoke IDs, timeouts, retries, segments, routes to devices behind routers |
| Services | search, reading many properties, object lists, routers, Who-Has, foreign devices, several devices at once |
| Example `reader` | command line; uses only what is public |

[layout.md](layout.md) has the files of each layer, and `tests/structure.sh` checks the rule.

## Roadmap

A milestone is done when its tests pass, the comparison with the reference devices passes, the
README names what it can and cannot do, and a review found nothing open.

| Milestone | Contents | Version |
|---|---|---|
| 1 Core | Who-Is, I-Am, ReadProperty, simple values, devices behind routers | - |
| 2 Library | package `bacnet`, deliberate public interface, typed errors, docs, licence | 0.1.0 |
| 3 Reading well (done) | all value types, constructed values, ReadPropertyMultiple, segmented answers, second reference device | 0.2.0 |
| 4 Whole networks (done) | BBMD and foreign device, Who-Is ranges, Who-Has, routers, several requests at once | 0.3.0 |
| 5 Living data | COV subscriptions, alarms and events, ReadRange for trend logs, schedules | 0.4.0 |
| 6 Writing | WriteProperty with priority and release, simulators only | 0.5.0 |
| Open | MS/TP (serial port, exact timing); BACnet/SC (Blood's TLS has no client certificates) | - |

After milestone 3 we stop and decide whether Blood is good enough to go on. Decision of 28 December 2026: the
maintainer said to go on. Version 0.3.0 begins with reading that shows its progress and can be stopped (object list
and batches step by step). Its second step is finding devices in other subnets: Who-Is with a range and for one remote
network, foreign device registration with a BBMD (renewal as a step the caller calls) and reading a BBMD's tables, checked
against the BBMD of bacnet-stack in a network namespace with two subnets and a router. Its third step finished milestone 4: Who-Is-Router-To-Network and I-Am-Router-To-Network (a refusal of a router is a result), Who-Has and
I-Have, and reading from several devices at once (a loop that holds one open request per device, no threads; the design and why are in the
README). The controller of bacnetio and the server of bacnet-stack answer Who-Has, as independent checks. No independent router
was at hand: the installed bacnet-stack 1.8.0 has only its server built, so the reader's `routers` is checked against a router made
of `socat` and a shell script, and the standard's bytes in the unit tests. Building the router program of bacnet-stack (run only, its
source not read) is a task for whoever has the build.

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
  needs the maintainer's explicit OK.

## Open questions

1. Is publishing on GitHub planned after 0.1.0, or only after 0.2.0?
2. Does milestone 6 belong into the library at all, or into a package of its own that has to be added
   on purpose?
