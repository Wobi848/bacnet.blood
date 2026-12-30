# Trying a device on a test bench

Part of the [README](../README.md).

This library has been tried only against simulators and bacnet-stack. `bacnet_reader report` is the first thing to run
against a real device: it only reads, and writes one text report that says what worked.

## The bench

- **A wired network of its own**: a switch or one cable between your computer and the device. Never the network of a
  plant, a building or your house. Nothing else should be on it.
- Give both sides an address of their own range, for example the computer `192.168.10.2/24` and the device
  `192.168.10.20/24`, with no gateway.
- **MS/TP:** an RS-485 adapter on the computer, the device on a trunk of its own with the termination it needs, and no
  other controller. The program joins the trunk as a master station, so it needs a station number that the device does
  not have ([MS/TP](mstp.md)). It has never been tried with a real controller.

## Run it

```sh
export PATH="$HOME/.blood/bin:$PATH"
blood build bacnet_reader.main -o bacnet_reader

# BACnet/IP
bacnet_reader report 192.168.10.20 --bind 192.168.10.2 --output report.txt
# MS/TP: device at station 5, this program as station 6
bacnet_reader report 5 --mstp /dev/ttyUSB0 --station 6 --baud 38400 --output report.txt
```

Read first, and nothing else: run `report` before any other command, and do not use a command with `--yes` on a
device until you know what it does there.

## What it sends

Confirmed reads only: ReadProperty, ReadPropertyMultiple, ReadRange and GetEventInformation, with the acknowledgements
of segmented answers. No write, subscription, acknowledgement, time, restart, create, file access or broadcast: a layer
under the report refuses to send anything else, and an ADDRESS that is a broadcast or a group is refused. Over IPv6 the two sides first tell each other their virtual addresses
([IPv6](ipv6.md)), and over MS/TP the program passes the token and polls for other masters, as every station does.

One request at a time, with a pause before each (`--pause`, milliseconds, default 50, at least 20). The whole run ends
after `--limit` seconds (default 300), or at Ctrl-C; the report then holds what is known so far (Ctrl-C is looked at before each request, over MS/TP after the
wait for the ring). A report that cannot be written to its `--output` is shown instead. A device that does not
answer ends it after the first step.

## What is in the report

Each step with its result (`ok`, `skipped`, `refused by the device`, `failed`, `stopped`), its time and what was found:

1. identify: maximum APDU, segmentation, vendor id
2. the device object, with the services and object types it says it supports
3. the object list, whole and by index: the number of objects of each type
4. names and present values of the first `--objects` objects (default 50), with ReadPropertyMultiple and again with one
   ReadProperty each, compared
5. a priority array, state texts and units, where the device has them
6. the newest records of one trend log, one schedule, the active alarms
7. a property that does not exist (the device's error is the expected answer), and a long answer in segments

A device that does not take GetEventInformation shows `active alarms: refused by the device`: GetAlarmSummary, which
`bacnet_reader alarms` then uses, is not sent by the report.

The last line counts the steps. The exit code is 0 when the device was identified, nothing failed and the run was not
stopped, else 1. A service that the device refuses is no failure.

## Before you post it

Without `--with-names` the report has no address, no device instance and no name, description, location or text of the
device: a text is shown as its length and whether it has control characters. It **does** show the vendor id, the model
name, the firmware revision, object types and numbers, present values and other numbers, units, the times and values of
the trend log, and the changes per day of the schedule. Read it through and remove what says something about a site,
and never post one made with `--with-names` as it is.

Then open a [device report](../.github/ISSUE_TEMPLATE/device_report.yml) and add make and model, the command without
real addresses, and the versions of bacnet.blood and Blood.
