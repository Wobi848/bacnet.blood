# BACnet/SC: the plan

Part of the [roadmap](roadmap.md#without-a-version). A design; of it, the [frames](#frames), the
[connections](#connection-heartbeat-failover), the translation, the link and the layer are built
([tasks 1 to 6](#tasks), [what that is](sc.md)), tried only against a stand-in hub on loopback. BACnet/SC (Secure Connect)
carries BACnet in TLS WebSockets to a hub. It is annex AB of ASHRAE 135, **and this page was written without its
text**. Every statement about the protocol is marked:

- **[seen]**: observed on 2026-12-30 with a hand-made node on loopback, against two hubs ([below](#what-to-check-against)).
- **[memory]**: from memory of the standard. To be checked against the text by whoever writes the code.

**No client can connect to a real hub with Blood yet.** A hub demands a client certificate **[seen]**, the TLS of
Blood 0.0.28 has none to give, and both hubs answered Blood's client with the alert `certificate_required` (116)
**[seen with 0.0.26]**. [Pull request 4854](https://github.com/anomalyco/blood/pull/4854) of Blood adds certificates to
`tls.ClientConfig`.

## The shape: a third layer, its own package

A package `bacnet_sc` in the folder `sc/`, depending on `bacnet`. As built it is a workspace of its own and names the
published `bacnet` 0.7.0 by its Git tag: in one workspace with the library it could not have the caps that `http` and
`tls` ask for, and Blood 0.0.28 takes a path only within a workspace.
Its layer `Sc` implements `bacnet.Wire` beside `Wire.Udp` and `Wire.Udp6`. The client, the services, `Server` and
`parse` stay as they are; no public name or signature of `bacnet` changes, and its caps stay `[.Net, .Clock]`.

It cannot be part of `bacnet`: TLS seeds, WebSocket masks, the virtual address and message IDs need `.Random`, and
Blood's `tls` asks for `.Fs`. The package needs `[.Fs, .Net, .Clock, .Random, .Scheduler]`, and more if it takes
Blood's `http` ([below](#which-pieces-of-blood)).

The layer takes and gives the BACnet/IPv4 frames (`0x81`) the client already speaks, and translates:

| Client's side | On the hub connection |
|---|---|
| Original-Unicast `0A` to an address | Encapsulated-NPDU with the destination VMAC |
| Original-Broadcast `0B` to any address | Encapsulated-NPDU with the destination `FF:FF:FF:FF:FF:FF` |
| every other function (BBMD, foreign device) | refused: a hub has no tables of that kind |
| `0A` received | Encapsulated-NPDU with an originating VMAC and no destination |
| `0B` received | the same with the broadcast address as destination; both hubs keep it **[seen]** |

**Addresses.** A VMAC has six octets, as `std.sys.SocketAddr.v4` has four of address and two of port: the mapping
loses nothing. A VMAC can look like port 0 or a multicast address; the client does not write to the one and `Server`
does not answer the other, so such nodes are shown under a stand-in from a bounded table ([sc.md](sc.md#the-layer)).

**A thread of its own**, as the station of MS/TP has: a hub drops a silent node, and a program that waits an hour
between two reads calls neither `send` nor `receive`. The thread owns the socket, the TLS session and the WebSocket;
a bounded queue goes out, a bounded inbox (oldest dropped) comes in.

**What the caller gives**, all in options, nothing guessed: the hub's URI (`wss://`), a failover URI or none, the CA
certificate, the node's certificate and key (when Blood can use them), the device UUID (16 octets, kept by the caller
for the life of the device), and optionally the name expected in the hub's certificate. Errors are a type of the
package: the certificate refused, the handshake, the hub's refusal with its error class and code. `send` and `receive`
can only say `std.sys.IoError`; without a hub connection they do.

## Which pieces of Blood

What was tried used the packages `http`, `tls` and `tls.io` of **Blood 0.0.26** with that compiler: those of 0.0.28
were not at hand, and this work fetched nothing from GitHub. The signatures of 0.0.28 come from the toolchain's
`share/skill/pkg.sig`. The first task that uses them repeats the trials.

| Trial of `http.WsConn.connect_with_roots` | Result with 0.0.26 |
|---|---|
| subprotocol `hub.bsc.bacnet.org` or `dc.bsc.bacnet.org`, binary messages both ways | works, TLS 1.3 |
| the server names another subprotocol | refused (`BadUpgrade`) |
| the server names none | **accepted**: the node has to compare `protocol_cloned` itself |
| the server requests a certificate but does not demand it | works, with an empty certificate |
| `next_event` when nothing comes, deadline 300 ms or 0 | fails with "timed out"; the connection stays usable |
| a WebSocket ping | answered by itself, and reported as an event |
| the certificate has another name, or no subjectAltName | refused (`CertError.NameMismatch`) |
| a private or loopback address | refused unless `allow_private_ips` |

In 0.0.28 `WsConn` still takes CA roots and no identity, and `tls.ClientConfig` has no field for one. A branch for
mutual TLS in a local clone of Blood, taken to be that of pull request 4854, adds `client_identity` to
`tls.ClientConfig` and leaves `http` as it is. So **`WsConn` cannot be used for a hub even with that pull
request**, unless it changes.

The plan therefore drives the two cores that know no socket, over `std.sys.Net`:
`tls.TlsHandshake.client` (then `tls.Session`), which takes a `ClientConfig` and will so get the identity, and
`http.WsClient`. **Not tried**: only their signatures were read. This also lets the name checked in the certificate
differ from the address connected to (`ClientConfig.server_name`).

**The price of `http`.** A package that depends on it has to grant `.Clock, .Fs, .Net, .Process, .Random, .Scheduler`,
all it declares, even to use only the frame codec **[seen with 0.0.26]**. The other way is an own WebSocket client of
binary messages, ping and close (some hundred lines, another parser of untrusted octets), with `tls` alone. The
decision (2026-12-30) is `http.WsClient`.

**Missing in Blood:** client certificates; a way to pass them to `http`; a check of the certificate chain without the
host name, should BACnet/SC want that ([open](#what-cannot-be-known-without-the-standard)). Revocation is not checked.
Blood calls its TLS unaudited and not for production, and the page of the package has to say so.

## Frames

A message is one binary WebSocket message. Numbers are big-endian.

| Octets | Content |
|---|---|
| 1 | function |
| 1 | control: `08` originating VMAC present, `04` destination present, `02` destination options, `01` data options |
| 2 | message ID |
| 6, 6 | originating and destination VMAC, when present |
| options | destination options, then data options, when present |
| rest | payload |

| Function | Payload | A node |
|---|---|---|
| `00` Result | function answered, 0 ACK or 1 NAK; a NAK adds a header marker, error class, error code, a text **[seen]** | reads it |
| `01` Encapsulated-NPDU | the NPDU **[seen]** | sends and receives |
| `02` Address-Resolution, `03` its Ack | none; URIs **[memory]** | refuses `02` (no direct connections) |
| `04` Advertisement, `05` Solicitation | hub status 1, accepts direct 1, max BVLC 2, max NPDU 2 **[memory]** | answers `05` |
| `06` Connect-Request, `07` Connect-Accept | VMAC 6, device UUID 16, max BVLC 2, max NPDU 2 **[seen]** | sends `06` |
| `08` Disconnect-Request, `09` its Ack | none **[seen]** | both |
| `0A` Heartbeat-Request, `0B` its Ack | none **[seen]** | both |
| `0C` Proprietary | vendor's own **[memory]** | ignores, or refuses a unicast |

A header option **[memory]** is one octet (`80` more follow, `40` must understand, `20` data follows, the low five bits
the type: 1 secure path, 31 proprietary) and, with data, a length of 2 and the data. An option that must be understood
and is not makes the message refused: `header-not-understood`.

The error codes are of class communication (7) and have names in the library already (143 to 151); `bvlc-function-unknown`
(143) and `node-duplicate-vmac` (151) were **[seen]** on the wire. A node never answers a broadcast or a Result with a NAK
**[memory]**, and a NAK that refuses may not carry the ID of what it refuses **[seen]**.

What the code of the frames takes from memory beyond the above, to be checked like it: which error code answers
which broken message; the order marker, class, code, text of a NAK and the meaning of its marker; a proprietary message
is vendor (2), function (1), data; the secure path is an option of the data, and the only one passed over when it must be
understood. Its own bounds, not of the standard: 16 options in a list, 65535 octets in a message.

## Connection, heartbeat, failover

One connection: closed → TCP, TLS, WebSocket → Connect-Request sent → connected (on Connect-Accept) → Disconnect-Request
sent → closed (on its Ack or after a wait). The times are properties of the Network Port object, the values **[memory]**:

| Time | Default | Used for |
|---|---|---|
| connect wait | 10 s | TCP to Connect-Accept |
| disconnect wait | 10 s | the Ack of a Disconnect-Request |
| heartbeat | 300 s | the node sends Heartbeat-Request after that long without a message from the hub |
| reconnect, minimum and maximum | 10 s, 600 s | the pause between attempts grows from one to the other |

- No answer to a heartbeat: close and connect again **[memory]**.
- Primary hub first, then the failover hub; when both fail, the pause. While on the failover hub the node tries the
  primary again and moves back **[memory]**. All times can be set, so tests need not wait.
- The VMAC is 6 random octets of the locally administered, single kind (low four bits of the first octet `2`,
  **[memory]**). After `node-duplicate-vmac` the node takes another one and connects again.
- A second connection with the same device UUID replaces the first: one hub sends the old one a Disconnect-Request,
  the other closes it **[seen]**. Two programs with one UUID would push each other out for ever: after being
  disconnected by the hub a node waits at least the minimum pause.
- A node may answer messages only when connected. The hubs also differ before that: one acknowledged a Heartbeat-Request
  sent before Connect, the other did not **[seen]**.

What the code of the connections takes from memory beyond the above, to be checked like it: Connect, Heartbeat and
Disconnect messages carry no addresses, and one with an address does nothing; an Advertisement says hub status 1 on the
primary and 2 on the failover hub and accepts direct 0; an Address-Resolution is refused with
`optional-functionality-not-supported` (45), a proprietary unicast with `bvlc-proprietary-unknown` (144). Its own
choices, not of the standard: the answer to a heartbeat is waited for as long as the connect wait; while on the
failover hub the primary is tried beside it, every 600 s by default; after an established connection ends the node
pauses before the primary hub again; the pause returns to the minimum only after a connection that was up for the
longest pause.

## Limits and untrusted octets

A node announces its largest message and NPDU (1600 and 1497 octets **[memory]**). The two hubs announced 1500/1500 and
5705/1497 **[seen]**; the layer sends nothing longer than the hub's. What the other node behind a hub takes is not known,
and the NPDUs of this library fit 1497.

| What the other side sends | What the node does |
|---|---|
| a message, frame or HTTP header longer than announced | `WsClientConfig` bounds each; close |
| a text message | close with 1003, as both hubs do **[seen]** |
| a message shorter than its control octet says, a reserved control bit | drop, NAK a unicast |
| many header options, a length past the end | at most a fixed number; refuse |
| no originating VMAC on a relayed NPDU, its own or the broadcast VMAC as origin | drop |
| a flood of NPDUs | the inbox is bounded |
| a flood of pings or heartbeats | answers are written out before the next read; no queue grows |
| a Result, Ack or Accept that nothing asked for, or with another ID | ignore |
| Disconnect-Request | Ack, close, pause, connect again |

The parsers of frames and of the handshake are pure and get mutation tests, as every other parser here.

## What to check against

Two independent hubs, both run on loopback in a network namespace with certificates made for the run.

| | sc-hub of bacnet-stack 1.8.0 | `simulated_sc` of bacnetio (rusty-bacnet 0.15.0) |
|---|---|---|
| Build | in a copy: `make BACDL=bsc sc-hub`, with libwebsockets 4.3.5 (Debian) | `cargo build --example simulated_sc` |
| Run | `bacschub`, settings in `BACNET_SC_*` variables (`bacschub --help`); relative file paths only | a folder and a port; writes its CA and a node's certificate there |
| Has | a hub | a hub and a device on it, which answered Who-Is with I-Am |
| Subprotocol missing | accepted | HTTP 400 |
| Unknown function | silence | NAK `bvlc-function-unknown` |
| No Connect-Request | not seen | closed after 10 s |

Both: refuse a connection without a client certificate, relay unicasts and broadcasts as in the table above, forward
Address-Resolution and Advertisement-Solicitation, refuse a taken VMAC with `node-duplicate-vmac` **[seen]**.

- `bacschub` stopped answering once in each of two long runs of faulty messages; each suspect step alone left it
  running, and the cause was not found. Its build warns that Debian's libwebsockets lacks what it wants for threads.
- The certificates that come with bacnet-stack have no subjectAltName, so Blood would refuse them: the tests make
  their own. As before, the program is run and its sources are not read.
- Not tried: a device of bacnet-stack behind its hub (`bacserv` built for SC), the failover hub, heartbeats by time.
- Until Blood has client certificates, neither hub serves a test of Blood code. Tests use a hub in memory, and on
  loopback a stand-in written in Blood that demands no certificate and says so.

## Tasks

Each is one worker's, with its tests seen failing first. 1 to 4 need neither a socket nor Blood's `tls` or `http`.

1. **Frames** (built). The package `sc/` with `frame.blood`, `option.blood` and the files they stand on
   ([layout](layout.md#the-package-bacnet_sc)): every function above, encode and parse; mutation tests.
2. **One connection, pure** (built). `connection.blood` with `connection_receive.blood`: messages and time in; messages out, data, the next wake-up and the end
   come out. Connect, heartbeat, disconnect, NAKs, duplicate VMAC.
3. **Which hub, when** (built). `connector.blood`: primary, failover, the pause, the way back. Pure.
4. **Translation** (built). `bvlc.blood`: the table of [the shape](#the-shape-a-third-layer-its-own-package) and the addresses;
   the client and `Server` searching and reading over a hub (tried over the stand-in of task 5).
5. **The link** (built). `link.blood` (TLS and WebSocket from the sans-I/O cores of 0.0.28) and `carrier.blood` (TCP);
   the stand-in hub on loopback (`sc/check`).
6. **The layer** (built). `wire.blood` and its thread: `Sc` with options, errors, queue and inbox; search, read, write
   and COV on loopback (`tests/sc.sh`).
7. **The page** [`docs/sc.md`](sc.md) and `SECURITY.md` (written); the export to a repository of its own as for
   `bacnet_mstp` is open.
8. **After client certificates in Blood:** the identity in the options, `tests/sc.sh` also (optional) against both hubs, then
   a real hub. Nothing before this task may be called BACnet/SC support.

Direct connections, being a hub, and BACnet/SC in `bacnet_reader` are not part of this.

## What cannot be known without the standard

- Whether a node must, may or must not check the **name** in the hub's certificate. Blood always does, and offers no
  way out: a hub whose certificate does not name its address needs the expected name from the caller, and one without
  any subjectAltName cannot be reached.
- What the certificates must look like (key type, extensions), and the TLS versions and suites a hub may insist on.
  Blood has TLS 1.3 only.
- The exact times, their limits and who sends heartbeats; when the primary hub is tried again; how long a hub waits
  before it drops a silent node.
- The payloads of Advertisement and Address-Resolution-Ack, the header options, and which refusals a node owes with
  which code.
- The smallest message and NPDU size a node must take.
- What a conforming node must offer besides this (the Network Port object with its SC properties for a `Server`).
