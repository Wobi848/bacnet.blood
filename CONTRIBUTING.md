# Contributing to bacnet.blood

Thank you for helping. bacnet.blood is a BACnet/IP client library written in
[Blood](https://github.com/anomalyco/blood) 0.0.26. Both Blood and this library are pre-alpha, and the
library has been tried only against simulators and bacnet-stack, not on real equipment. Building automation
equipment runs buildings, so care comes before speed: the library writes only when the caller
asks for exactly that, and every change to what it writes is made on purpose and well tested.

You do not need to know both BACnet and Blood. People who know BACnet and not Blood are welcome, and so are
Blood programmers who have never met BACnet. [docs/first-issues.md](docs/first-issues.md) has ideas for a start.

## Help without writing code

- **Try it on a test setup** and tell us what a device answers: the
  [device report](https://github.com/Wobi848/bacnet.blood/issues/new?template=device_report.yml) template
  asks for what you need to say. Bad news is as useful as good news: a device that answers in a way the
  library does not understand is exactly what we need to know.
- Report a bug, a missing property or object type, or a text that is hard to understand.
- Read the README as someone who has not seen the project, and say where it lost you.

**Never try it on a plant you are not responsible for**, not even a search. A Who-Is is a broadcast that
every device on the network has to read. Use simulators, a test bench, or a network of your own.

Remove real IP addresses, device and object names, captures and other site details from everything you
post. Use `192.168.10.x` and names like `AHU-01`.

## Build and test

You need only Blood 0.0.26 (other versions are not tried). Download the archive for your system from
[release v0.0.26](https://github.com/anomalyco/blood/releases/tag/v0.0.26), compare it with `SHA256SUMS.txt` from
the same page, unpack it into a folder of its own and put that folder on your `PATH`. Only Linux x86-64 was tried.


```sh
blood check && blood lint && blood test && tests/structure.sh
```

The unit tests run in a few seconds and use no network: they work on byte sequences and on an in-memory
network. The tests against simulators and bacnet-stack run `tests/simulators.sh` in network namespaces;
what they need and how to run them is in [docs/testing.md](docs/testing.md). CI runs the commands above
for every pull request.

## Working with AI tools

AI help is welcome; much of this library was written with it. Whoever opens the pull request has read and
understood the change, has run the checks, and answers for it. [AGENTS.md](AGENTS.md) holds the rules that
coding agents are given.

## Rules for a change

- **A new way to change a device is best talked over in an issue first.** Only `Client.write` and `Client.release` change a value in a
  device; the only entries the library makes elsewhere are a subscription that runs out (`Client.subscribe_cov`) and its
  own registration at a BBMD as a foreign device. For any other way (WritePropertyMultiple, a BBMD's tables, a
  router) an issue before the code saves you work. Nothing may ever write without the caller asking for exactly that,
  and tests write only to simulators, never to a real device.
- **No `ffi`.** The package needs only the capabilities `Net` and `Clock`, and no `SO_REUSEADDR`.
- **Every new BACnet service gets a file and a test file of its own**, like `multiple.blood` and
  `multiple_tests.blood`, and a line in the layer lists of `tests/structure.sh`.
- **Write the test first and see it fail.** A fix comes with a test that fails without it. Tests check
  behaviour, not implementation details. Input from the network is checked in the parser, so a broken frame
  must never crash the program; cut-off and hostile input belongs in the tests.
- **A file has at most 400 lines.** A longer file is split by what it is responsible for; `tests/structure.sh`
  fails when one is longer. Dependencies go one way (values, messages, network, client, services) and every
  item says `pub` or `priv`: [docs/layout.md](docs/layout.md) has the files and the rules.
- **Public names are deliberate.** `pub` only for what a user needs, a doc comment on every public item,
  names as in `blood guide naming`. Errors are values (`bacnet.Error`), not ready-made texts. Do not rename
  or remove a public name: add the new one, keep the old, mark it deprecated.
- **Written from the standard.** The reference is ASHRAE 135. **Never copy from GPL stacks** such as
  bacnet-stack, and do not translate their code: run them as programs to compare answers, and write the code
  from the standard. If you have read the source of such a stack, say so in the pull request.
- **No captures and no addresses of real sites** in code, tests, issues or commits. Byte sequences for tests
  come from the standard or from a simulator.
- **README and changelog.** The README says what the library can and cannot do; keep it true. Put user-facing
  changes in `CHANGELOG.md` under *Unreleased*. A test checks that the code examples in the README are the
  ones the tests run, word for word.
- Everything is in English: code, comments, docs, commits, issues. Commit messages say what changes.

## Something bigger

For a new service, a change of a public name, or anything that touches the layers (values, messages, client), we
recommend an issue first: say what you want to change and why, before you write much. It is no condition, it saves you
work that cannot be merged. Anything smaller needs no issue, just send the pull request.

## Pull requests

One topic per pull request, with small commits. Fill in the template. The maintainer merges once CI is green
and the review is done. Releases and tags are made by the maintainer only.

## Licence

bacnet.blood is under the MIT licence (`LICENSE`). By sending a contribution you agree that it is
published under it, and you say that you wrote it or may pass it on under that licence.
