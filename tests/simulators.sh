#!/usr/bin/env bash
# Builds bacnet_reader, mstp_check and bacnet_device and runs the checks against the simulated devices and the reference
# implementations, in parts that run at the same time, each in a network namespace of its own:
#
#   tests/devices.sh   bacnetio's plant and controller and the server of bacnet-stack: scan and read,
#                      compared with bacnetio, segments, broadcasts, the port not shared
#   tests/subnets.sh   two subnets joined by a router: a search from the other subnet finds nothing,
#                      a search as a foreign device through the BBMD of bacnet-stack finds the devices
#   tests/routers.sh   a device behind the router program of bacnet-stack: routers, scan and find of its network
#                      (optional: says that it is skipped when the router is not built)
#   tests/writes.sh    writing to both reference devices (bacnetio's plant, the server of bacnet-stack), read back by
#                      bacnetio: a write at a priority, a release, a refused write
#   tests/logs.sh      the trend logs of bacnetio's plant and of the server of bacnet-stack, compared with what
#                      bacnetio reads from them
#   tests/alarms.sh    alarms of both reference devices compared with bacnetio's list, acknowledging at the server of
#                      bacnet-stack, event notifications from a made-up address
#   tests/schedules.sh schedules and the calendar of both reference devices compared with what bacnetio reads: the week, the
#                      exceptions, the value now, a Saturday that bacnetio writes to its plant
#   tests/clock.sh     setting the clock of both reference devices (TimeSynchronization and UTCTimeSynchronization), read back by
#                      bacnetio
#   tests/files.sh     reading and writing the file of both reference devices (AtomicReadFile, AtomicWriteFile),
#                      compared octet by octet with what bacnetio reads; the files are put back
#   tests/managing.sh  restarting and silencing both reference devices (ReinitializeDevice, DeviceCommunicationControl),
#                      read by bacnetio; both are left talking. Objects created and deleted, list elements added and
#                      removed at the plant
#   tests/backup.sh    backup and restore of the server of bacnet-stack, checked by bacnetio; the plant refuses both
#   tests/cov.sh       subscriptions (SubscribeCOV) with both reference devices: changes are reported, the
#                      subscription is renewed and cancelled; one property (SubscribeCOVProperty) at the plant, and the
#                      refusal of bacnet-stack
#
#   tests/serving.sh   the device of this library (examples/device) found and read by bacnetio, bacnet_reader and,
#                      when they are built, the client programs of bacnet-stack
#
#   tests/serving_segments.sh   the same device with a small APDU: bacnetio and bacnet_reader read it in segments
#
#   tests/serving_schedules.sh   its schedule and calendar: read and written by bacnet_reader and bacnetio and, when they
#                      are built, read by bacrp and bacrpm of bacnet-stack
#
#   tests/serving_logs.sh   its trend logs: read by bacnet_reader and bacnetio and, when they are built, by bacrr of
#                      bacnet-stack
#
#   tests/serving_alarms.sh   its alarms: notifications to bacnet_reader, the list and acknowledgements of bacnetio,
#                      bacnet_reader and, when they are built, bacge and bacackalarm of bacnet-stack
#
#   tests/report.sh    bacnet_reader report against the plant and bacserv: only reads on the wire, no names in the report
#
#   tests/mstp.sh      MS/TP over pseudo-terminals: bacnetio's simulated_mstp (also with bacnet_reader --mstp), and the
#                      programs of bacnet-stack when they are built (optional)
#
#   tests/ipv6.sh      BACnet/IPv6 against the server of bacnet-stack built for IPv6 (optional)
#
#   tests/sc.sh        the package in sc/: its check, lint and tests, then BACnet/SC through a stand-in hub written
#                      in Blood on loopback (no client certificates; no simulators)
#
# Each part writes a log of its own, shown in order when all are done; the run fails when a part does.
# It takes about two minutes.
#
# Usage: tests/simulators.sh
#   BACNET_SIMULATORS=DIR   the folder with the built bacnetio simulators (default: the maintainer's, see tests/lib.sh)
#   BACNET_STACK=DIR        the folder of the built bacnet-stack 1.8.0 (its bin/bacserv is used; same default)
#   BACNET_ROUTER=FILE      its router program (optional; same default)
#   BACNET_STACK6=DIR       a copy of bacnet-stack built for IPv6 (optional; same default)
#
# It first lists what the machine lacks (programs, simulators, namespaces); docs/testing.md says how to get it.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib.sh
. "$root/tests/lib.sh"

export PATH="$HOME/.blood/bin:$PATH"
missing=$(missing_requirements)
[ -z "$missing" ] || fail "this machine lacks what the parts need (docs/testing.md says how to get it):
$missing"
(cd "$root" && blood build bacnet_reader.main -o bacnet_reader >/dev/null) || fail "blood build failed"
(cd "$root" && blood build mstp_check.main -o mstp_check >/dev/null) || fail "blood build failed"
(cd "$root" && blood build bacnet_device.main -o bacnet_device >/dev/null) || fail "blood build failed"
export BACNET_READER=$root/bacnet_reader
export BACNET_MSTP_CHECK=$root/mstp_check
export BACNET_DEVICE=$root/bacnet_device
(cd "$root/sc" && blood check >/dev/null && blood lint >/dev/null && blood test >/dev/null) || fail "the check of the package in sc/ failed"
(cd "$root/sc" && blood build sc_check.main -o "$root/sc_check" >/dev/null) || fail "blood build failed"
export BACNET_SC_CHECK=$root/sc_check

log_dir=$(mktemp -d "${TMPDIR:-/tmp}/bacnet-blood-parts.XXXXXX")
part_pids=()
stop_parts() {
    [ "${#part_pids[@]}" -eq 0 ] || kill "${part_pids[@]}" 2>/dev/null || true
    rm -rf "$log_dir"
}
trap stop_parts EXIT
trap 'exit 130' INT TERM HUP

parts=(devices subnets routers writes logs cov alarms schedules clock files managing backup serving serving_segments serving_alarms serving_schedules serving_logs report mstp ipv6 sc)
for part in "${parts[@]}"; do
    "$root/tests/$part.sh" >"$log_dir/$part.log" 2>&1 &
    part_pids+=("$!")
done
failed=""
for index in "${!parts[@]}"; do
    wait "${part_pids[$index]}" || failed="$failed ${parts[$index]}"
done
part_pids=()
for part in "${parts[@]}"; do
    cat "$log_dir/$part.log"
done
[ -z "$failed" ] || fail "these parts failed:$failed"
echo "ok: all parts passed"
