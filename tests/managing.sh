#!/usr/bin/env bash
# The checks of managing a device (restart, silence, create and delete objects, change lists) against both reference devices: bacnetio's simulated plant (device 1001,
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
#     appears in no output; bacnetio's plant refuses every restart;
#   - `object create` and `object delete` without --yes change nothing; bacnet-stack makes an object by type and by
#     identifier with its initial values, which `bacnetio read` shows, refuses a taken identifier and names the initial
#     value that does not fit (making no object), and deletes them again, so its objects are as before; bacnetio's plant
#     makes an analog input, refuses its identifier a second time and a type it does not create (analog value), and
#     deletes it again. Only objects the test made are deleted.
#   - `list add` and `list remove` without --yes change nothing; bacnetio's plant adds two states to Alarm_Values of a
#     multi-state value and removes them again, both read back by bacnetio (its web server, which reads one property), and
#     names the element that failed, changing nothing; bacnet-stack does not have the services.
# The devices are left as they were: talking, with the objects and the lists they had.
#
# Everything runs in a network namespace of its own (`unshare -Urn`), in two: see tests/devices.sh. Only the simulators
# are restarted, silenced and changed; there is no other device on this network.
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
require_tools unshare nsenter ip ss curl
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

# --- creating and deleting objects ----------------------------------------------------------------
# objects FILE: the objects of bacnet-stack as bacnetio reads them, with names and values
objects() {
    timeout 30 "$simulators/bacnetio" read 3001 --address "$inner_ip" --port 47811 --interface "$outer_ip" \
        --data-dir "$work/data-3001" >"$1" 2>&1 && grep -q "Device 3001 " "$1" || fail "bacnetio cannot list device 3001: $(cat "$1")"
}

# run_object PORT create|delete ARGS...: as run_reader, the address after the second word
run_object() {
    local port=$1 action=$2
    shift 2
    code=0
    timeout 30 "$reader" object "$action" "$inner_ip" "$@" --bind "$outer_ip" --port "$port" >"$work/out" 2>"$work/err" || code=$?
}

# object PORT WHAT ARGS...: `object ARGS --yes` succeeds
object() {
    local port=$1 what=$2
    shift 2
    run_object "$port" "$@" --yes
    [ "$code" -eq 0 ] || fail "$what: $(cat "$work/out" "$work/err")"
}

# object_refused PORT WHAT ERROR ARGS...: the device refuses `object ARGS --yes` with ERROR
object_refused() {
    local port=$1 what=$2 error=$3
    shift 3
    run_object "$port" "$@" --yes
    [ "$code" -ne 0 ] && grep -q "$error" "$work/err" || fail "$what: not refused with $error: $(cat "$work/out" "$work/err")"
}

objects "$work/before"
for words in "create analog-value,77" "delete analog-input,1"; do
    # shellcheck disable=SC2086
    run_object 47811 ${words%% *} ${words#* }
    [ "$code" -eq 0 ] && grep -q "nothing was sent" "$work/err" || fail "device 3001: the dry run of $words: $(cat "$work/out" "$work/err")"
done
objects "$work/dry"
cmp -s "$work/before" "$work/dry" || fail "device 3001: a dry run changed its objects: $(diff "$work/before" "$work/dry")"

object 47811 "device 3001: create by identifier" create analog-value,77 object-name=text:Made present-value=real:5
grep -q "^created.analog-value 77$" "$work/out" || fail "device 3001: the identifier did not come back: $(cat "$work/out")"
object 47811 "device 3001: create by type" create analog-value
by_type=$(sed -n 's/^created.analog-value \([0-9]*\)$/\1/p' "$work/out")
[ -n "$by_type" ] || fail "device 3001: no identifier came back for a creation by type: $(cat "$work/out")"
objects "$work/made"
grep -q "Analog value 77 *Made *5 " "$work/made" || fail "device 3001: bacnetio does not see the object with its initial values: $(cat "$work/made")"
grep -q "Analog value $by_type " "$work/made" || fail "device 3001: bacnetio does not see analog-value $by_type: $(cat "$work/made")"

object_refused 47811 "device 3001: a taken identifier" object-identifier-already-exists create analog-value,77
object_refused 47811 "device 3001: a value of the wrong type" "invalid-data-type, at the initial value 2" create analog-value,78 object-name=text:Never present-value=text:no
objects "$work/refused"
cmp -s "$work/made" "$work/refused" || fail "device 3001: a refused creation changed its objects: $(diff "$work/made" "$work/refused")"

object 47811 "device 3001: delete the first" delete analog-value,77
object 47811 "device 3001: delete the second" delete "analog-value,$by_type"
object_refused 47811 "device 3001: delete it again" unknown-object delete analog-value,77
objects "$work/after"
cmp -s "$work/before" "$work/after" || fail "device 3001: its objects are not as before: $(diff "$work/before" "$work/after")"
echo "device 3001: objects created by identifier and by type, seen by bacnetio, deleted; refusals named; as before"

# The plant creates inputs, outputs and multi-state values, not analog values. It keeps a new object out of its object
# list, so bacnetio does not see it there: that it exists shows at the refusal of its identifier.
plant_objects() {
    timeout 30 "$simulators/bacnetio" read 1001 --address "$inner_ip" --port 47808 --interface "$outer_ip" \
        --data-dir "$work/data-1001" >"$1" 2>&1 && grep -q "Device 1001 " "$1" || fail "bacnetio cannot list device 1001: $(cat "$1")"
}
plant_objects "$work/plant-before"
object 47808 "device 1001: create" create analog-input,900 object-name=text:Made
grep -q "^created.analog-input 900$" "$work/out" || fail "device 1001: the identifier did not come back: $(cat "$work/out")"
object_refused 47808 "device 1001: a taken identifier" object-identifier-already-exists create analog-input,900
object_refused 47808 "device 1001: a type it does not create" unsupported-object-type create analog-value
object 47808 "device 1001: delete" delete analog-input,900
object_refused 47808 "device 1001: delete it again" unknown-object delete analog-input,900
plant_objects "$work/plant-after"
# the values of the plant move, so the objects and their names are compared, not the values
names() { sed -n 's/^  \([A-Z][A-Za-z -]* [0-9]*\)  .*/\1/p' "$1"; }
[ "$(names "$work/plant-before")" = "$(names "$work/plant-after")" ] ||
    fail "device 1001: its objects are not as before: $(diff "$work/plant-before" "$work/plant-after")"
echo "device 1001: an object created and deleted; refusals named; its objects as before"

# --- single list elements -------------------------------------------------------------------------
# alarm_values: Alarm_Values of multi-state-value 1 of the plant, as bacnetio reads it: its web server is started, finds
# the device, reads the property and is stopped, because it holds the BACnet port of this address
web=http://127.0.0.1:8081/api
alarm_values() {
    timeout 30 "$simulators/bacnetio" --no-browser --web-port 8081 --data-dir "$work/data-web" >"$work/web.log" 2>&1 &
    local server=$!
    remember_pid "$server"
    for _ in $(seq 100); do
        curl -s -o /dev/null --max-time 5 "$web/info" && break
        sleep 0.1
    done
    curl -s -o /dev/null --max-time 20 -H 'content-type: application/json' \
        -d "{\"address\":\"$inner_ip:47808\",\"interface\":\"$outer_ip\",\"instance\":1001}" "$web/devices/locate" || true
    curl -s --max-time 20 -H 'content-type: application/json' -d '{"type":19,"instance":1,"property":"alarm-values"}' \
        "$web/devices/1001/read-property" >"$work/values" || true
    kill "$server"
    wait "$server" 2>/dev/null || true
    grep -q '"outcome":"value"' "$work/values" || fail "bacnetio cannot read the alarm values: $(cat "$work/values" "$work/web.log")"
    sed -n 's/.*"value":"\([^"]*\)".*/\1/p' "$work/values"
}

# run_list PORT add|remove ARGS...: as run_object
run_list() {
    local port=$1 action=$2
    shift 2
    code=0
    timeout 30 "$reader" list "$action" "$inner_ip" "$@" --bind "$outer_ip" --port "$port" >"$work/out" 2>"$work/err" || code=$?
}

# list_refused PORT WHAT ERROR add|remove ARGS...: the device refuses `list ARGS --yes` with ERROR
list_refused() {
    local port=$1 what=$2 error=$3
    shift 3
    run_list "$port" "$@" --yes
    [ "$code" -ne 0 ] && grep -q "$error" "$work/err" || fail "$what: not refused with $error: $(cat "$work/out" "$work/err")"
}

list="multi-state-value,1 alarm-values"
before=$(alarm_values)
# shellcheck disable=SC2086
run_list 47808 add $list unsigned:2 unsigned:4
[ "$code" -eq 0 ] && grep -q "nothing was sent" "$work/err" || fail "device 1001: the dry run of list add: $(cat "$work/out" "$work/err")"
[ "$(alarm_values)" = "$before" ] || fail "device 1001: a dry run changed the list"

# shellcheck disable=SC2086
run_list 47808 add $list unsigned:2 unsigned:4 --yes
[ "$code" -eq 0 ] && grep -q "^accepted" "$work/out" || fail "device 1001: list add: $(cat "$work/out" "$work/err")"
added=$(alarm_values)
[ "$added" = "state 2, state 4" ] || fail "device 1001: bacnetio reads the list as '$added' after adding 2 and 4 to '$before'"
# shellcheck disable=SC2086
list_refused 47808 "device 1001: a value of the wrong type" "invalid-data-type, at the element 2" add $list unsigned:3 text:no
# shellcheck disable=SC2086
list_refused 47808 "device 1001: an element that is not there" "list-element-not-found, at the element 2" remove $list unsigned:2 unsigned:3
list_refused 47808 "device 1001: a property that is no list" "property-is-not-a-list" add analog-value,1 present-value real:2
[ "$(alarm_values)" = "$added" ] || fail "device 1001: a refused change changed the list"
# shellcheck disable=SC2086
run_list 47808 remove $list unsigned:2 unsigned:4 --yes
[ "$code" -eq 0 ] && grep -q "^accepted" "$work/out" || fail "device 1001: list remove: $(cat "$work/out" "$work/err")"
[ "$(alarm_values)" = "$before" ] || fail "device 1001: the list is not as before ('$before')"
echo "device 1001: list elements added and removed, read by bacnetio; refusals name the element; the list as before"

# shellcheck disable=SC2086
list_refused 47811 "device 3001: list add" "unrecognized-service" add $list unsigned:2
echo "device 3001: does not have the list services"

! grep -q -e "$password" -e not-the-password "$work/all" || fail "a password was printed"
echo "device 3001: warmstart and coldstart taken, a wrong password refused, no password printed"
echo "ok: managing"
