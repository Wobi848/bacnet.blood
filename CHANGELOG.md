# Changelog

Details of what the library does are in the [README](README.md) and in `docs/`.

## Unreleased

Event logs ([trend logs](docs/trend-logs.md#event-logs)); nothing was renamed or removed:

- New: `Client.read_event_log(device, log)` (`EventLog`: `records`, `has_gap`), `Client.read_next_event_records(device, cursor, per_request)`, `Client.read_event_log_records(device, log, range)`
  (`EventLogPage`) and `EVENT_RECORDS_PER_REQUEST` (10), for objects of type 25. They use the same `LogCursor`, the same steps, bounds (`MAX_LOG_RECORDS`) and gaps as the trend logs: the paging
  of `Client.read_next_log_records` was split into steps that both share, and its behaviour is unchanged. Each function of one kind refuses the object of the other with `Error.OutOfRange`, nothing sent.
- New: `EventLogRecord` (`time`, `entry`) and `EventLogEntry`: `Notification(EventNotification)` (the parameters of a ConfirmedEventNotification-Request, read by the parser that reads notifications that arrive),
  `Status(LogStatus)`, `TimeChange(f32)` and `Unreadable(str)`: a notification that cannot be read is the problem of its record alone. A record whose time or framing cannot be read fails the page (`Error.BadMessage`), as for a trend log.
- `bacnet_reader trend` takes `event-log,N` and shows a notification in words (the object, the states before and after, the event type, the notify type, the message).
  `tests/logs.sh` lists the Event Log of bacnetio's plant, whose record count bacnetio witnesses; bacnet-stack 1.8.0 has none.
- `Fake` has no logs, and so no event logs yet.

Setting the time of a device ([time](docs/time.md)); nothing was renamed or removed:

- New: `DateTime.exists`: whether a date and time is whole, a day of the calendar and has its right weekday; the two calls below send no other.
- New: `send_local_time(device, local)` (TimeSynchronization) and `send_utc_time(device, utc)` (UTCTimeSynchronization), to one device, with the time the caller gives
  as a `DateTime`: it has to be whole and to exist (no `UNSPECIFIED` field, leap years right), the weekday is worked out when `UNSPECIFIED` and has to be right when given
  (`Error.OutOfRange`, nothing sent; a broadcast, multicast or unspecified address, the wildcard device and a whole network are `Error.OutOfRange` too). The services are unconfirmed:
  the result is `TimeSent.Unconfirmed`, which says only that the datagram was sent; read the clock back with `Client.read_local_time`. There is no call that sets the clock of many devices
  at once, and none that takes the time of this machine.
- New: `PROPERTY_LOCAL_DATE`, `PROPERTY_LOCAL_TIME` and `PROPERTY_UTC_OFFSET` (public; the first two were private to the schedules).
- `Fake`: a device that has `PROPERTY_LOCAL_DATE` and `PROPERTY_LOCAL_TIME` takes both services as its clock (UTC by its `PROPERTY_UTC_OFFSET`, no daylight saving time).
- `bacnet_reader clock` shows the clock and, with `--set` or `--set-utc` and `--yes`, sends a time (dry run, before and after as `write`). `tests/clock.sh` sets and reads back the clock of both reference devices.

WritePropertyMultiple ([writing](docs/writing.md#several-writes-in-one-request)); nothing was renamed or removed:

- New: `Client.write_many(device, writes)` with `PropertyWrite` (object, property, index, values, priority; Null at a priority releases) and
  `WriteState` (`Accepted`, `Refused(Error)`, `NotDone`, `Unconfirmed`, `NotSent`): one state for each write, in the order given. The device does the
  writes of a request in order and stops at the first that fails; its Error PDU (WritePropertyMultiple-Error, which is parsed: `Answer.WriteMultipleError`)
  names that write, so the ones before it are `Accepted`, that one is `Refused` with the device's error and the ones after it are `NotDone`. An answer that
  names a write that is not in the request (or twice in it), that cannot be read, an Abort, no answer and a failed socket leave the request `Unconfirmed`
  (never repeated by the library, as `Client.write`); a Reject, which means that nothing was done, makes every write of the request `Refused`.
  A list that does not fit the APDU of the device is split between writes, never within one; after a request that did not end with all its writes
  accepted nothing more is sent (`NotSent`). The checks of `Client.write` are made for all writes before the first request; one write that does not fit alone is
  `Error.TooLarge`. A device without the service is told by `Refused(Error.Rejected { reason: 9 })`; the library does not write the properties one by one in its place.
- A program that matches every variant of `Answer` (it is a public enum, returned by `parse`) must now name `WriteMultipleError` (or have a catch-all).
- `Fake` answers WritePropertyMultiple with the same stop at the first failure; `Fake.written()` holds the writes one by one, those carried out only.
  `NoReadMultiple` does not touch it. There is no behaviour for a device without it.
- `bacnet_reader write-many` (`OBJECT=VALUE` or `OBJECT/PROPERTY=VALUE` for each write, `null` releases) shows what it would write, writes only with `--yes`, and shows
  before, what became of each write, and after. `tests/writes.sh` writes to both reference devices in one request, with a refused second write, and bacnetio reads the result.

Writing schedules and calendars ([schedules](docs/schedules.md#writing)); nothing was renamed or removed:

- New: `Client.write_schedule(device, schedule, part)` with `SchedulePart` (`Week`, `Day(n)`, `Exceptions`, `Exception(n)`,
  `EffectivePeriod`, `DefaultValue`) and `Client.write_calendar`, with the types that reading gives (`Schedule`, `Calendar`, `TimeValue`,
  `SpecialEvent`, `DateRange`, `CalendarEntry`): what was read is changed and written back. The octets are those of clause 21, wildcards included.
  The answer of `write_schedule` is a `WriteReport` of `PieceReport` and `PieceState` (`Accepted`, `Unconfirmed`, `Refused`, `NotSent`): a write in
  pieces stops at the first piece that is not accepted and says exactly what was written. The exceptions in pieces are written in an order that never
  takes away one that stays: the library reads the length of the array first (index 0; if that fails nothing is sent), and a longer array gets its length
  first and its elements from the last, a shorter one its elements first and its length last. `Client.write_schedule` can fail with an `IoError` for that read.
  `Schedule.check_write` and `Calendar.check_write` make the checks of a write without sending (the reader's dry run uses them).
  Only the device's Error, Reject and Abort make a piece `Refused`; an answer that cannot be read is `Unconfirmed`.
- New: `Error.InvalidSchedule { fault, property, element, change }` with `ScheduleFault`: what is known to be wrong is found before anything is sent (a
  time with a wildcard or that does not exist, two changes at one time, **changes out of order: refused, not sorted**, a priority outside 1 to 16, a
  date that cannot exist, a range that ends before it starts, values of mixed types, a text that holds U+FFFD, which was no valid UTF-8 when read).
  Week-of-month codes 1 to 9 are valid (7 to 9 are newer editions; `Schedule.value_at` still leaves them undecided). The effective period is written whatever
  the types of the values elsewhere. A schedule or calendar that was not read whole
  (`complete` false) is refused: it would delete what could not be read. A calendar's date list that does not fit one request is `Error.TooLarge`, never cut.
  A program that matches every variant of `Error` must now name the new one (or have a catch-all).
- Not written: `List_Of_Object_Property_References` and `Priority_For_Writing`; no segmented requests, no AddListElement or RemoveListElement.
  Nothing is repeated, and nothing is read back unless the caller asks (as `Client.write`).
- `bacnet_reader`: `schedule-day`, `schedule-exception` and `calendar-dates` show what they would write and write only with `--yes`, then show what the
  device holds (or why it cannot be shown whole). `schedule-exception` without `--position` lists the exceptions that it writes again unchanged; the dry
  run makes the same checks as the write. The search commands moved to `examples/reader/find.blood`.
- `tests/schedules.sh` writes a Monday and an exception to both reference devices and bacnetio reads them back. bacnet-stack refuses the dates of its
  Calendar (`write-access-denied`) and the plant has no Calendar, so a date list was tested in memory only. `bacnet.Fake` has no schedules.

Names instead of numbers ([names](docs/names.md)); nothing was renamed or removed, and `Value.show` is as it was:

- New: `property_name` and `property_number` (all 486 properties of the standard by name and back; a vendor's number stays a number),
  `unit_name`, `unit_number` and `unit_symbol` (`62` is `degrees-celsius` and `°C`), `state_name` and `state_value` (the enumeration that a
  property holds: event state, reliability, polarity, notify type, system status, segmentation, binary values, object type, units and more),
  `error_class_name`, `error_code_name`, `reject_reason_name` and `abort_reason_name`, `Value.show_property` and `Value.show_property_list` (a value in
  words, given the object type and the property; the status flags, event enable, limit enable and the supported services and object types as the
  names of the bits that are set).
- New constants for the properties most programs need: `PROPERTY_DESCRIPTION`, `PROPERTY_UNITS`, `PROPERTY_STATUS_FLAGS`, `PROPERTY_EVENT_STATE`,
  `PROPERTY_OUT_OF_SERVICE`, `PROPERTY_RELIABILITY`, `PROPERTY_NUMBER_OF_STATES`, `PROPERTY_STATE_TEXT`, `PROPERTY_ACTIVE_TEXT`, `PROPERTY_INACTIVE_TEXT`,
  `PROPERTY_COV_INCREMENT`, `PROPERTY_HIGH_LIMIT`, `PROPERTY_LOW_LIMIT`, `PROPERTY_FIRMWARE_REVISION`, `PROPERTY_APPLICATION_SOFTWARE_VERSION`,
  `PROPERTY_MODEL_NAME`, `PROPERTY_VENDOR_NAME`, `PROPERTY_VENDOR_IDENTIFIER`, `PROPERTY_LOCATION`, `PROPERTY_SEGMENTATION_SUPPORTED`, `PROPERTY_OBJECT_TYPE`.
- What looks different: `Error.show` names every error class and error code of the standard, where it showed the number for most
  (`error class resources, code device-busy`, not `code 3`), and a reject or abort reason is followed by its name in brackets
  (`reason 9 (unrecognized-service)`, the number first as before). `Problem.show` and every other text of the library are as they were.
- `bacnet_reader`: `write --property` takes the name of a property (`relinquish-default`) as well as its number, and the line `will write` names
  the property; `read` lines get a fourth field, the present value in words (`21.5 °C`, `active`), after the three they always had, at the cost of
  one more request for each batch of analog objects; `watch` writes the name of every property it knows (`units=`, not `property 117=`) and
  its value in words (`status-flags=in-alarm`, not `status-flags=bits 1000`; `present-value=` is unchanged). The tests of `tests/*.sh` read
  the first three fields of `read` and the `present-value=` of `watch`, and still pass.
- Not there: reading the state texts and the active and inactive texts from the device (they are properties: `PROPERTY_STATE_TEXT`,
  `PROPERTY_ACTIVE_TEXT`); the enumerations of life safety, access control, lifts and lighting.
- The tables are generated from bacnet-types 0.15.0, compared by machine, and where the sources disagreed the decision is in
  `docs/testing.md` (property 417 is `command`, segmentation has the standard's names, the object types 41, 43 and 49 keep their spelling).
- `PROPERTY_PRIORITY_ARRAY` and `PROPERTY_RELINQUISH_DEFAULT` moved from `fake_device.blood` to `property_ids.blood`; their names and values are the same.

Fixed:

- The error codes 42 and 50 were named the wrong way round in the text of an error (`Error.show`): 42 is `invalid-array-index`, 50 is
  `property-is-not-an-array` (clause 18). Only the text changes; the numbers in `Error.Device` were always the device's.

A simulated network for your own tests, `bacnet.Fake` (test equipment: no socket, no capability, no real time; no BACnet device and no server):

- `Fake.new`, `Fake.close`, `Fake.add_device`, `Fake.add_object`, `Fake.add_commandable`, `Fake.set_property`, `Fake.refuse`,
  `Fake.set_behaviour` and `Fake.written` build and inspect a network in memory; `Wire.Fake(fake)` provides it as a layer of `Wire`.
  Its devices answer Who-Is (with a range), ReadProperty, ReadPropertyMultiple, the object list and WriteProperty with a real
  priority array and release. Time is the fake's own. New public names: `Fake`, `Written`, `Behaviour` (`Normal`, `Silent`,
  `NoReadMultiple`, `Late`, `SmallApdu` with segments) and `PROPERTY_PRIORITY_ARRAY`, `PROPERTY_RELINQUISH_DEFAULT`.
- Behaviour worth knowing, all in `docs/fake.md`: a datagram reaches the device it is addressed to, or every device when the address ends in
  255; a silent device is offline (no write is carried out) while `Late(std.u64.MAX)` loses only the answer; the client's APDU size and
  segment count are respected; a confirmed service it does not know is rejected; what a device works out itself (identifier, object list,
  `Max_APDU_Length_Accepted`, `Segmentation_Supported`, priority array) is not writable and not settable; at most 250 devices.
- Missing and said so in `docs/fake.md`: COV, alarms, trend logs and schedules, Who-Has, routers, BBMDs, answers that are wrong on purpose.
- `docs/fake.md`, a first example in `docs/testing.md` and one in the README, all compiled and run by `readme_tests.blood`.
  The tests of this library use the fake for silent devices and for writes (`write_property_tests.blood` and others); the comparison
  with the reference devices is unchanged.
- No public name was renamed or removed.

Schedules and calendars, reading:

- `Client.read_schedule` and `Client.read_calendar` read a Schedule (type 17) and a Calendar (type 6) as typed values
  (`Schedule`, `Calendar`, `ScheduleReading`, `CalendarReading`, `SpecialEvent`, `ExceptionPeriod`, `TimeValue`,
  `PropertyReference`, `CalendarEntry`, `CalendarDate`, `TimeOfDay`, `DateRange`, `WeekAndDay`) with the wildcards of dates and times
  kept. What cannot be read is a `Problem` and the rest goes on; `complete` says whether what decides the value was read whole.
  A device that cannot send a property whole is read by index (the week, the exceptions) or by position with ReadRange (the dates,
  the references), up to `MAX_SCHEDULE_ELEMENTS`. `Client.read_local_time` reads the clock of a device.
- `Schedule.value_at` says which value a schedule has at a date and time, by clause 12.24 (exceptions by priority, the first
  with a current value deciding, calendars given by the caller, the week, the default), as a pure function (`ScheduleNow`,
  `ScheduleSource`). Outside the effective period it gives `ScheduleNow.NotActive`, not a value. What the rules do not settle
  here is `ScheduleNow.Unclear` with the reason, never a guess: docs/schedules.md lists the cases.
- A ReadRange answer whose count does not fit its items is a problem (for schedules, calendars and now also for trend logs),
  a week without seven days or a day without values makes a schedule incomplete, and `Client.read_local_time` reads again
  when the date changed while it was read.
- `bacnet_reader schedule` shows the week, the exceptions and the value now (or at `--at`) of a schedule in words, or the dates of
  a calendar. It reads only.
- `tests/schedules.sh`: both reference devices compared with what bacnetio reads (the week, the number of exceptions, the value
  now against the device's Present_Value, a Saturday that bacnetio writes to its plant, a calendar). No reference device has an
  exception or a calendar with dates: those are checked in memory only.
- `docs/schedules.md`; the changed frames of schedules in `schedule_mutation_tests.blood`.
- No public name was renamed or removed. `Answer` is unchanged.

Alarms and events, only reading, receiving and acknowledging:

- `Client.read_alarms` lists the objects of a device that are in an alarm or have one to acknowledge and gives an `AlarmList`
  (`AlarmList`, `AlarmListSource`, `EventSummary`, `EventState`, `NotifyType`, `Transition`, `TransitionFlags`,
  `TransitionTimes`, `TransitionPriorities`, `TimeStamp`): GetEventInformation page by page as the device says that it has
  more events, up to `MAX_LISTED_ALARMS` objects and as long as a page brings a new one; otherwise the list is returned with
  `complete` false. GetAlarmSummary for a device that says it does not have the service (reject "unrecognized service",
  error "service request denied" or "operational problem"; `AlarmListSource.AlarmSummary` says so), which leaves the fields it
  does not give `.None`.
- `Client.accept_events`, `Client.ignore_events` and `Client.next_event` receive confirmed and unconfirmed event
  notifications (`EventNotification`, `EventValues`, `event_type_name`) from the devices you name, with the process
  identifier you name, through the inbox of COV; a confirmed one is answered only then. Typed: change of bitstring, change of
  state, change of value, command failure, floating limit, out of range, change of life safety and change of reliability;
  every other event type is `EventValues.Other` with the values as they came. The library does not enter itself into a
  device's recipient list (a write to configuration, which `Client.write` cannot do for a structure): see docs/alarms.md.
- `Client.acknowledge_alarm` (AcknowledgeAlarm) acknowledges one `Transition` of an alarm that was read, in the name of the
  caller, with the state and time stamp taken from what was read; the result is a `WriteOutcome` (`Unconfirmed` for a silent
  device), sent once unless `Options.write_attempts` says more. Nothing else in the library acknowledges.
  `Client.acknowledge_alarm_in_state` names the state of a transition to off-normal of an alarm that is back to normal, and
  `EventSummary.event_to_acknowledge` gives the state and time stamp that a call would send. The source is encoded with the
  length in the tag where it fits (`me` is 4B 00 6D 65, not 4D 03 00 6D 65, which was wrong); the library has one encoder
  for tags and their lengths.
- `StatusFlags.show` shows the flags that are set.
- `bacnet_reader alarms`, `events` and `acknowledge` (which needs `--name`, sends only with `--yes`, shows the state and time
  stamp that go out, refuses in the dry run what cannot be sent, and takes `--state` for an alarm that came and went); `bacnet_reader write`
  also writes a bit string, typed as 0 and 1, to what holds one.
- `tests/alarms.sh`: alarms of both reference devices compared with bacnetio's list, an alarm acknowledged at the server
  of bacnet-stack, event notifications from a made-up address. Receiving notifications has no reference device.
- For users of the library: `Answer` has three new variants, `EventNotification`, `EventInformation` and `AlarmSummary`, so a
  `match` that names every variant needs three more arms. Whoever matched on `Answer.Other` for these services now gets them.
  `Client.accept_events` and the COV subscriptions share the inbox; `MAX_WAITING_NOTIFICATIONS` bounds each kind (COV, events)
  on its own. `Client.ignore_events` drops only the waiting events that no other entry takes. A typed event type with a field
  more than the standard names is `EventValues.Other`, so that the field stays readable.

Change of value, with SubscribeCOV:

- `Client.subscribe_cov` (also to renew), `Client.cancel_cov` and `Client.next_cov` follow the changes of an object
  (`CovNotification`, `CovValue`, `MAX_WAITING_NOTIFICATIONS`). A subscription always has a limited lifetime, and only
  notifications from the subscribed device with its process number are taken; confirmed ones are answered.
- `bacnet_reader watch` follows one object and cancels its subscription at the end. The reader package now declares the
  capability `Process` (for Ctrl-C).
- For users of the library: `Answer` has a new variant, `CovNotification`, so a `match` that names every variant needs
  one more arm. Whoever matched on `Answer.Other` for a COV notification now gets `CovNotification`.

Trend logs, with ReadRange:

- `Client.read_log`, `Client.read_log_records` and `Client.read_next_log_records` with a `LogCursor` read the records of a
  Trend Log or a Trend Log Multiple (`LogRecord`, `LogEntry`, `LogValue`, `LogStatus`, `StatusFlags`, `TrendLog`,
  `LogPage`): the whole log, the newest records only, or one range. Records the device overwrote while they were read are
  reported as a gap.
- `Client.read_range` reads a part of any list property by position, sequence number or time (`RangeBy`, `RangePage`,
  `DateTime`).
- `bacnet_reader trend` lists the records of a log, `--last N` the newest only.
- For users of the library: `Answer` has a new variant, `Range`, so a `match` that names every variant needs one more
  arm. Whoever matched on `Answer.Other` for the answer to a ReadRange now gets `Range`.

Writing, on purpose and only when the caller asks:

- `Client.write` (WriteProperty, with an optional priority of 1 to 16, one property or one element of an array, one or more
  values) and `Client.release` (Null to the present value at a priority that has to be named). The result is a
  `WriteOutcome`: `Accepted` for a SimpleACK, `Unconfirmed` when nothing came, which is **not** known to be a failure.
  A refusal of the device is `Error.Device`, `Error.Rejected` or `Error.Aborted` as for reads.
- Values are written as the standard encodes them: null, boolean, unsigned, signed, real, double, octet string, UTF-8 text,
  bit string, enumerated, date, time and object identifier. What cannot be written as it is (a context-tagged, constructed
  or unsupported value, impossible bits, a date or time that does not exist, a number that is not finite, no value) fails as the new `Error.Unwritable { what }`
  (`Unwritable`) before anything is sent. A priority outside 1 to 16, the wildcard device as the object and a broadcast, a
  multicast or whole-network device fail as `Error.OutOfRange`; a request that does not fit the device's APDU fails as
  `Error.TooLarge`. Nothing is segmented, nothing is a broadcast.
- `Options.write_attempts` (default 1): a write is sent once unless you say more, because a repeated write can undo what another
  writer set in between; the attempts keep the invoke ID.
- `Answer.SimpleAck { invoke, service }` is read by `parse`. A SimpleACK was `Answer.Other` before.
- `bacnet_reader write` and `release`: they read first, say what they would write, and send only with `--yes`; then they read the
  value again. The example's `read` code moved to `examples/reader/objects.blood`.
- `tests/writes.sh`: writes to bacnetio's plant and to the server of bacnet-stack in network namespaces and reads the result with `bacnetio`.

For users of the library: `Error` and `Answer` have a new variant each (`Unwritable`, `SimpleAck`), so a `match` or `catch`
that names every variant needs one more arm. Whoever matched on `Answer.Other` for a SimpleACK now gets `SimpleAck`.

## 0.1.0 - first public release

A BACnet/IP client library for Blood 0.0.26 that finds devices and reads their values.
Pre-alpha: checked against simulators and bacnet-stack, never on real equipment.

What it can do:

- Search for devices (Who-Is, I-Am): on this network, behind routers, and through a BBMD from another subnet as a
  foreign device (`register_foreign_device`, `search_through`). A search can ask only a range of instances or one
  remote network (`Query`, `InstanceRange`, `RemoteNetwork`, `search_for`).
- Find routers (`search_routers`) and the devices that have an object, by name or identifier (`find_object`,
  Who-Has and I-Have). Read the two tables of a BBMD for diagnosis.
- Read one property (`Client.read`), many properties of many objects in one request (`Client.read_many`, ReadPropertyMultiple),
  the object list of a device and a line for each object (`list_objects`, `read_entries`), also step by step
  (`ListCursor`, `EntryCursor`). Devices that cannot do ReadPropertyMultiple are read one property at a time.
- Put together answers in segments, and read an object list index by index from a device that cannot send it whole.
- Read every application type, also octet and bit strings, dates, times, UCS-2 and UCS-4 text, and values with
  context tags as a tree (`Value`).
- Read from several devices at once over one socket, without threads (`Client.name_devices`, `read_at_once`);
  one open request per device, at most eight devices at once.
- Retries, timeouts and invoke IDs per `Client`; typed failures (`Error`) that you can match on, no ready-made texts.
- Encode and decode with no socket (`who_is`, `read_property`, `parse`), and run the client over any network
  you provide: the network is the service `Wire`, `Wire.Udp` is the real one. Tests can answer from memory.
- An example program, `bacnet_reader` (`examples/reader`) with the commands `scan`, `read`, `routers`, `find` and `bbmd`,
  and a first program in `examples/get_started`.

How it is made: the package needs only the capabilities `.Net` and `.Clock`; no `ffi`, no `SO_REUSEADDR`
(the broadcast addresses to hear are named by the caller). A broken frame is an error and never a crash;
the tests cut, repeat and change valid frames of every kind.

Known limits:

- No writing yet (it comes next), and no COV, alarms, trend logs or schedules.
- Only BACnet/IP over IPv4: no BACnet/SC, MS/TP or IPv6.
- Not a BBMD or a router, and nothing that changes one.
- Requests are never segmented; character sets other than UTF-8, ISO 8859-1, UCS-2 and UCS-4 are shown as `Value.Unsupported`.
- No independent router has answered it yet (routers were checked as bytes, in memory, and against a router made of `socat` and a shell script).
- Built and tested with Blood 0.0.26 only. Never tried on real equipment.
