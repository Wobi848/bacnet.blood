# bacnet.blood

A BACnet/IP client library for [Blood](https://github.com/anomalyco/blood) 0.0.25 (pre-alpha),
written entirely in Blood. Repository `bacnet.blood` (the local folder is still `blood-bacnet`), package and
namespace `bacnet`, MIT. **The library is the main thing**; `examples/reader` is a small command line
program on top of it, and a trial of whether Blood carries a tool like bacnetio (`~/Coding/bacnetio`, Rust),
which stays as it is and is the reference for correct answers. The concept and roadmap are in `docs/roadmap.md`.

## Files
One line each; the flat layout is deliberate (as Blood's own `redis` and `pg`), `docs/layout.md` has the table.
- `package.blood`, `workspace.blood`: the root is the library package `bacnet` (no `main`, `caps: [.Net, .Clock]`, no `ffi`) and a workspace member next to `examples/reader`
- values: `tag.blood` (tagged encoding, private), `object_id.blood`, `value.blood`, `error.blood`
- messages: `message.blood` (frames, answers, `parse`), `network_message.blood`, `multiple.blood`, `query.blood`, `bvlc.blood`, `segment.blood`, `device.blood`
- network: `wire.blood` (the `Wire` service, `Wire.Udp`, the receive loop)
- client: `client.blood` (`Client`, `Options`, identify, read), `request.blood` (one open request)
- services: `search.blood`, `read_many.blood`, `names.blood`, `several.blood`, `entries.blood`, `foreign.blood`, `router.blood`, `who_has.blood`
- tests: `*_tests.blood` beside each file; `memory/` the in-memory networks, `simulated/` the devices on them, `client/` the client's faults and multiple reads, `long_device_tests.blood` the long list, `mutation_tests.blood` changed valid frames, `readme_tests.blood` the code of README and docs (every ```` ```blood ```` block, word for word)
- `tests/`: `structure.sh` (the rules below), `simulators.sh` (builds the example, runs `devices.sh` and `subnets.sh` against bacnetio's simulators and bacnet-stack, each in a network namespace; `docs/testing.md`)
- `README.md` for users, short; details in `docs/`; `CHANGELOG.md` has *Unreleased* on top

## Rules
- One job per file, at most 400 lines (`.blood` and `.sh`). Dependencies go one way: values -> messages -> network (`Wire`) -> client -> services. Values and messages never use `Wire` or `Client`.
- Every new BACnet service gets a file and a test file of its own.
- Every top-level item and every field says `pub` or `priv` (a bare item is public in Blood). `pub` only with a named user: the README, `examples/reader`, or a use you can state in one sentence. A private method stays in its file; across files use a private free function.
- `tests/structure.sh` checks length, layers and `pub`/`priv`; it is part of the check.
- A new test has been seen failing before it passes (break the code, or write it first).
- Docs short: README at most about 250 lines, details in `docs/`; every statement true of the code; every Blood block of a page is in `readme_tests.blood`.
- Errors are values (`bacnet.Error`), never ready-made texts. Do not rename or remove public names without a deprecation (see the global rules for published packages).
- Read only: never add a service that writes to a device (WriteProperty and the like).
- Never send to a real network, not even a search. Try things only against the simulators, on
  loopback or in a network namespace (`unshare -Urn`).
- No `ffi` and no `SO_REUSEADDR`: the broadcast listener is bound to broadcast addresses, named by the caller, never guessed from an address.
- Everything is written in Blood, no Rust, C or JavaScript of our own. Shell scripts only for tests.
- Never edit `~/Coding/bacnetio`. Its built simulators and `bacnetio` are in
  `~/.cache/bacnet-blood-simulators/debug`; `bacserv` of bacnet-stack 1.8.0 (GPL: run it, never read its sources) is in `~/.cache/bacnet-stack/bin`.
- Input from the network is checked in the parser; a broken frame never crashes the program.
- Code, docs and commits in English; no AI attribution in commits.
- Never build into `/tmp`: it is a small RAM disk.

## Blood
`export PATH="$HOME/.blood/bin:$PATH"`. Do not guess the syntax: read
`~/.blood/toolchains/v0.0.25/share/skill/SKILL.md` and its `references/`, use `blood guide <topic>`
(`style`, `naming`, `packages`),`blood map --sig 'std.x.*'` and `blood show --docs NAME`.

## Check
`blood check && blood lint && blood test && tests/structure.sh && tests/simulators.sh`
