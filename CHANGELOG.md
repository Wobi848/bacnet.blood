# Changelog

## Unreleased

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
