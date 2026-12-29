#!/usr/bin/env bash
# The checks of restarting and silencing a device against both reference devices: bacnetio's simulated plant (device 1001,
# port 47808) and the server of bacnet-stack 1.8.0 (device 3001, port 47811).
#
# Whether a device is silent shows at a subscription: it takes one (SubscribeCOV) and reports the value at once, and a
# silenced device takes it and reports nothing. That it still answers is read by `bacnetio read`, an independent
# implementation.
#
#   - `silence`, `wake` and `restart` without --yes change nothing;
#   - `silence --minutes 1` (disable-initiation) is accepted, the device reports nothing and still answers bacnetio; `wake`
#     brings the notifications back;
#   - a silencing that is not ended runs out by itself after its minute;
#   - `silence --all` (the withdrawn disable) is refused by both devices, which go on reporting;
#   - bacnet-stack takes a warmstart and a coldstart, the warmstart ends a silencing; it refuses a wrong password, which
#     appears in no output; bacnetio's plant refuses every restart.
# The devices are left as they were: talking.
#
# Everything runs in a network namespace of its own (`unshare -Urn`), in two: see tests/devices.sh. Only the simulators
# are restarted and silenced; there is no other device on this network.
#
# Usage: tests/managing.sh   (the variables of tests/devices.sh say where the simulators are)
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib.sh
. "$root/tests/lib.sh"
reader=${BACNET_READER:-$root/bacnet_reader}
outer_ip=10.77.0.2
inner_ip=10.77.0.1
# the password of bacnet-stack's server; the plant of bacnetio asks for none
password=filister

for program in $simulator_programs; do
    [ -x "$simulators/$program" ] || fail "$simulators/$program is missing; build the bacnetio simulators first (set BACNET_SIMULATORS to their folder)"
done
[ -x "$stack_server" ] || fail "$stack_server is missing; build bacnet-stack first (set BACNET_STACK to its folder)"
require_tools unshare nsenter ip ss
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
ip addr add "$outer_ip/24" dev veth0
ip link set veth0 up
nsenter -t "$holder" -n sh -c "ip link set lo up; ip addr add $inner_ip/24 dev veth1; ip link set veth1 up"

nsenter -t "$holder" -n timeout 150 "$simulators/examples/simulated_plant" "$inner_ip" 47808 >"$work/plant.log" 2>&1 &
remember_pid "$!"
nsenter -t "$holder" -n env BACNET_IP_PORT=47811 BACNET_IFACE=veth1 timeout 150 "$stack_server" 3001 Stack-3001 >"$work/stack.log" 2>&1 &
remember_pid "$!"
for _ in $(seq 50); do
    grep -q "Simulated device" "$work/plant.log" && nsenter -t "$holder" -n ss -uln | grep -q ":47811 " && break
    sleep 0.1
done
grep -q "Simulated device" "$work/plant.log" || fail "the simulated plant did not start: $(cat "$work/plant.log")"
nsenter -t "$holder" -n ss -uln | grep -q ":47811 " || fail "the server of bacnet-stack did not start: $(cat "$work/stack.log")"

# --- helpers ------------------------------------------------------------------------------------
# run_reader PORT COMMAND ARGS...: the output is in $work/out and $work/err, the exit code in $code; all of it is kept in
# $work/all to look for the password at the end
run_reader() {
    local port=$1 command=$2
    shift 2
    code=0
    timeout 30 "$reader" "$command" "$inner_ip" "$@" --bind "$outer_ip" --port "$port" >"$work/out" 2>"$work/err" || code=$?
    cat "$work/out" "$work/err" >>"$work/all"
}

# order PORT WHAT COMMAND ARGS...: the command is accepted
order() {
    local port=$1 what=$2
    shift 2
    run_reader "$port" "$@" --password "$password" --yes
    [ "$code" -eq 0 ] && grep -q "^accepted" "$work/out" || fail "$what: not accepted: $(cat "$work/out" "$work/err")"
}

# refused PORT WHAT ERROR COMMAND ARGS...: the device refuses the command with ERROR
refused() {
    local port=$1 what=$2 error=$3
    shift 3
    run_reader "$port" "$@" --yes
    [ "$code" -ne 0 ] && grep -q "$error" "$work/err" || fail "$what: not refused with $error: $(cat "$work/out" "$work/err")"
}

# reports PORT: whether the device reports the value of its analog input 1 to a new subscription
reports() {
    run_reader "$1" watch analog-input,1 --seconds 2
    [ "$code" -eq 0 ] || fail "watching port $1 failed: $(cat "$work/err")"
    grep -q "present-value=" "$work/out"
}

answers_bacnetio() {
    timeout 30 "$simulators/bacnetio" read "$1" --address "$inner_ip" --port "$2" --interface "$outer_ip" \
        --data-dir "$work/data-$1" >"$work/read" 2>&1 && grep -q "Device $1 " "$work/read" || fail "$3: bacnetio cannot read device $1: $(cat "$work/read")"
}

devices="1001:47808 3001:47811"

# --- silencing and waking -------------------------------------------------------------------------
for device in $devices; do
    id=${device%:*}
    port=${device#*:}
    label="device $id"
    reports "$port" || fail "$label reports nothing before anything was done"

    run_reader "$port" silence --minutes 1
    [ "$code" -eq 0 ] && grep -q "^will send" "$work/out" && grep -q "nothing was sent" "$work/err" || fail "$label: the dry run: $(cat "$work/out" "$work/err")"
    reports "$port" || fail "$label: a dry run silenced it"

    order "$port" "$label: silence" silence --minutes 1
    ! reports "$port" || fail "$label reports although it was silenced"
    answers_bacnetio "$id" "$port" "$label, silenced"
    order "$port" "$label: wake" wake
    reports "$port" || fail "$label reports nothing after it was woken"

    run_reader "$port" silence --minutes 1 --all --password "$password" --yes
    [ "$code" -ne 0 ] && grep -q "service-request-denied" "$work/err" || fail "$label: the withdrawn disable was not refused: $(cat "$work/out" "$work/err")"
    reports "$port" || fail "$label: a refused silencing silenced it"
    echo "$label: silenced, still answering bacnetio, woken; the withdrawn disable refused"
done

# --- the time limit -------------------------------------------------------------------------------
for device in $devices; do
    order "${device#*:}" "device ${device%:*}: silence for a minute" silence --minutes 1
done
sleep 65
for device in $devices; do
    reports "${device#*:}" || fail "device ${device%:*} is still silent after its minute"
    echo "device ${device%:*}: a silencing of one minute ran out by itself"
done

# --- restarting -----------------------------------------------------------------------------------
refused 47808 "device 1001: a restart" "service-request-denied" restart warmstart
answers_bacnetio 1001 47808 "device 1001 after the refused restart"
echo "device 1001: refuses a restart"

run_reader 47811 restart coldstart
[ "$code" -eq 0 ] && grep -q "nothing was sent" "$work/err" || fail "device 3001: the dry run of a restart: $(cat "$work/out" "$work/err")"
order 47811 "device 3001: silence before the restart" silence --minutes 1
refused 47811 "device 3001: a restart with a wrong password" "password-failure" restart warmstart --password not-the-password
! reports 47811 || fail "device 3001: a refused restart ended the silencing"
order 47811 "device 3001: warmstart" restart warmstart
reports 47811 || fail "device 3001 reports nothing after a warmstart, which ends a silencing"
order 47811 "device 3001: coldstart" restart coldstart
answers_bacnetio 3001 47811 "device 3001 after a coldstart"
reports 47811 || fail "device 3001 reports nothing after a coldstart"

! grep -q -e "$password" -e not-the-password "$work/all" || fail "a password was printed"
echo "device 3001: warmstart and coldstart taken, a wrong password refused, no password printed"
echo "ok: managing"
