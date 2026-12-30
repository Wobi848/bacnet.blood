# Testing

How to run the tests on a machine that is not the maintainer's. Part of the [README](../README.md).

## What needs nothing else

```sh
blood check && blood lint && blood test
tests/structure.sh
```

`blood check`, `blood lint` and `blood test` need Blood 0.0.28 and nothing more: no network, no other
program. About 600 tests run in a couple of seconds. They work on byte sequences written out from
ASHRAE 135, on frames that are cut, hostile or changed (`mutation_tests.blood`; requests to a device in `served_mutation_tests.blood`), and on a network
in memory. `tests/structure.sh` needs only a shell and `blood map`: it checks the rules in [layout.md](layout.md) that the
compiler does not (no file over 400 lines, no file that uses a name of a higher layer, `pub` or `priv` on every item and field), and that the versions agree (`package.blood`, the install lines, the examples, the changelog, and the Blood version of CI and of `workspace.blood`). CI runs these four commands.

The unit tests cover tags, values, frames (byte sequences written out from ASHRAE 135), cut-off frames,
hostile lengths and random frames, valid frames that are cut, repeated, flipped or set to telling octets
(with a fixed seed, fed to every parser and to a running client), the client's search and read over an
in-memory network, the frames of BACnet/IPv6 written out from annex U, changed and random (`bvlc6_tests.blood`,
`bvlc6_mutation_tests.blood`), the layer `Wire.Udp6` over loopback and its virtual addresses (`wire6_tests.blood`,
`wire6_node_tests.blood`, `vmac_table_tests.blood`), the BVLC-SC messages of `bacnet_sc` written out from
[its plan](sc-plan.md#frames), changed and random (`sc/frame_tests.blood`, `sc/frame_mutation_tests.blood`), its connections against hubs in memory
that misbehave (`sc/connection_tests.blood`, `sc/connection_receive_tests.blood`, `sc/connector_tests.blood`,
`sc/faulty_hub_tests.blood`), and the code blocks of the README and of the other pages in this folder, which a test
(`readme_tests.blood`) compares with the code there word for word.

`sc/` is a workspace of its own: `blood check`, `blood lint` and `blood test` there, as CI and `tests/sc.sh` do. Its
tests use no key: the TLS handshake and the check of the hub's certificate run in `tests/sc.sh`, with keys made for the run.

The tests of `Wire.Udp6` use fixed ports on loopback, so two runs of `blood test` at the same time on one machine can
disturb each other (`IoError` in `wire6_tests.blood`). Give each run a network of its own then:

```sh
unshare -Urn sh -c 'ip link set lo up && exec blood test'
```

## A network in memory, for your own tests

`bacnet.Fake` is a network in memory with simulated devices, made for the tests of your own program: no device, no
socket, no capability, and time of its own, so a timeout costs nothing. It is test equipment, no BACnet device and no
server ([fake.md](fake.md) says what it answers and what is missing). A function of yours and its test:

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

The tests of this repository use it where it is enough (a silent device, writes with a priority array, subscriptions: `fake_tests.blood`,
`fake_writes_tests.blood`, `fake_write_many_tests.blood`, `fake_faults_tests.blood`, `fake_frames_tests.blood`, `fake_cov_tests.blood` and `write_property_tests.blood`). What it does not do on purpose
(late, repeated, stray and cut answers, lost segments, routers, BBMDs) and what it does not have (alarms, trend logs,
schedules, files) is done by the devices of `memory/` and `simulated/`: layers of `Wire` of the tests, `Wire.Memory(scenario)`
and the like, with lost, late, repeated and foreign answers and a virtual clock. You can write such a layer yourself
and `provide` it in a test. Encoding and decoding need no `Wire` at all. `who_is(.Broadcast)` and `read_property(...)` give the bytes, `parse(frame)` reads what came back. The rest of the raw
frames (ReadPropertyMultiple, the BBMD functions, the network layer) is private on purpose: the client builds them for you.

The comparison with the reference devices below stays as it is: the fake is not a reference, and `tests/simulators.sh`
does not use it.

## Against real implementations

```sh
tests/simulators.sh
```

builds the examples `bacnet_reader`, `mstp_check`, `bacnet_device` and `sc_check`, then runs twenty-one parts side by side, each in a network namespace of its own
(`unshare -Urn`, so nothing reaches a real network): `tests/devices.sh`, `tests/subnets.sh`, `tests/routers.sh`, `tests/writes.sh`, `tests/logs.sh`, `tests/cov.sh`, `tests/alarms.sh`, `tests/schedules.sh`, `tests/clock.sh`, `tests/files.sh`, `tests/managing.sh`, `tests/backup.sh`, `tests/serving.sh`, `tests/serving_segments.sh`, `tests/serving_alarms.sh`, `tests/serving_schedules.sh`, `tests/serving_logs.sh`, `tests/report.sh` (`bacnet_reader report`, with every datagram it sends checked), `tests/mstp.sh`, `tests/ipv6.sh` and `tests/sc.sh` ([BACnet/SC](sc.md) through a stand-in hub on loopback; needs
`openssl` for the certificates of the run). `tests/serving.sh` turns it round: the
device of `examples/device` is found, read, written and followed by bacnetio (which has no COV on its command line), by
`bacnet_reader` (also WritePropertyMultiple and SubscribeCOVProperty) and by the client programs of bacnet-stack. It takes
about two minutes (one silencing is left to run out). It first lists everything this machine lacks, then stops.

`tests/serving_segments.sh` starts the same device with `--max-apdu 50`; bacnetio and `bacnet_reader` read it through a relay
(socat) that writes down every datagram, and the script checks that the answers came in segments, each was
acknowledged and no Abort passed.

`tests/serving_alarms.sh` starts the same device with `--notify`: `bacnet_reader events` receives its event notifications,
confirmed and unconfirmed, bacnetio lists the same alarms as `bacnet_reader alarms`, and both `bacnet_reader` and
`bacackalarm` of bacnet-stack acknowledge them.

`tests/serving_logs.sh` starts the same device with `--clock` and `--trend`: `bacnet_reader trend` reads both logs,
bacnetio exports the same records of the change log, the reader stops and empties it, and where built `bacrr` and
`bacrp` of bacnet-stack read a log.

`tests/serving_schedules.sh` starts the same device with `--clock`, shortly before its schedule runs the fan:
`bacnet_reader` and bacnetio's web server read the schedule and the calendar and write them, a holiday stops the fan,
and `bacrp` and `bacrpm` of bacnet-stack read both.

What it needs:

| Needs | What for | How to get it |
|---|---|---|
| `unshare`, `nsenter`, `ip`, `ss` (util-linux, iproute2), `socat`, `stty` (coreutils), `awk`, `od`, `timeout`, `curl` | the namespaces, the networks in them, real broadcasts, the checks | your package manager; `unshare -Urn true` has to work, so unprivileged user and network namespaces have to be allowed |
| the simulators of [bacnetio](https://github.com/Wobi848/bacnetio): `examples/simulated_plant`, `examples/simulated_controller`, `examples/simulated_mstp` and `bacnetio`, built | two simulated devices, and the reference that `scan` and `read` are compared with | clone the repository and build them with Rust (`cargo build --bin bacnetio --example simulated_plant --example simulated_controller --example simulated_mstp`); the folder to give is its `target/debug` |
| [bacnet-stack](https://github.com/bacnet-stack/bacnet-stack) 1.8.0, its server `bacserv` built | a third device (and, in `tests/subnets.sh`, a BBMD) written by someone else | check out the tag `bacnet-stack-1.8.0` and build the server there (`make -C apps server`); the folder to give is the repository folder, which then holds `bin/bacserv` |
| optional: the client programs `bin/bacwi`, `bin/bacwh`, `bin/bacrp`, `bin/bacrpm`, `bin/bacwp`, `bin/bacscov` of the same bacnet-stack | the second half of `tests/serving.sh` and the last part of `tests/serving_schedules.sh`; without them it says that it is skipped | `make -C apps whois readprop readpropm scov` in its folder or a copy of it (without `-j`); 1.8.0 has no such rule for `whohas` (`bacwh`) and `writeprop` (`bacwp`), add one for each like that of `whois` |
| optional: the client programs `bin/bacrr` and `bin/bacrp` of the same bacnet-stack | the last part of `tests/serving_logs.sh`; without them it says that it is skipped | `make server`, then `make -C apps readrange readprop`, in its folder or a copy of it |
| optional: the client programs `bin/bacge` and `bin/bacackalarm` of the same bacnet-stack | the last part of `tests/serving_alarms.sh`; without them it says that it is skipped | `make getevent ack-alarm` in the bacnet-stack folder (or a copy of it) |
| optional: the MS/TP programs `bin/mstpcap` and `bin/router-mstp` of the same bacnet-stack | the last part of `tests/mstp.sh`; without them it says that it is skipped | `make mstpcap` and `make router-mstp` in the bacnet-stack folder (or a copy of it) |
| optional: the server of the same bacnet-stack built for BACnet/IPv6 | `tests/ipv6.sh` ([IPv6](ipv6.md)); without it that part says that it is skipped | in a **copy** of its folder: `make clean`, then `make BACDL=bip6 server` |
| optional: the router program of the same bacnet-stack, and `nft` (nftables) | `tests/routers.sh`, a router written by someone else; without them that part says that it is skipped | see [The router program](#the-router-program) |

bacnet-stack is under the GPL. This repository only **runs** it as a program, and its sources are not read or
copied (see [CONTRIBUTING.md](../CONTRIBUTING.md)). The commands above are what the maintainer's build logs
show for bacnet-stack and what bacnetio's manifest names for the simulators; they were not run again on a clean
machine for this page, so if one fails, the `README` of that project is right and this page is not.

The folders are set by environment variables. The defaults are the maintainer's own folders, which exist on
no other machine:

| Variable | Default | Meaning |
|---|---|---|
| `BACNET_SIMULATORS` | `~/.cache/bacnet-blood-simulators/debug` | the folder that holds `bacnetio` and `examples/simulated_plant` and `examples/simulated_controller` |
| `BACNET_STACK` | `~/.cache/bacnet-stack` | the folder of bacnet-stack, which holds `bin/bacserv` |
| `BACNET_STACK6` | `~/.cache/bacnet-stack-bip6` | the copy of bacnet-stack built for BACnet/IPv6 (optional) |
| `BACNET_ROUTER` | `~/.cache/bacnet-stack-router/bin/router` | the router program of bacnet-stack (optional) |
| `BACNET_MSTP_CHECK` | `mstp_check` in the repository | the built example of `tests/mstp.sh` |
| `BACNET_READER` | `bacnet_reader` in the repository | the built example (`tests/simulators.sh` builds it and sets this itself) |

The defaults are set once, in `tests/lib.sh`. Each part can also be run alone once `bacnet_reader` is built
(`tests/devices.sh`, `tests/subnets.sh`, `tests/routers.sh`, `tests/writes.sh`, `tests/logs.sh`, `tests/cov.sh`, `tests/alarms.sh`, `tests/schedules.sh`, `tests/clock.sh`, `tests/files.sh`, `tests/managing.sh`, `tests/backup.sh`; `tests/mstp.sh` once `mstp_check` and `bacnet_reader` are built, `tests/ipv6.sh` once `bacnet_reader` is built).

### The router program

It is not part of the server build and needs libconfig (on Debian `libconfig-dev`). In a copy of the bacnet-stack
folder, so that the built server is left alone:

```sh
make clean
make OPTIMIZATION=-O0 router    # gives bin/router
```

**Build it without optimisation.** With the Makefile's default (`-Os`, seen with 1.8.0) the router starts and binds its
sockets but does not work: its threads for the ports are busy all the time, what arrives stays unread in the socket, and
nothing is announced or answered. Built with `-O0` or `-O1` it answers. Its sources were not read, so why is not known.
The router also leaves System V message queues behind when it is stopped; `tests/routers.sh` runs it in an IPC namespace
of its own.

## What the parts check

`tests/ipv6.sh` runs `bacnet_reader` over BACnet/IPv6 against the server of bacnet-stack: it searches the group of the
site, reads by the global and the link-local address and compares the objects with what is read from the same server over
IPv4, writes and releases, takes a notification and asks to register as a foreign device (refused); an address without a
device must end ([IPv6](ipv6.md)).

`tests/routers.sh` puts the router program of bacnet-stack 1.8.0 between `bacnet_reader` (network 1) and the server of
bacnet-stack (device 3005, network 2), with no IP route between the two. It checks that `routers` lists the router with
network 2, asked at its address and by broadcast, for every network and for network 2, and none for network 7; that
`scan --network 2` finds the device behind it, with the router's address and network 2, and its name (which the reader
reads with a ReadProperty through the router), and `scan --network 7` nothing; and that `find` by name (Who-Has) is
answered through it. The router binds only its unicast addresses, so nftables in its namespace rewrites the destination
of broadcasts to them (without NAT), otherwise it hears none. **Not checked against it:** a `read` through the router
(the reader's `read` takes the device's own IP address), writing, segments, a second router, Reject-Message-To-Network.
The router announces both networks on network 1 when it starts, so the script waits for that before it asks.


`tests/devices.sh` starts `simulated_plant` (device 1001 AHU-01) and
`simulated_controller` (device 21) and the server of
bacnet-stack 1.8.0 (C, device 3001, run as a program) and compares what `scan` and `read` show with what `bacnetio read --csv` shows. The checks of the
three devices run side by side. `read` is also run with `--batch 1`, `--batch 500` and `--one-by-one`, which
must list the same objects, and its requests are counted. It also checks a real broadcast I-Am sent with `socat` (which the
script needs), that a second program on the same port fails in plain words, that a device on another
network is not listed, and that `read` works while another program holds the broadcast address. How the
values are compared is written at the top of that script. It stops before anything runs when a simulator is missing.

`tests/writes.sh` writes, and only to the two simulated devices in its own namespace: the plant of bacnetio and the server of
bacnet-stack 1.8.0. On the analog output 1 of each (it has a priority array in both) it checks that `write` without `--yes`
writes nothing, that a write at priority 8 is accepted and that `bacnetio read` (the independent reader) shows it, that a write at
priority 12 stays hidden behind it, and that releasing 8 and then 12 brings the old value back; on the plant's analog value 1 the
same, and on the binary output 1 (an enumeration) and a multi-state object (an unsigned number) of both. A write to the present value of an analog input must come back with the device's own error (write-access-denied), and a
value that does not fit, a priority of 17, a release without a priority and the wildcard device must write nothing. The
analog value of bacnet-stack has no priority array, so it is not used for the release. `bacnet_reader write-many` writes the analog output 1 and
the binary output 1 of each in one request (WritePropertyMultiple) and bacnetio reads both; with an analog input as the second of three writes
the first is done, the second comes back with the device's own error and the third is not done, which bacnetio's reads confirm; a release of both in one request brings the old values back.

`tests/files.sh` reads the File object of both (`bacnet_reader file`): the record file of bacnetio's plant, and the
stream file of 20,000 random octets that the server of bacnet-stack keeps in `files/backup_1.bin`; octet by octet as
bacnetio's web server exports them, and that no local file is overwritten unasked. It then writes to both with
`bacnet_reader write-file`, has bacnetio read the result and puts the files back ([files](files.md)).

`tests/logs.sh` reads trend logs: the Trend Log and the Trend Log Multiple of bacnetio's plant (a day of quarter hours) and
the Trend Log of the server of bacnet-stack, whose buffer of 1000 records is full. `bacnet_reader trend` must list the same
times and values as the trend export of bacnetio's web server (asked with `curl` inside the namespace), record by record,
and `--last 3` the newest three. The same script lists the Event Log of bacnetio's plant (`event-log,1`, four records): bacnetio's web server cannot export its
records, so what it witnesses is the Record_Count and the Total_Record_Count (4), and the records are compared with what the plant is built to hold, in words; `--last 2` gives the newest two. **The server of bacnet-stack has no Event Log**: the
object is refused in the device's words. Segmented answers, thousands of records, spoiled notifications, a lying count and changed frames are tested in memory only (`event_log_tests.blood`, `event_log_record_tests.blood`, `log_mutation_tests.blood`, `simulated/logs_tests.blood`).

`tests/managing.sh` silences and restarts the two reference devices with `bacnet_reader`: whether a device is silent shows at a new
subscription, which it takes and reports nothing to, while `bacnetio read` still gets its objects. A silencing of one minute is left to run
out. What each device takes and refuses is in [managing](managing.md#tests).

`tests/backup.sh` backs up the server of bacnet-stack with `bacnet_reader`, makes an object, and restores: `bacnetio read` shows the
objects as before. What both devices take is in [backup and restore](backup.md#tests).

`tests/clock.sh` sets the clock of the two reference devices with `bacnet_reader clock` (only theirs, in the namespace) and reads it back with bacnetio's web server: the reader's clock agrees with bacnetio's;
without `--yes` nothing changes; `--set` leaves the time that was sent, `--set-utc` the time that the device's own `UTC_Offset` and daylight saving status give (the server of bacnet-stack has an offset of -60, the plant 0, so a mix-up of the two services shows); a date that does not exist and both options together are refused. **Neither device ignores the
request or lacks the service**, so a device that does is tested in memory only (`time_sync_tests.blood`, `fake_mutation_tests.blood`), and the octets are worked out from clause 16.7 and 16.8 in `time_request_tests.blood`.

`tests/cov.sh` subscribes to the analog output 1 of both reference devices with `bacnet_reader watch`, confirmed and
unconfirmed, and writes from a second address of its side. Changes must be listed, also after the first lifetime of 4
seconds has passed (the renewal); a first notification must come once (bacnet-stack sends an unacknowledged one again);
after `--seconds` or SIGTERM nothing may arrive at the watcher's address for a change, while after a killed watch something
does. With `--property` the plant must keep an increment and renew and cancel the subscription, and bacnet-stack, which
lacks SubscribeCOVProperty, must be reported as rejecting it. Notifications from strangers, routers and the other faults are
covered by the unit tests (`cov_tests.blood`, `cov_property_tests.blood`).

`tests/alarms.sh` lists alarms with `bacnet_reader alarms` and compares them with what bacnetio's web server lists for the
same device (its alarm list, object by object with state and acknowledgement). Bacnetio's plant refuses GetEventInformation
(error class device, code operational-problem) and answers GetAlarmSummary with an empty list, so the reader falls back and
lists nothing, as bacnetio does; the plant has no alarm. The server of bacnet-stack gets an alarm made by writing to
analog input 1 (a high limit, the notification class, the enabled transitions, out of service, a present value above
the limit; `bacnet_reader write` writes a bit string typed as 0 and 1): the reader and bacnetio must list it the same,
a dry `acknowledge` must send nothing, `acknowledge --yes` must be accepted (the device checks the state and the time stamp
against its own) and be seen as acknowledged by both, and the return to normal must be listed as a transition of its own and be
acknowledged. An alarm that came and went (normal again, to-off-normal still open) is not acknowledged without `--state`, the
dry run says why, and is accepted with `--state high-limit`. The plant's list is said to come from GetAlarmSummary. The comparison is shown to notice a changed state, a changed acknowledgement and a missing alarm.
**Not checked against any reference device: the receiving of event notifications.** bacnet-stack sends them only to the
recipients of a notification class, a list of structures that the library does not write, and bacnetio's plant sends none.
`bacnet_reader events` is run against frames that `socat` sends from a made-up address over a real socket (built by hand from the
standard): the confirmed one is answered with a SimpleACK, the unconfirmed one is not, and those from another port or for
another process are neither shown nor answered. Event types other than out of range, stranger frames, routers and paging that
never ends are covered by the unit tests (`event_notification_tests.blood`, `alarms_tests.blood`, `events_tests.blood`,
`alarm_mutation_tests.blood`).

`tests/schedules.sh` reads schedules and a calendar with `bacnet_reader schedule` and compares them with what bacnetio's web server
reads from the same device: bacnetio's plant has a Schedule with a week from Monday to Friday and the server of bacnet-stack a
Schedule with an empty week and a Calendar without dates. The week day by day and the number of exceptions must be the
same, and the value that the reader works out for the device's own clock must be the Present_Value that the device reports.
Hand-written cases with `--at` (the second of a change, Friday night into Saturday, the default, a time that does not exist) must
come out as written, bacnetio's web server writes a new Saturday to its plant (a simulator, in the namespace) and the reader must show it and
follow it, and a calendar that the plant does not have, and an object that is no schedule, must be refused in words.
The same script then writes with `bacnet_reader` (`schedule-day`, `schedule-exception`, `calendar-dates`) to both devices: without `--yes` nothing changes,
and a Monday and an exception are accepted by both and read back by bacnetio. **What the devices refuse:** the server of bacnet-stack does
not let the dates of its Calendar be written (`write-access-denied`) and the plant has no Calendar. **Not checked against any reference
device: writing the dates of a calendar, an exception by calendar, range or week and day, a week or exceptions in pieces, the effective
period, the default value**; they are covered by the device in memory (`write_schedules_tests.blood`, `schedule_encode_tests.blood`,
`schedule_check_tests.blood`, `simulated/schedule_writes_tests.blood`, `simulated/schedule_array_tests.blood` (stopped after each piece), with the frames changed in `schedule_mutation_tests.blood`), and
the reading by `schedule_now_tests.blood`, `schedules_tests.blood`, `simulated/schedules_tests.blood`.

`tests/subnets.sh` builds three subnets joined by a router (`ip_forward`, which does not forward broadcasts) and runs
two servers of bacnet-stack 1.8.0, the first of which is a BBMD as well (it was built with BBMD support; no
source was read): devices 3003 (the BBMD) and 3004 in the far subnet. It checks that a plain search from the host's
subnet finds nothing (and that the same search from the router, in the far subnet, finds both devices, so the silence is
not a broken search), that `scan --bbmd` finds both, with and without a range, that the entry is deleted at the end,
that `bbmd` shows an entry registered by hand with its time to live (the BBMD counts 30 seconds of grace more) and the
Broadcast Distribution Table, that a silent BBMD is reported, that out-of-range input is refused, and that the frame of
a search of one remote network, with hops and a range, the question for routers to one network and the Who-Has for a name arrive as the
standard encodes them, and that the reader deletes its entry at the BBMD also when its output cannot be
written (`/dev/full`) and when the search fails (a BBMD of `socat` and a shell script that registers the host and refuses to
distribute; there the BBMD sees registration, search and deletion in that order). That the deletion comes before the first line of output is not tested; the code does it in that order. An independent BACnet router is in `tests/routers.sh`; here, where it is not needed, `routers` is checked against a
router made of `socat` and a shell script, which proves what the reader sends, hears and shows, not that the standard is read right;
that is for the unit tests with the bytes of the standard. Who-Has is checked against the independent implementations: the controller of
bacnetio and the server of bacnet-stack answer `find` by name and by identifier. Both servers answered the search
directly, not as Forwarded-NPDU: the relaying of an answer by the BBMD is covered by the BBMD in memory
(`memory/bbmd_tests.blood`), which accepts, refuses, stays silent, forgets and lets a registration run out.

The bacnet-stack server does not send segments: it answers a request that does not fit one APDU with an Abort
for "segmentation not supported", also when built with `make server-segmentation`, so against it the reader
meets the fallbacks (the request halved, the object list index by index, single reads). The bacnetio plant
(device 1001, Segmentation::BOTH) does send them, with a window of 1, as soon as an answer is larger than the maximum APDU
the request names: the script reads it with `read --max-apdu 50`, compares the objects with the unsegmented
read and checks on the interface that segments and SegmentACKs went to and fro. Losing, repeating and never
ending segments is covered by the unit tests (`segment_tests.blood`, and the in-memory plant of
`simulated/multiple_tests.blood`).

`tests/mstp.sh` runs the station of `bacnet_mstp` over pseudo-terminals that the simulator makes and `socat` makes; it
opens no other serial device. The station opens and sets its port itself; `stty` sets only the side that a hub joins. What it checks is listed at the top of the script and in [MS/TP](mstp.md#what-was-tried).
A pty pair has two ends, so where more stations are on the trunk (`mstpcap`, `router-mstp`) or the line echoes,
`mstp_check hub` joins the ports. The layer itself, with its faults (echo, a second station, a port that is gone or
takes nothing), is tested in memory (`mstp/wire_tests.blood`). The part `reader` of the script
runs `bacnet_reader --mstp` against `simulated_mstp`.

## The tables of names

The tables of [names](names.md) (`property_table*.blood`, `unit_table.blood`, `unit_symbol_table.blood`, `state_table.blood`,
`error_table.blood`) are generated, never typed: two error codes were once swapped by a table typed from memory. The scripts are not
part of the repository (they are throwaway, Python and `sh`); this is what they did, so that anyone can do it again.

1. **Generated** from the MIT-licensed Rust crate `bacnet-types` 0.15.0 (`src/enums/`: `property_id.rs`, `units.rs`, `protocol.rs`,
   `object_type.rs`, `object_level.rs`, `misc.rs`): every `const NAME = number;` became `number => name`, the name lower case with `-` for `_`.
   Which property holds which enumeration was read from `resolve.rs` of the same crate; the symbols of the units from the table
   `UNIT_SYMBOLS` in `src/present/mod.rs` of bacnetio (read only; the crate has no symbols). Only numbers and names were taken, no text.
2. **Compared by machine** with the files of the repository, read back by a second script: properties 486, units 269, 17 enumerations,
   46 services, error classes, codes, reject and abort reasons, and the 65 object types that `object_id.blood` already had: identical.
   Every key of bacnetio's symbol table is a unit of the crate (no typing mistake on either side). The numbers that the repository had
   already used against the simulators and bacnet-stack (`PROPERTY_*` constants) agree with the table by name. The names that the author of
   `resolve.rs` wrote beside its numbers (51 of them) agree with the property table, apart from three shortened comments and `command`, below.
3. **Compared with a second, independent source**: the MIT-licensed Python package `bacpypes3` 0.2.2, which keeps tables of its own
   (`basetypes.py`, `primitivedata.py`, `apdu.py`; read as text by a script, only numbers and names). All 486 properties, 269 units, 18 enumerations, 46 services,
   65 object types, 8 error classes, 146 of the 151 error codes and all reject and abort reasons of the tables are there under the same number. No two
   numbers are swapped. What differs is spelling: `kelvin` for `degrees-kelvin`, `subordinate` for `slave` (the newest edition), `max-manager` for `max-master`.
   Not in the second source, and so from one source only: the error codes 1, 6, 12, 15 and 28 (old codes of security).
4. **Mutation**: a test is seen failing when two error names, a symbol or the property of a state are swapped in a table.

What the two sources could not settle, and what was decided:

- **bacnetio is not independent for names and numbers**: it takes them from the same crate and only adds symbols and its own choice of
  which property it shows as what. The independent comparison is step 3.
- **Property 133**: the crate has the old name `log-enable`, bacpypes3 the present one, `enable`; the table says `enable`.
- **Newer numbers** that only bacpypes3 has (units from 47823, properties from 4194304 for BACnet/SC, error codes from 152) are left out and stay numbers.
- **Property 417**: the crate calls it `COMMAND_NP` (a Rust-side suffix), `resolve.rs` writes `command` beside the number. The table says
  `command`.
- **Segmentation** (property 107): the crate names the four values `both`, `transmit`, `receive`, `none`, which are Rust names; the standard
  calls them `segmented-both`, `segmented-transmit`, `segmented-receive` and `no-segmentation`, as `docs/fake.md` and the tests of this
  repository already do. The numbers 0 to 3 agree; the table uses the standard's names.
- **Object types 41, 43 and 49**: the crate has `datepattern-value`, `datetimepattern-value` and `timepattern-value`; `ObjectId.show` has
  written `date-pattern-value` and so on since 0.1.0. Public text does not change, so the spelling stays and is not decided further.
- **Gaps** stay numbers: properties 18, 55, 95, 101, 129, 138 and others the crate does not have, error code 33, unit 255.
- **Binary present value**: bacnetio shows every enumerated value of a binary object as `inactive` or `active`; this library does it for
  the present value, the relinquish default and the priority array only, and `alarm-value` and `credential-status` through `resolve.rs`.
- The few bit names (status flags, event transitions, limit enable) are those of the crate's `bitstring.rs`, and bacnetio's `StatusFlags` has
  the same four in the same order.

The tests in the repository keep to spot checks by hand for each table (first, last, a gap), that every name is unique (name to number and back,
number to name and back, for every number of every table) and the examples of the page.
