#!/usr/bin/env bash
# The trend logs of this library's device (examples/device --trend), read by others: ReadRange and the properties of a
# Trend Log.
#
# Everything runs in network namespaces of its own (`unshare -Urn`), as in serving.sh: the device at 10.77.0.1, the
# clients at 10.77.0.2.
#
#   bacnet_reader     trend lists both logs; the second follows what is written, is stopped and emptied
#   bacnetio          exports the same records as the reader shows
#   bacnet-stack      its bacrr (ReadRange) and bacrp read a log; optional, says so when they are not built
#
# This is one part of tests/simulators.sh, which builds the programs and runs the parts side by side. It can be run
# alone once `bacnet_reader` and `bacnet_device` are built.
#
# Usage: tests/serving_logs.sh
#   BACNET_SIMULATORS=DIR   bacnetio elsewhere
#   BACNET_STACK=DIR        bacnet-stack elsewhere (its client programs in bin/ are used)
#   BACNET_READER=FILE, BACNET_DEVICE=FILE   the built examples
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
require_tools unshare nsenter ip awk ss curl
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

nsenter -t "$holder" -n timeout 100 "$device" --bind "$inner_ip" --broadcast "$broadcast" --vendor 260 --instance "$id" --clock 2027-01-04T08:00:00 --trend 1 >"$work/device.log" 2>&1 &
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
# values: the last column of what the reader listed, on one line
values() {
    awk -F'\t' '{ printf "%s%s", (NR > 1 ? " " : ""), $2 + 0 }' "$work/out"
}

# --- this library's client --------------------------------------------------------------------
sleep 4
run_reader trend trend-log,1
[ "$(wc -l <"$work/out")" -ge 4 ] || fail "the interval log has fewer than 4 records: $(cat "$work/out")"
head -1 "$work/out" | grep -q "^2027-01-04 (Mon) 08:00:0" || fail "the first record is not stamped with the given time: $(cat "$work/out")"
for value in 22 25 23; do
    run_reader write analog-value,1 "$value" --yes
done
run_reader trend trend-log,2
[ "$(values)" = "22 25 23" ] || fail "the change log does not hold the setpoint and its changes: $(cat "$work/out")"
run_reader trend trend-log,2 --last 2
[ "$(values)" = "25 23" ] || fail "--last 2 does not give the newest two: $(cat "$work/out")"
echo "ok: bacnet_reader trend reads the interval log and the change log of the device"

# --- bacnetio ---------------------------------------------------------------------------------
timeout 60 "$simulators/bacnetio" --no-browser --web-port 8081 --data-dir "$work/web" >"$work/web.log" 2>&1 &
server=$!
remember_pid "$server"
for _ in $(seq 50); do
    curl -s "$web/info" >/dev/null && break
    sleep 0.1
done
curl -s -X POST "$web/scan" -H 'content-type: application/json' \
    -d "{\"interface\":\"$outer_ip\",\"port\":47808,\"address\":\"$inner_ip:47808\",\"sweep\":false}" >/dev/null || fail "bacnetio did not take the search"
found=""
for _ in $(seq 100); do
    curl -s "$web/devices" | grep -q "\"instance\":$id," && found=yes && break
    sleep 0.1
done
[ -n "$found" ] || fail "bacnetio did not find the device: $(curl -s "$web/devices")"
curl -sf "$web/devices/$id/objects/20/2/trend.csv" >"$work/trend.csv" || fail "bacnetio could not read the change log: $(curl -s "$web/devices/$id/objects/20/2/trend.csv")"
kill "$server" 2>/dev/null || true
wait "$server" 2>/dev/null || true
theirs=$(awk -F';' '{ sub(/\r$/, ""); if ($1 ~ /^20/) printf "%s%s", (n++ ? " " : ""), $2 + 0 }' "$work/trend.csv")
[ "$theirs" = "22 25 23" ] || fail "bacnetio reads other records: $(cat "$work/trend.csv")"
echo "ok: bacnetio exports the records of the change log"

# --- stopping and emptying --------------------------------------------------------------------
run_reader write trend-log,2 false --property enable --yes
run_reader write analog-value,1 26 --yes
run_reader trend trend-log,2
[ "$(wc -l <"$work/out")" -eq 4 ] && ! grep -qw 26 "$work/out" || fail "a disabled log recorded: $(cat "$work/out")"
run_reader write trend-log,2 0 --property record-count --yes
run_reader trend trend-log,2
[ "$(wc -l <"$work/out")" -eq 1 ] || fail "the emptied log does not hold one record: $(cat "$work/out")"
grep -q "written: trend-log 2 = false" "$work/device.log" || fail "the program was not told that the log was stopped: $(cat "$work/device.log")"
echo "ok: bacnet_reader write stops and empties the writable log"

# --- bacnet-stack -----------------------------------------------------------------------------
stack_bin=$(dirname "$stack_server")
missing=""
for program in bacrr bacrp; do
    [ -x "$stack_bin/$program" ] || missing="$missing $program"
done
if [ -n "$missing" ]; then
    echo "skipped: the client programs of bacnet-stack are not built ($stack_bin lacks$missing)"
    exit 0
fi
stack() {
    BACNET_IP_PORT=47808 BACNET_IFACE=veth0 timeout 30 "$stack_bin/$@" 2>&1
}
found=$(stack bacrp "$id" trend-log 1 record-count) || fail "bacrp failed: $found"
printf '%s\n' "$found" | grep -qE "^[0-9]+" || fail "bacrp reads no record count: $found"
# bacrr: device, object type, instance, property, range type 1 (by position), first, count
found=$(stack bacrr "$id" 20 1 131 1 1 3) || fail "bacrr failed: $found"
printf '%s\n' "$found" | grep -qi "error\|abort\|reject" && fail "bacrr is refused: $found"
printf '%s\n' "$found" | grep -q "real:21.5" || fail "bacrr reads no first record: $found"
echo "ok: bacnet-stack's bacrp and bacrr read a log"
