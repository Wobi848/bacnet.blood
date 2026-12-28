# Several devices at once

Part of the [README](../README.md).

A request after the other is slow when devices are silent: a search that lists twenty devices of which every one
is silent when asked for its name took three attempts of a second each, twenty times. `Client.name_devices`,
`Client.read_at_once` and `Client.read_next_entries_at_once` ask many devices at the same time over the one `Wire`:

- **One request open per device.** A controller is weak; it is never asked a second thing before it answered the first
  (or its attempts ran out). Several reads of one device go one after the other, beside the reads of the others. Devices
  behind one router share its address and are told apart by their station.
- **At most `client.devices_at_once` devices at the same time**, 8 unless you change it (`DEFAULT_DEVICES_AT_ONCE`; 0 is
  taken as 1). A device with a request open, silent ones included, counts.
- **A silent device holds up only itself.** Its attempts (`Options`) run beside the others; the others are answered
  while it is waited for. The twenty silent devices cost three waves of three seconds (8 + 8 + 4), not a minute.
- **Each answer goes to the request it belongs to**, matched by the address, the station and the invoke ID (and, as
  before, by what was asked); a stray, late or foreign datagram is dropped. Segmented answers are put together as before.
- A device that refuses, is silent or cannot be sent to fails only its own reading (`Outcome.Failed`, `Problem`,
  `DeviceEntries.interrupted`). Cannot be sent to is a station address of more than 255 octets (`Error.TooLarge`) or an
  address that the socket refuses (no route, port 0; `Error.Unreachable`); `std.sys.IoError` does not name the address, so
  they are told by the kind of the error (invalid, denied, not permitted, network or host unreachable, address not
  available). Any other error of the socket still fails the call.

```blood
fn name_many_devices(mut client: bacnet.Client, devices: Vec<bacnet.Device>) -> Vec<bacnet.Named> needs { bacnet.Wire } fails { std.sys.IoError } {
    client.devices_at_once = 4
    client.name_devices(devices)?
}

fn read_entries_of_many_devices(mut client: bacnet.Client, mut jobs: Vec<bacnet.DeviceEntries>) needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let finished = false
    while !finished {
        client.read_next_entries_at_once(mut jobs, bacnet.OBJECTS_PER_REQUEST)?
        finished = true
        for job in jobs { if !job.is_finished() { finished = false } }
    }
}
```

`read_at_once(reads)` gives the `Outcome` of each `DeviceRead` in order. `read_next_entries_at_once(mut jobs, per_request)` is one step: it
asks every unfinished `DeviceEntries` for its next `per_request` objects with one ReadPropertyMultiple, and adds the
entries to the job, so the caller can show them as they come and stop between steps. A device that does not answer is asked
for one property by ReadProperty (one attempt), together with the other silent ones: when it answers it drops
ReadPropertyMultiple and is read one by one, as `read_entries` does it; when it is silent again it is `interrupted` with
`Error.NoAnswer`, and so is one that answered ReadPropertyMultiple before. A silent device thus costs its attempts and
one more wait, beside the others. One that refuses, is known to take no ReadPropertyMultiple, or whose request does not
fit its APDU is read by `read_entry_batch` after the others have been asked, one device after the other.

**Why this design.** There is no thread and no task: one loop in the caller's call holds the open requests (at most the
limit), waits for the next datagram or for the nearest end of an attempt, and hands the datagram to the request that waits for
that sender. It is the simplest thing that works over any `Wire`, also the in-memory one with its virtual clock (so the tests
are exact: they check how many devices were open at once and that no device was asked twice), because the only
thing it needs from the network is `receive` with a timeout. Tasks sharing one socket would need an
arrival to be routed to the right task, which is this loop, plus a socket layer that can be shared. The request after the other of today's
functions and the loop use the same code for one open request (the segments, the acknowledgements, the times), and
nothing about the functions of today changed. What is not done at once is whatever needs a decision in the middle (the
halving and the single reads of `read_many`): re-writing those as steps would have been a second implementation of the
same rules, so they stay with the one-device functions.
