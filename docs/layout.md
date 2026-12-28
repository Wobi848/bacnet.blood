# Layout

Part of the [README](../README.md); the rules that keep it this way are in [CLAUDE.md](../CLAUDE.md).

| File | What it holds |
|---|---|
| `tag.blood` | BACnet's tagged encoding (private) |
| `value.blood` | `ObjectId`, `Value`, and their text |
| `message.blood` | frames, network header, Who-Is, I-Am, ReadProperty, SegmentACK and the answers |
| `multiple.blood` | ReadPropertyMultiple: the request and its answer |
| `segment.blood` | putting the segments of an answer together |
| `error.blood` | `Error` |
| `wire.blood` | the `Wire` service and its UDP layer `Wire.Udp` |
| `query.blood` | `Query`, `InstanceRange`, `RemoteNetwork`: what a search asks |
| `bvlc.blood` | the BACnet/IP functions of a BBMD and a foreign device, as bytes |
| `foreign.blood` | `Registration`, `search_through`, the BBMD tables |
| `client.blood` | `Client`, `Options`, `search`, reading one property and many |
| `entries.blood` | the object list and a line for each object |
| `router.blood` | routers: Who-Is-Router-To-Network and its answers |
| `who_has.blood` | Who-Has and I-Have |
| `several.blood` | reading from several devices at once |
| `examples/reader` | the command line |
| `*_tests.blood`, `tests/` | tests; `memory/wire_tests.blood`, `simulated/device_tests.blood` and `simulated/multiple_tests.blood` are the in-memory network and its devices, `memory/bbmd_tests.blood` a BBMD in memory, `memory_crowd_tests.blood` many devices that answer in their own time (or not) and a record of what the client did, `memory_heard_tests.blood` a fixed list of answers; `readme_tests.blood` holds the README's code |

The protocol files know no sockets and no output. The client knows only the `Wire` service.
