# bacnet.blood

A BACnet/IP client library for [Blood](https://github.com/anomalyco/blood) 0.0.26 (pre-alpha),
written entirely in Blood. Repository `bacnet.blood`, package and
namespace `bacnet`, MIT. **The library is the main thing**; `examples/reader` is a small command line
program on top of it, and a trial of whether Blood carries a tool like bacnetio (Rust, its own repository),
which stays as it is and is the reference for correct answers. The concept and roadmap are in `docs/roadmap.md`.

## Files
One line each; the flat layout is deliberate (as Blood's own `redis` and `pg`), `docs/layout.md` has the table.
- `package.blood`, `workspace.blood`: the root is the library package `bacnet` (no `main`, `caps: [.Net, .Clock]`, no `ffi`) and a workspace member next to `examples/reader` and `examples/device`
- values: `tag.blood` (tagged encoding, private), `object_id.blood`, `value.blood`, `error.blood`, `encode.blood`; names (`docs/names.md`): `property_ids.blood`, `property_names.blood`, `unit_names.blood`, `state_names.blood`, and the generated tables `property_table*.blood`, `unit_table.blood`, `unit_symbol_table.blood`, `state_table.blood`, `error_table.blood` (never typed by hand: `docs/testing.md`)
- `mstp/`: the package `bacnet_mstp`, a workspace member that depends on `bacnet`: MS/TP (`docs/mstp.md`): the frames and the master node as pure code (`crc.blood`, `frame.blood`, `receiver.blood`, `master.blood` and the files of its transitions), `wire.blood` (the layer `Mstp`), `station_thread.blood`, `port.blood` (the only file that knows the port), `feed.blood`, `inbox.blood`, `echo.blood`, `npdu.blood`, `monitor.blood`
- messages: `message.blood` (frames, answers, `parse`), `served_request.blood`, `served_answer.blood` (what a device reads and sends), `network_message.blood`, `multiple.blood`, `query.blood`, `bvlc.blood`, `bvlc6.blood` (the frames of BACnet/IPv6 and their translation, `docs/ipv6-plan.md`), `segment.blood`, `device.blood`, `write_request.blood`, `write_multiple.blood` (WritePropertyMultiple: its octets, its Error PDU), `range_request.blood`, `file_request.blood` (AtomicReadFile), `file_write_request.blood` (AtomicWriteFile), `log_record.blood`, `event_log_record.blood`, `time_request.blood` (TimeSynchronization), `password.blood`, `reinitialize_request.blood`, `communication_request.blood`, `create_object_request.blood`, `delete_object_request.blood`, `backup_value.blood` (a device's backup as a value and as octets), `list_element_request.blood` (AddListElement, RemoveListElement), `cov_request.blood`, `cov_property_request.blood`, `time_stamp.blood`, `event_types.blood`, `event_information.blood`, `alarm_summary.blood`, `acknowledge_request.blood`, `event_notification.blood`, `event_values.blood`, `calendar_entry.blood`, `schedule_object.blood`, `schedule_now.blood` (the value of a schedule at a moment, pure), `property_text.blood` (`Value.show_property`)
- being a device (`docs/device.md`): `server.blood` (`Server`, `serve`, `announce`), `server_dispatch.blood`, `server_object.blood` (`ServerObject`), `server_read.blood`, `server_write.blood`, `server_cov.blood`, `server_notify.blood`, `server_discovery.blood`, `server_limits.blood`, `server_wire.blood` (`Wire.Serving`); `examples/device` is a small device
- network: `wire.blood` (the `Wire` service, `Wire.Udp`, the receive loop); `fake.blood`, `fake_device.blood`, `fake_answer.blood`, `fake_service.blood`, `fake_cov.blood`, `fake_clock.blood` (`Fake`, `Wire.Fake`: simulated devices in memory for users' own tests, `docs/fake.md`; test equipment, no socket, no capability)
- client: `client.blood` (`Client`, `Options`, identify, read), `request.blood` (one open request), `cov_inbox.blood` (notifications kept for `next_cov`)
- services: `search.blood`, `read_many.blood`, `names.blood`, `several.blood`, `entries.blood`, `foreign.blood`, `router.blood`, `remote_search.blood`, `who_has.blood`, `write_property.blood`, `write_many.blood`, `read_range.blood`, `file_read.blood`, `file_write.blood`, `trend_log.blood`, `event_log.blood`, `time_sync.blood` (`send_local_time`, `send_utc_time`), `reinitialize.blood`, `backup.blood`, `restore.blood`, `backup_mode.blood` (clause 19.1), `communication.blood` (restart and silencing), `create_object.blood`, `delete_object.blood`, `list_element.blood`, `cov.blood`, `cov_property.blood`, `alarms.blood`, `acknowledge.blood`, `events.blood`, `schedules.blood`
- tests: `*_tests.blood` beside each file (`fake_tests.blood`, `fake_writes_tests.blood`, `fake_write_many_tests.blood`, `fake_faults_tests.blood`, `fake_cov_tests.blood`, `fake_frames_tests.blood`, `fake_mutation_tests.blood` for `Fake`); `memory/` the in-memory networks, `simulated/` the devices on them, `client/` the client's faults and multiple reads, `long_device_tests.blood` the long list, `mutation_tests.blood` (with `log_`, `cov_`, `alarm_`, `write_many_`, `file_`, `create_object_`, `list_element_` and `schedule_mutation_tests.blood`) changed valid frames, `bvlc6_mutation_tests.blood` changed frames of BACnet/IPv6, `served_mutation_tests.blood` changed requests to a device (`server_mutation_tests.blood` and `server_cov_mutation_tests.blood` to a whole server), `readme_tests.blood` the code of README and docs (every ```` ```rust ```` block, word for word)
- `tests/`: `structure.sh` (the rules below), `simulators.sh` (builds the example, runs `devices.sh`, `subnets.sh`, `writes.sh`, `logs.sh`, `cov.sh`, `alarms.sh`, `schedules.sh`, `clock.sh`, `files.sh`, `managing.sh`, `backup.sh`, `serving.sh` (this library's device read by others) and `mstp.sh` against bacnetio's simulators and bacnet-stack, each in a network namespace), `routers.sh` (optional, against the router program of bacnet-stack; `docs/testing.md`)
- `README.md` for users, short; details in `docs/`; `CHANGELOG.md` has *Unreleased* on top

## Rules
- The rules of the structure (file length, layers, a file and a test file for every service, `pub`/`priv`) are in `docs/layout.md`; `tests/structure.sh` checks them and is part of the check.
- A new test has been seen failing before it passes (break the code, or write it first).
- Docs short: README at most about 250 lines, details in `docs/`; every statement true of the code; every Blood block (marked `rust`) of a page is in `readme_tests.blood`.
- Errors are values (`bacnet.Error`), never ready-made texts. Do not rename or remove public names without a deprecation; add the new name and mark the old one deprecated.
- The library writes (`Client.write`, `Client.write_many`, `Client.release`, and into files `Client.write_file` and its neighbours), acknowledges an alarm (`Client.acknowledge_alarm`), leaves a subscription in a device (`Client.subscribe_cov`, `Client.subscribe_cov_property`), and restarts and silences one (`Client.reinitialize_device`, `Client.disable_communication`, `Client.disable_initiation`, `Client.enable_communication`), creates and deletes objects (`Client.create_object`, `Client.delete_object`), and changes single elements of a list (`Client.add_list_element`, `Client.remove_list_element`), and backs up and restores one (`Client.backup_device`, `Client.restore_device`); it never enters itself into a recipient list. Nothing is ever written or subscribed that the caller did not ask for; tests do both only against simulators, never a real device.
- Never send to a real network, not even a search. Try things only against the simulators, on
  loopback or in a network namespace (`unshare -Urn`). Serial: only pseudo-terminals a test made, never another device.
- No `ffi` in `bacnet`, and no `SO_REUSEADDR` (only the planned package `serial` has `ffi`, for the system call `ioctl`): the broadcast listener is bound to broadcast addresses, named by the caller, never guessed from an address.
- Everything is written in Blood, no Rust, C or JavaScript of our own, and no outside program such as `stty` as part of a solution. Shell scripts only for tests.
- Never edit the bacnetio repository. Where the simulators and `bacserv` of bacnet-stack 1.8.0 are is set by `BACNET_SIMULATORS` and
  `BACNET_STACK` (`docs/testing.md`); bacnet-stack is GPL: run it, never read its sources.
- Input from the network is checked in the parser; a broken frame never crashes the program.
- Code, docs and commits in English.

## Blood
Installing the compiler is in `CONTRIBUTING.md`. Do not guess the syntax (`blood guide` has syntax and laws): read
the skill file in the `share/skill/` folder of the Blood toolchain and its `references/`, use `blood guide <topic>`
(`style`, `naming`, `packages`), `blood map --sig 'std.x.*'` and `blood show --docs NAME`.

## Check
`blood check && blood lint && blood test && tests/structure.sh && tests/simulators.sh`
