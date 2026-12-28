# Changelog

## 0.3.0 - not published

Whole networks: reading that shows its progress and can be stopped, finding devices in other subnets, routers, Who-Has, and
reading from several devices at once.

- New: routers (clause 6.4). `who_is_router(delivery, network)` and `search_routers(target, delivery, network, wait_ns)` give
  `Routers { routers, rejections }`: each `Router { address, networks }` once with all the networks it named (ascending, unique),
  and each `Rejection { address, network, reason }` of a Reject-Message-To-Network, which is a result and says itself in
  words (`Rejection.show`). A search for one network lists only the routers that name it. At most 1,024 routers and as many
  rejections are kept, and 65,534 networks of one router. Nothing that changes a router is sent.
- New: Who-Has / I-Have (clause 16.9). `who_has_for(delivery, query, sought)` and `find_object(target, delivery, query, sought, wait_ns)`
  give the `Holder { device, object, name }`s that answer; `Sought.Object(id)` or `Sought.Named(name)` (not empty, at most
  `MAX_SEARCH_NAME_OCTETS`), with the range and the network of a `Query`. At most 4,096 holders are kept.
- New: `ObjectId.parse(text)` reads "analog-input,1", "analog-input 1" and "0,1" (what `show` writes, and the number of a type
  instead of its name); `.None` for any other text.
- New: several requests at once, without threads. `Client.read_at_once(reads)` (`DeviceRead`, one `Outcome` for each),
  `Client.read_next_entries_at_once(mut jobs, per_request)` (`DeviceEntries`: `new`, `is_finished`, `entries`, `interrupted`) and
  the public field `Client.devices_at_once` (`DEFAULT_DEVICES_AT_ONCE` = 8; 0 is taken as 1). A device has one request open at a time,
  a silent device holds up only itself, and each answer is matched by address, station and invoke ID. README says why this design.
- Changed: `Client.name_devices` asks many devices at the same time. The result is the same, in the same order, with the
  same problems; twenty silent devices take three waves of the attempts, not twenty times the attempts. Callers
  of the other functions see no change: the request after the other uses the same code for one open request.
- Changed, for exhaustive matches: `Answer` has three more variants, `RouterTo { networks }`, `RouterRejected { reason, network }` and
  `IHave { device, object, name }`. `parse` reads network layer messages (it gave `Answer.Other` for all of them), and a
  list of networks that ends inside a number, or a rejection with octets after the network, fails with `BadMessage`.
- Example: `routers [--network N]` and `find NAME|TYPE,INSTANCE` (with the options of `scan` for where to ask and, for `find`, the range and the
  network); `scan` names its devices many at a time.
- Tests: new unit tests in files of their own (`router_tests.blood`, `who_has_tests.blood`, `several_tests.blood`,
  `object_parse_tests.blood`) with in-memory networks of their own (`memory_heard_tests.blood`, `memory_crowd_tests.blood`);
  `tests/subnets.sh` checks that the reader deletes its entry at the BBMD right after the search, also when its output cannot be
  written and when the BBMD refuses the search, and the frames of the questions for routers and for an object; against a router made
  of `socat`. `tests/devices.sh` has `find` ask the bacnetio controller and the bacnet-stack server. The installed bacnet-stack 1.8.0
  has no router program built, so no independent BACnet router was used.

- New: a Who-Is with a range of instances and for one remote network. `Query` (`Query.everyone()`, `.in_range(InstanceRange)`,
  `.in_network(RemoteNetwork)`), `InstanceRange.new(low, high)` and `RemoteNetwork.new(number, hops)` (both checked,
  failing with `Error.OutOfRange`), `who_is_for(delivery, query)` and `search_for(target, delivery, query, wait_ns)`, which
  does not list a device that answers outside the range. `who_is` and `search` are unchanged (the search of everyone).
- New: foreign device registration (annex J). `Client.register_foreign_device(own, bbmd, time_to_live)` gives a
  `Registration`; `search_through(registration, query, wait_ns)` sends Distribute-Broadcast-To-Network and lists
  the answers (also those that come as Forwarded-NPDU); `Client.keep_registered(mut registration)` is the renewal step the
  caller calls (no thread); `Client.unregister(registration)` deletes the host's entry. A registration that runs out is
  not renewed behind the caller's back: `search_through` fails with `Error.Expired` and sends nothing, and
  `keep_registered` registers again. When a search is refused because the BBMD forgot the host (a restart),
  the registration is marked, and the next `keep_registered` registers at once. `search_through` takes the registration
  as `mut` for that. A BVLC-Result counts only from the BBMD asked.
- New: `Query.accepts_station`; a search for one remote network lists only the devices of that network, as a range lists only
  its instances. A table of a BBMD that was cut off (over 149 entries) fails with `Error.TooLarge`.
- New: `Client.read_broadcast_table(bbmd)` and `Client.read_foreign_table(bbmd)` (`BroadcastEntry`, `ForeignEntry`),
  for diagnosis. There is no function that writes a table. The encoders `register_foreign_device`, `read_broadcast_table`,
  `read_foreign_table`, `delete_foreign_entry` and `distribute_who_is`, and the constants `RESULT_...`, are public.
- Changed, for exhaustive matches: `Error` has three new variants, `OutOfRange`, `BbmdRefused { code }` and
  `Expired`, and `Answer` has three, `BvlcResult { code }`, `BroadcastTable { entries }` and `ForeignTable { entries }`.
  A `match` or `catch` without a catch-all arm over either type has to name them. `parse` now reads BVLC-Result and the two
  table Acks (it gave `Answer.Other` for every management function before); a frame of those functions with a
  wrong length fails with `BadMessage`.
- Example: `scan --bbmd` deletes its entry right after the search, also when the search fails; a deletion that is refused is
  a remark on stderr, not a failure. `scan` takes `--from`, `--to`, `--network` (with `--hops`) and `--bbmd` (with `--ttl`); the new command `bbmd` shows a
  BBMD's two tables.
- Tests: `tests/simulators.sh` runs `tests/devices.sh` (the earlier checks) and the new `tests/subnets.sh` side by side, each in
  a network namespace of its own. `subnets.sh` has two subnets joined by a router and the server of bacnet-stack as a BBMD:
  a plain search from the other subnet finds nothing, a search as a foreign device finds the devices.

- New: `ListCursor` and `Client.read_next_objects` read the object list step by step: the whole list in one
  request first, else the length and then 32 indexes at a time with ReadPropertyMultiple (one index at a time
  for a device without it). The cursor holds the objects known so far (`objects`), the length once told (`total`)
  and the refused indexes with their index (`problems`); a failed step changes nothing, and a further call goes on.
- New: `Client.read_entry_batch` and `EntryBatch { entries, interrupted }`: a batch in which the device stops answering
  gives the entries read before, says so in `interrupted`, and the cursor stands behind them. A device without
  ReadPropertyMultiple is read one object at a time after the first batch.
- `Client.list_objects` is built on the steps, and reads an object list by index with ReadPropertyMultiple, so a
  long list needs few requests (500 objects: 18 instead of 502). `Client.read_next_entries` and `Client.read_entries`
  are built on `read_entry_batch` and behave as before.
- `Client.read_next_entries` goes back to where it began on every failure, a broken socket as well as a silent
  device, so no row is lost when a program goes on.
- Changed: `Client.read_many` (and so the reading of the object list and of the entries) asks one of the properties
  with ReadProperty when a ReadPropertyMultiple gets no answer from a device that has not answered one before; when
  that is answered, the device is read one by one and not asked for the service again, as after a reject. Before,
  a device that dropped ReadPropertyMultiple, or only the large ones, failed with `NoAnswer`. A silent device
  costs one more request; one lost answer of a device that answered before is no reason to give it up.
- Example: `read` shows the progress of the object list on stderr.

## 0.2.0 - not published

Reading many values.

- Values: `Value` gains `OctetString`, `BitString`, `Date`, `Time`, `Tagged` and `Constructed` (a tree,
  at most `MAX_VALUE_DEPTH` = 16 deep); text in UCS-2 and UCS-4 is read as well as UTF-8 and ISO 8859-1.
  Object types 60 to 64 have names (staging, audit-log, audit-reporter, color, color-temperature).
- ReadPropertyMultiple: `read_property_multiple` (the request), `Answer.Multiple`, `Client.read_many`
  with `ReadSpec`, `PropertyRef`, `ObjectResult`, `PropertyResult` and `Outcome` (an error for each
  property). It falls back to single reads when a device rejects the service, and halves the request when
  the answer is too large.
- Segmented answers: requests now say that a segmented answer is accepted (up to 64 segments);
  `Client` puts the segments together and sends `segment_ack`s; at most `MAX_ANSWER_OCTETS` octets.
- New: `Client.list_objects` (whole object list, or index by index when the device cannot send it) and
  `Client.read_entries(device, objects, per_request)` (names and values with ReadPropertyMultiple);
  `Error.TooLarge` and `Error.is_too_large()`; `OBJECTS_PER_REQUEST`.
- Changed names (the library has not been released): `Answer.Segmented { invoke }` is now
  `Answer.Segment { invoke, sequence, window, more, service, data }`; `Error.Segmented` stays, but means that
  the segments of one answer contradict each other (it used to mean "answer in segments").
  `Error.Aborted` for a buffer overflow or "segmentation not supported" is told by `is_too_large()`.
  `Client.count_objects` and `Client.read_entry` stay.
- ReadProperty requests now accept a segmented answer, where before they said "not segmented".
- Segments follow clause 5.4: segment 0 is acknowledged at once, a repeated one again, the window restarts after a
  negative ACK, and the next segment is waited for 4 x Tseg (`Options.segment_timeout_ns`, 2 s); an answer that
  stopped is asked for again with a new invoke ID; at most 64 segments and a time limit for the whole answer.
- `Options` gains `segment_timeout_ns` and `max_apdu` (the largest answer in one piece: 50 to 1476, default 1476);
  `Device` gains `max_apdu` (from the I-Am, 480 when unknown) and requests are split to fit it.
- `Client.list_objects` falls back to index by index on any failure but a silent device;
  `EntryCursor` and `Client.read_next_entries` give entries batch by batch; ReadPropertyMultiple is
  given up (for this `Client`) only after a reject "unrecognized service" or the error "service request denied" of the
  class services; after any other refusal the properties are read one by one this time and it is asked again the next time; only an answer that is too large halves the
  request, any other refusal makes `read_many` read the properties one by one;
  `ReadSpec` with ALL/REQUIRED/OPTIONAL is supported, but is never read with ReadProperty (the standard
  forbids it): when the device cannot answer it as ReadPropertyMultiple, or the request does not fit an APDU
  or a frame, the property fails in its `Outcome` (`Error.TooLarge` when it is too large); the object list's length is limited (`MAX_LISTED_OBJECTS`).
- `Error.TooLarge` is also returned for an object list of more than `MAX_LISTED_OBJECTS` (16,384) objects, and for a device
  whose station address is longer than 255 octets (nothing is sent).
- `read_property_multiple` fails with `RequestTooLarge { octets }` for a request that no frame holds: more than
  `MAX_REQUEST_OCTETS` (65,000) octets of service parameters, or a station address of more than 255 octets.
  `Client.read_many` never builds one.
- Example: `read` shows lines as batches come, and has `--max-apdu N`.
- Example: `read` needs a few requests instead of three per object (see the README for the numbers);
  `--batch N` and `--one-by-one`.
- `tests/simulators.sh` also runs the server of bacnet-stack 1.8.0 (device 3001), compares `read` in all
  its modes, counts the requests, and runs the three devices side by side.

## 0.1.0 - not published

First version of the library.

- The repository is the library package `bacnet` (project `blood-bacnet`). The command line reader
  is the example `examples/reader`, a workspace member that uses only the public interface.
- Public interface: `Client` (read, identify, object list entries, names), `search`, `Options`
  (timeout and attempts, with defaults), `Device`, `ObjectId`, `Value`, `Station`, and the encoder and decoder
  (`who_is`, `read_property`, `parse`, `Answer`, `Incoming`) that need no socket.
- Typed errors: `Error` (no answer, error with class and code, reject, abort, segmented, bad
  message) instead of ready-made texts. A broken socket is a `std.sys.IoError`.
- The network is the service `Wire`; `Wire.Udp` is the real one. A test can provide a layer of its own.
- `Wire.Udp` needs no `ffi` and no `SO_REUSEADDR`. The socket that hears broadcasts is bound to
  the broadcast addresses (255.255.255.255 and the subnet's, named by the caller) and exists only for a
  search. A second program on the same address and port fails with a plain message, a search no longer
  lists devices of other networks, and reading no longer needs the broadcast listener.
- Capabilities: `.Net` and `.Clock` only.
- `scan --broadcast ADDRESS` names the subnet's broadcast address to hear (and is the default
  target); `--target` never changes what is heard, so a directed broadcast into another subnet works.
  `scan --bind` without `--broadcast` says that answers to the subnet's broadcast address are not heard.
- `search` and `who_is` take a `Delivery` (`.Broadcast` or `.Direct`) instead of a boolean.
- `Client.new()` needs the `Wire` and starts the invoke IDs from its clock; the README passes `mut client` on.
- `ObjectId` keeps its bits private: build one with `ObjectId.new(kind, instance)`, which refuses
  numbers that do not fit, with an `ObjectIdError` of its own; read them with `kind()` and `instance()`.
- Two searches of one host collide on 255.255.255.255 even from different addresses; the example says so.
