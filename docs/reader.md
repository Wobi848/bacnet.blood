# The example program

Part of the [README](../README.md).

`examples/reader` is a workspace member that uses only the public functions:

```sh
export PATH="$HOME/.blood/bin:$PATH"
blood build bacnet_reader.main -o bacnet_reader

# find devices (Who-Is; broadcast by default), one line per device: instance, name, address, network
bacnet_reader scan [--target IP] [--unicast] [--bind IP] [--broadcast IP] [--port N] [--wait S]
                   [--from N] [--to N] [--network N [--hops N]] [--bbmd ADDRESS [--ttl S]]

# list the routers that answer, one line per router: address, the networks it reaches (a rejection is a line on stderr)
bacnet_reader routers [--target IP] [--unicast] [--bind IP] [--broadcast IP] [--port N] [--wait S] [--network N]

# find the devices that have an object (Who-Has), one line per device: instance, address, network, object, name
bacnet_reader find NAME|TYPE,INSTANCE [--name] [--target IP] [--unicast] [--bind IP] [--broadcast IP] [--port N] [--wait S]
                   [--from N] [--to N] [--network N [--hops N]]

# show a BBMD's tables, one line per entry: "bdt" address mask, "fdt" address time-to-live seconds-left
bacnet_reader bbmd ADDRESS [--bind IP] [--port N]

# show the clock of a device; with --set (the device's own time) or --set-utc and --yes, send it that time (docs/time.md)
bacnet_reader clock ADDRESS [--set "2026-11-02 06:30" | --set-utc "2026-11-02 05:30"] [--yes] [--bind IP] [--port N]

# list the records of a Trend Log (trend-log,N), Trend Log Multiple (trend-log-multiple,N) or Event Log (event-log,N), the oldest first:
# the device's local time, then the values; an event log shows the time, the object with the state before and after, the event type, the notify type and the message,
# or "unreadable: why" for a record whose notification cannot be read; --last N shows the newest N only
bacnet_reader trend ADDRESS TYPE,INSTANCE [--last N] [--bind IP] [--port N]

# read the file of a File object (file,N) to standard output or into --output, which is not replaced without
# --overwrite; a longer file than --max-octets is refused (docs/files.md)
bacnet_reader file ADDRESS file,N [--output FILE] [--overwrite] [--max-octets N] [--bind IP] [--port N]

# write a local file into a File object, from --start (default 0) or at the end with --append; writes only with --yes. For a
# record file each line is one record. A write that stops in the middle leaves a mixed file (docs/files.md)
bacnet_reader write-file ADDRESS file,N INPUT [--start N | --append] [--max-octets N] [--yes] [--bind IP] [--port N]

# follow one object (SubscribeCOV): a line for each notification, "property=value" with the name of the property and its value in words; ends after --seconds or at Ctrl-C
# and cancels the subscription, which it renews at half of --lifetime (seconds, default 300); --property (a name or a number) follows only that
# property (SubscribeCOVProperty), --increment says how far its value has to move; a device without that service refuses (docs/cov.md)
bacnet_reader watch ADDRESS TYPE,INSTANCE [--property P [--increment X]] [--seconds N] [--lifetime N] [--unconfirmed] [--bind IP] [--port N]

# list the objects of a device that are in an alarm or have one to acknowledge: object, state, since when,
# acknowledged or not, name
bacnet_reader alarms ADDRESS [--bind IP] [--port N]

# listen for the event notifications that the device at ADDRESS sends to this host (--bind), for --seconds (default 60):
# time stamp, object, event type, states, priority, notify type, acknowledgement, message, values. It sends nothing; the
# device must have this address and --process in its recipient list (docs/alarms.md)
bacnet_reader events ADDRESS --process N [--seconds N] [--bind IP] [--port N]

# acknowledge one transition of an alarm in the name of --name: shows what it would send, and sends only with --yes;
# --transition (to-off-normal, to-fault, to-normal) is needed only when several are not acknowledged;
# --state (off-normal, high-limit, low-limit, life-safety-alarm) names the state of a to-off-normal transition of an
# alarm that is back to normal, which the device does not say
bacnet_reader acknowledge ADDRESS TYPE,INSTANCE --name WHO [--transition T] [--state S] [--yes] [--bind IP] [--port N]

# show a schedule in words (the effective period, the default, what it controls, the week, the exceptions, the value at --at
# or at the device's own clock) or the dates of a calendar (calendar,N); reads only (docs/schedules.md)
bacnet_reader schedule ADDRESS TYPE,INSTANCE [--at "2026-11-02 06:00"] [--bind IP] [--port N]

# set one day of a schedule's week, add or replace one exception, replace the dates of a calendar: each reads, shows what it
# would write, and writes only with --yes, then shows what the device holds (docs/schedules.md); the dry run makes the same
# checks as the write; schedule-exception without --position writes the array again and lists the exceptions written unchanged
bacnet_reader schedule-day ADDRESS schedule,1 monday "06:00=21.5,18:00=17" [--yes] [--bind IP] [--port N]
bacnet_reader schedule-exception ADDRESS schedule,1 "00:00=17" --date 2026-12-25 --priority 3 [--position N] [--yes] [--bind IP] [--port N]
bacnet_reader calendar-dates ADDRESS calendar,1 "2026-12-25,2026-12-24..2027-01-02" [--yes] [--bind IP] [--port N]

# check what the library can do with one device and write a text report; only reads are sent (docs/device-test.md). Without
# --with-names no address, instance, name or text of the device is in it; exit code 0 when nothing failed
bacnet_reader report ADDRESS [--objects N] [--pause MS] [--limit S] [--with-names] [--output FILE] [--overwrite] [--bind IP] [--port N]

# list the objects of one device: type and instance, name, present value, and the present value in words (with its unit)
bacnet_reader read ADDRESS [--bind IP] [--port N] [--batch N] [--one-by-one] [--max-apdu N]

# restart, silence for so many minutes, wake again: sends only with --yes (docs/managing.md)
bacnet_reader restart ADDRESS coldstart|warmstart [--password P] [--yes] [--bind IP] [--port N]
bacnet_reader silence ADDRESS --minutes N [--all] [--password P] [--yes] [--bind IP] [--port N]
bacnet_reader wake ADDRESS [--password P] [--yes] [--bind IP] [--port N]

# back up a device into a file and write it back: only with --yes (docs/backup.md)
bacnet_reader backup save ADDRESS --output FILE [--overwrite] [--password P] [--max-octets N] [--yes] [--bind IP] [--port N]
bacnet_reader backup restore ADDRESS FILE [--password P] [--other-device] [--yes] [--bind IP] [--port N]

# make and delete an object: sends only with --yes (docs/managing.md)
bacnet_reader object create ADDRESS TYPE|TYPE,INSTANCE [PROPERTY=KIND:VALUE ...] [--yes] [--bind IP] [--port N]
bacnet_reader object delete ADDRESS TYPE,INSTANCE [--yes] [--bind IP] [--port N]
# add and remove elements of a list property: sends only with --yes (docs/managing.md)
bacnet_reader list add ADDRESS TYPE,INSTANCE PROPERTY ELEMENT ... [--index N] [--yes] [--bind IP] [--port N]
bacnet_reader list remove ADDRESS TYPE,INSTANCE PROPERTY ELEMENT ... [--index N] [--yes] [--bind IP] [--port N]

# write one value (read first; writes only with --yes) and take it back at a priority (writes Null; the priority is always named)
bacnet_reader write ADDRESS TYPE,INSTANCE VALUE [--priority N] [--property P] [--yes] [--bind IP] [--port N]
bacnet_reader release ADDRESS TYPE,INSTANCE --priority N [--yes] [--bind IP] [--port N]

# write several values in one request (WritePropertyMultiple); each is TYPE,INSTANCE=VALUE or TYPE,INSTANCE/PROPERTY=VALUE
bacnet_reader write-many ADDRESS WRITE... [--priority N] [--yes] [--bind IP] [--port N]

# any of these over MS/TP (RS-485), except bbmd: ADDRESS is then a station (below)
bacnet_reader COMMAND ... --mstp PORT --station N [--baud N] [--echo]
```

- Output is tab-separated on stdout; counts and warnings go to stderr.
- `scan` ends with a column for the network number, empty unless the device sits behind a router.
  With `--unicast` the Who-Is goes as a frame to one device (use it with `--target` set to a device's address).
  Without `--bind` (0.0.0.0) the scan hears everything that reaches the port. With `--bind` it hears only
  what is sent to the own address and broadcasts to 255.255.255.255 and to the address of `--broadcast`, which
  is the subnet's broadcast address (never guessed) and also the default `--target`. Many real devices
  answer to the subnet's broadcast address, so `scan --bind IP --broadcast IP` is the usual form; without
  `--broadcast` the program says on stderr that those answers are not heard. `--target` only says where
  the search goes (a device, or a directed broadcast into another subnet) and never changes what is heard;
  `--unicast --broadcast` sends to one device and still hears broadcast answers. `--wait` is at most 3600 seconds.
- `--from` and `--to` ask only the devices of that range of instances (the one left out is the end of all instances).
  `--network N` directs the search at the network N behind a router (`--target` says where it goes: the router's
  address with `--unicast`, or a broadcast address the router hears); `--hops` is how many routers it may cross.
  `--bbmd ADDRESS` (or `ADDRESS:PORT`) searches as a foreign device: it registers with the BBMD, searches through it for
  `--wait` seconds, and deletes its entry again. It needs `--bind` with this host's address as the BBMD sees it, and
  hears nothing else; `--ttl` (60 s) only matters when the entry cannot be deleted. The search is one request, so
  the registration is not renewed. `bbmd` prints a BBMD's tables; a table the BBMD does not give is said on stderr
  and makes the exit code 1.
- `routers` and `find` take the options of `scan` that say where the question goes and what is heard (`--target`, `--unicast`,
  `--bind`, `--broadcast`, `--port`, `--wait`). `find` reads its argument as an object only when it is `TYPE,INSTANCE` with a
  type name (`analog-input,1`) or a number (`0,1`); everything else is a name (`loop 1` too), and `--name` makes a name of
  an argument that reads as `TYPE,INSTANCE`. `routers --network N` asks for one network. A router
  that refuses is said on stderr in words. `scan` names the devices of its search many at a time.
- A device that answers the search but not the read of its name is listed with an empty name and a
  warning on stderr; the others follow. Control characters in names from devices are shown as spaces.
- `read` asks device instance 4194303 for its object identifier, reads the object list (index by index
  if the device cannot send it whole), then asks for the names and present values 20 objects at a time
  with ReadPropertyMultiple (`--batch N` for another number). An object without a present value shows an
  empty field. A fourth field says the present value in words: a binary value as `inactive` or `active`, an analog one with its unit
  (`21.5 °C`, read with one more request for each batch); the first three fields are as they were. `--one-by-one` reads the plain way: the length, each index, and each
  property in a request of its own. `--max-apdu N` is the largest answer in octets that the device may send
  in one piece (`Options.max_apdu`, default 1476); a device with more to say sends segments. `--bind` and
  `--port` are as for `scan`.
- Requests for one read of the same device (counted as packets sent, in `tests/simulators.sh`):

  | Device | Objects | `read` | `read --one-by-one` |
  |---|---|---|---|
  | bacnetio plant | 26 | 5 | 81 |
  | bacnetio controller | 181 | 13 | 546 |
  | bacnet-stack server | 72 | 7 | 219 |

  Each count includes the request that asks the device which one it is.
- `read` does not reach devices behind a router yet: it needs the device's own IP address.
- A request without an answer is sent three times, a second apart; then the program says so and exits
  with code 1. A port in use is reported in plain words, also with code 1.
- Values are shown as the device sends them: binary and multi-state values are numbers, reals as
  `21.5` or `35.0`, no units.

## Over IPv6

Every command goes over [BACnet/IPv6](ipv6.md) when its address is one of IPv6, and takes it where the usage above says
IP or ADDRESS. A link-local address and the group of the link are followed by `%` and the number of the interface
(`ip link` lists them); other addresses take no number. `--bind` has to be of the same family; left out, it is all
addresses (`::`). A BBMD with a port is written `[fd00::1]:47808`.

```sh
bacnet_reader scan --target ff05::bac0              # the group of the site
bacnet_reader scan --target ff02::bac0%2            # the group of the link, interface 2
bacnet_reader read fe80::1%2
bacnet_reader write fd00::1 analog-value,5 21.5 --priority 8 --yes
```

`scan`, `routers` and `find` without `--target` ask `ff05::bac0` when `--bind` is an IPv6 address (`--bind ::`);
`--broadcast` is for IPv4 only. They hear only the devices that answer the searcher directly, because Blood cannot join a
group. `scan --bbmd` needs `--bind` with this host's address, and was tried against no IPv6 BBMD; `bbmd` has nothing to
show for IPv6.

## Over MS/TP

With `--mstp PORT` (a serial device such as `/dev/ttyUSB0`) a command goes over an RS-485 trunk, with the program as a
master station of it ([MS/TP](mstp.md)). **It has never been tried with a real controller: do not try it on a plant.**

```sh
bacnet_reader scan --mstp /dev/ttyUSB0 --station 6
bacnet_reader read 5 --mstp /dev/ttyUSB0 --station 6
bacnet_reader write 5 analog-output,1 42 --priority 8 --mstp /dev/ttyUSB0 --station 6 --yes
```

- `--station N` is the program's own station, 0 to 127, and has no default: it must be one that nobody else has.
  `--baud N` is the speed of the trunk (9600 to 115200, default 38400), and `--echo` is for an adapter that gives back
  what it sends.
- ADDRESS is the number of a station, 0 to 254, not the program's own. 255, the broadcast, is never an ADDRESS, so
  nothing is written to all stations. `scan`, `find` and `routers` ask the whole trunk, and `scan` shows the station
  where it shows the address over IP.
- `--bind`, `--port`, `--broadcast`, `--unicast`, `--target`, `--bbmd`, `--ttl`, the `bbmd` command and an IP address
  are refused with `--mstp`, and `--baud`, `--station` and `--echo` without it, before a port is opened.
- The command waits up to 10 s until the station is in the ring, then runs. Else it says why in one line: the port
  cannot be opened, nobody else is heard, or another station has the address.
- An answer is asked for in at most 480 octets, what a frame carries (`--max-apdu` cannot raise it).
- A writing command without `--yes` also says on stderr which station on which port it would go to.
- Ctrl-C ends `watch` with its subscription cancelled and `report` with what it has; other commands are ended at once, and the trunk then takes a
  few seconds to notice that the station is gone.

## Writing

`write` and `release` change a device, so they ask first (as `write-file` does, [files](files.md#from-the-command-line), and `restart`, `silence`, `wake`, `object create`, `object delete`, `list add` and `list remove`, [managing](managing.md#from-the-command-line); `backup save` and `backup restore` too, [backup and restore](backup.md#from-the-command-line)). Without `--yes` they read the property, print one line
`will write`, the object, the property, the value and the priority, say on stderr that nothing was written, and stop.
With `--yes` they write, then print `before`, `accepted` and `after` (the value read again after the write), one line each.

- The value takes the type of what the property holds now (the command reads it first): `42.5` for a real or a double, a
  whole number for an unsigned or an enumerated value, a whole number with a sign for a signed one, `true` or `false` for a
  boolean, any text for a text. A value that does not fit is refused and nothing is written, and so is a property that holds
  anything else (a date, a time, an octet or bit string, a list, a structure): write those with the library.
- `--priority` is 1 to 16; leave it out for an object without a priority array (an object with one takes that as priority 16). `release` needs it: it is never guessed.
- `--property` is the name of the standard (`present-value`, `relinquish-default`, `out-of-service`) or a number; `present-value` is the default.
  The line `will write` names the property when the standard does, and says `property N` when not.
- The wildcard device (instance 4194303) is refused as the object, and the address is one device, never a broadcast.
- When the device does not answer, the write is not known to have failed: the command says so, shows what the property
  holds after it, and exits with 1.
- `clock` shows the clock of a device (its Local_Date and Local_Time). With `--set` (the device's own local time) or `--set-utc` (UTC) it prints `will send` and sends nothing without
  `--yes`; with it, `before`, `sent` and `after`, the clock read again. TimeSynchronization has no answer, so `after` is the only proof, and a device may ignore the time ([time](time.md)). The time is always given: there is no
  option that takes it from this machine, and `--set` with `--set-utc`, or a date that does not exist, is refused.
- `write-many` takes the same care for a list: `analog-output,1=50 analog-value,2/relinquish-default=21.5` (one `--priority` for all of
  them; `null` as the value releases that priority). Every property is read first and typed as for `write`, and nothing is sent when any of them
  does not fit. Without `--yes` it prints a `will write` line for each. With `--yes` it prints `before` for each, then one line for what became of each
  write (`accepted`, `refused: ...`, `not done`, `not known`, `not sent`: [writing](writing.md#several-writes-in-one-request)), then `after` for each,
  and exits with 1 when any write is not `accepted`. The device stops at the first write it refuses, so those before it are done and those after it are not.

