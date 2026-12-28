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
