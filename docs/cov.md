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

## One property

`client.subscribe_cov_property` follows one property of an object instead of the object (SubscribeCOVProperty, clause
13.15), and can say how far a numeric value has to move before the device reports it:

```rust
fn follow_a_property(mut client: bacnet.Client, device: bacnet.Device, object: bacnet.ObjectId) -> Vec<str> needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    client.subscribe_cov_property(device, object, bacnet.PROPERTY_PRESENT_VALUE, .None, .Some(0.5), 7, 300, true)?
    let lines: Vec<str> = []
    while client.next_cov(10_000_000_000)? is .Some(notification) {
        for value in notification.values { lines.push("${notification.object.show()} ${value.property}: ${bacnet.Value.show_list(value.values)}") }
    }
    client.cancel_cov_property(device, object, bacnet.PROPERTY_PRESENT_VALUE, .None, 7)?
    lines
}
```

The arguments after the object are the property, an array index (`.None` for the whole property), the increment
(`.None`: the device chooses), your process number, the lifetime and whether the notifications are to be confirmed.
What is said above about renewing, cancelling and refused calls holds here too. An increment that is not a finite
number of 0 or more is refused with `Error.OutOfRange` before anything is sent.

The notifications are those of `next_cov`. A device puts the property into them, and the status flags when the object
has them; the library takes what it is sent, also with less or more.

A notification does not say which subscription it belongs to, only the device, the object and your process number.
While you have several of those (the object and a property, or two properties), cancelling one leaves the others
taken, and so is what the device may still send for the cancelled one. To tell them apart, give each its own process
number.

A device without the service refuses with `Error.Rejected` (reason 9, unrecognized-service). The library does not fall
back to `subscribe_cov`; that is your decision.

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
the subscription at the end: after `--seconds`, or at Ctrl-C ([reader](reader.md)). With `--property` (a name or a
number) it follows that property alone, and `--increment` gives the increment.

## Testing your program

`bacnet.Fake` has devices that take these subscriptions and report changes: [fake](fake.md#change-of-value).

## Limits

No SubscribeCOVPropertyMultiple, no list of a device's subscriptions in typed form. The tests use the analog output of
bacnetio's plant and of bacnet-stack's server ([testing](testing.md)); routers, forwarded frames and strangers'
notifications are checked in memory only. Never tried on real equipment.

SubscribeCOVProperty was checked against bacnetio's plant only: the present value with an increment of 5 (a change of 2
is not reported, a larger one is) and without one, confirmed and unconfirmed, renewal and cancellation. The status flags
came with each notification. bacnet-stack 1.8.0 does not have the service; its refusal is checked. Not checked against
a simulator: an array index, the object and a property of it subscribed at once, and increments of other properties
than the present value. What the library does with the first two is tested in memory only.
