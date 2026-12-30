# Layout

Part of the [README](../README.md); the rules that keep it this way are at the end of this page and are checked
by `tests/structure.sh`. The folder is flat: one file for each job, as in Blood's own `redis` and `pg`.
Dependencies go one way: values -> messages -> network -> client -> services.

| Layer | File | What it holds |
|---|---|---|
| values | `tag.blood` | BACnet's tagged encoding (private) and `BadMessage` |
| | `object_id.blood` | `ObjectId` and its text |
| | `value.blood` | `Value` and its text |
| | `error.blood` | `Error`, and the names of error classes, codes, reject and abort reasons |
| | `property_ids.blood` | the constants of the properties most programs need |
| | `property_names.blood` | `property_name`, `property_number` |
| | `property_table.blood`, `property_table_rest.blood` | the names of the properties of the standard (generated, see [testing](testing.md#the-tables-of-names)) |
| | `unit_names.blood` | `unit_name`, `unit_number`, `unit_symbol` |
| | `unit_table.blood`, `unit_symbol_table.blood` | the names and the symbols of the engineering units (generated) |
| | `state_names.blood` | `state_value` |
| | `state_table.blood` | `state_name`, the names of the enumerations of the standard and which property holds which (generated) |
| | `error_table.blood` | the names of error classes, error codes, reject and abort reasons (generated) |
| | `encode.blood` | application values as the standard writes them, and `Unwritable` |
| messages (no `Wire`, no `Client`) | `message.blood` | frames, network header, Who-Is, I-Am, ReadProperty, SegmentACK and the answers (`parse`) |
| | `backup_value.blood` | `Backup`, `BackupFile`, `BackupContent`, `Backup.encode` and `Backup.decode` |
| | `write_request.blood` | WriteProperty: its parameters, and what makes a write refused before it is sent |
| | `write_multiple.blood` | WritePropertyMultiple: `PropertyWrite`, `WriteState`, the octets of a write, how a list is split into requests, the Error PDU that names the first failed write |
| | `network_message.blood` | the messages of the network layer: the question for routers and the answers |
| | `multiple.blood` | ReadPropertyMultiple: the request, its answer, how a request is split |
| | `range_request.blood` | ReadRange: the request, its answer, `RangeBy`, `DateTime` |
| | `file_request.blood` | AtomicReadFile: the request, its answer (`FilePiece`, `FileContent`) |
| | `file_write_request.blood` | AtomicWriteFile: the request (`FileStart`), its answer, and which of the two file answers a service has |
| | `log_record.blood` | the records of a Trend Log and of a Trend Log Multiple |
| | `event_log_record.blood` | the records of an Event Log: `EventLogRecord`, `EventLogEntry`; a notification is read by the parser of `event_notification.blood` |
| | `cov_request.blood` | SubscribeCOV, the COV notifications and their SimpleACK, `CovNotification` |
| | `cov_property_request.blood` | SubscribeCOVProperty: the request |
| | `time_stamp.blood` | `TimeStamp` (BACnetTimeStamp) |
| | `event_types.blood` | `EventState`, `NotifyType`, `Transition`, `EventSummary` and what it is made of |
| | `event_information.blood` | GetEventInformation: the request, its answer (`EventPage`) |
| | `alarm_summary.blood` | GetAlarmSummary: its answer |
| | `acknowledge_request.blood` | AcknowledgeAlarm: its parameters |
| | `event_notification.blood` | the confirmed and unconfirmed event notifications, `EventNotification` |
| | `event_values.blood` | `EventValues`, the typed event values of a notification |
| | `time_request.blood` | TimeSynchronization and UTCTimeSynchronization: the checked date and time in an unconfirmed request |
| | `password.blood` | the password of ReinitializeDevice and DeviceCommunicationControl, checked and encoded |
| | `reinitialize_request.blood` | ReinitializeDevice: `ReinitializedState`, its parameters |
| | `communication_request.blood` | DeviceCommunicationControl: its parameters |
| | `create_object_request.blood` | CreateObject: `NewObject`, `InitialValue`, its parameters, acknowledgement and error |
| | `delete_object_request.blood` | DeleteObject: its parameters |
| | `list_element_request.blood` | AddListElement and RemoveListElement: `ListElements`, their parameters and the ChangeList-Error |
| | `served_request.blood` | the requests a device understands (`Fake` and the [server](device.md)): what is asked, the source behind a router, how the frame arrived |
| | `served_search_request.blood` | Who-Is, Who-Has and the time synchronizations as a device reads them |
| | `served_range_request.blood` | the parameters of a ReadRange as a device reads them |
| | `served_event_request.blood` | the parameters of GetEventInformation and AcknowledgeAlarm as a device reads them |
| | `served_answer.blood` | the frames a device sends: I-Am, I-Have, the answers to confirmed requests, COV notifications, to a station behind a router when there is one |
| | `calendar_entry.blood` | `CalendarDate`, `TimeOfDay`, `DateRange`, `WeekAndDay`, `CalendarEntry`: dates with their wildcards |
| | `schedule_object.blood` | `Schedule`, `Calendar`, `SpecialEvent`, `TimeValue`, `PropertyReference`: their properties as typed values |
| | `schedule_now.blood` | `Schedule.value_at`: the value of a schedule at a moment (clause 12.24), a pure function |
| | `property_text.blood` | `Value.show_property`, `Value.show_property_list`: a value in words, given the object type and the property |
| | `query.blood` | `Query`, `InstanceRange`, `RemoteNetwork`: what a search asks |
| | `bvlc.blood` | the BACnet/IP functions of a BBMD and a foreign device, as bytes |
| | `bvlc6.blood` | the frames of BACnet/IPv6 and their translation to and from those of BACnet/IPv4, pure ([IPv6](ipv6.md)) |
| | `segment.blood` | putting the segments of an answer together |
| | `device.blood` | `Device`, `Problem` |
| network | `wire.blood` | the `Wire` service and its UDP layer `Wire.Udp`; the receive loop |
| | `vmac_table.blood` | which virtual address the node at a BACnet/IPv6 address has: bounded, forgotten after a minute |
| | `wire6_node.blood` | what a BACnet/IPv6 node does with a datagram and with a frame of the client: resolutions, the datagrams that wait (no socket) |
| | `wire6.blood` | `Wire.Udp6`, the groups `LINK_LOCAL_GROUP` and `SITE_LOCAL_GROUP`; the socket and the waiting |
| network (a device) | `server.blood` | `Server`, `ServerOptions`: `add`, `set_value`, `present_value`, `announce`, `serve` ([being a device](device.md)); the client does not use it, nor it the client |
| | `server_dispatch.blood` | which datagrams a server drops, which service answers, the bounds on the way |
| | `server_object.blood` | `ServerObject` and the properties each type has (pure) |
| | `server_read.blood` | the device object; ReadProperty and ReadPropertyMultiple as the server answers them (pure) |
| | `server_discovery.blood` | Who-Is and Who-Has: what is answered and where it goes (pure) |
| | `server_write.blood` | WriteProperty: what may be written, the priority array, `ServerWrite` and the writes that wait |
| | `server_write_many.blood` | WritePropertyMultiple: the writes in order up to the first refused one |
| | `server_cov.blood` | SubscribeCOV and SubscribeCOVProperty: the table of subscriptions and Active_COV_Subscriptions |
| | `server_notify.blood` | the notifications that are due, repeated and acknowledged |
| | `server_segments.blood` | long answers in segments: the open ones, SegmentACKs, what is sent again |
| | `server_alarm.blood` | `ServerAlarm`, `ServerNotificationClass`, `ServerRecipient`: what the program says about alarms, and what is refused |
| | `server_event_state.blood` | the event state of each object, time delay, acknowledged transitions, time stamps (pure) |
| | `server_event_notify.blood` | the event notifications: queued for each recipient, sent, repeated and acknowledged |
| | `server_event_read.blood` | the properties of reporting objects and of Notification Class objects (pure) |
| | `server_event_services.blood` | GetEventInformation and AcknowledgeAlarm as the server answers them (pure) |
| | `server_schedule.blood` | `ServerSchedule`, `ServerCalendar`: what the program adds, the bounds, and what is refused |
| | `server_schedule_now.blood` | `set_time`: the value of each schedule at that time and what it writes, `ServerScheduleWrite` (pure) |
| | `server_schedule_read.blood` | the properties of Schedule and Calendar objects (pure) |
| | `server_schedule_write.blood` | WriteProperty on them: a property or element whole or not at all (pure) |
| | `server_log.blood` | `ServerTrendLog`, `ServerLogging`: the trend logs the program adds, and what is refused |
| | `server_log_record.blood` | what a log records and when, its ring, the octets of a record (pure) |
| | `server_log_read.blood` | the properties of Trend Log objects, Enable and Record_Count written (pure) |
| | `server_log_range.blood` | ReadRange as the server answers it (pure) |
| | `server_limits.blood` | at most so many in a second |
| | `server_wire.blood` | `Wire.Serving`: the server beside a client |
| network (test equipment) | `fake.blood` | `Fake`, `Wire.Fake`, `Written`: simulated devices in memory for the tests of the users of the library |
| | `fake_device.blood` | `Behaviour`, what a simulated device holds and how it answers a read or a write (pure) |
| | `fake_answer.blood` | the I-Am and read results of a simulated device, and the segments of its answers |
| | `fake_cov.blood` | the subscriptions of the simulated devices, what they report and when, the changes a test asked for later |
| | `fake_service.blood` | what the devices do with a datagram, and which one the client hears next |
| | `fake_clock.blood` | the clock of a simulated device: what the two time services do to it (pure) |
| client | `client.blood` | `Client`, `Options`, `Client.new`, `identify`, `read`, `read_name` |
| | `request.blood` | one open request: sent again, answers matched, segments put together |
| | `cov_inbox.blood` | the client's subscriptions, the devices events are taken from, and the notifications that wait; which one counts |
| services | `search.blood` | `search`, `search_for` |
| | `read_many.blood` | `Client.read_many` with its fallbacks |
| | `names.blood` | `Client.name_devices` |
| | `several.blood` | reading from several devices at once |
| | `entries.blood` | the object list and a line for each object |
| | `foreign.blood` | `Registration`, `search_through`, the BBMD tables |
| | `router.blood` | `search_routers`, `find_router`, `RouterToNetwork` |
| | `remote_search.blood` | `search_remote_network`, `RemoteSearch`: the devices of a network, by its number |
| | `who_has.blood` | Who-Has and I-Have: `find_object` |
| | `write_property.blood` | `Client.write`, `Client.release`, `WriteOutcome` |
| | `read_range.blood` | `Client.read_range` |
| | `file_read.blood` | `Client.read_file`, `read_record_file`, `read_file_octets`, `read_file_records` |
| | `file_write.blood` | `Client.write_file`, `write_record_file`, `write_file_octets`, `write_file_records`, `FileWriteOutcome`, `FileWriteReport` |
| | `trend_log.blood` | `read_log`, `read_log_records`, `LogCursor`, and the steps of the cursor that event logs share |
| | `event_log.blood` | `read_event_log`, `read_event_log_records`, `read_next_event_records`: the same cursor and steps for an Event Log |
| | `cov.blood` | `Client.subscribe_cov`, `cancel_cov`, `next_cov` |
| | `cov_property.blood` | `Client.subscribe_cov_property`, `cancel_cov_property` |
| | `alarms.blood` | `Client.read_alarms` (GetEventInformation with its paging, GetAlarmSummary) |
| | `acknowledge.blood` | `Client.acknowledge_alarm`, `Client.acknowledge_alarm_in_state` |
| | `events.blood` | `Client.accept_events`, `ignore_events`, `next_event` |
| | `time_sync.blood` | `send_local_time`, `send_utc_time`, `TimeSent`: one device, no answer |
| | `reinitialize.blood` | `Client.reinitialize_device` |
| | `backup_mode.blood` | `BackupError`, `BackupLimits`, `DeviceMode`; entering, waiting for and leaving the backup or restore mode |
| | `backup.blood` | `Client.backup_device` |
| | `restore.blood` | `Client.restore_device`, `RestoreTarget` |
| | `communication.blood` | `Client.disable_communication`, `disable_initiation`, `enable_communication` |
| | `create_object.blood` | `Client.create_object`, `CreateOutcome` |
| | `delete_object.blood` | `Client.delete_object` |
| | `list_element.blood` | `Client.add_list_element`, `Client.remove_list_element`, `ListOutcome` |
| | `write_many.blood` | `Client.write_many`: what became of each write of a list |
| | `write_schedules.blood` | `Client.write_schedule`, `Client.write_calendar`, `WriteReport`: one request after the other, stopping at the first that is not accepted |
| | `schedule_encode.blood` | the octets of clause 21 of a week, an exception, a date list; the steps of a write (whole, or by index, the length first or last as the array grows or shrinks) |
| | `schedule_check.blood` | what is known to be wrong in a schedule or calendar, found before anything is sent |
| | `schedule_fault.blood` | `ScheduleFault`, the reason inside `Error.InvalidSchedule` |
| | `schedules.blood` | `Client.read_schedule`, `Client.read_calendar`, `Client.read_local_time`: by index and by position when a device cannot send a property whole |

`examples/reader` is the command line, `examples/device` a [device](device.md), `examples/get_started` the program of the README, `examples/mstp_check` the program that `tests/mstp.sh` runs as a station of an [MS/TP](mstp.md) trunk. In the reader, `address.blood` reads and shows addresses of IPv4 and IPv6, and `medium.blood` says which of the two layers `main` provides for a command. `report` ([device test](device-test.md)) is `report_command.blood` (its options), `report.blood` (the command and its text), `report_step.blood` (the steps and their results), `report_device.blood`, `report_points.blood`, `report_history.blood` (what the steps do), `report_text.blood` (what of a device is shown) and `report_guard.blood` (a layer that lets only reads through, with the pause, the time limit and Ctrl-C). Tests sit beside the file they test as `*_tests.blood`; the in-memory
networks and their devices are in `memory/` and `simulated/` (`fake_tests.blood`, `fake_writes_tests.blood`, `fake_faults_tests.blood`, `fake_write_many_tests.blood`, `fake_frames_tests.blood`, `fake_cov_tests.blood` and `fake_mutation_tests.blood` test `Fake`, which is part of the library; `server_segments_client_tests.blood` reads from a server in memory with this client; `served_mutation_tests.blood` changes the requests a device reads), the tests of the client's faults in `client/`.
`readme_tests.blood` (and `readme_names_tests.blood`, `readme_schedules_tests.blood`, `readme_writing_tests.blood`, `readme_time_tests.blood`, `readme_event_log_tests.blood`, `readme_cov_tests.blood`, `readme_files_tests.blood`, `readme_managing_tests.blood`, `readme_backup_tests.blood`, `readme_server_tests.blood`, `readme_ipv6_tests.blood`) holds the code of the README and of the other pages, `mutation_tests.blood`, `log_mutation_tests.blood`, `cov_mutation_tests.blood`, `cov_property_mutation_tests.blood`, `alarm_mutation_tests.blood`, `write_many_mutation_tests.blood`, `managing_mutation_tests.blood`, `backup_mutation_tests.blood`, `create_object_mutation_tests.blood`, `list_element_mutation_tests.blood` and `schedule_mutation_tests.blood` and `file_mutation_tests.blood` and `server_mutation_tests.blood` and `server_cov_mutation_tests.blood` and `server_segments_mutation_tests.blood` and `server_event_mutation_tests.blood` and `server_schedule_mutation_tests.blood` and `server_log_mutation_tests.blood` and `bvlc6_mutation_tests.blood` the changed frames,
`tests/` the shell scripts.

The protocol files know no sockets and no output. The client knows only the `Wire` service.

## The package bacnet_mstp

The folder `mstp/` is a second package, `bacnet_mstp`, a member of the workspace that depends on `bacnet` by path:
[MS/TP](mstp.md). Users add it from its own repository, [bacnet-mstp.blood](https://github.com/Wobi848/bacnet-mstp.blood), into which
`tests/export_mstp.sh` copies it; `mstp/package.blood` says why. Its dependencies go one way: checksums, times and settings -> frames -> receiver, addresses, the send queue,
NPDUs and echo -> the master node -> what feeds it, monitor, port and inbox -> the station's thread -> the `Wire` layer.

| File | What it holds |
|---|---|
| `mstp/crc.blood` | the header CRC-8 and the data CRC-16 (annex G) |
| `mstp/timing.blood` | the parameters of clause 9.5.3 and the times in bit times |
| `mstp/settings.blood` | `Settings` (address, speed, N_max_master, N_max_info_frames), `BadSettings` |
| `mstp/frame.blood` | `Frame`, `FrameKind` (types 0 to 7), `Frame.encode` (at most 501 data octets) |
| `mstp/receiver.blood` | `Receiver`: the receive frame state machine (clause 9.5.4), `Received`, `Fault` |
| `mstp/bvlc.blood` | between a BACnet/IP datagram and the NPDU of a frame, and a station as an address |
| `mstp/queue.blood` | the data that waits for the token, at most `MAX_QUEUED` frames; `SendError` |
| `mstp/master.blood` | `Master`, what a caller sees (`join`, `send`, `reply`, `hear`, `wake`, `Step`, `Event`), and the line: T_turnaround, a frame that is arriving, a frame that waited too long |
| `mstp/on_frame.blood` | what a received frame does, by state; a second station with the same address |
| `mstp/on_time.blood` | what passing time does, by state: join, lost token, timeouts |
| `mstp/with_token.blood` | the holder of the token: USE_TOKEN, DONE_WITH_TOKEN |
| `mstp/token_ring.blood` | PASS_TOKEN and POLL_FOR_MASTER |
| `mstp/npdu.blood` | whether an NPDU expects a reply, whether it answers a request |
| `mstp/echo.blood` | taking the echo of an adapter out of what arrives |
| `mstp/feed.blood` | what the program sends, on its way into the master node: replies, how long data may wait; whether the station is in the ring |
| `mstp/monitor.blood` | `Monitor`, `TrunkState`: what a caller can ask about the running station |
| `mstp/port.blood` | `Port`, the only file that knows what a serial port is: one of the package `serial`, a descriptor, or one in memory for the tests |
| `mstp/inbox.blood` | the bounded queue of data for the program, the oldest dropped first |
| `mstp/station_thread.blood` | the body of the station's thread, `StationOptions` |
| `mstp/wire.blood` | `Mstp`: `bacnet.Wire` over a trunk |

The master node is clause 9.5.6 as a state machine: octets and the time go in; a frame to send, data and the time of
the next wake-up come out. `mstp/trunk_tests.blood` is a trunk in memory for several of them. What a user of it has to
know, and where it is more careful than the standard:

- The octets a station sends must not be given back to it (the layer takes out the echo of an adapter when told to):
  a frame with the own address as its source means a second station, and the station then stops for good.
- A second station with the same address is noticed only when one of the two hears the other. Two that are switched
  on in the same moment and send in step cannot notice it.
- Nothing is sent while a frame is arriving.
- A caller that wakes the station too late gets nothing to send: not an old answer, not an old token, and on a silent
  line no token of its own outside the slot of its address.
- Reply Postponed is counted from the request, not from the silence after it, so a pad octet does not delay it.

## The package bacnet_sc

The folder `sc/` is a third package, `bacnet_sc`, in a workspace of its own that depends on the published `bacnet`:
BACnet/SC after its [plan](sc-plan.md), [usable only on loopback](sc.md). Everything but `ScOptions`, `ScError` and
the layer `Sc` is private. Its dependencies go one way: faults and times -> octets -> addresses and options ->
payloads -> messages -> a connection -> which hub -> translation and inbox -> options -> the link -> the socket ->
the thread -> the layer.

| File | What it holds |
|---|---|
| `sc/fault.blood` | what is wrong with a message (`Fault`, its error code) and why one is not written (`Unencodable`) |
| `sc/octets.blood` | reading numbers and octets without reading past the end |
| `sc/address.blood` | `Vmac` (six octets) and `DeviceUuid` |
| `sc/option.blood` | the header options, at most `MAX_OPTIONS` in a list |
| `sc/payload.blood` | the thirteen functions and what each carries |
| `sc/frame.blood` | `Message`: header, options and payload, read and written; what a NAK needs of a refused one |
| `sc/times.blood` | the waits, the heartbeat and the pauses, their defaults |
| `sc/connection.blood` | `Connection`: one connection to a hub as a state machine: Connect, Heartbeat, Disconnect, an NPDU to send, why it ended |
| `sc/connection_receive.blood` | what a message from the hub does to a connection: data, answers, refusals |
| `sc/connector.blood` | `Connector`: primary and failover hub, the growing pause, another virtual address, the way back |
| `sc/bvlc.blood` | between the frames of BACnet/IPv4 and NPDUs of the hub, the addresses and their stand-ins |
| `sc/hub_uri.blood` | the one kind of hub that is taken: loopback, with the name of a stand-in |
| `sc/inbox.blood` | the bounded queue of datagrams from the thread to the program |
| `sc/options.blood` | `ScOptions`, `ScError`, the checked plan of a start |
| `sc/link.blood` | TLS and the WebSocket of one connection, octets in and octets out, no socket |
| `sc/carrier.blood` | the TCP socket under a link |
| `sc/runner.blood` | the thread: it drives the connector until the layer ends |
| `sc/sockets.blood` | the sockets of the thread: the connector's actions done, what a hub sends handed in |
| `sc/wire.blood` | the layer `Sc` |
| `sc/check/` | test equipment for `tests/sc.sh`: a stand-in hub, a device and a client |

A link is opened and closed by the caller of the `Connector` (`sc/sockets.blood`); messages and the time go in, and what to open, send
and close, the data and the time of the next wake-up come out. `sc/faulty_hub_tests.blood` drives it against hubs
in memory that misbehave.

## Rules of the structure

`tests/structure.sh` checks them (it needs Blood on the `PATH`, because it asks `blood map` which file defines which name):

- **One job per file, at most 400 lines** (`.blood` and `.sh`). A longer file is split by what it is responsible for.
- **Dependencies go one way:** values -> messages -> network (`Wire`) -> client -> services. A file does not use a name
  that a file of a higher layer defines; so values and messages never use `Wire` or `Client`, and `Wire` knows nothing of the client.
- **Every library file is in a layer.** A new file, in any folder, goes into the lists of `tests/structure.sh` and the
  table above; the check fails with that message when it is in none.
- **Every new BACnet service gets a file and a test file of its own**, like `multiple.blood` and `multiple_tests.blood`.
- **Every top-level item and every field of a struct says `pub` or `priv`** (a bare item is public in Blood).
  `pub` only when a user needs it: the README, `examples/reader`, or a use that can be stated in one sentence (for example
  `ANY_DEVICE`, which whoever writes a simulated device for their own tests needs to answer `identify`). A private method stays in its file;
  across files use a private free function.
- **Every page of `docs/` is in `readme_tests.blood`**, which checks the Blood blocks of the pages word for word.
