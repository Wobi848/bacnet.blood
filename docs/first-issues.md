# First issues

Ideas for people who want to start. Each is something that is open in the code of 0.8.0 (look again before you start). None of
them writes to a real device. Each is an issue on GitHub with the same number: say there that you take it before you begin, and read
[CONTRIBUTING.md](../CONTRIBUTING.md) for the rules.

Issues 1 to 3 need Blood and little or no BACnet. Issue 4 needs a device and no Blood. Issue 5 is larger and needs both.

## 1. A simulated device without WritePropertyMultiple

[Issue 1](https://github.com/Wobi848/bacnet.blood/issues/1)

- **Why:** `Behaviour.NoReadMultiple` lets a test try a device that lacks ReadPropertyMultiple. There is nothing like it for
  WritePropertyMultiple, so the refusal that `Client.write_many` reports for such a device cannot be tried with `bacnet.Fake`.
- **What to do:** add a behaviour that rejects the service as unrecognized. A new variant of `Behaviour` breaks a `match` that
  names them all, so it goes into the changelog.
- **Where:** `fake_device.blood` (`Behaviour`), `fake_service.blood` (how `NoReadMultiple` is done), `docs/fake.md`.
- **How to check:** a test in `fake_write_many_tests.blood`: every write is `Refused` and nothing is written.
- **Difficulty:** easy. A few lines and a test.

## 2. Output of the example as CSV

[Issue 2](https://github.com/Wobi848/bacnet.blood/issues/2)

- **Why:** `bacnet_reader scan` and `read` print tab-separated lines. A spreadsheet wants CSV, with quotes
  where a name holds a comma or a quote. Whether the example should have it is a question for the issue.
- **What to do:** talk it over in the issue first. If it is wanted: an option such as `--format csv` that
  changes only how a row is written, with the escaping rules of RFC 4180; the default stays as it is.
- **Where:** `examples/reader/main.blood`, `write_row` (every output goes through it). Names from devices are
  already made printable with `bacnet.printable_text`; keep that.
- **How to check:** run the reader against a simulator or the in-memory network and compare; the escaping
  is a plain function that can be tested without a network.
- **Difficulty:** easy to medium. Blood only; it touches no library code.

## 3. Show the state texts of a device in the example

[Issue 3](https://github.com/Wobi848/bacnet.blood/issues/3)

- **Why:** `bacnet_reader read` shows a multi-state object as a number and a binary one as `active` or `inactive`. The device
  often has better words: `PROPERTY_STATE_TEXT`, `PROPERTY_ACTIVE_TEXT` and `PROPERTY_INACTIVE_TEXT`. The library names these
  properties and does not read them by itself ([names](names.md#what-is-deliberately-not-named)).
- **What to do:** read them for the objects that have them and show the device's word in the fourth field. The first three
  fields stay as they are, and a device that has no texts shows what it shows today. Mind the number of requests.
- **Where:** `examples/reader/objects.blood`; `Client.read_many` in the library.
- **How to check:** a test with `bacnet.Fake`, which can hold these properties ([fake](fake.md)), also for a state without a text.
- **Difficulty:** medium. Mostly Blood, little BACnet.

## 4. Try it on a test device

[Issue 4](https://github.com/Wobi848/bacnet.blood/issues/4)

- **Why:** the library has not been tried on real equipment, and simulators are more polite than real
  controllers. A report of what a device answers is the most useful thing a stranger can give.
- **What to do:** build the example, run `scan` and `read` against a device on a test bench or a network
  you are responsible for, and fill in the device report. Compare with a tool you trust. Remove real
  addresses and names first.
- **Where:** nothing in the code. See [docs/reader.md](reader.md).
- **How to check:** the report says what was asked, what came back and what you expected.
- **Difficulty:** no code. Needs a device and some BACnet.

## 5. Read a device behind a router with the example

[Issue 5](https://github.com/Wobi848/bacnet.blood/issues/5)

- **Why:** `read` takes the device's IP address, so it does not reach a device behind a router ([the example page](reader.md)
  lists this). The library can do it: a `Device` from a search carries its network and
  address (`Device.station`).
- **What to do:** let `read` accept the router's address and the network and address of the device (or use
  the `Device` that a search found), so that requests go through the router. Settle the form of the options
  in the issue first.
- **Where:** `examples/reader/main.blood`, the `Read` command; `Client.identify_behind` and `Device.station` in
  the library.
- **How to check:** the unit tests cover answers from behind a router in memory, and `tests/routers.sh` has the
  router program of bacnet-stack ([testing](testing.md)) with a device behind it; say in the pull request what was
  and was not tried.
- **Difficulty:** medium. Needs both the BACnet network layer and Blood.
