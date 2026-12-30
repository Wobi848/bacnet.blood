# Other subnets, routers and Who-Has

Part of the [README](../README.md): how to reach devices that a plain broadcast search does not.

## Find devices in other subnets

A search can ask for less, and reach further. `bacnet.Query` says what: `Query.everyone()` is the search of the [README](../README.md),
`.in_range(InstanceRange.new(low, high)?)` asks only the devices from `low` to `high` (0 to 4,194,303, `low` not above
`high`), and `.in_network(RemoteNetwork.new(number, hops)?)` directs the Who-Is at one network (1 to 65,534) behind a
router, across at most `hops` routers (`DEFAULT_HOPS`, 255, is the usual). Out-of-range values fail with
`Error.OutOfRange` and nothing is sent. `bacnet.search_for(target, delivery, query, wait_ns)` sends it; `search` is
`search_for` with `Query.everyone()`. A device that answers although its instance is outside the range, or that is not on the network asked for
(a search for every network lists all), is not listed.
A router adds the network of a device to its answer, so `Device.station` says where it sits; the search goes to the
address you give, which is a router's (with `.Direct`) or a broadcast address that a router hears.

```rust
fn find_devices_of_one_network(router: std.sys.SocketAddr) -> Vec<bacnet.Device> needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let query = bacnet.Query.everyone().in_network(bacnet.RemoteNetwork.new(42, bacnet.DEFAULT_HOPS)?)
    bacnet.search_for(router, .Direct, query, 3_000_000_000)?
}
```

Routers do not forward broadcasts, so a host on a subnet without a router to the devices cannot find them this way. A
BBMD (annex J) can: a host that is **registered with a BBMD as a foreign device** sends its Who-Is to the BBMD
(Distribute-Broadcast-To-Network), which broadcasts it in its own network and to the other BBMDs; the answers come back
as Forwarded-NPDUs, or direct, and `search_through` lists them as `search_for` does.

```rust
fn find_devices_through_a_bbmd(mut client: bacnet.Client, own: std.sys.SocketAddr, bbmd: std.sys.SocketAddr) -> Vec<bacnet.Device> needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let registration = client.register_foreign_device(own, bbmd, 60)?
    let query = bacnet.Query.everyone().in_range(bacnet.InstanceRange.new(1000, 2000)?)
    let devices = bacnet.search_through(mut registration, query, 3_000_000_000)?
    client.unregister(registration)?
    devices
}
```

- Over [IPv6](ipv6.md#writing-and-foreign-devices) the same calls work with `Wire.Udp6`; `own` and `bbmd` are then each the address
  of one host (no group, `::` or IPv4-mapped one), never one of IPv4 and one of IPv6, and the two tables do not exist (`Error.OutOfRange`). This is checked
  in memory only: no IPv6 BBMD was ever tried.
- `register_foreign_device(own, bbmd, time_to_live)` asks the BBMD to forward broadcasts to `own`, which is this
  host's address **as the BBMD sees it** (after a NAT, the outside address). A time to live is 1 to 65,535 seconds.
  The BBMD may refuse (`Error.BbmdRefused { code: RESULT_REGISTER_REFUSED }`: it takes no foreign devices, or its table is
  full) or stay silent (`NoAnswer`). A result counts only when it comes from the BBMD that was asked, from that
  address; anything else is ignored. Registration is made only when you call it.
- **Renewal is a step you call.** There is no thread. `client.keep_registered(mut registration)` registers again when
  half of the time to live has passed (`registration.is_due()`) and says whether it did; call it between other work
  at least that often. A renewal that fails leaves the registration as it was.
- **When the renewal is missed:** the BBMD forgets the host once the time to live and its grace period of 30 seconds
  are over, and then forwards no broadcast to it. `search_through` does not wait for that: once the time to live has
  passed it fails with `Error.Expired` and sends nothing (`registration.remaining_ns()` is 0). If the BBMD has
  forgotten the host earlier (a restart), the search fails with `Error.BbmdRefused { code: RESULT_DISTRIBUTE_REFUSED }`
  and marks the registration as forgotten (`search_through` takes it as `mut`), so the next `keep_registered` registers
  again at once, however much of the time to live is left.
- `client.unregister(registration)` deletes the host's own entry (Delete-Foreign-Device-Table-Entry) when the program
  is done. If the BBMD has no such entry it refuses with `RESULT_DELETE_ENTRY_REFUSED`.
- `client.read_broadcast_table(bbmd)` and `client.read_foreign_table(bbmd)` give a BBMD's two tables, for diagnosis. A BBMD may
  keep them to itself (`BbmdRefused`). Nothing writes a table. A table of more than 149 entries does not fit the 1500
  octets that are received; it fails with `Error.TooLarge`.
- What arrives from the network stays untrusted: the length of every frame and of every table entry is checked, a
  broken frame is ignored, and a BVLC-Result counts only from the BBMD asked and only if it is an answer to the
  request in hand.

## Which routers, and which device has an object

`bacnet.search_routers(target, delivery, network, wait_ns)` sends a Who-Is-Router-To-Network (a local broadcast with
`.Broadcast`, a frame to one router's address with `.Direct`) for every network, or for the one `network` you name
(1 to 65,534; another number fails with `Error.OutOfRange` and nothing is sent). It collects the I-Am-Router-To-Network
answers within `wait_ns`: each router once, in the order of its first answer, with all the networks it named
(ascending, each once). A search for one network lists only the routers that name it. A router that could not pass a
message on says so with Reject-Message-To-Network; that is a result, `Routers.rejections` (`Rejection.show()` says it in
words), not an error.

```rust
fn list_routers(wait_ns: u64) -> bacnet.Routers needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    bacnet.search_routers(std.sys.SocketAddr.v4(bacnet.LIMITED_BROADCAST, 47808), .Broadcast, .None, wait_ns)?
}
```

`bacnet.find_object(target, delivery, query, sought, wait_ns)` is Who-Has: `Sought.Object(id)` asks for an object by its
identifier, `Sought.Named(name)` by its name (not empty, at most `MAX_SEARCH_NAME_OCTETS`, 255). The `Query` is the one of
a search for devices: a range of instances, and one remote network. The result is each device that answers with an
I-Have, once for each object, ordered by instance, with the object and the name the device gives it (`Holder.name` is `.None` when the name is in a character set that is not
read, so the device is listed by an identifier search and never by a name search). An answer for
something else than was asked, or from a device outside the range or the network, is not listed. A device often answers
by broadcast (as with a search), so the `Wire` has to hear broadcasts.

```rust
fn who_has_this_name(target: std.sys.SocketAddr, name: str) -> Vec<bacnet.Holder> needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    bacnet.find_object(target, .Broadcast, bacnet.Query.everyone(), bacnet.Sought.Named(name.clone()), 3_000_000_000)?
}
```

Answers are untrusted: at most 1,024 routers (and as many rejections), 65,534 networks of one router, and 4,096 holders are
kept, and a frame that cannot be read is skipped. `bacnet.ObjectId.parse` reads "analog-input,1", "analog-input 1" and
"0,1" (and gives `.None` for any other text), which is how the example tells an object from a name.

## A network's devices without naming its router

If you know the number of a network but not the router, `bacnet.find_router(target, delivery, network, wait_ns)` asks
(`search_routers` for that one network) and says what it found, in a `RouterToNetwork` of its own: `One(router)`,
`Nobody { rejections }` (a router that rejected a message to the network is in the list, and is not a router to it), or
`Several(routers)`. The library never picks one of several; a router that answers after `wait_ns` is not heard.
`network` is 1 to 65,534; another number fails with `Error.OutOfRange` and nothing is sent.

`bacnet.search_remote_network(target, delivery, network, wait_ns)` goes on: with exactly one router, it sends the Who-Is of
that network to the router's address (a unicast: that address has just said it reaches the network, no broadcast of
the subnet is needed, and no other host is asked) and returns `RemoteSearch.Devices { router, devices }`. The
devices' `address` is the router's and their `station` is set; an answer from another address or from another
network is not listed. A router that names the network and passes nothing on gives an empty list. With none or
several routers it returns `NoRouter { rejections }` or `SeveralRouters(routers)` and sends no Who-Is: choose a router
and call `search_for` with it. The call waits up to twice `wait_ns`.

For a device whose I-Am does not arrive, `client.identify_behind(router, station)` reads the wildcard device object
through the router, as `identify` does without one. A network outside 1 to 65,534 and a station address that is empty
(that would be a broadcast) or longer than 7 octets fail with `Error.OutOfRange` and send nothing.

```rust
fn find_the_devices_of_a_network(target: std.sys.SocketAddr, network: u16) -> Vec<bacnet.Device> needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    match move bacnet.search_remote_network(target, .Broadcast, network, 3_000_000_000)? {
        .Devices { devices, .. } => devices
        .NoRouter { .. } => []
        .SeveralRouters(_) => []
    }
}

fn identify_behind_a_router(mut client: bacnet.Client, router: std.sys.SocketAddr) -> bacnet.Device needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    client.identify_behind(router, bacnet.Station { network: 42, address: [9] })?
}
```

**Nobody proves who sent an I-Am-Router-To-Network.** BACnet has no authentication here: any host of the subnet can
say it is the router to a network, and a forged answer is one more entry in the list (so it shows up as `Several`, or as
the one router only when no other router answers in time). Use the result as a hint, check a device by
what it is (its object identifier, its name), and fix the router's address yourself where that matters.
