# What the library can do

Part of the [README](../README.md); the short list of limits is there, the full one is at the end of this page.

- Search for devices (Who-Is, I-Am), on this network, behind routers, and forwarded by a BBMD; only a range of
  device instances, or one remote network; and from another subnet as a foreign device registered with a BBMD
  (annex J), with a renewal you call yourself. Read a BBMD's two tables for diagnosis.
- Ask which routers there are and which networks each reaches (Who-Is-Router-To-Network, I-Am-Router-To-Network;
  a refusal of a router, Reject-Message-To-Network, is a result), and which device has an object, by its identifier or its
  name (Who-Has, I-Have), with the range and the network of a `Query`.
- Find the router of one network (`find_router`: one, none or several; it never picks one of several), search that
  network through it (`search_remote_network`) and identify a device behind a router (`Client.identify_behind`):
  [other subnets](other-subnets.md).
- Read from many devices at the same time over the one socket (no threads): one request open per device, at most eight
  devices at once (you can change that), and a silent device holds up only itself. Naming the devices of a search
  uses it: twenty silent devices cost three waves of three seconds, not a minute.
- Read one property of one object (ReadProperty), many properties of many objects in one request
  (ReadPropertyMultiple, with an error of its own for each property), the list of a device's objects, and
  their names and present values; devices behind a router are asked through the router.
- Take the whole answer when a device sends it in segments (SegmentACK, window, repeated and missing
  segments, at most 65,536 octets), and read an object list index by index from a device that cannot
  segment it.
- Read every application type: null, boolean, unsigned, signed, real, double, character strings
  (UTF-8, ISO 8859-1, UCS-2, UCS-4), enumerated, object identifiers, octet strings, bit strings, dates
  and times, and values with context tags as a tree (a priority array, a structure), up to 16 levels deep.
- Read the records of a Trend Log or Trend Log Multiple with ReadRange, the whole log, the newest records or one
  range by position, sequence number or time ([trend logs](trend-logs.md)); read a range of any list property.
- Read the records of an Event Log the same way (`Client.read_event_log`, `read_next_event_records`, the same `LogCursor`): each record is a time and a whole event notification, a log status or a clock change,
  and a notification that cannot be read is the problem of its record alone ([event logs](trend-logs.md#event-logs)).
- Follow the changes of an object or of one property (SubscribeCOV, SubscribeCOVProperty with an increment of your choice:
  subscribe, renew, cancel; confirmed and unconfirmed notifications),
  always for a limited time: [change of value](cov.md).
- Read which alarms a device has (GetEventInformation, paged and bounded, the list saying whether it is complete; GetAlarmSummary for a device that says it does not have it, the list saying so),
  receive event notifications (confirmed and unconfirmed; typed for the common event types, raw otherwise) and
  acknowledge an alarm, only when you call it: [alarms and events](alarms.md).
- Read Schedule and Calendar objects as typed values (week, exceptions, effective period, default, the objects it controls;
  a calendar's dates; wildcards kept), by index or by position when a device cannot send a property whole, and work
  out the value of a schedule at a moment by the rules of clause 12.24, without a network ([schedules](schedules.md)).
- Write them: the week (whole or one day), the exceptions (whole or one), the effective period, the default value and the dates of a
  Calendar, typed as they are read and checked before sending; a write in pieces says which elements were written. Not written:
  `List_Of_Object_Property_References` and `Priority_For_Writing`; no segmented requests; whole lists are written, not single elements ([schedules](schedules.md#writing)).
- Show what a device sends in words, without a network: the name of a property and back (all properties of the standard, a vendor's number stays a
  number), engineering units as `°C` or by name, the states of the standard where the property says which enumeration it is (event state,
  reliability, polarity, notify type, system status, segmentation, binary present value, object type and more), the bits that are set in the
  status flags, the event and limit enables and the supported services and object types, and all error classes, error codes, reject and abort
  reasons ([names](names.md)).
- Write one property of one object (WriteProperty, with a priority of 1 to 16 if you want one) and release a priority
  (a write of Null), to one device only: [writing](writing.md). Null, boolean, unsigned, signed, real, double, octet
  and bit strings, UTF-8 text, enumerated, date, time and object identifiers are written; what cannot be written as it
  is, is refused before anything is sent. A write that gets no answer is an outcome of its own, not a failure.
- Write several properties in one request (WritePropertyMultiple, `Client.write_many`): a state for each write says whether it was written,
  refused by the device, not done because the device stopped at an earlier write, not known, or never sent ([writing](writing.md#several-writes-in-one-request)).
- Read and write the file of a File object (AtomicReadFile, AtomicWriteFile), by position or by record, one piece or whole:
  a read with a limit of size, a write with a report of how far it came ([files](files.md)).
- Restart one device, or silence it for a limited time and wake it (ReinitializeDevice, DeviceCommunicationControl), with its
  password if it asks for one ([managing](managing.md)).
- Create an object in a device with initial values, or delete one (CreateObject, DeleteObject); without an answer it is said that
  nothing is known ([managing](managing.md#creating-and-deleting-objects)).
- Add single elements to a list property or remove them (AddListElement, RemoveListElement): application values and the dates of a
  Calendar, no recipients ([managing](managing.md#single-list-elements)).
- Set the clock of one device (TimeSynchronization and UTCTimeSynchronization, `send_local_time` and `send_utc_time`): a whole date and time that exists, local time and UTC apart,
  no answer pretended (`TimeSent.Unconfirmed`: read the clock back), never from the clock of this machine and never to many devices at once ([time](time.md)).
- Retries with a timeout and a count you choose; one invoke ID counter per `Client`, so late or stray
  answers are not taken for the answer to the next request.
- Encode and decode messages with no socket at all (`who_is`, `read_property`, `parse`), and run the
  client over any network you provide, such as one in memory.
- Test your own program without a device: `Fake`, a network in memory with devices that answer a search, ReadProperty,
  ReadPropertyMultiple, WriteProperty and WritePropertyMultiple (with a priority array), and can be silent, late, refuse a property, lack
  ReadPropertyMultiple or COV or have a small APDU; its devices take subscriptions and report changes; it needs no capability and is no BACnet device ([fake](fake.md)).
- Report failures as values you can match on (`Error`), never as texts.

## What changes a device

Only these, only when you call them, and only the one device you name:

| Function | What it changes |
|---|---|
| `Client.write`, `Client.release`, `Client.write_many` | properties of its objects ([writing](writing.md)) |
| `Client.write_file`, `Client.write_record_file`, `Client.write_file_octets`, `Client.write_file_records` | the content of a File object ([files](files.md#writing-a-file)) |
| `Client.reinitialize_device`, `Client.disable_communication`, `Client.disable_initiation`, `Client.enable_communication` | restarts a device, or silences it for a time and wakes it ([managing](managing.md)) |
| `Client.create_object`, `Client.delete_object` | makes an object in a device, or deletes one ([managing](managing.md#creating-and-deleting-objects)) |
| `Client.add_list_element`, `Client.remove_list_element` | single elements of a list property; nobody is entered into a recipient list ([managing](managing.md#single-list-elements)) |
| `Client.backup_device`, `Client.restore_device` | puts a device into backup or restore mode; a restore replaces its configuration ([backup and restore](backup.md)) |
| `Client.write_schedule`, `Client.write_calendar` | a schedule or a calendar ([schedules](schedules.md#writing)) |
| `Client.acknowledge_alarm`, `Client.acknowledge_alarm_in_state` | the acknowledgement of an alarm ([alarms](alarms.md)) |
| `send_local_time`, `send_utc_time` | its clock ([time](time.md)) |

Others leave an entry that ends by itself: `Client.subscribe_cov` and `Client.subscribe_cov_property` a subscription in the
device, for the lifetime you give, and
`Client.register_foreign_device` a registration in a BBMD.

## What it cannot do

Shown as such (never guessed), or ignored:

- **Any change of a device but those [above](#what-changes-a-device).** A structure with context tags is written only as part of a
  schedule or a calendar, and nothing is written to a broadcast.
- **Sending segments.** Requests are never segmented; an answer in segments is put together. A [device of one's own](device.md#long-answers) sends long answers in segments.
- **Character sets** other than UTF-8, ISO 8859-1, UCS-2 and UCS-4 (IBM/Microsoft DBCS, JIS X 0208)
  are `Value.Unsupported`, and so is an application tag number this library does not know.
- **Naming the properties of a structure**: a value with context tags is a `Tagged` or `Constructed`
  value that says its tag number, not what the standard calls the field.
- SubscribeCOVPropertyMultiple, and setting up a trend log or an event log. Alarms are read, received and acknowledged; **never configured** in another device (a [device of one's own](device.md#alarms) reports its own) (no recipient list, no limits, no Event Enrollment).
- **Being a BBMD, and writing a BBMD's tables.** A BBMD's Broadcast Distribution Table is only read, never
  written; there is no Write-Broadcast-Distribution-Table. Distribute-Broadcast-To-Network is sent for a search
  only. A Forwarded-NPDU is understood (the device's address is the original source, not the BBMD), from any
  sender.
- **No router is picked among several.** `search_for` sends a Who-Is for a network to the address you give (a router, or a
  broadcast address a router hears); `search_remote_network` asks which router leads there and uses it only when exactly
  one answers. Routers were checked as bytes, in memory, against a router made of `socat` and a shell script
  (`tests/subnets.sh`), and against one independent router, the program of bacnet-stack 1.8.0 (`tests/routers.sh`,
  optional): finding it, a search and Who-Has behind it, and reading a name; not writing, segments or a second router
  ([testing](testing.md)).
- **Anything that changes a router or a BBMD.** No Initialize-Routing-Table, Establish-Connection-To-Network or
  Disconnect-Connection-To-Network; a router's own questions to us are not answered. BACnet/SC is not
  supported either; MS/TP is a package beside the library, never tried with a real controller ([MS/TP](mstp.md)).
- A device that can send its object list neither whole nor by index is not handled.
- ALL, REQUIRED and OPTIONAL (the special property identifiers of ReadPropertyMultiple) are asked for as
  they are and their long answers are put together from segments, but they are never read one by one (the
  standard allows only ReadPropertyMultiple for them): a device that cannot answer them gives a failed
  `Outcome` for them, and an answer of more than `MAX_ANSWER_OCTETS` is `TooLarge`.
- **The fake has no alarms, trend logs or schedules**, no Who-Has, routers or BBMD, and does not misbehave on
  purpose beyond the few behaviours it names ([fake](fake.md#what-is-missing)).
- **Names are not read from the device.** The state texts of a multi-state object and the active and inactive texts of a binary one are
  properties to read yourself ([names](names.md#what-is-deliberately-not-named)); life safety, access control, lift and lighting enumerations stay numbers.
- What is sent to an IPv6 multicast group is not heard: Blood 0.0.28 cannot join one ([IPv6](ipv6.md#what-is-not-heard)).
