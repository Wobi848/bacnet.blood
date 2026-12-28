# Drafts for first issues

Ideas for people who want to start. Each is something that is open in the code today (checked against the
sources when this was written, so look again before you start). None of them writes to a device. Open the
issue (or say in an existing one that you take it) before you begin, and read
[CONTRIBUTING.md](../CONTRIBUTING.md) for the rules.

Issues 1 to 3 need Blood and no BACnet. Issues 4 to 6 need some BACnet and little or no Blood. Issue 7 is
larger and needs both.

## 1. Name the reasons of Reject and Abort

- **Why:** `Error.show` says "the device rejected the request, reason 9". A person has to look the number up.
  The error codes already have names for a few values; the reasons have none.
- **What to do:** in `Error.show`, show the name of a reject reason and an abort reason from the standard
  (ASHRAE 135, clauses 18.8 and 18.9), as in "rejected the request (unrecognized-service)", and keep the
  number for a reason that has no name. `Error` itself stays as it is: the number stays in the value.
- **Where:** `error.blood`, `Error.show`; the names for error classes and codes in `error_text` are the model.
- **How to check:** a test in `error_tests.blood` (new file) for a few known reasons and for an unknown one.
  Look at what the README and `tests/` print and update the lines that change.
- **Difficulty:** easy. A lookup table and a test.

## 2. Name more error codes

- **Why:** `error_text` names five error codes (for example `unknown-property`) and shows every other as a
  number. A device that refuses a request with "code 9" says little.
- **What to do:** add the names of the codes a reader meets often (for example for a missing object,
  a value out of range, a device that is busy or does not support a service) from the standard's list of
  error codes (clause 18, `BACnetErrorCode`). Do not add all at once; a first set of ten is fine.
- **Where:** `error.blood`, `error_text`.
- **How to check:** a test for each new name, and one for a number that has no name.
- **Difficulty:** easy. The list is long; work from the standard and do not copy it from a GPL stack.

## 3. Output of the example as CSV

- **Why:** `bacnet_reader scan` and `read` print tab-separated lines. A spreadsheet wants CSV, with quotes
  where a name holds a comma or a quote. Whether the example should have it is a question for the issue.
- **What to do:** talk it over in the issue first. If it is wanted: an option such as `--format csv` that
  changes only how a row is written, with the escaping rules of RFC 4180; the default stays as it is.
- **Where:** `examples/reader/main.blood`, `write_row` (every output goes through it). Names from devices are
  already made printable with `bacnet.printable_text`; keep that.
- **How to check:** run the reader against a simulator or the in-memory network and compare; the escaping
  is a plain function that can be tested without a network.
- **Difficulty:** easy to medium. Blood only; it touches no library code.

## 4. Names for more properties

- **Why:** the library names seven property numbers for its callers (`PROPERTY_OBJECT_NAME`, `PROPERTY_PRESENT_VALUE`
  and so on). Everything else is asked for with a plain number, which is hard to read in code.
- **What to do:** add constants for the properties that most objects have: description, object type, status
  flags, out of service, units, and the like. The numbers are in the standard (clause 12 and annex C). Each
  constant gets a doc comment.
- **Where:** `message.blood`, next to `PROPERTY_PRESENT_VALUE`.
- **How to check:** a test in `message_tests.blood` that encodes a ReadProperty for each constant and
  compares the bytes with ones written out from the standard; this catches a wrong number.
- **Difficulty:** easy. The Blood is a line per constant; the numbers need care.

## 5. Check the object type names against the standard

- **Why:** `ObjectId.show` names the types 0 to 64 of ASHRAE 135-2020 and shows the others as `type-N`. A
  wrong name would show up in every list the reader prints, and nobody has checked the table against a
  second source.
- **What to do:** compare the table with your edition of the standard and with what your tools show.
  Report differences, or fix them with a test.
- **Where:** `object_id.blood`, `ObjectId.show`.
- **How to check:** a test that lists the number and the name for each type of the standard.
- **Difficulty:** easy if you know the standard; no Blood needed to find a mistake.

## 6. Try it on a test device

- **Why:** the library has not been tried on real equipment, and simulators are more polite than real
  controllers. A report of what a device answers is the most useful thing a stranger can give.
- **What to do:** build the example, run `scan` and `read` against a device on a test bench or a network
  you are responsible for, and fill in the device report. Compare with a tool you trust. Remove real
  addresses and names first.
- **Where:** nothing in the code. See the README, section "The example program".
- **How to check:** the report says what was asked, what came back and what you expected.
- **Difficulty:** no code. Needs a device and some BACnet.

## 7. Read a device behind a router with the example

- **Why:** `read` takes the device's IP address, so it does not reach a device behind a router (the README
  lists this under the example). The library can do it: a `Device` from a search carries its network and
  address (`Device.station`).
- **What to do:** let `read` accept the router's address and the network and address of the device (or use
  the `Device` that a search found), so that requests go through the router. Settle the form of the options
  in the issue first.
- **Where:** `examples/reader/main.blood`, the `Read` command; `Client.identify` and `Device.station` in the
  library.
- **How to check:** the unit tests cover answers from behind a router in memory. There is no independent
  router for a test against real software, so say in the pull request what was and was not tried.
- **Difficulty:** medium. Needs both the BACnet network layer and Blood.
