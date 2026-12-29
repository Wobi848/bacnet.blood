# Test without a device: bacnet.Fake

Part of the [README](../README.md). `bacnet.Fake` is a network in memory with simulated devices, for the tests of **your**
program: no device, no network, no simulator, no socket and no capability (it uses nothing of `needs`; the dependency line of your
`package.blood` still grants `.Net` and `.Clock` as in [install](install.md), because the package `bacnet` declares them for `Wire.Udp`).
A package that depends on `bacnet` and tests with the fake only, compiled and run from a folder outside this repository, passes.

**It is test equipment. It is no BACnet device and no server:** nothing listens on a port, nothing outside the process can
reach it, and it does not follow the standard further than the requests a client of this library sends. A program that works
against the fake has met a polite imitation; the comparison of this library with real implementations is in
[testing](testing.md).

## How it is used

```rust
fn valve_is_open(mut client: bacnet.Client, device: bacnet.Device, valve: bacnet.ObjectId) -> bool needs { bacnet.Wire } fails { std.sys.IoError, bacnet.Error } {
    let values = client.read(device, valve, bacnet.PROPERTY_PRESENT_VALUE, .None)?
    values.len() == 1 && values[0] is .Real(percent) && percent > 0.0
}

test "the valve is open once something is written to it" {
    let fake = bacnet.Fake.new()
    defer bacnet.Fake.close(move fake)
    let plant = fake.add_device(1001, "AHU-01")?
    let valve = bacnet.ObjectId.new(1, 1)?
    fake.add_commandable(plant, valve, "Heating valve", bacnet.Value.Real(0.0))?
    provide { bacnet.Wire.Fake(fake) } {
        let client = bacnet.Client.new()
        assert !valve_is_open(mut client, plant, valve)?
        client.write(plant, valve, bacnet.PROPERTY_PRESENT_VALUE, .None, [bacnet.Value.Real(35.0)], .Some(8))?
        assert valve_is_open(mut client, plant, valve)?
    }
}
```

`Fake` is a handle the compiler wants closed (it is `linear`), so the line after `Fake.new()` is always
`defer Fake.close(move fake)`. A function that builds a fake for several tests takes the `fake` as a parameter (a borrow)
and returns the devices it added. `Wire.Fake(fake)` is a layer of `Wire`, provided as `Wire.Udp` is.

| Call | What it does |
|---|---|
| `Fake.add_device(instance, name)` | adds a device and gives the `Device` for the client's calls; the devices sit at 192.0.2.1, 192.0.2.2 and on, port 47808, in the order they are added |
| `Fake.add_object(device, object, name, present_value)` | an object with a name and a present value that a read gives back |
| `Fake.add_commandable(device, object, name, relinquish_default)` | an object with a priority array (`PROPERTY_PRIORITY_ARRAY`, `PROPERTY_RELINQUISH_DEFAULT`) |
| `Fake.set_property(device, object, property, values)` | any other property, with the values a read gives back |
| `Fake.refuse(device, object, property, class, code)` | the device answers a read or write of it with that error |
| `Fake.set_behaviour(device, behaviour)` | a device that misbehaves, see below |
| `Fake.written()` | every write that a device accepted, in order (`Written`: device, object, property, index, values, priority) |

A call that names a device that is not in the fake, an object that is there already (or, for `refuse`, one that is not
there), an instance that cannot be one (the wildcard 4194303 is none), a property the device works out itself (see below),
a `SmallApdu` outside 50 to 1476, or a value that cannot be written fails as `Error.OutOfRange` or `Error.Unwritable`; nothing
is changed. A fake holds at most 250 devices (192.0.2.1 to 192.0.2.250); the 251st is `Error.OutOfRange`.

## What the devices answer

- **Who-Is** (with a range of instances), answered with an I-Am that says the largest APDU the device takes and that it
  sends segments but takes none (segmented-transmit). The fake treats a datagram as the network does: one sent to the address of
  a device is heard by that device only, whatever BVLC function it carries; one sent to an IPv4 address that ends in 255 (the
  limited broadcast or the broadcast of a subnet) is heard by every device, and a confirmed request to it is answered by none.
  A program that searches the wrong address finds nothing. A Who-Is for a numbered network finds nothing: the devices are on
  no such network.
- **ReadProperty**, also of one element of an array, and **ReadPropertyMultiple**, with an error of its own for each
  property that cannot be read. A device answers the wildcard device (4194303) as itself. Its `Object_List` is itself and
  the objects in the order they were added; its name, identifier, `Max_APDU_Length_Accepted` and `Segmentation_Supported` come
  from what was given. An unknown object is `unknown-object`, an unknown property `unknown-property`. A read by index works
  for the properties that are arrays: the object list, the priority array and the state texts (`State_Text`, 110, set with
  `set_property`); 0 is the length, 1 to n the elements, beyond is `invalid-array-index`, and an index on another property is
  `property-is-not-an-array`. Other arrays of the standard (weekly schedule, event time stamps and the like) are plain
  properties here.
- **The client's APDU size and segments**: an answer is cut to the smaller of the APDU of the device and the one the client
  says it takes, and when it needs more segments than the client takes (or the client takes none) the device aborts it as a
  real one does.
- **TimeSynchronization and UTCTimeSynchronization** (unconfirmed, so unanswered): a device that has `PROPERTY_LOCAL_DATE` and `PROPERTY_LOCAL_TIME` (set them with `set_property`)
  takes the date and time as its clock, which `Client.read_local_time` reads back; a UTC time is turned into local time with the device's `PROPERTY_UTC_OFFSET` (minutes, positive west of Greenwich, 0 when
  there is none), and daylight saving time is not known. A device without a clock, a silent one, and a date and time that do not exist ignore it ([time](time.md)).
- **Another confirmed service** gets a Reject (unrecognized service), as a real device answers it; an unconfirmed one stays
  unanswered.
- **WriteProperty**: an object with a priority array holds the value at the priority written (16 when none is), the present
  value is the highest priority that holds one or the relinquish default, and a Null releases. Writing the present value of
  an input (analog, binary, multi-state) is `write-access-denied`; a value of another type than the one there is
  `invalid-data-type` (so is a value that could not be sent back, such as a date that does not exist); a priority outside 1 to 16
  is `value-out-of-range`. Another property that was added is replaced, and an object name is changed (a read gives the new one).
  What the device works out itself is `write-access-denied` and not among the writes: identifier, object list,
  `Max_APDU_Length_Accepted` and `Segmentation_Supported` of the device, the priority array, and the present value of an
  input. The test cannot set these with `set_property` either (`Error.OutOfRange`); the present value and priority array of a
  commandable object are set by writing. Writing to one element of an array is refused.

## What can go wrong on request

| `Behaviour` | The device |
|---|---|
| `Normal` | answers at once (the default) |
| `Silent` | is offline: it does nothing, so no write is carried out and `written()` stays empty, and it answers nothing, not even a search |
| `NoReadMultiple` | rejects ReadPropertyMultiple as an unrecognized service, so the client reads property by property |
| `Late(nanoseconds)` | answers that long after the request, by the fake's clock; the request is carried out at once. `Late(std.u64.MAX)` never answers: a write is done and its answer is lost (`WriteOutcome.Unconfirmed`) |
| `SmallApdu(octets)` | takes an APDU of that size (50 to 1476) at most: says so in its I-Am, rejects a longer request (buffer overflow), answers in segments of one when the client takes segments and aborts when it does not |

**Time is the fake's own.** `Wire.now()` starts at 0 and moves only while the client waits for an answer: a timeout of
three seconds costs no real time, and a test can say `assert Wire.now() == 3_000_000_000`.

- **WritePropertyMultiple**: the writes of the request are carried out in order, each as a WriteProperty is, and the first that the device
  refuses ends the request: the writes before it stay done and are in `written()` one by one, the ones after it are not carried out, and
  the Error PDU names that write (object, property, element) with the error. A request that every write of which is carried out gets a SimpleACK.
  `NoReadMultiple` does not touch it (it is another service). There is no behaviour for a device without it: a test that needs one provides a
  layer of `Wire` that rejects the service (`Wire.Canned` in `write_many_tests.blood` does).

## What is missing

Named, not hidden: the fake has **no COV, no alarms or events, no trend logs and no schedules** (so no writing of schedules or calendars either: that is tested with `Wire.ScheduleWriter` in `simulated/`, which a test of yours can copy) (a client that subscribes,
reads alarms or ReadRange gets no answer), no Who-Has, no routers and no BBMD (a registration or a network message gets no
answer), no ReadPropertyMultiple of `ALL`, `REQUIRED` and `OPTIONAL`, no objects without a present value, no segmented requests
(a device sends segments and takes none) and no writing of an array element. A confirmed service other than ReadProperty,
ReadPropertyMultiple, WriteProperty and WritePropertyMultiple is rejected as unrecognized, also one a real device would answer. A device never answers wrongly on purpose (no stray answers, no repeated or lost segments, no cut frames): that is what the
tests of this library do with devices of their own in `simulated/` and `memory/`, and what a layer of your own `Wire`
can do. Add what your test needs as a layer; see [testing](testing.md).

```rust
test "a silent device and a refused property are tried in a few lines" {
    let fake = bacnet.Fake.new()
    defer bacnet.Fake.close(move fake)
    let plant = fake.add_device(1001, "AHU-01")?
    let sensor = bacnet.ObjectId.new(0, 1)?
    fake.add_object(plant, sensor, "Supply air temp", bacnet.Value.Real(21.5))?
    fake.refuse(plant, sensor, bacnet.PROPERTY_PRESENT_VALUE, 2, 27)?
    provide { bacnet.Wire.Fake(fake) } {
        let client = bacnet.Client.new()
        assert client.read_name(plant, sensor)? == "Supply air temp"
        let refused = try { bacnet.Value.show_list(client.read(plant, sensor, bacnet.PROPERTY_PRESENT_VALUE, .None)?) } catch { std.sys.IoError { .. } => "network", error => error.show() }
        assert refused == "error class property, code read-access-denied"
        fake.set_behaviour(plant, .Silent)?
        let silent = try { client.read_name(plant, sensor)? } catch { std.sys.IoError { .. } => "network", error => error.show() }
        assert silent == "no answer"
    }
}
```

## How it is tested itself

`fake_tests.blood`, `fake_writes_tests.blood`, `fake_write_many_tests.blood` and `fake_faults_tests.blood` read it through the client; `fake_frames_tests.blood`
sends requests by hand (the network, the client's APDU size, services it does not know) and `fake_mutation_tests.blood` sends it
cut, flipped and random requests. Some frames are checked octet by octet against the standard, so the fake does not only agree with the client that was written beside it. It
is not compared with the reference devices: it imitates the two of them where the library has been compared with them
(`tests/simulators.sh` runs the real ones and stays as it is). The library's own tests use it for a silent device and for
writes; the other devices in `simulated/` and `memory/` stay because they do what a fake must not (stray, late, repeated
and cut answers, routers, BBMDs) or answer services that the fake has not.
