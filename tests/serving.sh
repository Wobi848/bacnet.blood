#!/usr/bin/env bash
# The other way round: the device of this library (examples/device) is found and read by the clients of others.
#
# Everything runs in a network namespace of its own (`unshare -Urn`), with a second one joined by a veth pair: the
# device sits at 10.77.0.1 in the inner one, the clients at 10.77.0.2 in the outer one, so nothing reaches a real
# network and broadcasts really cross an interface.
#
#   bacnetio          scan finds it by broadcast; read lists its objects with names and values; write and release at
#                     a priority; a write of an input or outside the limits is refused; a multi-state value and output
#   bacnet_reader     the same with this library's client, and Who-Has by name and identifier; watch follows a value
#                     that is written, confirmed and unconfirmed; write-many (WritePropertyMultiple) up to the first
#                     refused write; watch --property (SubscribeCOVProperty) with an increment
#   bacnet-stack      its client programs (bacwi, bacwh, bacrp, bacrpm, bacwp, bacscov), a second implementation;
#                     optional, the part says what it skips when they are not built (docs/testing.md)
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
# a second address for a watcher, while the writer uses the first
watcher_ip=10.77.0.3
ip addr add "$watcher_ip/24" broadcast "$broadcast" dev veth0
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
for name in "Served unit" "Supply air temperature" "Supply air setpoint" "Heating valve" "Filter alarm" "Pump enable" "Fan" "Fan stage" "Operating mode"; do
    grep -q "$name" "$work/read.csv" || fail "bacnetio's list has no object '$name': $(cat "$work/read.csv")"
done
[ "$(wc -l <"$work/read.csv")" -eq 10 ] || fail "bacnetio lists other objects than the device has: $(cat "$work/read.csv")"
grep "Supply air setpoint" "$work/read.csv" | grep -q "22" || fail "bacnetio does not read the setpoint 22: $(cat "$work/read.csv")"
echo "ok: bacnetio read lists the device and its eight points with names and values"

net() {
    timeout 30 "$simulators/bacnetio" "$@" --address "$inner_ip" --interface "$outer_ip" --data-dir "$work/data" >"$work/write.txt" 2>&1
}
net write "$id" ao:1 42 --priority 8 || fail "bacnetio write of the valve failed: $(cat "$work/write.txt")"
net read "$id" --csv "$work/written.csv" || fail "bacnetio read after a write failed: $(cat "$work/write.txt")"
grep "Heating valve" "$work/written.csv" | grep -q "42" || fail "bacnetio does not read 42 from the valve: $(cat "$work/written.csv")"
grep -q "written: analog-output 1 = 42.0, now 42.0" "$work/device.log" || fail "the program was not told of the write: $(cat "$work/device.log")"
net release "$id" ao:1 --priority 8 || fail "bacnetio release failed: $(cat "$work/write.txt")"
grep -q "written: analog-output 1 = released, now 0.0" "$work/device.log" || fail "the program was not told of the release: $(cat "$work/device.log")"
echo "ok: bacnetio writes the valve at priority 8 and releases it"
if net write "$id" ai:1 42; then fail "bacnetio wrote an input: $(cat "$work/write.txt")"; fi
if net write "$id" av:1 99; then fail "bacnetio wrote above the limit: $(cat "$work/write.txt")"; fi
if grep -qE "written: analog-(input|value)" "$work/device.log"; then fail "a refused write was taken: $(cat "$work/device.log")"; fi
echo "ok: bacnetio writes of an input and above the limit are refused"

net write "$id" msv:1 3 || fail "bacnetio write of the mode failed: $(cat "$work/write.txt")"
grep -q "written: multi-state-value 1 = 3, now 3" "$work/device.log" || fail "the program was not told of the mode: $(cat "$work/device.log")"
net write "$id" mso:1 3 --priority 8 || fail "bacnetio write of the fan stage failed: $(cat "$work/write.txt")"
net release "$id" mso:1 --priority 8 || fail "bacnetio release of the fan stage failed: $(cat "$work/write.txt")"
grep -q "written: multi-state-output 1 = released, now 1" "$work/device.log" || fail "the program was not told of the released stage: $(cat "$work/device.log")"
if net write "$id" msv:1 4; then fail "bacnetio wrote a state that does not exist: $(cat "$work/write.txt")"; fi
echo "ok: bacnetio writes a multi-state value and output; a fourth of three states is refused"

# --- this library's client --------------------------------------------------------------------
found=$(timeout 30 "$reader" scan --bind "$outer_ip" --broadcast "$broadcast" --wait 1 2>"$work/reader.err") || fail "scan failed: $(cat "$work/reader.err")"
[ "$found" = "$(printf '%s\tServed unit\t%s\t' "$id" "$inner_ip")" ] || fail "bacnet_reader scan shows '$found' ($(cat "$work/reader.err"))"
timeout 30 "$reader" read "$inner_ip" --bind "$outer_ip" >"$work/reader.read" 2>"$work/reader.err" || fail "read failed: $(cat "$work/reader.err")"
[ "$(wc -l <"$work/reader.read")" -eq 9 ] || fail "bacnet_reader read lists: $(cat "$work/reader.read")"
grep -q "Heating valve" "$work/reader.read" || fail "bacnet_reader read has no heating valve: $(cat "$work/reader.read")"
timeout 30 "$reader" read "$inner_ip" --bind "$outer_ip" --one-by-one >"$work/reader.single" 2>"$work/reader.err" || fail "read --one-by-one failed: $(cat "$work/reader.err")"
[ "$(cut -f1,2 "$work/reader.read")" = "$(cut -f1,2 "$work/reader.single")" ] || fail "read and read --one-by-one differ"
expected=$(printf '%s\t%s\t\tdevice %s\tServed unit' "$id" "$inner_ip" "$id")
for wanted in "Served unit" "device,$id"; do
    found=$(timeout 30 "$reader" find "$wanted" --bind "$outer_ip" --broadcast "$broadcast" --wait 1 2>"$work/reader.err") || fail "find failed: $(cat "$work/reader.err")"
    [ "$found" = "$expected" ] || fail "find '$wanted' shows '$found', not '$expected'"
done
echo "ok: bacnet_reader finds (Who-Is, Who-Has) and reads the device"

# watch follows the setpoint while it is written twice; it leaves when its time is up
for confirmed in "" --unconfirmed; do
    "$reader" watch "$inner_ip" analog-value,1 --bind "$watcher_ip" --seconds 6 $confirmed >"$work/watch.out" 2>"$work/watch.err" &
    watcher=$!
    remember_pid "$watcher"
    sleep 2
    net write "$id" av:1 25 || fail "bacnetio write of the setpoint failed: $(cat "$work/write.txt")"
    sleep 2
    net write "$id" av:1 22 || fail "bacnetio write of the setpoint failed: $(cat "$work/write.txt")"
    wait "$watcher" || fail "watch $confirmed failed: $(cat "$work/watch.err")"
    for value in 22 25; do
        grep -qw "$value" "$work/watch.out" || fail "watch $confirmed did not see $value: $(cat "$work/watch.out" "$work/watch.err")"
    done
done
echo "ok: bacnet_reader watch is told of writes, unconfirmed and confirmed"

# write-many: two writes are done, the input is refused and ends the request, the last is not done
if timeout 30 "$reader" write-many "$inner_ip" analog-value,1=24 multi-state-value,1=1 analog-input,1=5 multi-state-output,1=2 --yes --bind "$outer_ip" >"$work/many.out" 2>&1; then
    fail "write-many with a write of an input ended well: $(cat "$work/many.out")"
fi
[ "$(grep -cw accepted "$work/many.out")" -eq 2 ] && grep -q "refused:" "$work/many.out" && grep -q "not done" "$work/many.out" \
    || fail "write-many does not tell what became of each write: $(cat "$work/many.out")"
grep -q "written: multi-state-value 1 = 1, now 1" "$work/device.log" || fail "what came before the refused write was not written: $(cat "$work/device.log")"
if grep -q "written: multi-state-output 1 = 2" "$work/device.log"; then fail "a write after the refused one was done: $(cat "$work/device.log")"; fi
net write "$id" av:1 22 || fail "bacnetio write of the setpoint failed: $(cat "$work/write.txt")"
echo "ok: bacnet_reader write-many stops at the refused write, and what came before is written"

# with an increment of 5 a step from 22 to 25 is not told, the step to 28 is
"$reader" watch "$inner_ip" analog-value,1 --property present-value --increment 5 --bind "$watcher_ip" --seconds 8 >"$work/watch.out" 2>"$work/watch.err" &
watcher=$!
remember_pid "$watcher"
sleep 2
net write "$id" av:1 25 || fail "bacnetio write of the setpoint failed: $(cat "$work/write.txt")"
sleep 2
net write "$id" av:1 28 || fail "bacnetio write of the setpoint failed: $(cat "$work/write.txt")"
wait "$watcher" || fail "watch --property failed: $(cat "$work/watch.err")"
grep -qw 22 "$work/watch.out" && grep -qw 28 "$work/watch.out" || fail "watch --property did not see 22 and 28: $(cat "$work/watch.out" "$work/watch.err")"
if grep -qw 25 "$work/watch.out"; then fail "watch --property was told a step below its increment: $(cat "$work/watch.out")"; fi
net write "$id" av:1 22 || fail "bacnetio write of the setpoint failed: $(cat "$work/write.txt")"
echo "ok: bacnet_reader watch --property follows the present value by its increment"

# --- bacnet-stack -----------------------------------------------------------------------------
stack_bin=$(dirname "$stack_server")
missing=""
for program in bacwi bacwh bacrp bacrpm bacwp bacscov; do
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

# bacwp: instance, object, property, priority (0 none), index (-1 none), tag (0 null, 4 real), value
found=$(stack bacwp "$id" analog-output 1 present-value 8 -1 4 33) || fail "bacwp failed: $found"
found=$(stack bacrp "$id" analog-output 1 present-value) || fail "bacrp failed: $found"
printf '%s\n' "$found" | grep -q "33.0" || fail "bacwp did not command the valve: $found"
found=$(stack bacwp "$id" analog-output 1 present-value 8 -1 0 0) || fail "bacwp release failed: $found"
found=$(stack bacrp "$id" analog-output 1 present-value) || fail "bacrp failed: $found"
printf '%s\n' "$found" | grep -q "^0.0" || fail "bacwp did not release the valve: $found"
echo "ok: bacnet-stack's bacwp writes and releases"

# each of these programs asks Who-Is first, and the device sends at most ten I-Am in a second
sleep 1
found=$(stack bacrp "$id" multi-state-value 1 state-text) || fail "bacrp failed: $found"
for text in Off Auto Manual; do
    printf '%s\n' "$found" | grep -q "$text" || fail "bacrp reads no state '$text': $found"
done
# tag 2: an unsigned number
found=$(stack bacwp "$id" multi-state-value 1 present-value 0 -1 2 2) || fail "bacwp failed: $found"
found=$(stack bacrp "$id" multi-state-value 1 present-value) || fail "bacrp failed: $found"
printf '%s\n' "$found" | grep -q "^2" || fail "bacwp did not write the mode: $found"
found=$(stack bacrpm "$id" multi-state-output 1 8) || fail "bacrpm failed: $found"
printf '%s\n' "$found" | grep -q "number-of-states: 3" || fail "bacrpm ALL of the fan stage lacks its states: $found"
printf '%s\n' "$found" | grep -qi "error" && fail "bacrpm ALL of the fan stage has an error: $found"
echo "ok: bacnet-stack's bacrp, bacrpm and bacwp read and write multi-state objects"

# bacscov follows the setpoint while this library's client writes it from the second address. It prints a line for
# every unconfirmed notification and none for a confirmed one (also not those of bacnet-stack's own server), so for
# confirmed only the subscription is checked; `watch` above has checked those notifications.
for confirmed in unconfirmed confirmed; do
    BACNET_IP_PORT=47808 BACNET_IFACE=veth0 timeout 6 stdbuf -oL "$stack_bin/bacscov" "$id" analog-value 1 7 "$confirmed" 60 >"$work/scov.$confirmed" 2>&1 &
    follower=$!
    remember_pid "$follower"
    sleep 2
    timeout 30 "$reader" write "$inner_ip" analog-value,1 27 --yes --bind "$watcher_ip" >"$work/write.txt" 2>&1 || fail "write failed: $(cat "$work/write.txt")"
    wait "$follower" || true
    grep -q "SubscribeCOV Acknowledged" "$work/scov.$confirmed" || fail "bacscov $confirmed is not acknowledged: $(cat "$work/scov.$confirmed")"
    timeout 30 "$reader" write "$inner_ip" analog-value,1 22 --yes --bind "$watcher_ip" >"$work/write.txt" 2>&1 || fail "write failed: $(cat "$work/write.txt")"
done
[ "$(grep -c "UCOV: Received Notification" "$work/scov.unconfirmed")" -eq 2 ] || fail "bacscov is not told the value and the write: $(cat "$work/scov.unconfirmed")"
echo "ok: bacnet-stack's bacscov subscribes and is notified"
