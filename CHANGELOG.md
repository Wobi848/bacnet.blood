# Changelog

Nothing has been published yet; the sections below are the versions as they were made. Details of what the
library does are in the [README](README.md) and `docs/`.

## Unreleased

- Docs: the README is rewritten to show in a minute what the library does (a banner, real output, a first program, a table of BACnet terms, the limits); what left it is in `docs/` (new page `docs/install.md`). Code blocks are marked `rust` for GitHub's colours, and the new workspace member `examples/get_started` is the program of the README.

## 0.3.0 - not published

Whole networks.

- New: foreign device registration at a BBMD and a search through it (`Client.register_foreign_device`, `keep_registered`,
  `unregister`, `search_through`); the two tables of a BBMD, read for diagnosis (`read_broadcast_table`, `read_foreign_table`).
- New: a search of a range of instances or one remote network (`Query`, `InstanceRange`, `RemoteNetwork`, `search_for`).
- New: routers (`search_routers`, `Routers`, `Rejection`) and Who-Has / I-Have (`find_object`, `Sought`, `Holder`); a holder whose name is in a character set that is not read is listed with no name.
- New: `ObjectId.parse` reads what `ObjectId.show` writes.
- New: reading from several devices at once without threads (`Client.read_at_once`, `read_next_entries_at_once`,
  `DeviceEntries`, `Client.devices_at_once`); `Client.name_devices` uses it.
- New: the object list and the entries can be read step by step (`ListCursor`, `read_next_objects`, `read_entry_batch`).
- Changed: a device that the socket refuses to send to (no route, port 0) fails only its own reading with `Error.Unreachable`;
  an error of the socket itself still fails the call.
- Changed: `Client.read_many` asks for one property with ReadProperty when a device does not answer
  ReadPropertyMultiple, and reads a device that drops the service one by one; so does
  `read_next_entries_at_once`, with its probes of the silent devices beside each other.
- Changed, for exhaustive matches: `Error` has the new variants `OutOfRange`, `BbmdRefused { code }`, `Expired` and `Unreachable`;
  `Answer` has `BvlcResult`, `BroadcastTable`, `ForeignTable`, `RouterTo`, `RouterRejected` and `IHave`; `parse` reads
  the management functions of a BBMD and the network layer messages, and fails with `BadMessage` for a wrong length.
- Example: `scan` takes `--from`, `--to`, `--network`, `--hops`, `--bbmd` and `--ttl`; new commands `bbmd`, `routers` and `find`; `find` takes only TYPE,INSTANCE as an object, anything else (or an argument with `--name`) as a name.
- Tests: `tests/subnets.sh` (two subnets joined by a router, bacnet-stack as a BBMD); `tests/simulators.sh` runs both parts side by side.

### Cleaned up before the first release

This part changes no behaviour: the example reader prints what it printed, and every test keeps its assertions.

- Changed: built and tested with Blood 0.0.26 (before: 0.0.25). No code had to change.
- Changed: `Options` has defaults on its fields, so `Options { attempts: 5 }` is enough; `Options.default()` stays.
- Changed: only what a user needs is public. These were public before and are private now, because nothing in the
  README or the example uses them: the encoders `who_is_for`, `who_is_router`, `who_has_for`, `read_property_multiple`
  (with `RequestTooLarge` and `MAX_REQUEST_OCTETS`), `segment_ack` and the BBMD encoders (`register_foreign_device`,
  `read_broadcast_table`, `read_foreign_table`, `delete_foreign_entry`, `distribute_who_is`); the constants
  `PROPERTY_MAX_APDU_LENGTH_ACCEPTED`, `ERROR_CLASS_PROPERTY`, `ERROR_CODE_UNKNOWN_PROPERTY` and
  `ABORT_REASON_...`; and the 61 constants that were public by accident (frame octets, defaults, limits). `who_is`,
  `read_property` and `parse` stay public, and so does `ANY_DEVICE`: whoever writes a simulated device for their own
  tests needs it to answer `identify`.
- Changed: the code is split by job into more files (`object_id`, `device`, `search`, `request`, `read_many`, `names`,
  `network_message`), and one receive loop is shared by the searches, the routers, Who-Has and the requests.
- New: tests that cut, repeat, flip and set to telling octets (0, 127, 128, 255) the valid frames of every kind and feed them
  to the parsers and to a running client (`mutation_tests.blood`, fixed seeds). With 20,000 seeds they found no fault.
- New: `tests/structure.sh` (file length, layers, `pub` or `priv` on every item), and `tests/simulators.sh` says what the machine lacks.
- Docs: the README is short and the details are in `docs/` (including `docs/testing.md` for running the tests elsewhere).
  The repository is named `bacnet.blood`.

## 0.2.0 - not published

Reading many values.

- New: `Value` has octet strings, bit strings, dates, times, context-tagged values and trees (at most 16 deep), and
  reads UCS-2 and UCS-4 text.
- New: ReadPropertyMultiple (`Client.read_many`, `ReadSpec`, `PropertyRef`, `ObjectResult`, `Outcome`); single reads
  when a device rejects the service, a request halved when the answer is too large.
- New: answers in segments are put together (clause 5.4); `Options.segment_timeout_ns` and `Options.max_apdu`;
  `Device.max_apdu`; `Error.TooLarge`.
- New: `Client.list_objects`, `Client.read_entries`, `EntryCursor`, `Client.read_next_entries`.
- Example: `read` shows lines as batches come, and has `--batch`, `--one-by-one` and `--max-apdu`; it needs a few
  requests instead of three for every object.
- Tests: `tests/simulators.sh` also runs the server of bacnet-stack 1.8.0.

## 0.1.0 - not published

First version.

- The library `bacnet` and the example `examples/reader`, a workspace member that uses only the public interface.
- `Client`, `search`, `Options`, `Device`, `ObjectId`, `Value`, `Station`, and the encoder and decoder that need no
  socket (`who_is`, `read_property`, `parse`).
- Typed errors (`Error`) instead of ready-made texts; a broken socket is a `std.sys.IoError`.
- The network is the service `Wire`; `Wire.Udp` is the real one: no `ffi`, no `SO_REUSEADDR`, and the broadcast
  addresses to hear are named by the caller. Capabilities: `.Net` and `.Clock` only.
