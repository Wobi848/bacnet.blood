# Change of value (COV)

Part of the [README](../README.md). Instead of being asked again and again, a device can report an object when it
changes (SubscribeCOV, ASHRAE 135, clause 13.14). A subscription is an entry in the device; this library makes one only
when you call `Client.subscribe_cov`, always for a limited time, and it changes no value.

```rust
fn follow_an_object(mut client: bacnet.Client, device: bacnet.Device, object: bacnet.ObjectId) -> Vec<str> needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    client.subscribe_cov(device, object, 7, 300, true)?
    let lines: Vec<str> = []
    while client.next_cov(10_000_000_000)? is .Some(notification) {
        for value in notification.values { lines.push("${notification.object.show()} ${value.property}: ${bacnet.Value.show_list(value.values)}") }
    }
    client.cancel_cov(device, object, 7)?
    lines
}
```

The example follows until ten seconds pass without a notification. The arguments of `subscribe_cov` after the object are
your process number (the device repeats it in every notification), the lifetime in seconds, and whether the
notifications are to be confirmed.

## The subscription

- The device reports the present state right after it accepted, then each change it counts: for an analog value a change
  of at least the object's COV_Increment, else a change of the value or of the status flags.
- **Renew** it by calling `subscribe_cov` again with the same device, object and process, before the lifetime is over.
  The library does not renew by itself.
- **Cancel** it with `cancel_cov`. Its notifications are not taken from then on, also when the device does not answer.
- A lifetime of 0 (no end) is refused with `Error.OutOfRange`, and so is a broadcast address; nothing is sent. A program
  that dies leaves a subscription that ends with its lifetime.

## Notifications

`client.next_cov(timeout_ns)` gives the next `CovNotification` of any subscription of this client, or `.None`. It is
taken only when it comes from the address (and the station behind a router) of the subscribed device and names its
process number, object and device; everything else is ignored and not answered. A confirmed notification is answered
with a SimpleACK when it is taken.

Notifications that arrive while the client waits for the answer to another request are kept for `next_cov`, at most
`MAX_WAITING_NOTIFICATIONS` (64). A search does not take them. Nothing is received while you call none of these, beyond
what the socket holds. An unconfirmed notification that is lost is gone; a confirmed one is sent again by the device,
and may be given twice when the SimpleACK was lost.

## From the command line

`bacnet_reader watch ADDRESS TYPE,INSTANCE` writes a line for each notification, renews at half the lifetime and cancels
the subscription at the end: after `--seconds`, or at Ctrl-C ([reader](reader.md)).

## Limits

No SubscribeCOVProperty (a chosen property or increment), no SubscribeCOVPropertyMultiple, no list of a device's
subscriptions in typed form. The tests use the analog output of bacnetio's plant and of bacnet-stack's server
([testing](testing.md)); routers, forwarded frames and strangers' notifications are checked in memory only. Never tried
on real equipment.
