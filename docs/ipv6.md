# BACnet/IPv6

Part of the [README](../README.md). `Wire.Udp6` is the layer for BACnet/IPv6 (ASHRAE 135, annex U), beside
`Wire.Udp` for BACnet/IPv4. The client and its services are the same over both: the layer translates the frames. How
it came to be and what is still to come is in the [plan](ipv6-plan.md).

```rust
fn find_over_ipv6() -> Vec<bacnet.Device> needs { std.sys.Net, std.sys.Poll, std.sys.Clock } fails { std.sys.IoError } {
    let everyone = std.sys.SocketAddr.v6(bacnet.SITE_LOCAL_GROUP, 47808)
    let found: Vec<bacnet.Device> = []
    let here = std.sys.SocketAddr.v6(std.sys.Ipv6Addr.UNSPECIFIED, 47808)
    provide { bacnet.Wire.Udp6(here, .None) } {
        found = bacnet.search(everyone, .Broadcast, 3_000_000_000)?
    }
    found
}
```

A device found is read with `Client` as over IPv4; one whose address you know, with `Client.identify`.

## The layer

`Wire.Udp6(bind, vmac)`:

- `bind` is an address of this host with the port: a global one, a link-local one with its interface as the scope id,
  or `std.sys.Ipv6Addr.UNSPECIFIED` (`::`) for all of them.
- The socket is for IPv6 only. A program that wants IPv4 and IPv6 makes one layer and one client for each.
- `vmac` is this node's virtual address (3 octets on the network). Give a number up to `0x3FFFFF`, as a device
  instance, that no other node has: a node with the same one is not heard. With `.None` it is a random number above
  that range (clause H.7.2, from the clock). A larger one fails the layer with an `IoError` of the kind `.Invalid`.

## Addresses and groups

The groups are `bacnet.LINK_LOCAL_GROUP` (`FF02::BAC0`) and `bacnet.SITE_LOCAL_GROUP` (`FF05::BAC0`); which one the
devices listen to is theirs to say (the server of bacnet-stack 1.8.0 hears `FF05::BAC0` only). A link-local address,
and the group of the link, need the number of the interface as the scope id
(`std.sys.SocketAddr.v6_scoped`); the library does not look interfaces up. Which interface a datagram to the group of
the site leaves by is decided by the routes of the host. Give no scope id to any other address: the answers come
without one and would not count as the device's.

## What is not heard

**Blood 0.0.28 cannot join an IPv6 multicast group.** So this layer does not hear what is sent to a group:

- an I-Am that a device multicasts, so a search finds only the devices that answer the searcher directly, and says
  nothing about the others;
- unconfirmed notifications sent to a group;
- the Who-Is, or the resolution, that another node multicasts. A device that resolves our address that way cannot
  answer us.

Linux delivers such datagrams to a socket bound to `::` while some other program of the same host has joined the
group, so a search can find more on one host than on another. Sending to a group, and everything unicast, works.

## Virtual addresses

A unicast names the virtual address of the node it is for. The layer keeps them to itself: it learns them from every
frame it reads, and answers those who ask for its own. It remembers at most 1024 nodes; what it has not heard from for
a minute it asks again, as a node that restarted may have another number.

When it does not know one, `send` asks the node first and waits for the answer: three times one second. What arrives
meanwhile is kept, at most 64 datagrams, for the next `receive`. Without an answer nothing is sent and `send` returns as
if it had been, so a client says `Error.NoAnswer`, after up to three seconds more for each attempt. A target that
is not IPv6, and a unicast to a group, fail with an `IoError` of the kind `.Invalid` (the client says
`Error.Unreachable`).

Nothing of this is proof of who a node is: whoever forges the address of a node can also claim its virtual address, so
that what is sent to it gets lost for up to a minute. A forwarded frame needs no forged address, so what it says never
replaces what the node said itself in the last minute. At most 100 resolutions are answered in a second, some of them to
the address a forwarded one names.

## Writing and foreign devices

Writing, and everything else that changes a device or subscribes, works over IPv6 as over IPv4, with the rules of
[writing](writing.md): one device, never a group, `::` or an IPv4-mapped address, nor a link-local one without its scope id (`Error.OutOfRange`, nothing sent).

`Client.register_foreign_device(own, bbmd, ttl)`, `search_through` and `unregister` take IPv6 addresses
([other subnets](other-subnets.md)), both of one host. **No IPv6 BBMD was ever tried**: registering, distributing a
search and the forwarded answers rest on tests in memory written from annex U. BACnet/IPv6 has no broadcast or foreign
device table, so `read_broadcast_table` and `read_foreign_table` fail with `Error.OutOfRange` for an IPv6 BBMD.

## From the command line

`bacnet_reader` goes over IPv6 when its address is one of IPv6; a link-local address, and the group of the link, have
the number of the interface after a `%` (`fe80::1%2`; `ip link` lists the numbers). See [the reader](reader.md#over-ipv6).

## What does not work yet

- What is sent to a group is not heard (above).
- A [device](device.md) (`Server`) over this layer has not been tried. The layer cannot tell a unicast frame that was sent
  to a group from one that was sent to this host, so a server would answer, and take a write, from one too.

## What was tried

`tests/ipv6.sh`, in two network namespaces joined by a veth pair, with `bacnet_reader` against the server of bacnet-stack
1.8.0 built for IPv6 ([testing](testing.md)): a search of the group of the site; the objects, names and present values read
by the device's global and by its link-local address, equal to what is read from the same server over IPv4; a write at a
priority and its release, `write-many`, a refused write, one notification of a subscription; and a registration as a
foreign device, which this server, being no BBMD, refuses. No other program for BACnet/IPv6 was tried, and no real device.
The unit tests (`wire6_tests.blood`, over loopback, `wire6_node_tests.blood`, and `foreign6_tests.blood` with a BBMD in
memory) cover floods, datagrams that are too long, the resolution that nobody answers, and the frames of a BBMD.
