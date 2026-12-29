#!/usr/bin/env bash
# The checks of COV against both reference devices: bacnetio's simulated plant (device 1001, port 47808) and the server
# of bacnet-stack 1.8.0 (device 3001, port 47811). `bacnet_reader watch` subscribes to analog output 1; the changes are
# written from a second address of this side with `bacnet_reader write`.
#
# For each device, with confirmed and with unconfirmed notifications:
#   - watch writes the present value as it is, then the value written while it watches;
#   - without a change there is one line, also 8 seconds later (an unacknowledged notification would be sent again);
#   - with a lifetime of 4 seconds a change after 6 seconds still arrives: the subscription was renewed;
#   - watch ends after --seconds, or on SIGTERM, and says that it cancelled;
#   - after it ended nothing arrives at its address for a change. A watch that is killed cannot cancel: then something
#     does arrive, which shows that the check before it can fail.
#
# One property (SubscribeCOVProperty), `watch --property`:
#   - the plant: with --increment 5 a change of 2 is not reported and a larger one is, the subscription is renewed and
#     cancelled, confirmed and unconfirmed; without an increment the change of 2 is reported;
#   - bacnet-stack 1.8.0 does not have the service: watch says that the device rejects it, and subscribes to nothing.
#
# Everything runs in a network namespace of its own (`unshare -Urn`), in two: see tests/devices.sh. Only the simulators
# are written to; there is no other device on this network.
#
# Usage: tests/cov.sh   (the variables of tests/devices.sh say where the simulators are)
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib.sh
. "$root/tests/lib.sh"
reader=${BACNET_READER:-$root/bacnet_reader}
watcher_ip=10.77.0.2
writer_ip=10.77.0.3
inner_ip=10.77.0.1
object=analog-output,1

for program in $simulator_programs; do
    [ -x "$simulators/$program" ] || fail "$simulators/$program is missing; build the bacnetio simulators first (set BACNET_SIMULATORS to their folder)"
done
[ -x "$stack_server" ] || fail "$stack_server is missing; build bacnet-stack first (set BACNET_STACK to its folder)"
require_tools unshare nsenter ip socat ss
[ -x "$reader" ] || fail "$reader is missing; run tests/simulators.sh, which builds it"
enter_namespace "$@"

start_work_dir

# --- the two networks (as in tests/devices.sh) --------------------------------------------------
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
ip addr add "$watcher_ip/24" dev veth0
ip addr add "$writer_ip/24" dev veth0
ip link set veth0 up
nsenter -t "$holder" -n sh -c "ip link set lo up; ip addr add $inner_ip/24 dev veth1; ip link set veth1 up"

nsenter -t "$holder" -n timeout 200 "$simulators/examples/simulated_plant" "$inner_ip" 47808 >"$work/plant.log" 2>&1 &
remember_pid "$!"
nsenter -t "$holder" -n env BACNET_IP_PORT=47811 BACNET_IFACE=veth1 timeout 200 "$stack_server" 3001 Stack-3001 >"$work/stack.log" 2>&1 &
remember_pid "$!"
for _ in $(seq 50); do
    grep -q "Simulated device" "$work/plant.log" && nsenter -t "$holder" -n ss -uln | grep -q ":47811 " && break
    sleep 0.1
done
grep -q "Simulated device" "$work/plant.log" || fail "the simulated plant did not start: $(cat "$work/plant.log")"
nsenter -t "$holder" -n ss -uln | grep -q ":47811 " || fail "the server of bacnet-stack did not start: $(cat "$work/stack.log")"

# --- helpers ------------------------------------------------------------------------------------
# write_value PORT VALUE: written at priority 8 from the second address.
write_value() {
    timeout 20 "$reader" write "$inner_ip" "$object" "$2" --priority 8 --yes --bind "$writer_ip" --port "$1" >"$work/write.log" 2>&1 ||
        fail "writing $2 to port $1 failed: $(cat "$work/write.log")"
}

# wait_for FILE PATTERN WHAT
wait_for() {
    for _ in $(seq 80); do
        grep -q "$2" "$1" && return
        sleep 0.1
    done
    fail "$3; output: $(cat "$1"), errors: $(cat "$work/err")"
}

# start_watch PORT ARGS...: a watch in the background, its process in `watching`; waits for the first notification.
start_watch() {
    local port=$1
    shift
    : >"$work/out"
    "$reader" watch "$inner_ip" "$object" --bind "$watcher_ip" --port "$port" "$@" >"$work/out" 2>"$work/err" &
    watching=$!
    remember_pid "$watching"
    wait_for "$work/out" "^analog-output 1	present-value=" "watch gives no first notification (port $port $*)"
}

expect_cancelled() {
    local code=0
    wait "$watching" || code=$?
    [ "$code" -eq 0 ] || fail "watch ended with code $code: $(cat "$work/err")"
    grep -q "subscription cancelled" "$work/err" || fail "watch does not say it cancelled: $(cat "$work/err")"
}

# heard_after_the_watch PORT VALUE: the octets that arrive at the watcher's address within 2 seconds of a change.
heard_after_the_watch() {
    : >"$work/heard"
    timeout 2 socat -u "UDP4-RECV:$1,bind=$watcher_ip" - >"$work/heard" 2>/dev/null &
    local listener=$!
    for _ in $(seq 50); do
        ss -uln | grep -q "$watcher_ip:$1 " && break
        sleep 0.1
    done
    write_value "$1" "$2"
    wait "$listener" || true
    wc -c <"$work/heard"
}

# --- the checks ---------------------------------------------------------------------------------
for device in "1001 47808" "3001 47811"; do
    read -r id port <<<"$device"
    for kind in "" --unconfirmed; do
        label="device $id ${kind:-confirmed}"

        write_value "$port" 11
        start_watch "$port" --lifetime 4 --seconds 9 $kind
        write_value "$port" 22
        wait_for "$work/out" "present-value=22" "$label: a change does not arrive"
        sleep 6
        write_value "$port" 33
        wait_for "$work/out" "present-value=33" "$label: no change after the first lifetime, the subscription was not renewed"
        expect_cancelled
        [ "$(heard_after_the_watch "$port" 44)" -eq 0 ] || fail "$label: something arrives after the watch cancelled"

        start_watch "$port" $kind
        # a confirmed notification that is not acknowledged is sent again after some seconds
        sleep 8
        [ "$(wc -l <"$work/out")" -eq 1 ] || fail "$label: the first notification came more than once: $(cat "$work/out")"
        kill -TERM "$watching"
        expect_cancelled
        [ "$(heard_after_the_watch "$port" 55)" -eq 0 ] || fail "$label: something arrives after the watch was stopped with SIGTERM"
        echo "ok: $label: notified, renewed, cancelled"
    done

    start_watch "$port" --lifetime 30
    kill -KILL "$watching"
    wait "$watching" 2>/dev/null || true
    [ "$(heard_after_the_watch "$port" 66)" -gt 0 ] || fail "device $id: nothing arrives for a subscription that was left, so the checks of the cancellation show nothing"
    echo "ok: device $id: a subscription that is not cancelled goes on"
done

# --- one property -------------------------------------------------------------------------------
for kind in "" --unconfirmed; do
    label="device 1001, the present value alone, ${kind:-confirmed}"

    write_value 47808 11
    start_watch 47808 --property present-value --increment 5 --lifetime 4 --seconds 9 $kind
    write_value 47808 13
    sleep 1
    write_value 47808 30
    wait_for "$work/out" "present-value=30" "$label: a change above the increment does not arrive"
    ! grep -q "present-value=13" "$work/out" || fail "$label: a change below the increment is reported: $(cat "$work/out")"
    sleep 6
    write_value 47808 50
    wait_for "$work/out" "present-value=50" "$label: no change after the first lifetime, the subscription was not renewed"
    expect_cancelled
    [ "$(heard_after_the_watch 47808 66)" -eq 0 ] || fail "$label: something arrives after the watch cancelled"
    echo "ok: $label: increment kept, renewed, cancelled"
done

write_value 47808 11
start_watch 47808 --property 85 --seconds 4
write_value 47808 13
wait_for "$work/out" "present-value=13" "without an increment a change of 2 does not arrive"
expect_cancelled
echo "ok: device 1001: the property by its number, without an increment"

# refused PORT WHAT ARGS...: watch ends with code 1, writes no line and says WHAT
refused() {
    local port=$1 what=$2 code=0
    shift 2
    timeout 30 "$reader" watch "$inner_ip" "$object" --bind "$watcher_ip" --port "$port" --seconds 2 "$@" >"$work/out" 2>"$work/err" || code=$?
    [ "$code" -eq 1 ] || fail "watch $* at port $port ended with code $code: $(cat "$work/err")"
    [ ! -s "$work/out" ] || fail "watch $* at port $port writes a line: $(cat "$work/out")"
    grep -q -- "$what" "$work/err" || fail "watch $* at port $port does not say '$what': $(cat "$work/err")"
}

refused 47811 "rejected the request, reason 9" --property present-value
echo "ok: device 3001: SubscribeCOVProperty is refused with a reject"
refused 47808 "the device refused" --property 9999
refused 47808 "goes with --property" --increment 1
refused 47808 "a number of 0 or more" --property present-value --increment -1
echo "ok: an unknown property and unusable increments are refused"
