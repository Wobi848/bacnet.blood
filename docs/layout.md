# Layout

Part of the [README](../README.md); the rules that keep it this way are in [CLAUDE.md](../CLAUDE.md) and are checked
by `tests/structure.sh`. The folder is flat: one file for each job, as in Blood's own `redis` and `pg`.
Dependencies go one way: values -> messages -> network -> client -> services.

| Layer | File | What it holds |
|---|---|---|
| values | `tag.blood` | BACnet's tagged encoding (private) and `BadMessage` |
| | `object_id.blood` | `ObjectId` and its text |
| | `value.blood` | `Value` and its text |
| | `error.blood` | `Error` |
| messages (no `Wire`, no `Client`) | `message.blood` | frames, network header, Who-Is, I-Am, ReadProperty, SegmentACK and the answers (`parse`) |
| | `network_message.blood` | the messages of the network layer: the question for routers and the answers |
| | `multiple.blood` | ReadPropertyMultiple: the request, its answer, how a request is split |
| | `query.blood` | `Query`, `InstanceRange`, `RemoteNetwork`: what a search asks |
| | `bvlc.blood` | the BACnet/IP functions of a BBMD and a foreign device, as bytes |
| | `segment.blood` | putting the segments of an answer together |
| | `device.blood` | `Device`, `Problem` |
| network | `wire.blood` | the `Wire` service and its UDP layer `Wire.Udp`; the receive loop |
| client | `client.blood` | `Client`, `Options`, `Client.new`, `identify`, `read`, `read_name` |
| | `request.blood` | one open request: sent again, answers matched, segments put together |
| services | `search.blood` | `search`, `search_for` |
| | `read_many.blood` | `Client.read_many` with its fallbacks |
| | `names.blood` | `Client.name_devices` |
| | `several.blood` | reading from several devices at once |
| | `entries.blood` | the object list and a line for each object |
| | `foreign.blood` | `Registration`, `search_through`, the BBMD tables |
| | `router.blood` | `search_routers` |
| | `who_has.blood` | Who-Has and I-Have: `find_object` |

`examples/reader` is the command line. Tests sit beside the file they test as `*_tests.blood`; the in-memory
networks and their devices are in `memory/` and `simulated/`, the tests of the client's faults in `client/`.
`readme_tests.blood` holds the code of the README and of the other pages, `mutation_tests.blood` the changed frames,
`tests/` the shell scripts.

The protocol files know no sockets and no output. The client knows only the `Wire` service.
