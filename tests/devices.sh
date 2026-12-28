#!/usr/bin/env bash
# The checks against the simulated devices: starts the simulated plant (device 1001 "AHU-01", port 47808) and the
# simulated controller (device 21, port 47809) from bacnetio's examples, and checks that
# `bacnet_reader scan` and `bacnet_reader read` show what `bacnetio` shows for the same devices.
#
# Everything runs in a network namespace of its own (`unshare -Urn`), so nothing reaches a real
# network. The namespace holds a second one, joined by a veth pair: the simulators sit at
# 10.77.0.1 in the inner one, bacnet_reader and bacnetio at 10.77.0.2 in the outer one. Two
# namespaces are needed because bacnetio refuses loopback adapters, and because the simulators
# answer only when a packet really crosses an interface.
#
# How the objects are compared (bacnetio's CSV against bacnet_reader's tab-separated lines):
#   - the object type and instance, and the name, must be equal, in the same order;
#   - an empty value must be empty on both sides;
#   - analog inputs and outputs may differ by up to 1.0, because the plant's values move with time;
#   - other numbers (including "35" against "35.0") must be equal as numbers;
#   - binary inputs, outputs and values: bacnetio says inactive/active, bacnet_reader prints the enumeration 0/1;
#   - bit strings, octet strings, credential data inputs and colours, which bacnetio does not show or shows
#     in part: only the form of bacnet_reader's value is checked ("bits 0101", "0x" and hex digits, not
#     empty, two numbers); a time is compared without its hundredths;
#   - multi-state objects: bacnetio prints the state text, bacnet_reader the state number, so only
#     "bacnet_reader shows a state number (a whole number from 1 up) and bacnetio shows some text, which
#     is not a "(not supported ..." note" is compared;
#   - the unit column of the CSV is not compared: bacnet_reader does not read units.
# The comparison is itself tested: a doctored list must be refused.
#
# A second reference device is the server of bacnet-stack 1.8.0 (C), run as a program (device 3001,
# port 47811): scan, read and ReadPropertyMultiple against it, compared with bacnetio. Its answer to
# a request that does not fit one APDU is an Abort for "segmentation not supported", also in the build
# that `make server-segmentation` makes, so it exercises the fallbacks (a smaller request, then one
# property at a time) and not the putting together of segments, which the plant's checks and the unit tests cover.
#
# The plant (bacnetio's server of rusty-bacnet) sends segmented answers when `read --max-apdu 50` makes
# its answers too big for one APDU, which proves the putting together of segments against code that is
# not ours; the lists must equal the unsegmented read's, and the packets on the interface must show the segments.
#
# `read` is also run in each of its modes (--batch 1, --batch with more objects than fit one answer,
# --one-by-one): the lists must be equal, and the number of requests is counted on the interface.
#
# The devices have ports of their own, so the checks of one device run beside those of the others
# (each group writes a log of its own, shown in order at the end). The whole run takes well under a minute.
#
# This is one part of tests/simulators.sh, which builds the example and runs the parts side by side,
# each in a network namespace of its own. It can be run alone once `bacnet_reader` is built.
#
# Usage: tests/devices.sh
#   BACNET_SIMULATORS=DIR   the bacnetio simulators elsewhere
#   BACNET_STACK=DIR        bacnet-stack elsewhere (its bin/bacserv is used)
#   BACNET_READER=FILE      the built example
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib.sh
. "$root/tests/lib.sh"
reader=${BACNET_READER:-$root/bacnet_reader}
outer_ip=10.77.0.2
inner_ip=10.77.0.1
inner_broadcast=10.77.0.255
value_drift=1.0

for program in $simulator_programs; do
    [ -x "$simulators/$program" ] || fail "$simulators/$program is missing; build the bacnetio simulators first (set BACNET_SIMULATORS to their folder)"
done
[ -x "$stack_server" ] || fail "$stack_server is missing; build bacnet-stack first (set BACNET_STACK to its folder)"
require_tools unshare nsenter ip awk socat ss
[ -x "$reader" ] || fail "$reader is missing; run tests/simulators.sh, which builds it"
enter_namespace "$@"

start_work_dir

# --- the two networks -------------------------------------------------------------------------
ip link set lo up
unshare -n sleep 300 &
holder=$!
remember_pid "$holder"
for _ in $(seq 50); do
    [ "$(readlink /proc/$holder/ns/net)" != "$(readlink /proc/$$/ns/net)" ] && break
    sleep 0.1
done
ip link add veth0 type veth peer name veth1
ip link set veth1 netns "$holder"
ip addr add "$outer_ip/24" dev veth0
ip link set veth0 up
nsenter -t "$holder" -n sh -c "ip link set lo up; ip addr add $inner_ip/24 dev veth1; ip link set veth1 up"

# `timeout` ends a simulator that survives a failed cleanup, and passes our kill on to it.
nsenter -t "$holder" -n timeout 120 "$simulators/examples/simulated_plant" "$inner_ip" 47808 >"$work/plant.log" 2>&1 &
remember_pid "$!"
nsenter -t "$holder" -n timeout 120 "$simulators/examples/simulated_controller" "$inner_ip" 47809 >"$work/controller.log" 2>&1 &
remember_pid "$!"
# the server of bacnet-stack takes its port and interface from the environment
nsenter -t "$holder" -n env BACNET_IP_PORT=47811 BACNET_IFACE=veth1 timeout 120 "$stack_server" 3001 Stack-3001 >"$work/stack.log" 2>&1 &
remember_pid "$!"
for _ in $(seq 50); do
    grep -q "Simulated device" "$work/plant.log" && grep -q "Simulated controller" "$work/controller.log" && break
    sleep 0.1
done
grep -q "Simulated device" "$work/plant.log" || fail "the simulated plant did not start: $(cat "$work/plant.log")"
grep -q "Simulated controller" "$work/controller.log" || fail "the simulated controller did not start: $(cat "$work/controller.log")"
for _ in $(seq 50); do
    nsenter -t "$holder" -n ss -uln | grep -q ":47811 " && break
    sleep 0.1
done
nsenter -t "$holder" -n ss -uln | grep -q ":47811 " || fail "the server of bacnet-stack did not start: $(cat "$work/stack.log")"

. "$root/tests/compare_objects.sh"

# --- the checks -------------------------------------------------------------------------------
check_device() {
    local id=$1 port=$2 name=$3
    local csv="$work/$id.csv" mine="$work/$id.mine"
    timeout 30 "$simulators/bacnetio" read "$id" --address "$inner_ip" --port "$port" --interface "$outer_ip" \
        --data-dir "$work/data-$id" --csv "$csv" >/dev/null 2>&1 || fail "bacnetio could not read device $id"
    [ "$(wc -l <"$csv")" -gt 1 ] || fail "bacnetio read no objects of device $id"

    timeout 30 "$reader" read "$inner_ip" --bind "$outer_ip" --port "$port" >"$mine" 2>"$work/$id.err" \
        || fail "bacnet_reader read failed for device $id: $(cat "$work/$id.err")"
    compare_objects "$mine" "$csv" >"$work/$id.diff" || fail "device $id differs from bacnetio:
$(head -20 "$work/$id.diff")"
    grep -q "^device $id	$name	" "$mine" || fail "device $id: the device object is not listed as $name"

    # the comparison must refuse a list that differs
    sed '2s/\t[^\t]*\t/\tchanged name\t/' "$mine" >"$work/$id.doctored"
    if compare_objects "$work/$id.doctored" "$csv" >/dev/null; then fail "the comparison does not notice a changed name"; fi
    sed '3d' "$mine" >"$work/$id.short"
    if compare_objects "$work/$id.short" "$csv" >/dev/null; then fail "the comparison does not notice a missing object"; fi

    echo "ok: device $id ($name): $(($(wc -l <"$csv") - 1)) objects, names and values agree with bacnetio"
}

check_scan() {
    local id=$1 port=$2 name=$3
    local found
    # one device asked at its address ...
    found=$(timeout 30 "$reader" scan --target "$inner_ip" --unicast --bind "$outer_ip" --port "$port" --wait 1 2>"$work/scan-$id.err") \
        || fail "bacnet_reader scan failed: $(cat "$work/scan-$id.err")"
    [ "$found" = "$(printf '%s\t%s\t%s\t' "$id" "$name" "$inner_ip")" ] || fail "scan of $inner_ip:$port shows '$found'"
    grep -q "^1 device" "$work/scan-$id.err" || fail "scan did not count its device on stderr: $(cat "$work/scan-$id.err")"
    # ... must be the device bacnetio finds there
    timeout 30 "$simulators/bacnetio" scan --interface "$outer_ip" --port "$port" --data-dir "$work/data-scan-$id" >"$work/bacnetio-scan-$id.txt" 2>&1 || true
    awk -v id="$id" -v ip="$inner_ip" -v port="$port" '$1 == id && ($2 == ip || $2 == ip ":" port) { found = 1 } END { exit !found }' "$work/bacnetio-scan-$id.txt" \
        || fail "bacnetio does not find device $id at $inner_ip: $(cat "$work/bacnetio-scan-$id.txt")"
    echo "ok: scan finds device $id ($name) at $inner_ip, as bacnetio does"
}

# Who-Has: the device that has an object is found by its name and by its identifier, and a name that no device
# has finds nothing. The device answers as the independent implementation does.
check_find() {
    local id=$1 port=$2 name=$3 found expected
    expected=$(printf '%s\t%s\t\tdevice %s\t%s' "$id" "$inner_ip" "$id" "$name")
    found=$(timeout 30 "$reader" find "$name" --target "$inner_ip" --unicast --broadcast "$inner_broadcast" --bind "$outer_ip" --port "$port" --wait 1 2>"$work/find-$id.err") \
        || fail "find by name failed for device $id: $(cat "$work/find-$id.err")"
    [ "$found" = "$expected" ] || fail "find '$name' shows '$found', not '$expected' ($(cat "$work/find-$id.err"))"
    found=$(timeout 30 "$reader" find "device,$id" --target "$inner_ip" --unicast --broadcast "$inner_broadcast" --bind "$outer_ip" --port "$port" --wait 1 2>"$work/find-$id.err") \
        || fail "find by identifier failed for device $id: $(cat "$work/find-$id.err")"
    [ "$found" = "$expected" ] || fail "find device,$id shows '$found', not '$expected' ($(cat "$work/find-$id.err"))"
    found=$(timeout 30 "$reader" find "no such object" --target "$inner_ip" --unicast --broadcast "$inner_broadcast" --bind "$outer_ip" --port "$port" --wait 1 2>"$work/find-$id.err") \
        || fail "find of a missing object failed for device $id: $(cat "$work/find-$id.err")"
    [ -z "$found" ] || fail "find of a name that no device has shows '$found'"
    grep -q "^0 device" "$work/find-$id.err" || fail "find of a missing object did not count 0 devices: $(cat "$work/find-$id.err")"
    echo "ok: find asks device $id ($name) for its name and its identifier and gets it, and nothing for an object it lacks"
}

. "$root/tests/broadcasts.sh"

# `read` in each of its modes lists the same objects: the default (the object list in one read, the
# names and values 20 objects at a time), a batch of 1 (one object per request), a batch of more
# objects than one answer holds (the request is halved when the device cannot answer it, or its
# answer comes in segments), and one property per request.
check_read_modes() {
    local id=$1 port=$2 mode
    timeout 30 "$reader" read "$inner_ip" --bind "$outer_ip" --port "$port" >"$work/$id.default" 2>/dev/null || fail "read of device $id failed"
    for mode in "--batch 1" "--batch 500" "--one-by-one"; do
        # shellcheck disable=SC2086
        timeout 60 "$reader" read "$inner_ip" --bind "$outer_ip" --port "$port" $mode >"$work/$id.mode" 2>"$work/$id.mode.err" \
            || fail "read $mode of device $id failed: $(cat "$work/$id.mode.err")"
        diff -q "$work/$id.default" "$work/$id.mode" >/dev/null || fail "read $mode of device $id lists something else than read:
$(diff "$work/$id.default" "$work/$id.mode" | head -10)"
    done
    echo "ok: device $id: read, read --batch 1, --batch 500 and --one-by-one list the same objects"
}

group() {
    local name=$1
    shift
    ( "$@" ) >"$work/group-$name.log" 2>&1 &
    group_pids+=("$!")
    group_names+=("$name")
}

plant_checks() {
    check_device 1001 47808 AHU-01
    check_scan 1001 47808 AHU-01
    check_broadcast_scan
    check_broadcast_answer
    check_warning_without_broadcast
    check_directed_broadcast
    check_silence
    check_port_not_shared
    check_other_network_not_heard
    check_read_without_broadcast_listener
    check_read_modes 1001 47808
}

controller_checks() {
    check_device 21 47809 'DDC_#21'
    check_scan 21 47809 'DDC_#21'
    check_find 21 47809 'DDC_#21'
    check_read_modes 21 47809
}

stack_checks() {
    check_device 3001 47811 Stack-3001
    check_scan 3001 47811 Stack-3001
    check_find 3001 47811 Stack-3001
    check_read_modes 3001 47811
}

group_pids=()
group_names=()
group plant plant_checks
group controller controller_checks
group stack stack_checks
failed=""
for index in "${!group_pids[@]}"; do
    wait "${group_pids[$index]}" || failed="$failed ${group_names[$index]}"
done
for name in "${group_names[@]}"; do
    cat "$work/group-$name.log"
done
[ -z "$failed" ] || fail "checks of these devices failed:$failed"

# The requests a read needs, counted as the packets that leave the interface, which is quiet now that
# the groups are done. The first request of a read finds out which device is there.
count_requests() {
    ip -s link show veth0 | awk '/TX:/ { getline; print $2 }'
}

check_request_counts() {
    local id=$1 port=$2 objects=$3 before few many
    before=$(count_requests)
    timeout 30 "$reader" read "$inner_ip" --bind "$outer_ip" --port "$port" >/dev/null 2>&1 || fail "read of device $id failed"
    few=$(($(count_requests) - before))
    before=$(count_requests)
    timeout 60 "$reader" read "$inner_ip" --bind "$outer_ip" --port "$port" --one-by-one >/dev/null 2>&1 || fail "read --one-by-one of device $id failed"
    many=$(($(count_requests) - before))
    [ "$many" -ge $((objects * 3)) ] || fail "read --one-by-one of device $id sent $many requests for $objects objects, fewer than three per object"
    [ $((few * 10)) -le "$many" ] || fail "read of device $id sent $few requests, not a tenth of the $many of read --one-by-one"
    echo "ok: device $id ($objects objects): read sends $few requests, read --one-by-one $many"
}

check_request_counts 1001 47808 26
check_request_counts 21 47809 181
check_request_counts 3001 47811 72

# The plant (Segmentation::BOTH) sends an answer larger than the maximum APDU of the request in
# segments, a window of 1: an independent proof of the segment code. The same objects must come as
# in the unsegmented read, and the interface must show the segments: more packets from the plant,
# and a SegmentACK from the reader for each, which the unsegmented read does not send.
count_received() {
    ip -s link show veth0 | awk '/RX:/ { getline; print $2 }'
}

check_segments_of_plant() {
    local sent_before received_before sent_whole received_whole sent_segmented received_segmented
    sent_before=$(count_requests)
    received_before=$(count_received)
    timeout 30 "$reader" read "$inner_ip" --bind "$outer_ip" --port 47808 >"$work/plant.whole" 2>/dev/null || fail "read of the plant failed"
    sent_whole=$(($(count_requests) - sent_before))
    received_whole=$(($(count_received) - received_before))
    sent_before=$(count_requests)
    received_before=$(count_received)
    timeout 60 "$reader" read "$inner_ip" --bind "$outer_ip" --port 47808 --max-apdu 50 >"$work/plant.segmented" 2>"$work/plant.segmented.err" \
        || fail "read --max-apdu 50 of the plant failed: $(cat "$work/plant.segmented.err")"
    sent_segmented=$(($(count_requests) - sent_before))
    received_segmented=$(($(count_received) - received_before))
    diff -q "$work/plant.whole" "$work/plant.segmented" >/dev/null || fail "the plant's objects differ when its answers come in segments:
$(diff "$work/plant.whole" "$work/plant.segmented" | head -10)"
    [ "$received_segmented" -gt $((received_whole + 10)) ] || fail "no segments came from the plant: $received_segmented packets against $received_whole"
    [ "$sent_segmented" -gt $((sent_whole + 10)) ] || fail "the reader sent no SegmentACKs: $sent_segmented packets against $sent_whole"
    echo "ok: the plant's answers in segments (--max-apdu 50) give the same objects: $received_segmented packets came (against $received_whole), $sent_segmented went (against $sent_whole)"
}

check_segments_of_plant
