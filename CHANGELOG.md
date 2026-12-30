# Changelog

Details of what the library does are in the [README](README.md) and in `docs/`.

## Unreleased

Nothing yet.

## 0.8.0 - a fuller device

A program that is a device itself has long answers, alarms, schedules and trend logs, and there is a read-only check for
trying a real device. Pre-alpha: checked against simulators and bacnet-stack, **never on real equipment**. No public name of 0.7.0 was
renamed or removed, and no signature changed.

### New

- `bacnet_reader report ADDRESS` checks one device and writes a text report, over IPv4, IPv6 and MS/TP. It only reads, and without
  `--with-names` the report holds no address, instance, name or text of the device
  ([trying a device on a test bench](docs/device-test.md)).
- `bacnet_mstp` can be added from a repository of its own, [bacnet-mstp.blood](https://github.com/Wobi848/bacnet-mstp.blood), without a clone of this one
  ([page](docs/mstp.md#using-it)).
- **A program as a device** ([page](docs/device.md#long-answers)) sends an answer that is longer than the requester takes in segments, when the
  requester accepts them, instead of an Abort: one segment at a time, at most 64 segments and 65,536 octets. New fields of
  `ServerOptions`, with defaults: `segmented_answers` (4 at once; 0 turns it off), `segment_timeout_ms` (2000) and `apdu_retries` (3).
- **A program as a device reports alarms** ([page](docs/device.md#alarms)): `ServerObject.alarm` (`ServerAlarm`) with limits for analog objects
  and alarm values for binary and multi-state ones, time delay and deadband; Notification Class objects whose recipients only
  the program sets (`Server.add_notification_class`, `Server.set_recipients`); confirmed and unconfirmed event notifications;
  GetEventInformation and AcknowledgeAlarm; `Server.event_state` and `Server.acknowledged`. Time stamps are sequence numbers;
  there is no fault detection and no GetAlarmSummary. `examples/device` has `--notify` and `--notify-unconfirmed`.
- **A program as a device has schedules and calendars** ([page](docs/device.md#schedules-and-calendars)): `Server.add_schedule`
  (`ServerSchedule`) and `Server.add_calendar` (`ServerCalendar`). The library has no clock: the program gives the time with
  `Server.set_time`, and a schedule then writes the objects of its own server that the program named (`ServerScheduleWrite` says what). Others
  can write one only when the program made it `writable`, **and so move the objects it controls**; `Server.schedule` and `Server.calendar`
  give what holds. The device object then has Local_Date and Local_Time. `examples/device` has `--clock`.
- **A program as a device keeps trend logs** ([page](docs/device.md)): `Server.add_trend_log` (`ServerTrendLog`, `ServerLogging`: an interval or a
  change of value) records one of its objects in a ring of 2 to 65,536 records, at the times given to `Server.set_time`, and answers ReadRange.
  A `writable` log can be stopped and emptied by others. No start and stop time, no triggered logging, no notification of a full
  buffer. `examples/device` has `--trend`.
- BACnet/SC, prepared: the package `bacnet_sc` (folder `sc/`, [page](docs/sc.md)) carries search, read, write and COV through a stand-in hub on
  loopback. **It cannot be used with a real hub**: the TLS of Blood has no client certificates yet, and any other hub is refused.
  Written without the text of annex AB.

### Changed

- Built and checked with Blood 0.0.28 (was 0.0.26).
- A `Server` says segmented-transmit in its I-Am and its device object, unless `segmented_answers` is 0.

## 0.7.0 - the example program over MS/TP

The library `bacnet` is that of 0.6.0; what is new is in the example program and in `bacnet_mstp`. Pre-alpha: checked against
simulators and bacnet-stack, never on real equipment. No public name of 0.6.0 was renamed or removed, and no signature changed.

### New

- The example program `bacnet_reader` goes over MS/TP: every command except `bbmd`, with `--mstp PORT --station N`
  (`--baud`, default 38400; `--echo`). ADDRESS is then the number of a station, and `scan`, `find` and `routers` ask the whole
  trunk ([page](docs/reader.md#over-mstp)). It ran against simulators only, never with a real controller.

### Changed

- `bacnet_reader` depends on `bacnet_mstp` and `serial` and declares `ffi`; the package `bacnet` still has none.

- `bacnet_mstp` uses [serial.blood](https://github.com/Wobi848/serial.blood) 0.2.0. A program that names `serial` in its own
  `package.blood` has to name the tag `v0.2.0` too.

## 0.6.0 - IPv6

The client works over BACnet/IPv6, and a program as a device can do more. Pre-alpha: checked against simulators and bacnet-stack,
never on real equipment. No public name of 0.5.0 was renamed or removed, and no signature changed.

### New

- **BACnet/IPv6** ([page](docs/ipv6.md)): under the layer `Wire.Udp6` the client searches, reads, writes and subscribes as over IPv4;
  `LINK_LOCAL_GROUP` and `SITE_LOCAL_GROUP` are the groups to search. A write goes to one host, never to a group.
- Registering as a foreign device, searching through the BBMD and deleting the entry take IPv6 addresses.
- `bacnet_reader` takes IPv6 addresses, a link-local one with the number of the interface (`fe80::1%2`).
- `bacnet.Fake` takes a search of an IPv6 group for a broadcast.
- **A program as a device** ([page](docs/device.md)) can offer Multi-State Input, Output and Value objects (`ServerObject.number_of_states`,
  `ServerObject.state_text`), and takes WritePropertyMultiple (at most 64 writes, in order, up to the first refused one) and
  SubscribeCOVProperty for the Present_Value and the Status_Flags.

### Changed

- `Client.register_foreign_device` fails with `Error.OutOfRange` when `own` is of IPv4 and `bbmd` of IPv6; nothing could come of it before.

### Known limits

- BACnet/IPv6 was tried against the server of bacnet-stack 1.8.0 only, and against no IPv6 BBMD: that part rests on tests in memory.
- Blood 0.0.26 cannot join a multicast group, so what is sent to a group is not heard: a search finds the devices that answer directly.

## 0.5.0 - being a device

A program can now offer a BACnet device of its own, beside being a client. Pre-alpha: checked against simulators and bacnet-stack,
never on real equipment. No public name of 0.4.1 was renamed or removed, and no signature changed.

### New

- **A program can be a BACnet device** ([being a device](docs/device.md)) that others find, read, write and follow: `Server` with
  `ServerOptions` and `ServerObject` (Analog and Binary Input, Output and Value) answers Who-Is, Who-Has, ReadProperty and
  ReadPropertyMultiple, with bounds against floods. `examples/device` is a small program around it.
- **Written**, only where the program allows it (`ServerObject.writable`, with `lowest` and `highest`): WriteProperty of the
  Present_Value, for outputs with the priority array and its release. `Server.serve` hands each accepted write to the program as
  a `ServerWrite`. **BACnet/IP has no authentication: anyone who reaches the port can write what is writable.**
- **Followed**: SubscribeCOV, confirmed and unconfirmed, with a COV_Increment, for at most eight hours unless
  `ServerOptions.endless_subscriptions` says otherwise; at most 32 subscriptions.
- `Wire.Serving` puts the server beside a client of the same program.

### Known limits

- Tried against bacnetio and the client programs of bacnet-stack 1.8.0, never with real equipment or a building management system.
- The lists of properties were not compared with the text of the standard; no conformance is claimed.
- No segmentation, WritePropertyMultiple, SubscribeCOVProperty, alarms or schedules in the server.

## 0.4.1 - two faults of receiving and sending

No public name or signature changed.

### Fixed

- **One datagram of more than 1500 octets, from anyone on the network, ended a running search or read** of `Wire.Udp` with an
  `IoError`. It is skipped now, and a flood of them does not outlast the timeout. All versions before this one have the fault.
- `Client.read_broadcast_table` and `Client.read_foreign_table` fail with `Error.TooLarge` for a table that is too long, as
  documented, not with an `IoError`.
- **MS/TP: an IPv6 address was taken for the whole trunk**, and the address of a host for the station of its last octet. `bacnet_mstp`
  now refuses every address that `address_of` did not make (`IoError`, `.Invalid`), 255.255.255.255 too: use
  `address_of(BROADCAST)`.

## 0.4.0 - MS/TP, files, and managing a device

This version reaches devices on an RS-485 trunk (MS/TP), reads and writes files, and restarts, silences, backs up and changes the
objects of a device, each only when you call it.
Pre-alpha: checked against simulators and bacnet-stack, never on real equipment.

No public name of 0.3.0 was renamed or removed, and no signature changed. A `match` that names every variant of `Answer`
needs arms for `File`, `Created`, `CreateError` and `ListError`.

### New

- **Reading a file of a device** (AtomicReadFile, [files](docs/files.md)), by position and by record: `Client.read_file` and
  `Client.read_record_file` for a whole file with a limit of your choice, `Client.read_file_octets` and
  `Client.read_file_records` for one piece (`FileOctets`, `FileRecords`); the constants `PROPERTY_FILE_ACCESS_METHOD`,
  `PROPERTY_FILE_SIZE`, `PROPERTY_FILE_TYPE` and `PROPERTY_READ_ONLY`; `bacnet_reader file`.
- **Writing a file of a device** (AtomicWriteFile), only when you call it: `Client.write_file` and
  `Client.write_record_file` write in as many requests as the device's APDU asks for and report how far it came
  (`FileWriteReport`); `Client.write_file_octets` and `Client.write_file_records` send one request (`FileWriteOutcome`).
  `FileStart.At(n)` or `FileStart.Append`; an append is never sent twice. **A write that stops in the middle leaves a mixed
  file in the device.** `bacnet_reader write-file` writes only with `--yes`.
- **Restarting and silencing one device** ([managing](docs/managing.md)), only when you call it: `Client.reinitialize_device` with
  `ReinitializedState` (ReinitializeDevice); `Client.disable_initiation`, `Client.disable_communication` and
  `Client.enable_communication` (DeviceCommunicationControl). Silencing always has a time limit. An optional password of 1 to
  20 characters goes unencrypted into the request, and no error holds it. `bacnet_reader restart`, `silence` and `wake` send only
  with `--yes`.
- **Creating and deleting objects** ([managing](docs/managing.md#creating-and-deleting-objects)), only when you call it:
  `Client.create_object` (CreateObject) by type or identifier (`NewObject`) with `InitialValue`s gives a `CreateOutcome`:
  created, refused with the first value that failed, or not known; `Client.delete_object` (DeleteObject).
  `bacnet_reader object create` and `object delete` send only with `--yes`.
- **Single elements of a list** ([managing](docs/managing.md#single-list-elements)), only when you call it: `Client.add_list_element`
  and `Client.remove_list_element` (AddListElement, RemoveListElement) with `ListElements`, values or calendar dates but no
  recipients, give a `ListOutcome` that names the first element that failed. `bacnet_reader list add` and `list remove` send only
  with `--yes`.
- **Backup and restore of a device** (clause 19.1, [backup](docs/backup.md)), only when you call it: `Client.backup_device` reads
  the configuration files into a `Backup` (`Backup.encode`, `Backup.decode`), `Client.restore_device` writes them back, into another
  device only with `RestoreTarget.AnyDevice`. A `BackupError` has the step, the cause and the mode the device was left in.
  **When the network or the program stops in the middle, the device can stay in that mode.** `bacnet_reader backup save` and
  `backup restore` act only with `--yes`.
- `Answer.Created`, `Answer.CreateError` and `Answer.ListError`: what `parse` gives for the answers to CreateObject and the errors
  of the two list services.
- `Answer.File`, with `FileAck`, `FilePiece` and `FileContent`: what `parse` gives for the answers of the two file services.
- **MS/TP, a package of its own** (`bacnet_mstp` in the folder `mstp/`, [MS/TP](docs/mstp.md)): the program is a master
  station on the trunk and `bacnet.Wire` runs over it, so search, read and write are called as over IP. It opens the port and
  sets its speed (9600 to 115200 baud, 76800 too) with [serial.blood](https://github.com/Wobi848/serial.blood). Tried against
  other implementations over pseudo-terminals and over a short line between two USB adapters, **never with a real
  controller or on a trunk of a plant: do not use it there.** It cannot be added from the git repository, only from a clone.

### Known limits

- Never tried on real equipment. Built and tested with Blood 0.0.26 only.
- MS/TP was tried at 9600 baud with less success than above it, and never with a real controller or a long line ([what was tried](docs/mstp.md#what-was-tried)).
- Backup and restore were tried against one device, the server of bacnet-stack 1.8.0, with one file; the rest in memory.
- `bacnet.Fake` has neither files nor any of the services that manage a device.
- No BACnet/SC or IPv6. The limits of 0.3.0 on routers and COV [still hold](docs/features.md#what-it-cannot-do).

## 0.3.0 - finding routers, and following one property

This version finds the router of a network, follows a single property, and lets you test a program that follows values
without a device. Nothing new in it changes a value in a device.
Pre-alpha: checked against simulators and bacnet-stack, never on real equipment.

No public name of 0.2.0 was renamed or removed, and no signature changed. A `match` that names every variant of
`Behaviour` needs an arm for `NoCov`.

### New

- **COV of one property** (SubscribeCOVProperty, [COV](docs/cov.md#one-property)): `Client.subscribe_cov_property` and
  `Client.cancel_cov_property`, with an optional array index and increment; the notifications come through
  `Client.next_cov`. `bacnet_reader watch` has `--property P` and `--increment X`.
- **Finding the router of a network** ([other subnets](docs/other-subnets.md)): `find_router` and `RouterToNetwork`
  (`One`, `Nobody`, `Several`), `search_remote_network` and `RemoteSearch` (`Devices`, `NoRouter`, `SeveralRouters`), and
  `Client.identify_behind` for a device behind a router. The library never picks one of several routers.
- **COV in `bacnet.Fake`** ([fake](docs/fake.md#change-of-value)): the devices take, renew and cancel subscriptions of both
  kinds and report changes, confirmed ones until they are acknowledged. A fake holds 64 subscriptions.
  `Fake.set_property_after` changes a value later, while the program waits, and the new `Behaviour.NoCov` is a device without
  the two services.

### Changed

- `Client.cancel_cov` still takes what the device sends about the object while the same process number has a property of
  it subscribed: a notification does not say which subscription it belongs to.
- `Fake.set_property` notifies those who follow what it changes.

### Fixed

- Cancelling a subscription made with `ANY_DEVICE` now also drops the notifications that wait.
- `bacnet_reader watch` no longer says "the device has no object list" when the device does not know the object or property.

### Tested

- `routers`, `scan --network` and `find --network` are also tested against the router program of bacnet-stack 1.8.0
  (`tests/routers.sh`, optional).
- A [trial of MS/TP](docs/mstp.md) in plain Blood, `examples/mstp_trial`, over pseudo-terminals. It is not part of the
  library, and it must not be put on a trunk in use.

### Known limits

- Never tried on real equipment. Built and tested with Blood 0.0.26 only.
- Only BACnet/IP over IPv4: no BACnet/SC, MS/TP or IPv6.
- Only bacnetio could check SubscribeCOVProperty; bacnet-stack does not offer the service.
- Routers were tried against one independent router; writing and answers in segments through it were not.
- The COV of `bacnet.Fake` follows the standard and was not compared with the reference devices.
- The limits of 0.2.0 on writing, alarms and schedules [still hold](docs/features.md#what-it-cannot-do).

## 0.2.0 - writing, alarms, logs, schedules and a network for your tests

0.1.0 only read values. This version also writes, follows changes, and reads alarms, logs and schedules.
Pre-alpha: checked against simulators and bacnet-stack, never on real equipment.

No public name of 0.1.0 was renamed or removed, and no signature changed. A `match` that names every variant of
`Error` or `Answer` needs new arms: see [what you may have to change](#what-you-may-have-to-change-020).

### New

**Writing**, only when you call it ([writing](docs/writing.md)):

- `Client.write` writes one property of one object, with a priority of 1 to 16 if you want one; `Client.release` gives a
  priority back. The result is a `WriteOutcome`: `Accepted`, or `Unconfirmed` when no answer came, which is **not** known
  to be a failure. A refusal of the device is an `Error`, as for reads.
- `Client.write_many` sends several writes in one request (WritePropertyMultiple) and gives a `WriteState` for each one:
  `Accepted`, `Refused`, `NotDone` (the device stopped at an earlier one), `Unconfirmed` or `NotSent`.
- What cannot be written as it is fails before anything is sent, and so does a write to a broadcast address or to the
  wildcard device. A write is sent once unless you set `Options.write_attempts`.

**Change of value** ([COV](docs/cov.md)): `Client.subscribe_cov`, `Client.next_cov` and `Client.cancel_cov`. A subscription
always has a limited lifetime.

**Alarms and events** ([alarms](docs/alarms.md)):

- `Client.read_alarms` lists the objects that are in an alarm or have one to acknowledge, and says when the list is not complete.
- `Client.accept_events`, `Client.next_event` and `Client.ignore_events` receive event notifications.
- `Client.acknowledge_alarm` and `Client.acknowledge_alarm_in_state` acknowledge one transition, in the name you give.

**Logs** ([trend logs and event logs](docs/trend-logs.md)):

- `Client.read_log` and `Client.read_event_log` read a whole log; other calls read the newest records, a range, or page by
  page with a `LogCursor`. Records that the device overwrote in the meantime are reported as a gap.
- `Client.read_range` reads a part of any list property, by position, sequence number or time.

**Schedules and calendars** ([schedules](docs/schedules.md)):

- `Client.read_schedule` and `Client.read_calendar` read them as typed values, with the wildcards kept.
- `Schedule.value_at` says which value a schedule has at a moment. What the rules do not settle is `Unclear`, never a guess.
- `Client.write_schedule` and `Client.write_calendar` write them back, checked before anything is sent. A write in several
  pieces says which of them the device accepted.

**Time** ([time](docs/time.md)): `Client.read_local_time` reads the clock of a device; `send_local_time` and `send_utc_time` set
the clock of one device to the time you give. These services have no answer: read the clock back.

**Names instead of numbers** ([names](docs/names.md)): the properties, units, states, error codes, and reject and abort reasons of
the standard by name (`property_name`, `unit_symbol`, `state_name`, `Value.show_property` and more), and constants for the
properties most programs need (`PROPERTY_UNITS`, `PROPERTY_STATUS_FLAGS`, ...).

**A network for your own tests** ([fake](docs/fake.md)): `bacnet.Fake` is a network in memory with devices that you name in a few
lines. They answer searches, reads and writes with a priority array, and can be silent, late, refuse a property, lack
ReadPropertyMultiple or have a small APDU.

**The example `bacnet_reader`** ([options](docs/reader.md)) has the new commands `trend`, `watch`, `alarms`, `events`,
`acknowledge`, `schedule`, `schedule-day`, `schedule-exception`, `calendar-dates`, `clock`, `write`, `write-many` and `release`.
What changes a device shows first what it would send, and sends it only with `--yes`.

### Fixed

- The names of the error codes 42 and 50 were swapped in the text of an error: 42 is `invalid-array-index` and 50 is
  `property-is-not-an-array`. The numbers in `Error.Device` were always right.

<a id="what-you-may-have-to-change-020"></a>

### What you may have to change

- **A `match` or `catch` that names every variant of `Error`** needs arms for `Unwritable` and `InvalidSchedule`.
- **A `match` that names every variant of `Answer`** (the result of `parse`) needs arms for `SimpleAck`, `WriteMultipleError`,
  `Range`, `CovNotification`, `EventNotification`, `EventInformation` and `AlarmSummary`. Code that looked for these in
  `Answer.Other` now gets them there.
- **Code that compares the text of `Error.show`**: every error class and error code of the standard has its name where most
  showed a number, and a reject or abort reason is followed by its name (`reason 9 (unrecognized-service)`). Match on the value,
  not on the text.
- **Scripts that read the output of `bacnet_reader read`**: each line has a fourth field, the value in words (`21.5 °C`). The
  first three are as before.
- **Your own build of `bacnet_reader`** needs the capability `.Process` (for Ctrl-C). The library still needs only `.Net` and `.Clock`.

### Known limits

- Never tried on real equipment. Built and tested with Blood 0.0.26 only.
- Only BACnet/IP over IPv4: no BACnet/SC, MS/TP or IPv6.
- Requests are never segmented: a write that does not fit the device's APDU is refused. A structure can be written only as part
  of a schedule or a calendar.
- Alarms are never configured: the library does not enter itself into a device's list of recipients. No SubscribeCOVProperty.
- Of a schedule, the list of objects it controls and its priority for writing are read but not written.
- No reference device could check these, they were tested in memory only: event notifications sent by a device, reading exceptions
  that a device brings along, and writing the dates of a calendar, the effective period, the default value, and a week or
  exceptions in several pieces. [Testing](docs/testing.md) has the whole list.
- `bacnet.Fake` has no COV, alarms, logs or schedules, no Who-Has, and no routers or BBMDs.
- No independent router has answered the library yet.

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
