#!/usr/bin/env bash
# The other way round: the device of this library (examples/device) is found and read by the clients of others.
#
# Everything runs in a network namespace of its own (`unshare -Urn`), with a second one joined by a veth pair: the
# device sits at 10.77.0.1 in the inner one, the clients at 10.77.0.2 in the outer one, so nothing reaches a real
# network and broadcasts really cross an interface.
#
#   bacnetio          scan finds it by broadcast; read lists its objects with names and values; a write is refused
#   bacnet_reader     the same with this library's client, and Who-Has by name and identifier
#   bacnet-stack      its client programs (bacwi, bacwh, bacrp, bacrpm), a second implementation; optional, the part
#                     says what it skips when they are not built (docs/testing.md)
#
# This is one part of tests/simulators.sh, which builds the programs and runs the parts side by side. It can be run
# alone once `bacnet_reader` and `bacnet_device` are built.
#
# Usage: tests/serving.sh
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
id=4321

[ -x "$simulators/bacnetio" ] || fail "$simulators/bacnetio is missing; build it first (set BACNET_SIMULATORS to its folder)"
require_tools unshare nsenter ip awk ss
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
# a route for the limited broadcast, which clients send Who-Is to
ip route add default dev veth0
nsenter -t "$holder" -n sh -c "ip link set lo up; ip addr add $inner_ip/24 broadcast $broadcast dev veth1; ip link set veth1 up; ip route add default dev veth1"

nsenter -t "$holder" -n timeout 100 "$device" --bind "$inner_ip" --broadcast "$broadcast" --vendor 260 --instance "$id" --name "Served unit" >"$work/device.log" 2>&1 &
remember_pid "$!"
for _ in $(seq 50); do
    grep -q "device $id at" "$work/device.log" && break
    sleep 0.1
done
grep -q "device $id at" "$work/device.log" || fail "the device did not start: $(cat "$work/device.log")"

# --- bacnetio ---------------------------------------------------------------------------------
timeout 30 "$simulators/bacnetio" scan --interface "$outer_ip" --wait 2 --no-sweep --data-dir "$work/data" >"$work/scan.txt" 2>&1 || fail "bacnetio scan failed: $(cat "$work/scan.txt")"
awk -v id="$id" -v ip="$inner_ip" '$1 == id && ($2 == ip || $2 == ip ":47808") { found = 1 } END { exit !found }' "$work/scan.txt" \
    || fail "bacnetio does not find device $id by broadcast: $(cat "$work/scan.txt")"
echo "ok: bacnetio scan finds the device by broadcast"

timeout 30 "$simulators/bacnetio" read "$id" --address "$inner_ip" --interface "$outer_ip" --data-dir "$work/data" --csv "$work/read.csv" >"$work/read.txt" 2>&1 \
    || fail "bacnetio could not read device $id: $(cat "$work/read.txt")"
for name in "Served unit" "Supply air temperature" "Supply air setpoint" "Heating valve" "Filter alarm" "Pump enable" "Fan"; do
    grep -q "$name" "$work/read.csv" || fail "bacnetio's list has no object '$name': $(cat "$work/read.csv")"
done
[ "$(wc -l <"$work/read.csv")" -eq 8 ] || fail "bacnetio lists other objects than the device has: $(cat "$work/read.csv")"
grep "Supply air setpoint" "$work/read.csv" | grep -q "22" || fail "bacnetio does not read the setpoint 22: $(cat "$work/read.csv")"
echo "ok: bacnetio read lists the device and its six points with names and values"

# nothing is writable yet: the write fails, and the value stays
if timeout 30 "$simulators/bacnetio" write "$id" ao:1 42 --priority 8 --address "$inner_ip" --interface "$outer_ip" --data-dir "$work/data" >"$work/write.txt" 2>&1; then
    fail "bacnetio write was taken: $(cat "$work/write.txt")"
fi
echo "ok: bacnetio write is refused (nothing is writable)"

# --- this library's client --------------------------------------------------------------------
found=$(timeout 30 "$reader" scan --bind "$outer_ip" --broadcast "$broadcast" --wait 1 2>"$work/reader.err") || fail "scan failed: $(cat "$work/reader.err")"
[ "$found" = "$(printf '%s\tServed unit\t%s\t' "$id" "$inner_ip")" ] || fail "bacnet_reader scan shows '$found' ($(cat "$work/reader.err"))"
timeout 30 "$reader" read "$inner_ip" --bind "$outer_ip" >"$work/reader.read" 2>"$work/reader.err" || fail "read failed: $(cat "$work/reader.err")"
[ "$(wc -l <"$work/reader.read")" -eq 7 ] || fail "bacnet_reader read lists: $(cat "$work/reader.read")"
grep -q "Heating valve" "$work/reader.read" || fail "bacnet_reader read has no heating valve: $(cat "$work/reader.read")"
timeout 30 "$reader" read "$inner_ip" --bind "$outer_ip" --one-by-one >"$work/reader.single" 2>"$work/reader.err" || fail "read --one-by-one failed: $(cat "$work/reader.err")"
[ "$(cut -f1,2 "$work/reader.read")" = "$(cut -f1,2 "$work/reader.single")" ] || fail "read and read --one-by-one differ"
expected=$(printf '%s\t%s\t\tdevice %s\tServed unit' "$id" "$inner_ip" "$id")
for wanted in "Served unit" "device,$id"; do
    found=$(timeout 30 "$reader" find "$wanted" --bind "$outer_ip" --broadcast "$broadcast" --wait 1 2>"$work/reader.err") || fail "find failed: $(cat "$work/reader.err")"
    [ "$found" = "$expected" ] || fail "find '$wanted' shows '$found', not '$expected'"
done
echo "ok: bacnet_reader finds (Who-Is, Who-Has) and reads the device"

# --- bacnet-stack -----------------------------------------------------------------------------
stack_bin=$(dirname "$stack_server")
missing=""
for program in bacwi bacwh bacrp bacrpm; do
    [ -x "$stack_bin/$program" ] || missing="$missing $program"
done
if [ -n "$missing" ]; then
    echo "skipped: the client programs of bacnet-stack are not built ($stack_bin lacks$missing)"
    exit 0
fi
stack() {
    BACNET_IP_PORT=47808 BACNET_IFACE=veth0 timeout 30 "$stack_bin/$@" 2>&1
}
found=$(stack bacwi "$id") || fail "bacwi failed: $found"
printf '%s\n' "$found" | grep -qE "^[[:space:]]*$id[[:space:]]" || fail "bacwi does not find device $id: $found"
found=$(stack bacwh "Heating valve") || fail "bacwh failed: $found"
printf '%s\n' "$found" | grep -q "analog-output 1 from device $id" || fail "bacwh gets no I-Have: $found"
found=$(stack bacrp "$id" device "$id" object-name) || fail "bacrp failed: $found"
printf '%s\n' "$found" | grep -q "Served unit" || fail "bacrp reads another name: $found"
found=$(stack bacrp "$id" analog-value 1 present-value) || fail "bacrp failed: $found"
printf '%s\n' "$found" | grep -q "22.0" || fail "bacrp reads another setpoint: $found"
found=$(stack bacrp "$id" analog-output 1 priority-array) || fail "bacrp failed: $found"
[ "$(printf '%s\n' "$found" | grep -o Null | wc -l)" -eq 16 ] || fail "bacrp reads another priority array: $found"
found=$(stack bacrpm "$id" analog-input 1 8) || fail "bacrpm failed: $found"
for text in "Supply air temperature" "degrees-celsius" "after the heating coil"; do
    printf '%s\n' "$found" | grep -q "$text" || fail "bacrpm ALL lacks '$text': $found"
done
found=$(stack bacrpm "$id" device "$id" 8) || fail "bacrpm of the device failed: $found"
printf '%s\n' "$found" | grep -qi "error" && fail "bacrpm ALL of the device has an error: $found"
echo "ok: bacnet-stack's bacwi, bacwh, bacrp and bacrpm find and read the device"
