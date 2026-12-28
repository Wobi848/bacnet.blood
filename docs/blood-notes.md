# What Blood is like so far

Part of the [README](../README.md).

Facts from building this with Blood 0.0.25 (it moved to 0.0.26 without a change of code; not measured again) on Linux x86-64, about 9,200 lines including tests and the example (the library and the example are about 3,800 of them). Measured again with the 0.3.0 code on 28 December 2026; the first two figures changed because the code grew, not because Blood did.

- **Compile time**: building the example takes about 2.7 s (the standard library comes precompiled);
  `blood check` and `blood lint` are instant on a warm store; the 304 tests run in about 1.2 s.
- **Release binary**: 1.2 MB (1,210,776 bytes) (`blood build` optimizes by default).
- **Start-up**: about 1 ms for `--help` or a refused argument.
- **Compiler errors** are precise and nearly always name the fix. Ones I met: `catch` arms cannot name a
  type with a binder (`e: T =>`), every error type and enum variant needs its own arm; a layer's `let`
  needs its type written; `try` wraps exactly one failure type, so a call that fails with two needs a
  `catch`; a literal list needs an annotated binding (`untyped_literal`); a borrowed `catch` binding must
  be `.clone()`d before it is kept (`view_escapes`); there is no `type` alias for a function type.
  One refusal was not helpful: a layer taking a function pointer as constructor argument died with
  `[lower] unsupported construct: invalid_bir (rule 34)`; the in-memory network takes an enum instead.
- **Missing or awkward in the library**: `SO_REUSEADDR` can only be set through `std.os.Libc.setsockopt`,
  which forces `ffi: Ffi {}` on the package and on everyone who adds it. That was the way the first
  version listened for broadcasts; it also shared the port with other programs. Binding the second
  socket to the broadcast addresses needs neither (see below); `std.os.Fd` is linear, so a list of sockets cannot be
  closed in a `for` loop (two named sockets are used); no UDP receive with a timeout (a poller is opened, registered and
  waited on for every datagram); no `to_str` on integers (interpolation does it); `Vec` has no
  non-failing `remove`; I found no way to let `std.sim.SimNet` answer a request from a scripted
  device in a single thread, so the tests use a layer of their own; `--help` prints
  `Usage: command <COMMAND>` instead of the program's name.
- **Library packages**: a repository can be a workspace and its root package at once
  (`workspace.blood` with `members: [".", "examples/reader"]`); `caps` in `package.blood` bound what the
  package may provide, and a dependent names them again in `Dep { caps }`. Fields can be
  marked `pub` or `priv` one by one, so `Client` keeps its invoke counter to itself. A struct with a
  counter must not be `@derive(Copy)`: list it under `"affine"` in `blood-lint.json`. A layer's `let`
  needs a type, and a call argument inside a layer must be a parameter or an earlier `let`, so
  `limited_address(broadcasts)` has to be bound to a name first. A test that reads a file needs
  `test_caps: [.Fs]`. There is no constant for 255.255.255.255; `std.sys.Ipv4Addr { addr: 0xffff_ffff }`
  does it.
- **Sockets**: on Linux a socket bound to 255.255.255.255 or to a subnet's broadcast address hears only
  broadcasts sent to that address and shares nothing with a socket bound to a unicast address on
  the same port, so no `SO_REUSEADDR` is needed. A socket bound to 0.0.0.0 would clash with
  both. One limit: a broadcast to 255.255.255.255 is heard whichever interface it arrived on (there is no
  `SO_BINDTODEVICE` in `std`), so a search on a host with several networks can still hear a limited
  broadcast of another network; use the subnet's broadcast address to be sure. A port in use shows as
  `IoKind.Other { code: std.os.EADDRINUSE }`.
- **What worked well**: `@derive(cli.Command)` on an enum gives sub-commands, defaults and help from a few
  lines; services and layers (`Wire`) made the client testable without a mocking library; random
  tests with `std.Tape` run 8 cases of each test, and the tests that change valid frames run 2,000 seeds with `std.rand.seeded` in a few seconds; bounds checks turn a missed length check into a trap
  at once, so the hostile-length tests mean something.
