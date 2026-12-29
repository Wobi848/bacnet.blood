# Changelog

Details of what the library does are in the [README](README.md) and in `docs/`.

## Unreleased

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
