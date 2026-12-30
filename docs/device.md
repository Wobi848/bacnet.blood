# Being a device

Part of the [README](../README.md). **BACnet/IP has no authentication: whoever reaches the port can read the device,
subscribe to it, write what the program made writable (a writable schedule then also moves the objects it writes, a writable trend log can be stopped and emptied) and acknowledge the alarms that the program said need it.** Make nothing writable that must not be changed from the
network, and keep the port off networks you do not trust.

A program offers a device and a few values with `bacnet.Server`: others find it with Who-Is and Who-Has, read it with
ReadProperty and ReadPropertyMultiple, write it with WriteProperty and WritePropertyMultiple and follow it with
SubscribeCOV and SubscribeCOVProperty, its objects can report [alarms](#alarms), and it can have
[schedules and calendars](#schedules-and-calendars) and [trend logs](#trend-logs). `examples/device`
is a small program around it.

```rust
fn be_a_thermostat(own: std.sys.SocketAddr, everyone: std.sys.SocketAddr, vendor: u16, rounds: u64) -> Vec<bacnet.ServerWrite> needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error, bacnet.ObjectIdError } {
    let server = bacnet.Server.new(bacnet.ServerOptions { instance: 4321, name: "Boiler room", vendor_identifier: vendor, model_name: "Thermostat", firmware_revision: "1", application_software_version: "1", address: own, broadcast: everyone })?
    defer bacnet.Server.close(move server)
    let temperature = bacnet.ObjectId.new(0, 1)?
    server.add(bacnet.ServerObject { id: temperature, name: "Room temperature", present_value: .Real(21.5), units: 62, cov_increment: 0.5 })?
    server.add(bacnet.ServerObject { id: bacnet.ObjectId.new(2, 1)?, name: "Room setpoint", present_value: .Real(21.0), units: 62, writable: true, lowest: .Some(15.0), highest: .Some(25.0) })?
    server.announce()?
    let written: Vec<bacnet.ServerWrite> = []
    for _ in 0..rounds {
        if server.serve(1_000_000_000)? is .Some(write) { written.push(write.clone()) }
        server.set_value(temperature, .Real(21.7))?
    }
    written
}
```

The program provides the `Wire`: `bacnet.Wire.Udp(own, 47808, .Subnet(broadcast))` with the broadcast address of its
subnet, so that it hears Who-Is. The library has no thread: while nothing calls `serve`, nobody is answered and nobody
is notified, and a peer sends again or gives up. `serve` returns after its time, or sooner with a write. `vendor` is
the identifier ASHRAE assigned to you; there is no default. A `Server` is a handle that has to be closed.

## Objects

Analog Input, Output and Value take a `Value.Real`; Binary Input, Output and Value a `Value.Enumerated` of 0
(inactive) or 1 (active); Multi-State Input, Output and Value a `Value.Unsigned` from 1 to `number_of_states`, which is
1 to 255 and has to be given. `state_text` is empty (the object then has no State_Text) or one text of at most 255
octets for each state. A present value outside the states is refused by `add`, `set_value` and a write. `units` is the number of `unit_name` and matters for analog objects. `set_value` changes
the Present_Value of an input or a value, `present_value` reads it. The present value given for an output is its
Relinquish_Default; its priority array starts empty, and `set_value` refuses an output. A server holds 256 objects
(the classes, schedules, calendars and trend logs included),
with names that are unique, the device's included.

Every object has Object_Identifier, Object_Name, Object_Type, Present_Value, Status_Flags (only in-alarm can be true), Event_State
(normal unless the object [reports](#alarms)), Out_Of_Service (false) and Property_List; analog ones Units and COV_Increment (`cov_increment`, 0 unless
said), binary inputs and outputs Polarity (normal), multi-state ones Number_Of_States and, with texts, State_Text, outputs Priority_Array and Relinquish_Default, and any with a
description Description. The device object has the properties the standard requires of it and
Active_COV_Subscriptions, with Protocol_Revision 14, Database_Revision growing with every object added and
Segmentation_Supported segmented-transmit, with APDU_Segment_Timeout and Max_Segments_Accepted 1 (with
`segmented_answers: 0` it is no-segmentation, and both are absent).

## Written

Of these objects only the Present_Value of one with `writable: true` is taken, never of an input (for schedules and
calendars see [below](#schedules-and-calendars), for trend logs [there](#trend-logs)). An analog object may name a
`lowest` and a `highest` value; a write outside them is refused (they do not bind `set_value`). There is no way to
reject a write after the fact.

- An output is commanded at a priority from 1 to 16 (16 when the write names none); the highest one that holds a
  value decides, Null releases one, and with none the Relinquish_Default is the value. Priority 6 is reserved by the
  standard for minimum on and off times and refused.
- A multi-state value or output takes an unsigned number from 1 to the number of states.
- A value object has no priority array: the value is written, a priority is ignored and Null is refused.
- The errors are write-access-denied, value-out-of-range, invalid-data-type, unknown-object, unknown-property and
  property-is-not-an-array.

`serve` hands each accepted write to the program as a `ServerWrite`: the object, the value, the priority, what the
Present_Value is now and the address it came from (which can be forged). At most 64 wait; then the oldest is dropped,
and `present_value` still says what holds. A client that did not hear the answer writes again, and the program is told
again.

WritePropertyMultiple makes its writes one after the other, in the order of the request, each as a WriteProperty would.
**It is not all or nothing:** the first write that is refused ends the request, the error names it (object, property,
element), what came before stays written and is told to the program, and what comes after is not looked at. A request
that cannot be read to its end is rejected and writes nothing, one without a write is rejected (missing required
parameter). One with more than 64 writes is rejected whole (too many arguments).

## Followed

SubscribeCOV is taken for every object but the device, confirmed or unconfirmed, for 1 second to 8 hours; a subscription without an
end only with `ServerOptions.endless_subscriptions`. A subscriber is told the Present_Value and the Status_Flags at
once and then when the value changes, an analog one by at least its COV_Increment, **at most once a second** for one
subscription (a value that changes back within that second is not told). A confirmed notification is sent again three
times (`ServerOptions.apdu_retries`), 3 seconds apart, and then given up: **the subscriber then has an old value until the next change**; until its answer no further one is sent for that subscription.
Notifications go out in `serve` and, beside a client, while the client waits: a value that `set_value` changes is sent
then.

SubscribeCOVProperty follows the Present_Value or the Status_Flags of an object, with the same lifetimes, confirmed or
not. For the Present_Value of an analog object the increment of the subscriber counts, without one the object's
COV_Increment; a notification holds the Present_Value and the Status_Flags. A subscription to the Status_Flags
is told them at once, when an [alarm](#alarms) begins or ends, and again when renewed; a change of them is also told
to a subscriber of the Present_Value. It is a subscription of its own beside a SubscribeCOV of
the same process and object, ends on its own cancellation, and counts in the same table. Another property is refused
(not-cov-property or unknown-property), as are an element (property-is-not-an-array) and an increment that is negative
or not finite (value-out-of-range).

## Alarms

An object with an `alarm` (`ServerAlarm`) goes off-normal by itself (intrinsic reporting): an analog object beyond its
`high_limit` or below its `low_limit` (OUT_OF_RANGE: high-limit, low-limit, and normal again only `deadband` inside the
limit), a binary or multi-state object at one of its `alarm_values` (CHANGE_OF_STATE: offnormal). A state changes when
the condition has lasted `time_delay_s`. Who is told stands in a Notification Class that **only the program** adds and
changes: no request can enter a recipient.

```rust
fn report_alarms(server: bacnet.Server, operator: std.sys.SocketAddr) needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error, bacnet.ObjectIdError } {
    let ack_required = bacnet.TransitionFlags { to_off_normal: true, to_fault: false, to_normal: false }
    server.add_notification_class(bacnet.ServerNotificationClass { instance: 1, name: "Alarms", ack_required, recipients: [bacnet.ServerRecipient { address: operator, process: 7 }] })?
    let alarm = bacnet.ServerAlarm { notification_class: 1, high_limit: .Some(90.0), deadband: 2.0, time_delay_s: 30 }
    server.add(bacnet.ServerObject { id: bacnet.ObjectId.new(0, 2)?, name: "Flow temperature", present_value: .Real(60.0), units: 62, alarm: .Some(alarm) })?
    let _ = server.serve(1_000_000_000)?
}
```

The class has to be there before the object that names it, and counts among the 256 objects. `set_recipients` replaces
its list (at most 16); `event_state` and `acknowledged` say where an object stands. A recipient is an address (with the
`station` behind a router), a process identifier, whether it has to answer (`confirmed`, the default) and which
transitions it takes. A broadcast is only sent to when the program names the broadcast address of the server (or
255.255.255.255), and unconfirmed; another subnet's broadcast address is not recognised as one. Alarm objects have
Event_State, Acked_Transitions, Event_Time_Stamps, Event_Enable, Event_Detection_Enable, Notification_Class,
Notify_Type, Time_Delay and High_Limit, Low_Limit (the ones given), Deadband and Limit_Enable, or Alarm_Value or
Alarm_Values; a class has Notification_Class, Priority, Ack_Required and Recipient_List. None of them can be written.

- A value without a time delay changes the state as it is set or written, so a short excursion is told too. A time
  delay runs from the first `serve` (or wait of a client beside it) that sees the condition.
- **Time stamps are sequence numbers** (1 to 65,535, then from 1): the library has no time of day. 0 is never.
- GetEventInformation lists the objects that are not normal or wait for an acknowledgement, in the order they were
  added, as many as one APDU holds, with "more events" for the rest. GetAlarmSummary is not served.
- AcknowledgeAlarm is taken from **anyone who reaches the port**, for a transition whose `ack_required` the program set;
  it has to name the state and the time stamp of the last such event (an off-normal state also as offnormal). The
  recipients are then sent an ack-notification. Who acknowledged, and when, is not kept. A wrong one is refused
  (invalid-time-stamp, invalid-event-state, no-alarm-configured, unknown-object) and changes nothing.
- At most 64 notifications wait, one for each recipient; then the oldest is dropped, even a confirmed one
  that is being sent again: a value that changes all the time, or that somebody keeps writing, can push out the alarms of other objects. They share the 32 a second with
  the COV notifications and go before them, and a confirmed one is sent again as those are, then given up.
- There is no fault detection (no Reliability), no Time_Delay_Normal and no message text. The standard reports a binary
  or multi-state **output** by comparing it with a feedback value (COMMAND_FAILURE), which the server does not have: here
  an output with `alarm_values` is reported like a value object, and clients may not expect that.

## Schedules and calendars

`add_calendar` adds a Calendar (`ServerCalendar`), `add_schedule` a Schedule (`ServerSchedule`). **The library has no
clock:** the program gives the local date and time with `set_time`, and only then do schedules and calendars change.

```rust
fn keep_a_timetable(server: bacnet.Server, now: bacnet.DateTime) -> Vec<bacnet.ServerScheduleWrite> fails { bacnet.Error, bacnet.ObjectIdError } {
    let setpoint = bacnet.ObjectId.new(2, 3)?
    server.add(bacnet.ServerObject { id: setpoint, name: "Office setpoint", present_value: .Real(17.0), units: 62 })?
    let christmas = bacnet.CalendarEntry.Date(bacnet.CalendarDate { year: bacnet.UNSPECIFIED, month: 12, day: 25, weekday: bacnet.UNSPECIFIED })
    server.add_calendar(bacnet.ServerCalendar { instance: 1, name: "Holidays", dates: [christmas], writable: true })?
    let morning = bacnet.TimeValue { time: bacnet.TimeOfDay { hour: 6, minute: 0, second: 0, hundredth: 0 }, value: .Real(21.5) }
    let evening = bacnet.TimeValue { time: bacnet.TimeOfDay { hour: 18, minute: 0, second: 0, hundredth: 0 }, value: .Real(17.0) }
    let day: Vec<bacnet.TimeValue> = [morning, evening]
    server.add_schedule(bacnet.ServerSchedule { instance: 1, name: "Office hours", weekly: [day.clone() for _ in 0..7], default_value: .Real(17.0), controls: [setpoint] })?
    server.set_time(now)?
}
```

- At each `set_time` a schedule takes the value `Schedule.value_at` says ([schedules](schedules.md)): exceptions by
  priority, then the day of the week, then the Schedule_Default. Outside the effective period, and where the rules do
  not decide (a range of dates that is partly wildcards, a week of the month 7 to 9), the Present_Value stays and
  nothing is written. Before the first `set_time` it is the Schedule_Default and a Calendar is false.
- **A schedule writes only the objects of its own server that `controls` names**, their Present_Value, when its value
  differs from what it wrote last (and the first time, and again after it was not active): an output at
  `priority_for_writing` (16; not 6), where a Null releases, a value object directly, where a Null does nothing. What
  somebody else writes meanwhile stays until the schedule changes. No input can be named, and every value of the
  schedule has to fit every named object, its limits and states included. No request changes the list, and the server
  writes nothing into another device. `set_time` returns what was written (`ServerScheduleWrite`); those objects need
  not be `writable`.
- The values are Boolean, Unsigned, Signed, Real, Double, Enumerated and Null, all but Null of one type. A server holds
  32 schedules and 32 calendars; a day or an exception holds 32 changes (each later than the one before), a schedule
  64 exceptions and 32 objects, a calendar 64 dates. A calendar that an exception names has to be added first.
- A schedule has Present_Value, Effective_Period, Weekly_Schedule, Exception_Schedule, Schedule_Default,
  List_Of_Object_Property_References, Priority_For_Writing, Status_Flags, Reliability (no fault) and Out_Of_Service
  (false); a calendar Present_Value and Date_List. Once a time was given the device has Local_Date and Local_Time:
  the time last given, which does not run between two calls. Neither object takes a subscription.
- **Writing** is refused (write-access-denied) unless the object has `writable: true`. Then a WriteProperty (or one of a
  WritePropertyMultiple) takes Weekly_Schedule (whole or one day), Exception_Schedule (whole, one element, or with the
  index 0 its length; a new element has no changes), Effective_Period, Schedule_Default, or the Date_List of a
  calendar. Each is **taken whole or not at all**, checked as `add_schedule` checks: invalid-data-type for what cannot
  be read or has another type, value-out-of-range for a time, date, order or value that cannot be,
  no-space-to-write-property for more than the bounds, invalid-array-index. It takes effect at the next `set_time`.
  `serve` hands such a write to the program with `Value.Null` as its value; read what holds now with `schedule` or
  `calendar`, which is also how a program keeps it: **the server saves nothing**.

## Trend logs

`add_trend_log` adds a Trend Log (`ServerTrendLog`) over an object of the same server: it keeps the Present_Value of
that object in a ring of `buffer_size` records, 2 to 65,536, which is all the memory it takes for them. A server holds
32 logs. **The clock is the program's**, as for schedules: a record carries the time last given to `set_time`, and
before the first one nothing is recorded.

```rust
fn keep_a_history(server: bacnet.Server, now: bacnet.DateTime) fails { bacnet.Error, bacnet.ObjectIdError } {
    let temperature = bacnet.ObjectId.new(0, 4)?
    server.add(bacnet.ServerObject { id: temperature, name: "Outside temperature", present_value: .Real(4.0), units: 62 })?
    server.add_trend_log(bacnet.ServerTrendLog { instance: 1, name: "Outside, every quarter", object: temperature, logging: .Interval { seconds: 900 }, buffer_size: 672 })?
    server.add_trend_log(bacnet.ServerTrendLog { instance: 2, name: "Outside, changes", object: temperature, logging: .Change { increment: 0.5 }, buffer_size: 1000 })?
    server.set_time(now)?
    server.set_value(temperature, .Real(5.0))?
}
```

- An **interval** log records at a `set_time` that is at least its interval after its last record, also after the clock
  was set back. So call `set_time` at least as often; missed intervals are not made up.
- A **change** log records when the Present_Value changes (`set_value`, a write or a schedule), an analog one by at
  least `increment`, and the value it finds at the first time given. Two changes between two calls of `set_time` carry
  the same time. A change of the Status_Flags alone is not recorded.
- A record is the time, the value and the Status_Flags, or a status of the log: stopped, started or emptied. When the
  ring is full the oldest record goes. With `stop_when_full` the last place takes "log-disabled" instead and Enable
  becomes false. A record counts from 1 (Total_Record_Count, after 4,294,967,295 again 1).
- **ReadRange** of Log_Buffer is answered by position, sequence number and time, and without a range. An answer is one
  APDU, never segments: it has as many records as fit and says more-items, and the requester asks again
  (`Client.read_log` does). A count of 0, a time that is not one moment or anything else that cannot be read is
  rejected. By time, the records are looked at in the order they were made, also when the clock was set back.
- A log has Enable, Stop_When_Full, Buffer_Size, Record_Count, Total_Record_Count, Logging_Type, Log_Interval,
  Log_DeviceObjectProperty, Status_Flags, Event_State and Log_Buffer (a ReadProperty of it is refused,
  read-access-denied), and an analog change log Client_COV_Increment. It has no Start_Time and Stop_Time, takes no
  subscription and reports no alarm (no Notification_Threshold).
- **Writing** is refused unless the log has `writable: true`. Then Enable takes a Boolean and Record_Count takes 0,
  which empties the log; `serve` hands such a write to the program. Enabling a full log that stops is refused
  (log-buffer-full). The server saves nothing, and the program cannot read the records back: they are for the network.

## Long answers

An answer to ReadProperty or ReadPropertyMultiple that is longer than the requester takes in one APDU (or than
`max_apdu`) goes out in segments (clause 5.4) when the request says that it takes them. One segment is sent at a time
and the next after its SegmentACK: the proposed window is 1. Without a SegmentACK the segment is sent again after
`segment_timeout_ms` (2000), `apdu_retries` times (3), and the answer is then given up without a word; an Abort of the
requester ends it at once, and so does a new request with the same invoke ID. A SegmentACK for another segment than
the one on its way changes nothing. Segments go out in `serve` and, beside a client, while the client waits.

An answer has at most 64 segments (fewer when the requester takes fewer) and 65,536 octets. At most
`segmented_answers` (4, up to 16; 0 turns segmentation off) are on their way at once, half of them to one IP address,
and at most 200 segments are sent again or after the first in a second. A request for one more, or an answer too long for the
segments, is aborted with buffer-overflow, so that a client can read a list by index. A segmented *request* is not
taken.

bacnetio and `bacnet_reader` read such answers. The client programs of bacnet-stack 1.8.0, as built by its makefile,
say that they take no segments and are told segmentation-not-supported.

## What is answered, and to whom

| Request | Answer |
|---|---|
| Who-Is, Who-Has that mean this device | I-Am, I-Have: broadcast when the request was broadcast, else to who asked; behind a router, to the router for that station |
| ReadProperty, ReadPropertyMultiple (ALL, REQUIRED, OPTIONAL) | the values, or the error of the object or property; the device's wildcard instance is taken |
| WriteProperty, WritePropertyMultiple | a SimpleACK, or the error ([written](#written), [schedules](#schedules-and-calendars), [trend logs](#trend-logs)) |
| SubscribeCOV, SubscribeCOVProperty | a SimpleACK and a notification, or an error: the object or property, value-out-of-range for a lifetime or increment, resources for a full table |
| ReadRange | the records of a [trend log](#trend-logs), or the error (property-is-not-a-list for any other property) |
| GetEventInformation, AcknowledgeAlarm | the list, a SimpleACK, or the error ([alarms](#alarms)) |
| a reply longer than the requester takes (or `max_apdu`) | [segments](#long-answers); without them Abort, segmentation-not-supported, and a client then reads a list by index |
| any other confirmed service | Reject, unrecognized-service |
| a confirmed request whose parameters cannot be read | Reject, other |
| a segmented request | Abort, segmentation-not-supported |

ALL, REQUIRED and OPTIONAL do not return the Property_List. Nothing is sent unasked but the I-Am of `announce`, the
notifications somebody subscribed to and the event notifications to the recipients the program named.

## A client in the same program

`Wire.Serving(server)` goes between the client and the network: `provide { bacnet.Wire.Udp(..), bacnet.Wire.Serving(server) }`.
The server answers while the client waits, and every datagram goes on to the client. ConfirmedCOVNotification and
ConfirmedEventNotification are left to the client. A client cannot talk to the server of its own program.

## Limits and safety

Everything received is untrusted.
A datagram of more than 1500 octets is dropped, as are one from the server's own address or a broadcast address and one from a station behind a router whose
address is longer than 7 octets. A
confirmed request that was broadcast or forwarded by a BBMD is not answered. At most 100 answers are sent in a
second, ten of them I-Am and I-Have; the rest are dropped, and a write or subscription among them is not done. A server
holds 32 subscriptions, 8 of one IP address, and sends at most 32 notifications a second. Anyone can subscribe with a
forged source, so that the notifications go to someone else, and end
the subscription of another by forging its address: a subscriber should renew in good time. These bounds hold for all senders together: they keep the
server from flooding others, but **one sender that floods it can use them up**, and nobody else is answered then. Each request is answered before the next is read, and an answer
is given up as soon as it is too long; what is kept of one is the answer that is on its way in segments, within the
bounds [above](#long-answers). A forged request that says it takes segments has one segment sent to the forged address
up to `apdu_retries` + 1 times, and holds its place for that long.

No conformance is claimed: nothing is tested by a laboratory, and the lists of properties were not compared with
the text of the standard. It is tested against bacnetio and, where built, the client programs of bacnet-stack
([testing](testing.md)).
