# BACnet/IPv6: the plan for 0.6.0

Part of the [roadmap](roadmap.md#060-ipv6). A design; tasks 1 to 6 of it are built
([IPv6](ipv6.md)). BACnet/IPv6 is annex U of ASHRAE 135; what is said here about its frames is to be checked against the
standard by whoever writes the code.

## The shape: a second layer, the same frames inside

A layer `Wire.Udp6` beside `Wire.Udp`. Its datagrams on the network are BACnet/IPv6 (type `0x82`); what it takes from
the client and gives to it are the BACnet/IPv4 frames (`0x81`) the library already writes and reads. It translates, as
`Mstp` of [MS/TP](mstp.md) does for a trunk. The client, the services and `parse` stay as they are, and no public name
or signature changes.

What the client sends (`bip6_of`):

| Client's side (`0x81`) | On the network (`0x82`) |
|---|---|
| Original-Unicast-NPDU `0A` | Original-Unicast-NPDU `01`: source VMAC, destination VMAC, NPDU |
| Original-Broadcast-NPDU `0B` | Original-Broadcast-NPDU `02`: source VMAC, NPDU; the caller's target is a multicast group |
| Register-Foreign-Device `05` | `09`: source VMAC, time to live |
| Delete-Foreign-Device-Table-Entry `08` with 18 octets (16 of address, 2 of port); the 6 octets that the client writes today are not translated (task 5) | `0A`: source VMAC, the same 18 octets |
| Distribute-Broadcast-To-Network `09` | `0C`: source VMAC, NPDU |

The client sends no BVLC-Result and no Forwarded-NPDU, so neither is translated this way. The broadcast and foreign
device tables have no function in annex U: nothing is translated for them, and with an IPv6 BBMD `read_broadcast_table`
and `read_foreign_table` are to fail with `Error.OutOfRange` and send nothing (task 5).

What arrives (`parse_bip6`, `bip4_of`):

| On the network (`0x82`) | Client's side (`0x81`) |
|---|---|
| `01` | `0A`; the layer drops one whose destination VMAC is not its own |
| `02` | `0B` |
| Forwarded-NPDU `08`: original VMAC, 18 octets of original address, NPDU | `0B`, from the original address: a BBMD forwards only broadcasts, and as `0A` a confirmed request in one would pass for a direct one at a server |
| BVLC-Result `00`: source VMAC, code | `00` with the code of IPv4: `0000` stays, `0090`, `00A0`, `00C0` become `0030`, `0050`, `0060`. Every other code is dropped: `0030` and `0060` (resolution refused), and a code annex U does not have, which IPv4 could read as something else |
| `03` to `07`, the resolutions | nothing; the layer answers or learns from them |
| `09`, `0A`, `0C` (only a BBMD receives them) and every other function | refused |

The Forwarded-NPDU needs no IPv6 form of the 6-octet origin: the original address goes into `Datagram.from`. An
original address that is a multicast group, in `::/96` (unspecified, loopback) or IPv4-mapped, or has port 0, is refused (in `04` too): no
device is there. A link-local one gets the scope id of the datagram's sender, and without one is dropped.

## Virtual addresses (VMAC)

Every node has a VMAC of 3 octets, and a unicast names the one it is for. The layer keeps this to itself:

- **Its own** is the number the caller gives (22 bits, as a device instance) or, when there is none, `0x400000` plus 22
  bits from the clock (the random form of clause H.7.2; Blood's random source `std.sys.Random` would be a capability
  more, and the caps stay `[.Net, .Clock]`). A given number above 22 bits fails the layer (`.Invalid`).
  Datagrams with the own VMAC as their source are dropped: they are its own multicasts, looped back.
- **Learned** from every frame that arrives and is read: VMAC and address, for `04` and `08` the original ones, not the
  BBMD's (`bip6_sender`). The table is bounded (1024 entries, the one heard longest ago goes), and an entry that was
  not heard for a minute is resolved again: a node that restarted with another random VMAC drops what names the old one
  and says nothing.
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
group of the first multicast it sends to, on the interface of its scope id (or of the one in `bind`): no new parameter, so no signature changes.
Until then the page of the feature says what is not heard. An `ffi` package of our own for `setsockopt`, like `serial`,
would also work and is not planned.

The socket is bound with `set_v6_only`, so it is apart from an IPv4 layer on the same port. A program that wants both
makes one client over each.

## What assumed IPv4

| Where | What it did | What it does now |
|---|---|---|
| `write_request.blood`, `check_write_target` | refused every address that is not IPv4, so every write | takes IPv6; refuses multicast (`FF00::/8`), `::` and IPv4-mapped addresses |
| `mstp/wire.blood`, `send` | refuses every address that `address_of` did not make (since 0.4.1) | unchanged |
| `foreign.blood`, `register_foreign_device` | `Error.OutOfRange` for an `own` that is not IPv4 | takes IPv6, when `own` and `bbmd` are each one host |
| `bvlc.blood`, `delete_foreign_entry` | wrote 4 octets of address | 16 for IPv6 |
| `foreign.blood`, the two table reads | asked any BBMD | `Error.OutOfRange` for IPv6 |
| `fake_service.blood`, `is_broadcast_address` | IPv4 that ends in 255 | IPv6 multicast too |
| `examples/reader` | `Ipv4Addr.parse` in most commands, a layer in each | one reading of addresses; `main` provides the layer for the whole command (a closure of Blood cannot name the service it needs) |

Not changed: `Datagram`, `Device`, `Station` (a VMAC behind a router fits its octets), `search`, `Delivery`,
`Broadcasts` and `LIMITED_BROADCAST` (they belong to `Wire.Udp`; a new variant would break a user's `match`),
`BroadcastEntry.mask` (never filled for IPv6). `bacnet.Fake` keeps IPv4 addresses.

The new layer. It cannot change once published:

```text
Wire.Udp6(bind: std.sys.SocketAddr, vmac: Option<u32>): Wire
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

So search, read, write and the other unicast services can be checked end to end, and of a foreign device the refusal
of a registration. **An IPv6 BBMD has no reference
device**: registration, distribution and Forwarded-NPDUs rest on tests in memory written from the standard, and the
page of the feature has to say so. (The transport crate of rusty-bacnet speaks IPv6; no program of it that could serve
as a device is in bacnetio.)

## A fault found on the way

In 0.4.0 one datagram of more than 1500 octets from anyone ended a running search or read with an `IoError`
(`recv_from` fails with `EMSGSIZE`, seen in the trial). `Wire.Udp` skips such a datagram since 0.4.1. IPv6 frames have
longer headers than IPv4 ones, so `Wire.Udp6` receives into a larger buffer and translates afterwards.

## Tasks for the board

In this order; 0 and 1 are done (0.4.1), 2 to 6 are done.

| Nr | Task | Files |
|---|---|---|
| 0 | Done: skip a datagram that is too long, in `Wire.Udp` (not IPv6, a fault of 0.4.0) | `wire.blood` and a test; `foreign.blood` (its check for a cut-off table) |
| 1 | Done: the MS/TP layer refuses to send to an address that is not a station | `mstp/bvlc.blood`, `mstp/wire.blood`, their tests |
| 2 | Done: the frames of annex U and their translation both ways, pure; changed and random frames | new `bvlc6.blood`, `bvlc6_tests.blood`, `bvlc6_mutation_tests.blood`; `tests/structure.sh`, `docs/layout.md` |
| 3 | Done: `Wire.Udp6`: VMAC table, resolution, the groups' constants; a script against the server of bacnet-stack (search, read) | `vmac_table.blood`, `wire6_node.blood`, `wire6.blood` and tests; `tests/ipv6.sh`, `tests/simulators.sh`, `docs/testing.md`, `docs/ipv6.md` |
| 4 | Done: writing to IPv6 devices | `write_request.blood`, `write_request_tests.blood`, `tests/ipv6.sh`, `docs/writing.md` |
| 5 | Done: foreign devices over IPv6, checked in memory only | `bvlc.blood`, `foreign.blood` and tests, `fake_service.blood`, `docs/other-subnets.md` |
| 6 | Done: the reader takes IPv6 addresses and an interface number (`examples/ipv6_check` of task 3 is gone) | `examples/reader/`, `docs/reader.md` |
| 7 | Ask Blood for `join_multicast_v6`; join when it is there | an issue for Blood (the maintainer sends it); later `wire6.blood` |
