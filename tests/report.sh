#!/usr/bin/env bash
# `bacnet_reader report` against bacnetio's simulated plant and the server of bacnet-stack, over IP. A relay (socat)
# stands between the reader and each device and writes down every datagram: all that the reader sends has to be a
# confirmed read (ReadProperty, ReadPropertyMultiple, ReadRange, GetEventInformation) or a SegmentACK. The report
# without --with-names holds no name, no instance and no address of the device.
#
# One part of tests/simulators.sh, which builds the example; it runs in a network namespace of its own, with a second
# one for the devices (as tests/devices.sh). MS/TP is in tests/mstp.sh.
#
# Usage: tests/report.sh
#   BACNET_SIMULATORS=DIR   the bacnetio simulators elsewhere
#   BACNET_STACK=DIR        bacnet-stack elsewhere (its bin/bacserv is used)
#   BACNET_READER=FILE      the built example
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib.sh
. "$root/tests/lib.sh"
reader=${BACNET_READER:-$root/bacnet_reader}
own_ip=10.78.0.2
relay_ip=10.78.0.3
device_ip=10.78.0.1

[ -x "$simulators/examples/simulated_plant" ] || fail "$simulators/examples/simulated_plant is missing; build the bacnetio simulators first"
[ -x "$stack_server" ] || fail "$stack_server is missing; build bacnet-stack first (set BACNET_STACK to its folder)"
require_tools unshare nsenter ip awk socat
[ -x "$reader" ] || fail "$reader is missing; run tests/simulators.sh, which builds it"
enter_namespace "$@"
start_work_dir

ip link set lo up
unshare -n sleep 200 &
holder=$!
remember_pid "$holder"
for _ in $(seq 50); do
    [ "$(readlink /proc/$holder/ns/net)" != "$(readlink /proc/$$/ns/net)" ] && break
    sleep 0.1
done
ip link add veth0 type veth peer name veth1
ip link set veth1 netns "$holder"
ip addr add "$own_ip/24" dev veth0
ip addr add "$relay_ip/24" dev veth0
ip link set veth0 up
nsenter -t "$holder" -n sh -c "ip link set lo up; ip addr add $device_ip/24 brd + dev veth1; ip link set veth1 up"

nsenter -t "$holder" -n timeout 150 "$simulators/examples/simulated_plant" "$device_ip" 47808 >"$work/plant.log" 2>&1 &
remember_pid "$!"
nsenter -t "$holder" -n env BACNET_IFACE=veth1 BACNET_IP_PORT=47811 timeout 150 "$stack_server" 3001 Stack-Server >"$work/stack.log" 2>&1 &
remember_pid "$!"

# relay NAME PORT: what is sent to relay_ip:PORT goes to the device, and every datagram is written to $work/NAME.wire
relay() {
    timeout 150 socat -x "UDP4-LISTEN:$2,bind=$relay_ip" "UDP4:$device_ip:$2" 2>"$work/$1.wire" &
    remember_pid "$!"
}

# report NAME PORT OPTIONS...: the report in $work/NAME.txt, the exit code in `status`
report() {
    local name=$1 port=$2
    shift 2
    status=0
    timeout 90 "$reader" report "$relay_ip" --bind "$own_ip" --port "$port" --pause 20 "$@" >"$work/$name.txt" 2>"$work/$name.err" || status=$?
}

# only_reads NAME: every datagram the reader sent through the relay of NAME is a read or a SegmentACK.
only_reads() {
    awk '
        /^[<>] / { sent = ($1 == ">"); next }
        sent && NF > 6 {
            count++
            kind = substr($7, 1, 1)
            if ($1 != "81" || $2 != "0a" || $5 != "01" || ($6 != "00" && $6 != "04")) bad = bad "\n" $0
            else if (kind == "4") acks++
            else if ($7 != "00" && $7 != "02") bad = bad "\n" $0
            else if ($10 != "0c" && $10 != "0e" && $10 != "1a" && $10 != "1d") bad = bad "\n" $0
        }
        END { if (bad != "" || count < 10) { printf "%d datagrams; not reads:%s\n", count, bad; exit 1 } print count, acks + 0 }
    ' "$work/$1.wire"
}

has() {
    grep -qF -- "$2" "$work/$1.txt" || fail "the report $1 lacks '$2': $(cat "$work/$1.txt" "$work/$1.err")"
}

lacks() {
    ! grep -qF -- "$2" "$work/$1.txt" || fail "the report $1 holds '$2'"
}

# wait_for PORT: until the device answers (the report ends after its first step when it does not)
wait_for() {
    for _ in $(seq 30); do
        timeout 20 "$reader" report "$device_ip" --bind "$own_ip" --port "$1" --objects 0 --pause 20 --limit 1 >"$work/wait" 2>/dev/null || true
        grep -q "^identify: ok" "$work/wait" && return 0
        sleep 0.2
    done
    fail "the device on port $1 does not answer: $(cat "$work/wait")"
}

wait_for 47808
wait_for 47811

relay plant 47808
report plant 47808
[ "$status" -eq 0 ] || fail "report of the plant ended with $status: $(cat "$work/plant.txt" "$work/plant.err")"
counts=$(only_reads plant) || fail "the plant: $counts"
for line in "identify: ok" "device object: ok" "object list, whole: ok" "object list, by index: ok" "the same, one ReadProperty each: ok" \
    "priority array: ok" "state texts: ok" "units: ok" "trend log, last records: ok" "schedule: ok" \
    "active alarms: refused by the device: the device does not take GetEventInformation" \
    "a property that does not exist: ok" "a long answer in segments: ok" "protocol-services-supported: " " 0 failed"; do
    has plant "$line"
done
[ "${counts#* }" -gt 0 ] || fail "the plant sent no segments: $counts"
for secret in AHU-01 1001 "$relay_ip" "$device_ip"; do lacks plant "$secret"; done
echo "ok: report of bacnetio's plant: every step, only reads on the wire (${counts% *} datagrams), nothing that names it"

relay named 47808
report named 47808 --with-names --output "$work/named.report"
[ "$status" -eq 0 ] && [ ! -s "$work/named.txt" ] || fail "report --output ended with $status: $(cat "$work/named.err")"
cp "$work/named.report" "$work/named.txt"
has named AHU-01
has named "device instance 1001"
report again 47808 --output "$work/named.report"
[ "$status" -eq 1 ] && grep -qF "is there already" "$work/again.err" || fail "report overwrote a file: $(cat "$work/again.err")"
cmp -s "$work/named.report" "$work/named.txt" || fail "the file of the first report changed"
echo "ok: --with-names and --output, which never overwrites without --overwrite"

relay stack 47811
report stack 47811
[ "$status" -eq 0 ] || fail "report of bacserv ended with $status: $(cat "$work/stack.txt" "$work/stack.err")"
counts=$(only_reads stack) || fail "bacserv: $counts"
for line in "identify: ok" "device object: ok" "object list, by index: ok" "active alarms: ok" "a property that does not exist: ok" \
    "a long answer in segments: skipped" " 0 failed"; do
    has stack "$line"
done
for secret in Stack-Server 3001 "$relay_ip" "$device_ip"; do lacks stack "$secret"; done
echo "ok: report of the server of bacnet-stack: only reads on the wire (${counts% *} datagrams), nothing that names it"

for many in 10.78.0.255 255.255.255.255 224.0.0.1; do
    if timeout 10 "$reader" report "$many" --bind "$own_ip" >"$work/many.txt" 2>"$work/many.err"; then fail "report took $many"; fi
    grep -q "report asks one device" "$work/many.err" || fail "report $many said: $(cat "$work/many.err")"
done
if timeout 60 "$reader" report "$device_ip" --bind "$own_ip" --port 47808 --objects 1 --output "$work/no-folder/report.txt" >"$work/kept.txt" 2>"$work/kept.err"; then
    fail "a report that could not be written ended with 0"
fi
has kept "identify: ok"
echo "ok: a broadcast address is refused, and a report that cannot be written to its file is shown"

status=0
timeout 60 "$reader" report "$device_ip" --bind "$own_ip" --port 47850 >"$work/silent.txt" 2>"$work/silent.err" || status=$?
[ "$status" -eq 1 ] || fail "a silent device ended with $status"
has silent "identify: failed: no answer"
lacks silent "device object"
echo "ok: a silent device ends the report after the first step"

timeout 60 "$reader" report "$device_ip" --bind "$own_ip" --port 47808 --pause 500 >"$work/stopped.txt" 2>"$work/stopped.err" &
program=$!
remember_pid "$program"
for _ in $(seq 100); do
    grep -q "identify: ok" "$work/stopped.err" 2>/dev/null && break
    sleep 0.1
done
# the signal goes to the reader, which `timeout` passes on
kill -INT "$program"
status=0
wait "$program" || status=$?
[ "$status" -eq 1 ] || fail "after Ctrl-C the report ended with $status: $(cat "$work/stopped.txt" "$work/stopped.err")"
has stopped "stopped: interrupted by Ctrl-C"
has stopped "stopped before the end"
echo "ok: Ctrl-C ends the report with what is known so far"
