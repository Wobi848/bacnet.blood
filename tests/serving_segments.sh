#!/usr/bin/env bash
# Long answers in segments: the device of this library (examples/device with --max-apdu 50) is read by bacnetio and by
# bacnet_reader, and what goes over the wire is looked at.
#
# Everything runs in a network namespace of its own (`unshare -Urn`), with a second one joined by a veth pair: the
# device sits at 10.77.0.1 in the inner one. A relay (socat) at 10.77.0.3 stands between the client and the device and
# writes down every datagram: the answers of the device must hold segments of a ComplexACK, the client's datagrams
# SegmentACKs, and no Abort may pass. The client programs of bacnet-stack 1.8.0 take no segmented answers as built,
# so they are not used here.
#
# This is one part of tests/simulators.sh, which builds the programs and runs the parts side by side.
#
# Usage: tests/serving_segments.sh
#   BACNET_SIMULATORS=DIR   bacnetio elsewhere
#   BACNET_READER=FILE, BACNET_DEVICE=FILE   the built examples
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib.sh
. "$root/tests/lib.sh"
reader=${BACNET_READER:-$root/bacnet_reader}
device=${BACNET_DEVICE:-$root/bacnet_device}
client_ip=10.77.0.2
relay_ip=10.77.0.3
device_ip=10.77.0.1

[ -x "$simulators/bacnetio" ] || fail "$simulators/bacnetio is missing; build it first (set BACNET_SIMULATORS to its folder)"
require_tools unshare nsenter ip awk socat
[ -x "$reader" ] || fail "$reader is missing; run tests/simulators.sh, which builds it"
[ -x "$device" ] || fail "$device is missing; run tests/simulators.sh, which builds it"
enter_namespace "$@"
start_work_dir

ip link set lo up
unshare -n sleep 100 &
holder=$!
remember_pid "$holder"
for _ in $(seq 50); do
    [ "$(readlink /proc/$holder/ns/net)" != "$(readlink /proc/$$/ns/net)" ] && break
    sleep 0.1
done
ip link add veth0 type veth peer name veth1
ip link set veth1 netns "$holder"
ip addr add "$client_ip/24" brd + dev veth0
ip addr add "$relay_ip/24" brd + dev veth0
ip link set veth0 up
ip route add default dev veth0
nsenter -t "$holder" -n sh -c "ip link set lo up; ip addr add $device_ip/24 brd + dev veth1; ip link set veth1 up; ip route add default dev veth1"

nsenter -t "$holder" -n timeout 90 "$device" --bind "$device_ip" --broadcast 10.77.0.255 --vendor 260 --max-apdu 50 >"$work/device.log" 2>&1 &
remember_pid "$!"
for _ in $(seq 50); do
    grep -q "device 4321 at" "$work/device.log" && break
    sleep 0.1
done
grep -q "device 4321 at" "$work/device.log" || fail "the device did not start: $(cat "$work/device.log")"

# through_relay NAME COMMAND...: the command talks to the device through a relay that writes $work/NAME.wire
through_relay() {
    local name=$1 relay status=0
    shift
    timeout 40 socat -x "UDP4-LISTEN:47808,bind=$relay_ip" "UDP4:$device_ip:47808" 2>"$work/$name.wire" &
    relay=$!
    remember_pid "$relay"
    sleep 0.3
    timeout 30 "$@" >"$work/$name.txt" 2>"$work/$name.err" || status=$?
    kill "$relay" 2>/dev/null || true
    wait "$relay" 2>/dev/null || true
    [ "$status" -eq 0 ] || fail "$name failed: $(cat "$work/$name.txt" "$work/$name.err")"
}

# in_segments NAME: segments came, each was acknowledged, nothing was aborted
in_segments() {
    local segments acks
    segments=$(grep -c '^ 81 0a .. .. 01 04 3[8c]' "$work/$1.wire" || true)
    acks=$(grep -c '^ 81 0a .. .. 01 0[04] 4[02]' "$work/$1.wire" || true)
    [ "$segments" -ge 2 ] && [ "$acks" -ge "$segments" ] || fail "$1: $segments segments and $acks SegmentACKs: $(cat "$work/$1.txt")"
    if grep -q '^ 81 0a .. .. 01 0[04] 7[01]' "$work/$1.wire"; then fail "$1: an Abort passed: $(cat "$work/$1.wire")"; fi
}

through_relay reader "$reader" read "$relay_ip" --bind "$client_ip"
[ "$(wc -l <"$work/reader.txt")" -eq 9 ] && grep -q "Supply air temperature" "$work/reader.txt" && grep -q "Operating mode" "$work/reader.txt" \
    || fail "bacnet_reader read lists: $(cat "$work/reader.txt")"
in_segments reader
echo "ok: bacnet_reader reads the device in segments"

through_relay bacnetio "$simulators/bacnetio" read 4321 --address "$relay_ip" --interface "$client_ip" --data-dir "$work/data" --csv "$work/read.csv"
[ "$(wc -l <"$work/read.csv")" -eq 10 ] && grep -q "Supply air temperature" "$work/read.csv" && grep -q "Operating mode" "$work/read.csv" \
    || fail "bacnetio read lists: $(cat "$work/read.csv")"
in_segments bacnetio
echo "ok: bacnetio reads the device in segments"
