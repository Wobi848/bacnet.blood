# Security

bacnet.blood is a BACnet/IP client library. It reads from devices, and changes one
only when the caller calls a function that does ([the list](docs/features.md#what-changes-a-device)).
It is pre-alpha, and it has been tried only against simulators and bacnet-stack, not on real equipment.

## Reporting a problem

Please do not open a public issue for a security problem. Use GitHub's private vulnerability reporting:
*Security → Report a vulnerability* on the repository page. Say what you found and how to reproduce it; a
byte sequence that shows it is the best case. Remove real addresses and site details.

You will get an answer as soon as the maintainer can, which may take some days: this is a project of one
person. The fix is made before the problem is made public.

## What counts

- In a program that [is a device](docs/device.md): a write that is taken for an object the program did not make writable or outside its
  limits, or a flood of answers beyond the documented bounds.
- A frame from the network that makes the program **crash**, **hang**, or use **unbounded memory**.
  The library checks every length it reads from the network; a frame that gets past those checks is a
  security problem, not only a bug.
- Anything that **changes a device without the caller having asked for exactly that**: a write that goes to another
  device, object, property, value or priority than the one named, to a broadcast address or to the wildcard device, a
  write that is sent without a call to a function that writes, a value that is changed on its way to the wire,
  or a refused value that is sent. The one thing the library changes elsewhere is its own entry in a BBMD's foreign
  device table, when you ask it to register there; changing any other entry of a BBMD counts as a security problem.

Wrong output, for example a value shown wrongly, a property not understood, or a device that gets no answer,
is a bug: use a [bug report](https://github.com/Wobi848/bacnet.blood/issues/new?template=bug_report.md) or a
[device report](https://github.com/Wobi848/bacnet.blood/issues/new?template=device_report.yml).

## Good to know

- **BACnet/IP has no authentication.** Anyone on the network can send any frame, also a forged answer.
  The library cannot tell a real device from a program that pretends to be one. Keep the building network
  apart from other networks.
- **A write is a command to a plant.** The library cannot know what a valve does when it is written to; the caller
  chooses the priority and the value, and a write that goes unanswered may have been done (`WriteOutcome.Unconfirmed`).
  Try writing only on simulators or a test bench, never on a plant without the OK of the person responsible for it.
- **Never try it on a plant you are not responsible for**, not even a search. A search is a broadcast that
  every device on the network has to read.
- **[BACnet/SC](docs/sc.md) is not usable yet** and not secure in the sense of its name: without client
  certificates it only connects to a stand-in hub of a test on loopback. The TLS of Blood is unaudited.
- Blood itself is pre-alpha; a problem in the compiler or the standard library is a matter for the
  [Blood project](https://github.com/anomalyco/blood).

## Supported versions

Only the newest version is supported. A fix is made in the newest version and in no older one.
