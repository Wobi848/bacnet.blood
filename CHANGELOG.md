# Changelog

Details of what the library does are in the [README](README.md) and in `docs/`.

## Unreleased

Nothing yet.

## 0.1.0 - first public release

A BACnet/IP client library for Blood 0.0.26 that finds devices and reads from them. It cannot write.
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

- No writing, by design. No COV, alarms, trend logs or schedules yet.
- Only BACnet/IP over IPv4: no BACnet/SC, MS/TP or IPv6.
- Not a BBMD or a router, and nothing that changes one.
- Requests are never segmented; character sets other than UTF-8, ISO 8859-1, UCS-2 and UCS-4 are shown as `Value.Unsupported`.
- No independent router has answered it yet (routers were checked as bytes, in memory, and against a router made of `socat` and a shell script).
- Built and tested with Blood 0.0.26 only. Never tried on real equipment.
