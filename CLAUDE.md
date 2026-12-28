# blood-bacnet

A BACnet/IP client library for [Blood](https://github.com/anomalyco/blood) 0.0.25 (pre-alpha),
written entirely in Blood. Project `blood-bacnet`, package and namespace `bacnet`, MIT. **The library
is the main thing**; `examples/reader` is a small command line program on top of it, and a trial of
whether Blood carries a tool like bacnetio (`~/Coding/bacnetio`, Rust), which stays as it is and is the
reference for correct answers. The concept and roadmap are in `docs/roadmap.md`.

## Files
- `package.blood`, `workspace.blood`: the root is the library package `bacnet` (no `main`, no output, `caps: [.Net, .Clock]`,
  no `ffi`) and a workspace member next to `examples/reader` (package `bacnet_reader`, uses only public functions)
- `tag.blood` (private): BACnet's tagged encoding; `value.blood`: `ObjectId`, `Value` and their text
- `message.blood`: frames, network header, services; `query.blood`: what a Who-Is asks (range, remote network);
  `bvlc.blood`: the BVLC functions of a BBMD and a foreign device, as bytes; `multiple.blood`: ReadPropertyMultiple;
  `segment.blood`: putting segments together; `error.blood`: the typed `Error`
- `wire.blood`: the `Wire` service (send, receive, clock) and its UDP layer `Wire.Udp(bind, port, broadcasts)`
- `client.blood`: `Client` (owns the invoke IDs), `Options`, `search`, identify, read, read_many;
  `foreign.blood`: foreign device `Registration`, `search_through`, the BBMD tables;
  `entries.blood`: the object list and the entries; `router.blood`: routers (Who-Is-Router-To-Network and its answers);
  `who_has.blood`: Who-Has and I-Have; `several.blood`: reading from several devices at once (one loop, no threads)
- `*_tests.blood`: unit tests beside each file; `memory_wire_tests.blood` is the in-memory `Wire`, `memory_bbmd_tests.blood` a BBMD in memory,
  `simulated_device_tests.blood` and `simulated_multiple_tests.blood` the devices on it (`Scenario`), `long_device_tests.blood` the device with a long list (`LongDevice`) for `stepwise_tests.blood`,
  `memory_crowd_tests.blood` many devices in their own time with a record of what the client did (for `several_tests.blood`), `memory_heard_tests.blood` a fixed list of answers, `readme_tests.blood` the README's code
  (a test checks that every ```` ```blood ```` block of `README.md` is in it word for word)
- `tests/simulators.sh` builds the example and runs the parts side by side, each in a network namespace of its own
  (`tests/lib.sh` is what they share). `tests/devices.sh` starts the bacnetio simulators and the bacnet-stack server
  (`~/.cache/bacnet-stack/bin/bacserv`, GPL: run it, never read its sources), compares `scan` and `read` with
  `bacnetio`, sends a real broadcast I-Am with `socat`, and checks that the port is not shared, a device of another
  network is not listed, and `read` needs no broadcast listener. `tests/subnets.sh`: two subnets joined by a router,
  `bacserv` as a BBMD (it is one when started with `BACNET_IFACE` of a real interface), a search as a foreign device
- `README.md` is for users of the library and keeps the facts about Blood; `CHANGELOG.md` has the section of the next version ("0.3.0 - not published")

## Rules
- The public interface is deliberate: `pub` only for what a user needs, a doc comment on every public item, names by `blood guide naming`.
  Errors are values (`bacnet.Error`), never ready-made texts. Do not rename or remove public names without a deprecation (see the global rules for published packages).
- Read only: never add a service that writes to a device (WriteProperty and the like).
- Never send to a real network, not even a search. Try things only against the simulators, on
  loopback or in a network namespace (`unshare -Urn`).
- No `ffi` and no `SO_REUSEADDR`: the broadcast listener is bound to broadcast addresses, named by the caller, never guessed from an address.
- Everything is written in Blood, no Rust, C or JavaScript of our own. Shell scripts only for tests.
- Never edit `~/Coding/bacnetio`. Its built simulators and `bacnetio` are in
  `~/.cache/bacnet-blood-simulators/debug`.
- Input from the network is checked in the parser; a broken frame never crashes the program.
- Code, docs and commits in English; no AI attribution in commits.
- Never build into `/tmp`: it is a small RAM disk.

## Blood
`export PATH="$HOME/.blood/bin:$PATH"`. Do not guess the syntax: read
`~/.blood/toolchains/v0.0.25/share/skill/SKILL.md` and its `references/`, use `blood guide <topic>`,
`blood map --sig 'std.x.*'` and `blood show --docs NAME`.

## Check
`blood check && blood lint && blood test && tests/simulators.sh`
