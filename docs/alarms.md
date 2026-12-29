# Alarms and events

Part of the [README](../README.md). A device reports an object that is out of its normal range, or in a fault, as an
alarm. This library reads which alarms a device has (GetEventInformation, ASHRAE 135, clause 13.12), receives the
notifications a device sends (ConfirmedEventNotification and UnconfirmedEventNotification, clauses 13.8 and 13.9) and
acknowledges an alarm (AcknowledgeAlarm, clause 13.5), the last only when you call `Client.acknowledge_alarm`.

```rust
fn list_the_alarms(mut client: bacnet.Client, device: bacnet.Device) -> Vec<str> needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let lines: Vec<str> = []
    for alarm in client.read_alarms(device)?.entries {
        lines.push("${alarm.object.show()} ${alarm.state.show()} ${alarm.unacknowledged().len()} to acknowledge")
    }
    lines
}

fn acknowledge_the_first(mut client: bacnet.Client, device: bacnet.Device) -> bool needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    for alarm in client.read_alarms(device)?.entries {
        let open = alarm.unacknowledged()
        if open.is_empty() { continue }
        return client.acknowledge_alarm(device, alarm, open[0], "Operator 1", .None)? is .Accepted
    }
    false
}
```

## Which alarms a device has

`client.read_alarms(device)` gives an `AlarmList`: its `entries` are an `EventSummary` for each object that is in an alarm or has a transition that was not
acknowledged: the object, its `EventState`, which of the three transitions (to off-normal, to fault, to normal) were
acknowledged, the time stamp of each (`TimeStamp`: a time, a sequence number or a date and a time, with the fields the
device does not know left `UNSPECIFIED`), the notify type, which transitions the object reports and their priorities. A
state or a notify type that the library does not know is kept as its number (`EventState.Other`). The list also says where
it came from (`source`) and whether it is `complete`.


- A device that has more than fits one answer says `more events`; the library asks again after the last object of the
  page, as long as a page brings an object that was not listed yet, up to `MAX_LISTED_ALARMS` (1024) objects. A device that
  says more and gives nothing new (an empty page, or the same objects again), or that has more than that, ends the
  list: what was read is returned with `complete` false, and the others are not known. A device that names an object twice
  has it listed once. The number of pages is not limited by itself: a device with a small APDU needs many.
- A device that says it does not have the service is asked with GetAlarmSummary (clause 13.7), which the standard has
  deprecated. These are the refusals: a Reject PDU "unrecognized service", an Error PDU "services, service request denied"
  and an Error PDU "device, operational problem" (which bacnetio's plant gives). Any other failure of the first request
  (another error, an abort, silence) is the failure and is not tried with the other service. GetAlarmSummary gives only the
  object, its state and the acknowledged transitions: `time_stamps`, `notify_type`, `enabled` and `priorities` are `.None`,
  never guessed, and an object that is only in a fault, or has a return to normal that was not acknowledged, may be missing
  from its list. The list says so: its `source` is `AlarmListSource.AlarmSummary`, also when it is empty, and
  `bacnet_reader alarms` prints a line about it. If that is refused or not answered too, the first refusal is the failure.
- Reading several devices at once is not offered: paging makes each device several requests in a row, which
  `read_at_once` (one request each) does not do. A loop over the devices does it, one after the other.

## Receiving notifications

```rust
fn listen_for_alarms(mut client: bacnet.Client, device: bacnet.Device) -> Vec<str> needs { bacnet.Wire } fails { std.sys.IoError } {
    client.accept_events(device, 7)
    let lines: Vec<str> = []
    while client.next_event(10_000_000_000)? is .Some(event) {
        lines.push("${event.object.show()} ${bacnet.event_type_name(event.event_type)} ${event.to_state.show()} ${event.message ?? ""}")
    }
    lines
}
```

`client.accept_events(device, process)` says from which device and for which process identifier notifications are taken;
`next_event(timeout_ns)` gives the next `EventNotification`, or `.None`. Anything else that arrives is ignored and not
answered, the same way as for COV: the sender has to be the address (and the station behind a router) of the device, and
the process the one named. A confirmed notification is answered with a SimpleACK when it is taken, only then. Notifications
that arrive while the client waits for another answer are kept (at most `MAX_WAITING_NOTIFICATIONS` of each kind: COV
notifications and event notifications have 64 of their own, in one inbox). `ignore_events` takes the entry back, and drops
the waiting notifications that no other entry takes. A device sends a confirmed notification again when the SimpleACK is
lost, so one may be given twice.

**This library does not enter itself into a device's list of recipients.** A device sends notifications only to the
recipients in the Recipient_List of a Notification Class object, and putting an address there is a write to the device's
configuration, which the library never does by itself. You put the entry there, with the address of this host, the port
and a process identifier of your choice, the same one you give `accept_events`. **`Client.write` cannot do it**: a
recipient is a structure (a destination with its days, times, address and process), and `Client.write` refuses values
that are constructed or have context tags (`Error.Unwritable`). So use the device's own configuration tool, or another
BACnet tool that writes the Recipient_List (property 102) of the Notification Class object. The reader's `events` command
listens and sends nothing.

An `EventNotification` has the process, the device, the object, the time stamp, the notification class and priority, the
event type (`event_type_name` gives its name), the message text (in UTF-8, ISO 8859-1, UCS-2 or UCS-4; another character set
is shown as `Value.Unsupported` shows it), the notify type, whether it needs an acknowledgement, the state before and after, and
the `EventValues`. These are typed for change of bitstring, change of state, change of value, command failure, floating
limit, out of range, change of life safety and change of reliability, with the status flags where the standard has them.
Every other event type, and a typed one that does not have the fields it should or has one more than the standard names, is
`EventValues.Other` with the values as they came (a tree of `Value`, see `Value.Constructed`): nothing is dropped. A field a device may leave out is `.None`.

## Acknowledging

`client.acknowledge_alarm(device, alarm, transition, source, at)` acknowledges one transition of an alarm that
`read_alarms` gave. The state and the time stamp of the event are taken from `alarm`, as the standard asks, so read first;
`source` is your name (a person or a program), which the device keeps; `at` is the time of the acknowledgement, which
the library cannot know: with `.None` the device gets a time with every field unspecified. The result is a
`WriteOutcome`, as for a write: `Accepted` for a SimpleACK, `Unconfirmed` when nothing came (the acknowledgement may have
been done: read the alarms again). It is sent once unless you set `Options.write_attempts`. A device that
refuses fails as `Error.Device`, `Error.Rejected` or `Error.Aborted`.

Nothing is sent, and the call fails with `Error.OutOfRange`, when `source` is empty or longer than 252 octets, when `alarm`
has no time stamps (it came from GetAlarmSummary), when the transition is to off-normal and the object is not in one of
the states off-normal, high limit, low limit or life safety alarm now, or when the device is a broadcast.

An alarm that came and went (it is back to normal, its transition to off-normal is not acknowledged) is in the state
normal now, so the state that the transition went to is not known and is **not guessed**.
`client.acknowledge_alarm_in_state(device, alarm, transition, state, source, at)` takes it from you, one of the states
off-normal, high limit, low limit and life safety alarm, and sends it with the time stamp of that transition.
`event_to_acknowledge` on the `EventSummary` gives the state and the time stamp that a call would send, or `Error.OutOfRange`.
For the transitions to fault and to normal the state is implied, and a `state` that is another fails the same way.

## From the command line

`bacnet_reader alarms ADDRESS` writes a line for each object: type and instance, state, since when, acknowledged or not, and
the name. `bacnet_reader events ADDRESS --process N --seconds S` listens and writes a line for each notification.
`bacnet_reader acknowledge ADDRESS TYPE,INSTANCE --name WHO` shows what it will send (the transition, the state and the time
stamp that go out) and sends it only with `--yes`; what cannot be sent is refused already without it, with a sentence that says
what to give, for an alarm that came and went `--state` ([reader](reader.md)).

## Limits

- No GetEnrollmentSummary, no AcknowledgeAlarm for an event that is not in the device's list, no enrolling of a
  recipient, no Event Enrollment objects, no setting of limits (they are properties; `Client.write` writes the simple ones).
- The notifications of a device that you accept are not checked against its list: any frame from its address with the
  process you named is taken. An unconfirmed notification can be forged on a network where addresses can.
- Reading is checked against bacnetio's plant and the server of bacnet-stack, which bacnetio reads as well; the
  acknowledgement against the server of bacnet-stack only (the plant has no alarm); **the receiving of notifications against
  no reference device**: bacnet-stack sends them only to a recipient list that cannot be written from here, and the plant sends
  none. It is checked with frames built from the standard, in memory and over a real socket
  from a made-up address ([testing](testing.md)). Never tried on real equipment.
