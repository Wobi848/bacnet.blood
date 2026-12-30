#!/usr/bin/env bash
# The schedule and the calendar of the device of this library (examples/device --clock), seen and written by others.
#
# Everything runs in a network namespace of its own (`unshare -Urn`), with a second one joined by a veth pair: the
# device sits at 10.77.0.1 in the inner one, the clients at 10.77.0.2 in the outer one, so nothing reaches a real
# network. The device's clock starts on Monday 2027-01-04, ten seconds before its schedule runs the fan.
#
#   bacnet_reader     schedule shows the week, the exception and the calendar; the fan runs when the time comes;
#                     schedule-day, schedule-exception and calendar-dates write them, and a holiday stops the fan
#   bacnetio          its web server reads the same week and calendar, and writes a Saturday
#   bacnet-stack      bacrp and bacrpm read the schedule and the calendar; optional, the part says what it skips when
#                     they are not built (docs/testing.md)
#
# This is one part of tests/simulators.sh. It can be run alone once `bacnet_reader` and `bacnet_device` are built.
#
# Usage: tests/serving_schedules.sh   (the variables of tests/serving.sh)
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib.sh
. "$root/tests/lib.sh"
reader=${BACNET_READER:-$root/bacnet_reader}
device=${BACNET_DEVICE:-$root/bacnet_device}
outer_ip=10.77.0.2
inner_ip=10.77.0.1
broadcast=10.77.0.255
web=http://127.0.0.1:8081/api
id=4321

[ -x "$simulators/bacnetio" ] || fail "$simulators/bacnetio is missing; build it first (set BACNET_SIMULATORS to its folder)"
require_tools unshare nsenter ip awk ss curl jq
[ -x "$reader" ] || fail "$reader is missing; run tests/simulators.sh, which builds it"
[ -x "$device" ] || fail "$device is missing; run tests/simulators.sh, which builds it"
enter_namespace "$@"

start_work_dir

ip link set lo up
unshare -n sleep 120 &
holder=$!
remember_pid "$holder"
for _ in $(seq 50); do
    [ "$(readlink /proc/$holder/ns/net)" != "$(readlink /proc/$$/ns/net)" ] && break
    sleep 0.1
done
ip link add veth0 type veth peer name veth1
ip link set veth1 netns "$holder"
ip addr add "$outer_ip/24" broadcast "$broadcast" dev veth0
ip link set veth0 up
ip route add default dev veth0
nsenter -t "$holder" -n sh -c "ip link set lo up; ip addr add $inner_ip/24 broadcast $broadcast dev veth1; ip link set veth1 up; ip route add default dev veth1"

nsenter -t "$holder" -n timeout 100 "$device" --bind "$inner_ip" --broadcast "$broadcast" --vendor 260 --instance "$id" --clock 2027-01-04T05:59:50 >"$work/device.log" 2>&1 &
remember_pid "$!"
for _ in $(seq 50); do
    grep -q "device $id at" "$work/device.log" && break
    sleep 0.1
done
grep -q "device $id at" "$work/device.log" || fail "the device did not start: $(cat "$work/device.log")"

# run_reader COMMAND ARGS...: a command of the reader against the device, its output in $work/out
run_reader() {
    local verb=$1
    shift
    timeout 30 "$reader" "$verb" "$inner_ip" "$@" --bind "$outer_ip" >"$work/out" 2>"$work/err" || fail "$verb $* failed: $(cat "$work/out" "$work/err")"
}
shows() {
    grep -q -- "$1" "$work/out" || fail "the reader does not show '$1': $(cat "$work/out")"
}
# log_has TEXT COUNT: waits until the device has said TEXT COUNT times
log_has() {
    for _ in $(seq 200); do
        [ "$(grep -c -- "$1" "$work/device.log")" -ge "$2" ] && return 0
        sleep 0.1
    done
    fail "the device did not say '$1' $2 time(s): $(cat "$work/device.log")"
}

# --- this library's client --------------------------------------------------------------------
run_reader schedule schedule,1
shows "^  Monday: 06:00:00.00 1, 18:00:00.00 0$"
shows "^controls: binary-output 1 property 85$"
shows "calendar 1"
shows "^present value: 0; reliability: 0"
run_reader schedule calendar,1
shows "2027-01-01"
echo "ok: bacnet_reader schedule shows the week, the exception and the calendar of the device"

log_has "scheduled: binary-output 1 = 1, now 1" 1
run_reader schedule schedule,1
shows "^present value: 1;"
echo "ok: at six the schedule runs the fan"

# --- bacnetio ---------------------------------------------------------------------------------
# bacnetio_get PATH FILE: what bacnetio's web server says at PATH of the device; it has the reader's own address and
# port, so it runs only while this function does
bacnetio_get() {
    local path=$1 file=$2 server found=""
    timeout 60 "$simulators/bacnetio" --no-browser --web-port 8081 --data-dir "$work/web-$RANDOM" >"$work/web.log" 2>&1 &
    server=$!
    remember_pid "$server"
    for _ in $(seq 50); do
        curl -s "$web/info" >/dev/null && break
        sleep 0.1
    done
    curl -s -X POST "$web/scan" -H 'content-type: application/json' \
        -d "{\"interface\":\"$outer_ip\",\"port\":47808,\"address\":\"$inner_ip:47808\",\"sweep\":false}" >/dev/null || fail "bacnetio did not take the search"
    for _ in $(seq 100); do
        curl -s "$web/devices" | grep -q "\"instance\":$id," && found=yes && break
        sleep 0.1
    done
    [ -n "$found" ] || fail "bacnetio did not find the device: $(curl -s "$web/devices")"
    if [ -n "${BODY:-}" ]; then
        curl -s -X POST "$web/devices/$id/$path" -H 'content-type: application/json' -d "$BODY" >"$file"
    else
        curl -s "$web/devices/$id/$path" >"$file"
    fi
    kill "$server" 2>/dev/null || true
    wait "$server" 2>/dev/null || true
}
bacnetio_get objects/17/1/schedule "$work/schedule.json"
jq -e '.week[0] | length == 2' "$work/schedule.json" >/dev/null || fail "bacnetio does not read the two changes of Monday: $(cat "$work/schedule.json")"
jq -e '.exceptions | length == 1' "$work/schedule.json" >/dev/null || fail "bacnetio does not read the exception: $(cat "$work/schedule.json")"
bacnetio_get objects/6/1/calendar "$work/calendar.json"
jq -e 'length == 1' "$work/calendar.json" >/dev/null || fail "bacnetio does not read the calendar: $(cat "$work/calendar.json")"
BODY='{"day":5,"changes":"08:00 1; 12:00 0"}' bacnetio_get objects/17/1/schedule "$work/written.json"
log_has "written: schedule 1" 1
run_reader schedule schedule,1
shows "^  Saturday: 08:00:00.00 1, 12:00:00.00 0$"
echo "ok: bacnetio reads the schedule and the calendar and writes a Saturday"

# --- writing with the reader ------------------------------------------------------------------
run_reader schedule-day schedule,1 sunday "09:00=1,10:00=0" --yes
shows "accepted"
run_reader schedule-exception schedule,1 "00:00=1" --date 2027-12-24 --priority 3 --yes
run_reader schedule schedule,1
shows "^  Sunday: 09:00:00.00 1, 10:00:00.00 0$"
shows "priority 3"
# today becomes a holiday: the exception of the calendar stops the fan
run_reader calendar-dates calendar,1 "2027-01-04" --yes
log_has "scheduled: binary-output 1 = 0, now 0" 2
run_reader schedule calendar,1
shows "2027-01-04"
echo "ok: bacnet_reader writes a day, an exception and the calendar; a holiday stops the fan"

# --- bacnet-stack -----------------------------------------------------------------------------
stack_bin=$(dirname "$stack_server")
if [ ! -x "$stack_bin/bacrp" ] || [ ! -x "$stack_bin/bacrpm" ]; then
    echo "skipped: the client programs of bacnet-stack are not built ($stack_bin lacks bacrp or bacrpm)"
    exit 0
fi
stack() {
    BACNET_IP_PORT=47808 BACNET_IFACE=veth0 timeout 30 "$stack_bin/$@" 2>&1
}
found=$(stack bacrp "$id" schedule 1 weekly-schedule) || fail "bacrp failed: $found"
printf '%s\n' "$found" | grep -q "06:00:00" || fail "bacrp does not read the week: $found"
for object in schedule calendar; do
    found=$(stack bacrpm "$id" "$object" 1 8) || fail "bacrpm of the $object failed: $found"
    printf '%s\n' "$found" | grep -qi "error" && fail "bacrpm ALL of the $object has an error: $found"
    printf '%s\n' "$found" | grep -q "present-value" || fail "bacrpm ALL of the $object lacks its value: $found"
done
echo "ok: bacnet-stack's bacrp and bacrpm read the schedule and the calendar"
