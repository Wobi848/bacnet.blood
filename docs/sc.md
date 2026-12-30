# BACnet/SC

**It cannot be used with a real hub.** A hub demands a client certificate, and the TLS of Blood 0.0.28 has none to
give ([pull request 4854](https://github.com/anomalyco/blood/pull/4854) of Blood). Until it has one, the package
connects to nothing but a stand-in hub that a test made on the same machine. This is not BACnet/SC support.

The package `bacnet_sc` in the folder `sc/` is what exists of [the plan](sc-plan.md): the BVLC-SC messages, the
connections of a node, and the layer `Sc`, a `bacnet.Wire` over a hub. BACnet/SC is annex AB of ASHRAE 135, and
**the package was written without its text**. What two hubs were seen to do, with a hand-made node, is marked
**[seen]** in the plan; what comes from memory is marked **[memory]** there and named in the comments of the code.
None of it is checked against the standard, and no hub has ever seen this code.

## What it refuses

`Sc` takes a hub only when both hold, and there is no option to switch this off:

- the URI is `wss://127.a.b.c:port`, an IPv4 loopback address written as numbers (else `NotALoopbackHub`);
- the hub's certificate is signed by the authority the caller gives and names `bacnet-sc-stand-in.invalid`, a name no
  real host has (else `CertificateRefused`).

The same holds for the failover hub. What a program of your own does with what arrives on loopback, the package cannot
know.

## The layer

`bacnet_sc.Sc(options)` is provided where `bacnet.Wire.Udp` would be; the client, the services and `Server` are
unchanged. It needs `std.sys.Net`, `Poll`, `Clock`, `Random` and `Threads`; the package's `http` and `tls` ask for
more caps than `bacnet` has, so `sc/` is a workspace of its own and builds against the published `bacnet` 0.7.0,
not against the folder beside it.

| In `ScOptions` | |
|---|---|
| `hub`, `failover` | the URIs; `failover` may be `.None` |
| `ca_pem` | the certificate of the authority, PEM |
| `uuid` | the 16 octets of the device, kept by the caller for the life of the device |
| `connect_wait_ns`, `heartbeat_ns` | 10 s and 300 s by default (from memory) |
| `reconnect_min_ns`, `reconnect_max_ns` | the pause between attempts, 10 s to 600 s by default (from memory) |

There is no client certificate and no key to give, and no way to expect another name in the hub's certificate.

- **Start.** The layer starts when a hub has accepted the node, the failover hub if the primary one does not, and
  else fails with an `ScError`: `NotALoopbackHub`, `BadCa`, `BadTimes`, `Unreachable`, `CertificateRefused`,
  `Handshake`, `HubRefused` with the hub's error class and code, `NoAnswer`, `Thread`, `NoRandom`.
- **A thread of its own** holds the connection, answers the hub and sends heartbeats while the program does anything
  else. When the hub goes, it connects again by itself; until then `send` and `receive` fail with an
  `std.sys.IoError` (`ENOTCONN`), `receive` after its time. The end of the layer leaves the hub within a second.
- **Addresses.** The address of a node is its virtual address (VMAC) written as four octets of IPv4 and a port. It
  says nothing about where the node is. A broadcast goes to every node of the hub, whatever address it was sent to.
- **Stand-ins.** The client does not write to a multicast address, and a `Server` does not answer port 0; a virtual
  address can read as either (about one random one in sixteen as multicast). Such a node is shown as `240.0.0.0` with
  a port of its own, from a table of 1024 entries of this run. An entry is never given to another node; when the
  table is full, further such nodes are not heard.
- **Bounds.** A message of the hub is at most 1600 octets and an NPDU 1497; 16 NPDUs wait to be sent (more are
  dropped) and 64 datagrams wait for the program (the oldest is dropped).

For a `Server`, give any address that no node has as `ServerOptions.address`, and `bacnet.LIMITED_BROADCAST` as
`broadcast`; [sc/check/main.blood](../sc/check/main.blood) does so.

## What was tried

`tests/sc.sh` (a part of `tests/simulators.sh`) runs in a network namespace: a stand-in hub written in Blood
(`sc/check`), a `Server` behind it and a client. The client finds the device, reads, writes, subscribes (COV) and is
told of the change, stays connected over heartbeats, and both connect again after the hub was stopped and started.
The failover hub is used when the primary one is not there at the start. A certificate for another name and a hub
elsewhere are refused.
The unit tests use no private key, so the TLS handshake is only tried there; they check the WebSocket (subprotocol,
ping, close) against octets written out.

The stand-in **demands no client certificate**, and it was written from the same plan as the package, so it says
nothing about a real hub. Not tried: any other hub or node, the way back from the failover hub to the primary one
over sockets (only in memory), direct connections (there are none), being a hub.

The TLS of Blood is unaudited and not for production, and revocation is not checked.
