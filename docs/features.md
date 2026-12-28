# What the library can do

Part of the [README](../README.md); what it cannot do is there.

- Search for devices (Who-Is, I-Am), on this network, behind routers, and forwarded by a BBMD; only a range of
  device instances, or one remote network; and from another subnet as a foreign device registered with a BBMD
  (annex J), with a renewal you call yourself. Read a BBMD's two tables for diagnosis.
- Ask which routers there are and which networks each reaches (Who-Is-Router-To-Network, I-Am-Router-To-Network;
  a refusal of a router, Reject-Message-To-Network, is a result), and which device has an object, by its identifier or its
  name (Who-Has, I-Have), with the range and the network of a `Query`.
- Read from many devices at the same time over the one socket (no threads): one request open per device, at most eight
  devices at once (you can change that), and a silent device holds up only itself. Naming the devices of a search
  uses it: twenty silent devices no longer cost a minute.
- Read one property of one object (ReadProperty), many properties of many objects in one request
  (ReadPropertyMultiple, with an error of its own for each property), the list of a device's objects, and
  their names and present values; devices behind a router are asked through the router.
- Take the whole answer when a device sends it in segments (SegmentACK, window, repeated and missing
  segments, at most 65,536 octets), and read an object list index by index from a device that cannot
  segment it.
- Read every application type: null, boolean, unsigned, signed, real, double, character strings
  (UTF-8, ISO 8859-1, UCS-2, UCS-4), enumerated, object identifiers, octet strings, bit strings, dates
  and times, and values with context tags as a tree (a priority array, a structure), up to 16 levels deep.
- Retries with a timeout and a count you choose; one invoke ID counter per `Client`, so late or stray
  answers are not taken for the answer to the next request.
- Encode and decode messages with no socket at all (`who_is`, `read_property`, `parse`), and run the
  client over any network you provide, such as one in memory.
- Report failures as values you can match on (`Error`), never as texts.
