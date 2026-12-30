#!/usr/bin/env bash
# The alarms of the device of this library (examples/device --notify), seen by others.
#
# Everything runs in a network namespace of its own (`unshare -Urn`), with a second one joined by a veth pair: the
# device sits at 10.77.0.1 in the inner one, the clients at 10.77.0.2 and the recipient of the notifications at
# 10.77.0.3 in the outer one, so nothing reaches a real network.
#
#   bacnet_reader     events receives the notifications, confirmed (the device stops sending when answered) and
#                     unconfirmed; alarms lists them; acknowledge is accepted and told as an ack-notification
#   bacnetio          lists the same alarms with the same state and acknowledgement (GetEventInformation)
#   bacnet-stack      bacge (GetEventInformation) and bacackalarm (AcknowledgeAlarm); optional, the part says what it
#                     skips when they are not built (docs/testing.md)
#
# This is one part of tests/simulators.sh. It can be run alone once `bacnet_reader` and `bacnet_device` are built.
#
# Usage: tests/serving_alarms.sh   (the variables of tests/serving.sh)
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib.sh
. "$root/tests/lib.sh"
reader=${BACNET_READER:-$root/bacnet_reader}
device=${BACNET_DEVICE:-$root/bacnet_device}
outer_ip=10.77.0.2
watcher_ip=10.77.0.3
inner_ip=10.77.0.1
broadcast=10.77.0.255
web=http://127.0.0.1:8081/api
id=4321
object=analog-value,1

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
ip addr add "$watcher_ip/24" broadcast "$broadcast" dev veth0
ip link set veth0 up
ip route add default dev veth0
nsenter -t "$holder" -n sh -c "ip link set lo up; ip addr add $inner_ip/24 broadcast $broadcast dev veth1; ip link set veth1 up; ip route add default dev veth1"

# start_device INSTANCE PORT OPTION: a device that tells its alarms to the watcher
start_device() {
    nsenter -t "$holder" -n timeout 100 "$device" --bind "$inner_ip" --broadcast "$broadcast" --vendor 260 --instance "$1" --port "$2" "$3" "$watcher_ip" >"$work/device-$1.log" 2>&1 &
    remember_pid "$!"
    for _ in $(seq 50); do
        grep -q "device $1 at" "$work/device-$1.log" && return 0
        sleep 0.1
    done
    fail "the device did not start: $(cat "$work/device-$1.log")"
}

# listen PORT FILE SECONDS: bacnet_reader events in the background, for the process the device names
listen() {
    "$reader" events "$inner_ip" --process 7 --seconds "$3" --bind "$watcher_ip" --port "$1" >"$2" 2>"$2.err" &
    listening=$!
    remember_pid "$listening"
    for _ in $(seq 50); do
        ss -uln | grep -q "$watcher_ip:$1 " && return 0
        sleep 0.1
    done
    fail "events does not listen: $(cat "$2.err")"
}

# run_reader PORT ARGS...: a command of the reader against the device; output in $work/out and $work/err
run_reader() {
    local port=$1 command=$2
    shift 2
    timeout 30 "$reader" "$command" "$inner_ip" "$@" --bind "$outer_ip" --port "$port" >"$work/out" 2>"$work/err"
}

write_to() { run_reader "$1" write "$2" "$3" --yes || fail "writing $3 to $2 failed: $(cat "$work/err")"; }

start_device "$id" 47808 --notify

# --- confirmed notifications, the reader ---------------------------------------------------------
run_reader 47808 alarms || fail "alarms failed: $(cat "$work/err")"
[ ! -s "$work/out" ] || fail "nothing is in alarm yet: $(cat "$work/out")"
listen 47808 "$work/events" 8
write_to 47808 "$object" 29.5
sleep 1
run_reader 47808 alarms || fail "alarms failed: $(cat "$work/err")"
grep -q "^analog-value 1	high-limit	.*	unacknowledged: to-off-normal	Supply air setpoint$" "$work/out" || fail "the alarm is not listed: $(cat "$work/out")"

# bacnetio lists the same
timeout 40 "$simulators/bacnetio" --no-browser --web-port 8081 --data-dir "$work/web" >"$work/web.log" 2>&1 &
server=$!
remember_pid "$server"
for _ in $(seq 50); do
    curl -s "$web/info" >/dev/null && break
    sleep 0.1
done
curl -s -X POST "$web/scan" -H 'content-type: application/json' \
    -d "{\"interface\":\"$outer_ip\",\"port\":47808,\"address\":\"$inner_ip:47808\",\"sweep\":false}" >/dev/null || fail "bacnetio did not take the search"
for _ in $(seq 100); do
    curl -s "$web/devices" | grep -q "\"instance\":$id," && break
    sleep 0.1
done
theirs=$(curl -sf "$web/devices/$id/alarms" | jq -r '.[] | "\(.type) \(.instance) \(.state) \(.unacknowledged)"') || fail "bacnetio could not read the alarms"
[ "$theirs" = "2 1 high limit true" ] || fail "bacnetio lists '$theirs'"
kill "$server" 2>/dev/null || true
wait "$server" 2>/dev/null || true
echo "ok: bacnet_reader alarms and bacnetio list the alarm of the device"

run_reader 47808 acknowledge "$object" --name Tester --yes || fail "acknowledge failed: $(cat "$work/err")"
grep -q "^accepted$" "$work/out" && grep -q "^after	high-limit, acknowledged$" "$work/out" || fail "the acknowledgement is not accepted: $(cat "$work/out")"
wait "$listening" || fail "events failed: $(cat "$work/events.err")"
grep -q "high-limit" "$work/events" || fail "no notification of the alarm arrived: $(cat "$work/events" "$work/events.err")"
grep -q "ack-notification" "$work/events" || fail "the acknowledgement is not told: $(cat "$work/events")"
[ "$(wc -l <"$work/events")" -eq 2 ] || fail "two notifications are expected, each once (the answered ones are not sent again): $(cat "$work/events")"
echo "ok: bacnet_reader events is told the alarm and the acknowledgement, confirmed, once each"

write_to 47808 "$object" 22
sleep 1
run_reader 47808 acknowledge "$object" --name Tester --yes || fail "acknowledging the return to normal failed: $(cat "$work/err")"
grep -q "^after	no longer listed$" "$work/out" || fail "the return to normal is still listed: $(cat "$work/out")"
echo "ok: the return to normal is listed and acknowledged"

# --- binary and multi-state, unconfirmed notifications ---------------------------------------
start_device 4322 47809 --notify-unconfirmed
listen 47809 "$work/plain" 5
write_to 47809 binary-value,1 0
write_to 47809 multi-state-value,1 3
wait "$listening" || fail "events failed: $(cat "$work/plain.err")"
grep -q "binary-value 1.*off-normal" "$work/plain" && grep -q "multi-state-value 1.*off-normal" "$work/plain" || fail "the unconfirmed notifications did not arrive: $(cat "$work/plain" "$work/plain.err")"
[ "$(wc -l <"$work/plain")" -eq 2 ] || fail "two notifications are expected: $(cat "$work/plain")"
echo "ok: bacnet_reader events is told unconfirmed of a binary and a multi-state value"

# --- bacnet-stack -----------------------------------------------------------------------------
stack_bin=$(dirname "$stack_server")
if [ ! -x "$stack_bin/bacge" ] || [ ! -x "$stack_bin/bacackalarm" ]; then
    echo "skipped: the alarm clients of bacnet-stack are not built ($stack_bin lacks bacge or bacackalarm)"
    exit 0
fi
stack() {
    BACNET_IP_PORT=47808 BACNET_IFACE=veth0 timeout 30 "$stack_bin/$@" 2>&1
}
write_to 47808 "$object" 29.5
sleep 1
found=$(stack bacge "$id") || fail "bacge failed: $found"
printf '%s\n' "$found" | grep -qE "^$id[[:space:]]+2[[:space:]]+1[[:space:]]+HL" || fail "bacge does not list the alarm: $found"
echo "ok: bacnet-stack's bacge lists the alarm"
# device process type instance state time-stamp source ack-time: the time stamp is the sequence number of the list
run_reader 47808 alarms || fail "alarms failed: $(cat "$work/err")"
stamp=$(awk -F'\t' '$1 == "analog-value 1" { sub(/^#/, "", $3); print $3 }' "$work/out")
[ -n "$stamp" ] || fail "no time stamp in the list: $(cat "$work/out")"
ack=$(stack bacackalarm "$id" 7 analog-value 1 high-limit "$stamp" Tester 1) || fail "bacackalarm failed: $ack"
run_reader 47808 alarms || fail "alarms failed: $(cat "$work/err")"
grep -q "^analog-value 1	high-limit	.*	acknowledged	" "$work/out" || fail "bacackalarm did not acknowledge (stamp $stamp): $ack / $found / $(cat "$work/out")"
echo "ok: bacnet-stack's bacackalarm acknowledges it"
