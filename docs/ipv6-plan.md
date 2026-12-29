# BACnet/IPv6: the plan for 0.8.0

Part of the [roadmap](roadmap.md#080-ipv6). A design, nothing of it is built. BACnet/IPv6 is annex U of ASHRAE 135;
what is said here about its frames is to be checked against the standard by whoever writes the code.

## The shape: a second layer, the same frames inside

A layer `Wire.Udp6` beside `Wire.Udp`. Its datagrams on the network are BACnet/IPv6 (type `0x82`); what it takes from
the client and gives to it are the BACnet/IPv4 frames (`0x81`) the library already writes and reads. It translates, as
`Mstp` of [MS/TP](mstp.md) does for a trunk. The client, the services and `parse` stay as they are, and no public name
or signature changes.

| Client's side (`0x81`) | On the network (`0x82`) |
|---|---|
| Original-Unicast-NPDU `0A` | Original-Unicast-NPDU `01`: source VMAC, destination VMAC, NPDU |
| Original-Broadcast-NPDU `0B` | Original-Broadcast-NPDU `02`: source VMAC, NPDU; the caller's target is a multicast group |
| Register-Foreign-Device `05` | `09`: source VMAC, time to live |
| Delete-Foreign-Device-Table-Entry `08` | `0A`: source VMAC, 16 octets of address, port |
| Distribute-Broadcast-To-Network `09` | `0C`: source VMAC, NPDU |
| BVLC-Result `00` | `00`: source VMAC, code; the codes differ: `0090`, `00A0`, `00C0` become `0030`, `0050`, `0060`. The IPv6 codes `0030` and `0060` (resolution refused) are dropped, never passed on |
| an Original-Unicast-NPDU from the original source | Forwarded-NPDU `08`: VMAC, 18 octets of original address, NPDU |

The last line needs no IPv6 form of the 6-octet origin: the layer puts the original address into `Datagram.from`.
A received `02` becomes `0B`. The broadcast and foreign device tables have no function in annex U: with an IPv6 BBMD,
`read_broadcast_table` and `read_foreign_table` fail with `Error.OutOfRange` and send nothing.

## Virtual addresses (VMAC)

Every node has a VMAC of 3 octets, and a unicast names the one it is for. The layer keeps this to itself:

- **Its own** is the number the caller gives (22 bits, as a device instance) or, when there is none, `0x400000` plus 22
  bits from the clock (the random form of clause H.7.2; the caps stay `[.Net, .Clock]`, there is no random source).
  Datagrams with the own VMAC as their source are dropped: they are its own multicasts, looped back.
- **Learned** from every frame that arrives: VMAC and address. The table is bounded (1024 entries, the oldest goes).
- **Unknown** when a unicast is to be sent: the layer sends Virtual-Address-Resolution `06` to the address and waits
  for the Ack `07` (three times, one second each). Datagrams that arrive meanwhile are kept, at most 64, for the next
  `receive`. No answer: the frame is not sent, and the client's own timeout says `NoAnswer`. It waits inside `send`
  because some sends are not followed by a `receive` (setting the time).
- **Asked** by others: `06` is answered with `07`, `03` and the forwarded `04` for the own VMAC with `05`. Without this
  a device cannot answer by unicast.

Whoever is on the link can claim any VMAC or address, as with IPv4 today.

## Multicast, and what Blood lacks

The groups are `FF02::BAC0` (link), `FF05::BAC0` (site) and wider ones; the caller names the group as the target, as it
names a broadcast address now. Two new constants give the first two. A link-local group or address needs the interface
as the scope id of the `SocketAddr` (`std.sys.SocketAddr.v6_scoped`); the library does not look interfaces up.

Blood 0.0.26 has `join_multicast_v4`, `set_v6_only` and `set_broadcast`, but **no call to join an IPv6 group** or to
choose the interface of a multicast. Without joining:

- **Works:** sending to a group, everything unicast, a search whose devices answer by unicast (the server of
  bacnet-stack does), and a search through a BBMD as a foreign device (the BBMD sends by unicast).
- **Does not work:** hearing what is sent to a group: an I-Am a device multicasts, unconfirmed notifications, the
  Who-Is or resolution another node multicasts. Linux delivers them only while some other program of the same host has
  joined the group, so a search can find more on one host than on another.

The way out is to ask Blood for `join_multicast_v6` (group, interface index) in `std.sys.Net`. The layer then joins the
group of the first multicast it sends to, on the interface of its scope id: no new parameter, so no signature changes.
Until then the page of the feature says what is not heard. An `ffi` package of our own for `setsockopt`, like `serial`,
would also work and is not planned.

The socket is bound with `set_v6_only`, so it is apart from an IPv4 layer on the same port. A program that wants both
makes one client over each.

## What assumes IPv4 today

| Where | What it does | Change |
|---|---|---|
| `write_request.blood`, `check_write_target` | refuses every address that is not IPv4, so every write | take IPv6; refuse multicast (`FF00::/8`), `::` and IPv4-mapped addresses |
| `mstp/bvlc.blood`, `station_of` | **any IPv6 address is the broadcast station** | refuse the send instead; before the line above, or a write could go to the whole trunk |
| `foreign.blood`, `register_foreign_device` | `Error.OutOfRange` for an `own` that is not IPv4 | take IPv6 |
| `bvlc.blood`, `delete_foreign_entry` | writes 4 octets of address | 16 for IPv6 (the frame is private, the layer passes it on) |
| `foreign.blood`, the two table reads | ask any BBMD | `Error.OutOfRange` for IPv6 |
| `fake_service.blood`, `is_broadcast_address` | IPv4 that ends in 255 | IPv6 multicast too |
| `examples/reader` | `Ipv4Addr.parse` in most commands | one shared reading of addresses |

Not changed: `Datagram`, `Device`, `Station` (a VMAC behind a router fits its octets), `search`, `Delivery`,
`Broadcasts` and `LIMITED_BROADCAST` (they belong to `Wire.Udp`; a new variant would break a user's `match`),
`BroadcastEntry.mask` (never filled for IPv6). `bacnet.Fake` keeps IPv4 addresses.

The new layer, to be settled when it is written, because it cannot change once published:

```text
Wire.Udp6(bind: std.sys.Ipv6Addr, port: u16, vmac: Option<u32>): Wire
    needs { std.sys.Net, std.sys.Poll, std.sys.Clock }  fails { std.sys.IoError }
```

## What it can be checked against

Tried on 2026-12-29 between two network namespaces joined by a veth pair (the loopback interface has no multicast):

| Reference | IPv6 | What was seen |
|---|---|---|
| server of bacnet-stack 1.8.0, built with `make BACDL=bip6` | yes | answers `06` with its VMAC (the device instance), reads by unicast, answers a multicast Who-Is with a unicast I-Am |
| the same, its group | `FF05::BAC0` only | also with `BACNET_BIP6_BROADCAST=FF02`; it does not hear `FF02::BAC0` |
| the same, foreign devices | no BBMD | refuses with `0090`, `00A0`, `00C0`; a build with `BBMD6=server` does not compile |
| router-ipv6 of bacnet-stack | none | does not link |
| bacnetio's simulators | none | IPv4 only |

So search, read, write and the other unicast services can be checked end to end. **An IPv6 BBMD has no reference
device**: registration, distribution and Forwarded-NPDUs rest on tests in memory written from the standard, and the
page of the feature has to say so. (The transport crate of rusty-bacnet speaks IPv6; no program of it that could serve
as a device is in bacnetio.)

## A fault found on the way

`Wire.Udp` receives at most 1500 octets, and `recv_from` fails for a longer datagram (`EMSGSIZE`, seen in the trial).
The layer passes the error on, so **one datagram of 1501 octets from anyone ends a running search or read** with an
`IoError`. It should be skipped. IPv6 frames have longer headers than IPv4 ones, so `Wire.Udp6` receives into a
larger buffer and translates afterwards.

## Tasks for the board

In this order; 0 and 1 need nothing else, 4 and 5 can run side by side.

| Nr | Task | Files |
|---|---|---|
| 0 | Skip a datagram that is too long, in `Wire.Udp` (not IPv6, a fault of today) | `wire.blood` and a test; `foreign.blood` (its check for a cut-off table) |
| 1 | `station_of` refuses an address that is not a station | `mstp/bvlc.blood`, `mstp/wire.blood`, their tests |
| 2 | The frames of annex U and their translation both ways, pure; changed and random frames | new `bvlc6.blood`, `bvlc6_tests.blood`, `bvlc6_mutation_tests.blood`; `tests/structure.sh`, `docs/layout.md` |
| 3 | `Wire.Udp6`: VMAC table, resolution, the groups' constants; a script against the server of bacnet-stack (search, read) | new `vmac_table.blood`, `wire6.blood` and tests; `tests/ipv6.sh`, `tests/simulators.sh`, `docs/testing.md`; new `docs/ipv6.md` |
| 4 | Writing to IPv6 devices (after 1) | `write_request.blood`, `write_request_tests.blood`, `tests/ipv6.sh`, `docs/writing.md` |
| 5 | Foreign devices over IPv6, checked in memory only | `bvlc.blood`, `foreign.blood` and tests, `fake_service.blood`, `docs/other-subnets.md` |
| 6 | The reader takes IPv6 addresses and an interface number | `examples/reader/`, `docs/reader.md` |
| 7 | Ask Blood for `join_multicast_v6`; join when it is there | an issue for Blood (the maintainer sends it); later `wire6.blood` |
