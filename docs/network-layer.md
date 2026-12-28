# The network layer

Part of the [README](../README.md).

`Wire.Udp(bind, port, broadcasts)` opens one socket on `bind`:`port` to send from and receive answers.
Linux gives a socket bound to one address no broadcasts, and devices may answer a search by
broadcast, so for a search the layer opens more sockets bound to the broadcast addresses themselves:
`.Limited` hears 255.255.255.255, `.Subnet(address)` also the subnet's broadcast address, which
**you** give. `.Unheard` opens none and is enough for reading from known devices.

- The port is not shared (no `SO_REUSEADDR`). A second program, or a second layer, on the same address and
  port fails to open with an `std.sys.IoError` of kind `.Other { code: std.os.EADDRINUSE }`.
- A broadcast socket hears only broadcasts to its address, so a search does not list devices of other
  networks reached through the subnet's broadcast address. A broadcast to 255.255.255.255 is heard whichever
  interface it came in on; use the subnet's address to be sure.
- Every layer that hears broadcasts listens on 255.255.255.255, so two searches of one host on the same port
  collide there even from different own addresses: the second fails like a port in use, and the example says
  so. Run searches one after the other. Reading (`.Unheard`) does not collide.
- With `bind` set to 0.0.0.0 the socket hears everything already, from every interface, and
  `broadcasts` has no effect.

## Search

`search` sends a Who-Is and collects the devices that answer within the time you give, ordered by
instance. It needs the service `Wire`, so it works over any network.

```rust
fn find_devices(target: std.sys.SocketAddr) -> Vec<bacnet.Device> needs { bacnet.Wire } fails { std.sys.IoError } {
    bacnet.search(target, .Broadcast, 3_000_000_000)?
}
```

`.Broadcast` says the Who-Is goes out as a broadcast frame; `.Direct` asks one device by its address.
The caller says which: the address says nothing about the network's mask, so the library never guesses
from the look of an address. A device may answer a broadcast search by broadcast, so a `.Broadcast`
search wants a network that hears broadcasts (below); over one that hears none it finds only the devices
that answer the sender directly, and nothing tells you about the others.

To use the real network, provide the UDP layer. It is given the address to send from, the port, and
which broadcasts to hear:

```rust
fn find_devices_on_the_network(own_address: std.sys.Ipv4Addr, subnet_broadcast: std.sys.Ipv4Addr) -> Vec<bacnet.Device> needs { std.sys.Net, std.sys.Poll, std.sys.Clock } fails { std.sys.IoError } {
    provide { bacnet.Wire.Udp(own_address, 47808, .Subnet(subnet_broadcast)) } {
        find_devices(std.sys.SocketAddr.v4(subnet_broadcast, 47808))?
    }
}
```

Devices in other subnets, behind routers or a BBMD, are in [other-subnets.md](other-subnets.md).
