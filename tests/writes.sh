#!/usr/bin/env bash
# The checks of writing, against both reference devices: bacnetio's simulated plant (device 1001, port 47808) and the
# server of bacnet-stack 1.8.0 (device 3001, port 47811). `bacnet_reader write` and `release` do the writing; what the
# device holds is read by `bacnetio read`, an independent implementation, so the library does not vouch for itself.
#
# For each device, on its analog output 1 (it has a priority array in both):
#   - `write` without --yes writes nothing: the value stays;
#   - the same on its binary output 1 (an enumeration) and on a multi-state object (an unsigned number);
#   - a write at priority 8 is accepted and bacnetio reads the new value;
#   - a write at priority 12 does not show, because priority 8 is stronger;
#   - a release of priority 8 shows the value of priority 12, a release of 12 brings the old value back;
#   - a write to a property that cannot be written (the present value of an analog input) is refused with the device's error;
#   - a value that does not fit the type of the property and a release without a priority write nothing.
# On the plant's analog value 1 (which is commandable there) the same write and release.
#
# Everything runs in a network namespace of its own (`unshare -Urn`), in two: see tests/devices.sh. Only the simulators
# are written to; there is no other device on this network.
#
# Usage: tests/writes.sh   (the variables of tests/devices.sh say where the simulators are)
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib.sh
. "$root/tests/lib.sh"
reader=${BACNET_READER:-$root/bacnet_reader}
outer_ip=10.77.0.2
inner_ip=10.77.0.1

for program in $simulator_programs; do
    [ -x "$simulators/$program" ] || fail "$simulators/$program is missing; build the bacnetio simulators first (set BACNET_SIMULATORS to their folder)"
done
[ -x "$stack_server" ] || fail "$stack_server is missing; build bacnet-stack first (set BACNET_STACK to its folder)"
require_tools unshare nsenter ip awk ss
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

nsenter -t "$holder" -n timeout 120 "$simulators/examples/simulated_plant" "$inner_ip" 47808 >"$work/plant.log" 2>&1 &
remember_pid "$!"
nsenter -t "$holder" -n env BACNET_IP_PORT=47811 BACNET_IFACE=veth1 timeout 120 "$stack_server" 3001 Stack-3001 >"$work/stack.log" 2>&1 &
remember_pid "$!"
for _ in $(seq 50); do
    grep -q "Simulated device" "$work/plant.log" && break
    sleep 0.1
done
grep -q "Simulated device" "$work/plant.log" || fail "the simulated plant did not start: $(cat "$work/plant.log")"
for _ in $(seq 50); do
    nsenter -t "$holder" -n ss -uln | grep -q ":47811 " && break
    sleep 0.1
done
nsenter -t "$holder" -n ss -uln | grep -q ":47811 " || fail "the server of bacnet-stack did not start: $(cat "$work/stack.log")"

# --- helpers ------------------------------------------------------------------------------------
# held ID PORT TYPE INSTANCE: the value of an object as bacnetio reads it from the device
held() {
    local id=$1 port=$2 kind=$3 instance=$4 csv="$work/read-$1-$2.csv"
    timeout 30 "$simulators/bacnetio" read "$id" --address "$inner_ip" --port "$port" --interface "$outer_ip" \
        --data-dir "$work/data-$id" --csv "$csv" >/dev/null 2>&1 || fail "bacnetio could not read device $id"
    awk -F';' -v kind="$kind" -v instance="$instance" '$2 == kind && $3 == instance { print $6; found = 1 } END { exit !found }' "$csv" \
        || fail "bacnetio does not list $kind $instance of device $id"
}

# expect_held ID PORT TYPE INSTANCE WANTED WHAT: the device holds WANTED, a number. For a binary or a multi-state
# object bacnetio shows a word or the state's text instead, so WANTED is turned into that
expect_held() {
    local got wanted=$5
    got=$(held "$1" "$2" "$3" "$4")
    case "$3 $5" in
        "Binary"*" 0") wanted=inactive ;;
        "Binary"*" 1") wanted=active ;;
        "Multi state value 1") wanted=Off ;;
        "Multi state value 2") wanted=Day ;;
        "Multi state value 3") wanted=Night ;;
        "Multi state output "*) wanted="State $5" ;;
    esac
    # a word is 0 to awk, so two numbers are compared as numbers and anything else letter for letter
    awk -v got="$got" -v wanted="$wanted" 'BEGIN {
        number = "^-?[0-9]+(\\.[0-9]+)?$"
        if (wanted ~ number) exit !(got ~ number && got + 0 == wanted + 0)
        exit !(got == wanted)
    }' || fail "device $1, $6: bacnetio reads '$got', not $wanted"
}

# run_reader PORT COMMAND OBJECT ARGS...: runs the reader against the inner address (the address comes after the command);
# the output is in $work/out-PORT and $work/err-PORT (each device has its own, for the devices are checked at the same time), the exit code in $code
run_reader() {
    local port=$1 command=$2 object=$3
    shift 3
    code=0
    timeout 30 "$reader" "$command" "$inner_ip" "$object" "$@" --bind "$outer_ip" --port "$port" >"$work/out-$port" 2>"$work/err-$port" || code=$?
}

# check_cycle ID PORT TYPE OBJECT INSTANCE OLD STRONG WEAK: OLD is what the object holds, STRONG is written at priority 8
# and WEAK at priority 12. A binary output has two values only, so there WEAK may be OLD.
check_cycle() {
    local id=$1 port=$2 kind=$3 object=$4 instance=$5 old=$6 strong=$7 weak=$8 label="$1 $4"
    expect_held "$id" "$port" "$kind" "$instance" "$old" "before anything is written"

    # without --yes nothing is written, and what would be written is said
    run_reader "$port" write "$object" "$strong" --priority 8
    [ "$code" -eq 0 ] || fail "write without --yes failed for $label: $(cat "$work/err-$port")"
    grep -q "^will write	.*	$strong	priority 8" "$work/out-$port" || fail "write without --yes does not say what it would write: $(cat "$work/out-$port") / $(cat "$work/err-$port") / code $code"
    grep -q "nothing was written" "$work/err-$port" || fail "write without --yes does not say that nothing was written"
    expect_held "$id" "$port" "$kind" "$instance" "$old" "after a write without --yes"
    run_reader "$port" release "$object" --priority 8
    expect_held "$id" "$port" "$kind" "$instance" "$old" "after a release without --yes"

    # a write at priority 8
    run_reader "$port" write "$object" "$strong" --priority 8 --yes
    [ "$code" -eq 0 ] || fail "write failed for $label: $(cat "$work/err-$port")"
    grep -q "^accepted" "$work/out-$port" || fail "write of $label is not said to be accepted: $(cat "$work/out-$port")"
    grep -q "^before	" "$work/out-$port" && grep -q "^after	$strong" "$work/out-$port" || fail "write of $label does not show the value before and after: $(cat "$work/out-$port")"
    expect_held "$id" "$port" "$kind" "$instance" "$strong" "after the write at priority 8"

    # a weaker priority does not show; releasing the stronger one lets it through; releasing that brings the old value back
    run_reader "$port" write "$object" "$weak" --priority 12 --yes
    [ "$code" -eq 0 ] || fail "write at priority 12 failed for $label: $(cat "$work/err-$port")"
    expect_held "$id" "$port" "$kind" "$instance" "$strong" "after the write at priority 12 (8 is stronger)"
    run_reader "$port" release "$object" --priority 8 --yes
    [ "$code" -eq 0 ] || fail "release failed for $label: $(cat "$work/err-$port")"
    expect_held "$id" "$port" "$kind" "$instance" "$weak" "after the release of priority 8"
    run_reader "$port" release "$object" --priority 12 --yes
    [ "$code" -eq 0 ] || fail "release of 12 failed for $label: $(cat "$work/err-$port")"
    expect_held "$id" "$port" "$kind" "$instance" "$old" "after the release of priority 12: the old value is back"
    echo "ok: device $label: write at priority 8 and 12, release of both, read by bacnetio: $old, $strong, $strong, $weak, $old"
}

check_refusals() {
    local id=$1 port=$2
    # the present value of an analog input cannot be written: the device's own error comes back
    run_reader "$port" write analog-input,1 5 --yes
    [ "$code" -eq 1 ] || fail "a write to an analog input of device $id gave exit code $code"
    grep -q "the device refused: error class property, code write-access-denied" "$work/err-$port" || fail "a write to an analog input of device $id: '$(cat "$work/err-$port")'"
    # a value that is no number, and a priority out of range, write nothing
    run_reader "$port" write analog-output,1 abc --priority 8 --yes
    [ "$code" -eq 1 ] && grep -q "does not fit" "$work/err-$port" || fail "a text for a real was not refused for device $id: '$(cat "$work/err-$port")'"
    run_reader "$port" write analog-output,1 5 --priority 17 --yes
    [ "$code" -eq 1 ] && grep -q "priority is 1 to 16" "$work/err-$port" || fail "a priority of 17 was not refused for device $id: '$(cat "$work/err-$port")'"
    run_reader "$port" release analog-output,1 --yes
    [ "$code" -eq 1 ] && grep -q "priority" "$work/err-$port" || fail "a release without a priority was not refused for device $id: '$(cat "$work/err-$port")'"
    run_reader "$port" write device,4194303 5 --priority 8 --yes
    [ "$code" -eq 1 ] && grep -q "wildcard" "$work/err-$port" || fail "the wildcard device was not refused for device $id: '$(cat "$work/err-$port")'"
    echo "ok: device $id: a refused property gives the device's error; a value that does not fit, a priority of 17, a release without a priority and the wildcard device write nothing"
}

# check_many ID PORT AO_OLD BO_OLD: several writes in one request (WritePropertyMultiple), by `write-many`, on the analog output 1 and the binary
# output 1 (AO_OLD and BO_OLD are what they hold; both have a priority array): a dry run writes nothing; both writes are accepted and bacnetio reads both
# values; when the second of three is refused, the first is done, the third is not, and bacnetio reads exactly that; releasing both
# in one request brings the old values back.
check_many() {
    local id=$1 port=$2 ao_old=$3 bo_old=$4 tab=$'\t'
    expect_held "$id" "$port" "Analog output" 1 "$ao_old" "before write-many"
    expect_held "$id" "$port" "Binary output" 1 "$bo_old" "before write-many"

    run_reader "$port" write-many analog-output,1=7 binary-output,1=1 --priority 8
    [ "$code" -eq 0 ] || fail "write-many without --yes failed for device $id: $(cat "$work/err-$port")"
    [ "$(grep -c '^will write' "$work/out-$port")" -eq 2 ] || fail "write-many without --yes does not say what it would write: $(cat "$work/out-$port")"
    grep -q "nothing was written" "$work/err-$port" || fail "write-many without --yes does not say that nothing was written"
    expect_held "$id" "$port" "Analog output" 1 "$ao_old" "after a write-many without --yes"
    expect_held "$id" "$port" "Binary output" 1 "$bo_old" "after a write-many without --yes"

    run_reader "$port" write-many analog-output,1=7 binary-output,1=1 --priority 8 --yes
    [ "$code" -eq 0 ] || fail "write-many failed for device $id: $(cat "$work/err-$port") / $(cat "$work/out-$port")"
    [ "$(grep -c '^accepted' "$work/out-$port")" -eq 2 ] || fail "write-many of device $id is not said to be accepted twice: $(cat "$work/out-$port")"
    expect_held "$id" "$port" "Analog output" 1 7 "after write-many"
    expect_held "$id" "$port" "Binary output" 1 1 "after write-many"

    # the second write is refused: the first stays done, the third is not done
    run_reader "$port" write-many analog-output,1=9 analog-input,1=5 binary-output,1=0 --priority 8 --yes
    [ "$code" -eq 1 ] || fail "write-many with a refused write gave exit code $code for device $id: $(cat "$work/err-$port")"
    grep -q "^accepted${tab}analog-output 1" "$work/out-$port" || fail "the write before the refused one is not said to be accepted for device $id: $(cat "$work/out-$port")"
    grep -q "^refused: error class property, code write-access-denied${tab}analog-input 1" "$work/out-$port" || fail "the refused write is not named for device $id: $(cat "$work/out-$port")"
    grep -q "^not done.*${tab}binary-output 1" "$work/out-$port" || fail "the write after the refused one is not said to be not done for device $id: $(cat "$work/out-$port")"
    expect_held "$id" "$port" "Analog output" 1 9 "after a write-many that failed at its second write"
    expect_held "$id" "$port" "Binary output" 1 1 "after a write-many that failed at its second write"

    run_reader "$port" write-many analog-output,1=null binary-output,1=null --priority 8 --yes
    [ "$code" -eq 0 ] || fail "the release of write-many failed for device $id: $(cat "$work/err-$port")"
    expect_held "$id" "$port" "Analog output" 1 "$ao_old" "after the release by write-many"
    expect_held "$id" "$port" "Binary output" 1 "$bo_old" "after the release by write-many"
    echo "ok: device $id: write-many: a dry run writes nothing, two writes in one request, a refused second write leaves the first done and the third not, a release; read by bacnetio"
}

group() {
    local name=$1
    shift
    ( "$@" ) >"$work/group-$name.log" 2>&1 &
    group_pids+=("$!")
    group_names+=("$name")
}

plant_checks() {
    check_cycle 1001 47808 "Analog output" analog-output,1 1 35 42.5 11.5
    check_cycle 1001 47808 "Analog value" analog-value,1 1 20 42.5 11.5
    check_cycle 1001 47808 "Binary output" binary-output,1 1 0 1 0
    check_cycle 1001 47808 "Multi state value" multi-state-value,1 1 1 3 2
    check_refusals 1001 47808
    check_many 1001 47808 35 0
}

stack_checks() {
    check_cycle 3001 47811 "Analog output" analog-output,1 1 0 42.5 11.5
    check_cycle 3001 47811 "Binary output" binary-output,1 1 0 1 0
    check_cycle 3001 47811 "Multi state output" multi-state-output,1 1 1 3 2
    check_refusals 3001 47811
    check_many 3001 47811 0 0
}

group_pids=()
group_names=()
group plant plant_checks
group stack stack_checks
failed=""
for index in "${!group_pids[@]}"; do
    wait "${group_pids[$index]}" || failed="$failed ${group_names[$index]}"
done
for name in "${group_names[@]}"; do
    cat "$work/group-$name.log"
done
[ -z "$failed" ] || fail "checks of these devices failed:$failed"
