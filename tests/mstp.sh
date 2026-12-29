#!/usr/bin/env bash
# MS/TP against other implementations, over pseudo-terminals that this script makes and sets (it never opens
# another serial device). `mstp_check` (examples/mstp_check) is the station of the library, station 6.
#
#   values   against simulated_mstp of bacnetio: search and read, compared with what bacnetio reads over the same
#            trunk; a write, read back by bacnetio; its release
#   pause    the program does nothing for 4 s and the station stays in the ring
#   echo     an adapter that gives back what is sent: works when the caller says so, else the own frames are taken
#            for a second station
#   unplug   the port goes away: the program ends with an error at once
#   others   optional, with the MS/TP programs of bacnet-stack (run, never read): its router-mstp is a second
#            station with a device behind it, its mstpcap records the trunk, and no frame in the record is bad
#
# The parts run at the same time, each with its own simulator. Everything runs in a network namespace of its own.
#
# Usage: tests/mstp.sh
#   BACNET_SIMULATORS=DIR     bacnetio and examples/simulated_mstp, built (tests/lib.sh)
#   BACNET_MSTP_CHECK=FILE    the built example
#   BACNET_STACK=DIR          bacnet-stack: its bin/mstpcap, bin/router-mstp and bin/bacserv are used
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib.sh
. "$root/tests/lib.sh"
check=${BACNET_MSTP_CHECK:-$root/mstp_check}
simulator=$simulators/$mstp_simulator_program
speed=38400

[ -x "$simulator" ] || fail "$simulator is missing; build it in bacnetio (cargo build --example simulated_mstp)"
[ -x "$simulators/bacnetio" ] || fail "$simulators/bacnetio is missing; build the bacnetio simulators first"
require_tools unshare nsenter ip socat stty awk
[ -x "$check" ] || fail "$check is missing; run tests/simulators.sh, which builds it"
enter_namespace "$@"
start_work_dir
ip link set lo up

# start_simulator NAME: a simulated MS/TP device 2005, station 5; its pseudo-terminal in `simulated`.
start_simulator() {
    timeout 150 "$simulator" 5 >"$work/$1.sim" 2>&1 &
    remember_pid "$!"
    for _ in $(seq 100); do
        grep -q /dev/pts/ "$work/$1.sim" && break
        sleep 0.1
    done
    simulated=$(grep -o '/dev/pts/[0-9]*' "$work/$1.sim" | head -1)
    [ -n "$simulated" ] || fail "the simulated device did not start: $(cat "$work/$1.sim")"
    stty -F "$simulated" raw -echo "$speed" clocal
}

# pair NAME: two pseudo-terminals joined by socat, $work/NAME for a program and $work/NAME.bus for the hub.
pair() {
    socat "pty,raw,echo=0,link=$work/$1" "pty,raw,echo=0,link=$work/$1.bus" 2>"$work/$1.socat" &
    remember_pid "$!"
    pair_pid=$!
    for _ in $(seq 100); do
        [ -e "$work/$1" ] && [ -e "$work/$1.bus" ] && break
        sleep 0.1
    done
    stty -F "$work/$1" raw -echo "$speed" clocal
}

# hub NAME echo|quiet PORT...: a bus between the ports.
hub() {
    local name=$1
    shift
    timeout 150 "$check" hub "$@" >"$work/$name.hub" 2>&1 &
    remember_pid "$!"
    for _ in $(seq 100); do
        grep -q ready "$work/$name.hub" && return 0
        sleep 0.1
    done
    fail "the hub did not start: $(cat "$work/$name.hub")"
}

# station NAME ARGUMENTS...: mstp_check; standard output in `found`.
station() {
    local name=$1
    shift
    found=$(timeout 40 "$check" "$@" 2>"$work/$name.err") || fail "mstp_check $* failed: $(cat "$work/$name.err")"
}

# field LINE_START N: the Nth tab-separated field of the lines of `found` that begin so.
field() {
    printf '%s\n' "$found" | awk -F'\t' -v start="$1" -v n="$2" 'index($0, start) == 1 { print $n }'
}

# reference NAME TYPE: name and value of object 1 of TYPE as bacnetio reads them over the trunk, as station 7
reference() {
    local csv="$work/$1.csv"
    timeout 60 "$simulators/bacnetio" read 2005 --mstp "$simulated" --baud "$speed" --station 7 \
        --data-dir "$work/$1.data" --csv "$csv" >"$work/$1.bacnetio" 2>&1 || fail "bacnetio could not read: $(cat "$work/$1.bacnetio")"
    awk -F';' -v kind="$2" '$2 == kind && $3 == 1 { print $4 "\t" $6; found = 1 } END { exit !found }' "$csv" \
        || fail "bacnetio does not list $2 1"
}

# same_number A B
same_number() {
    awk -v a="$1" -v b="$2" 'BEGIN { exit !(a != "" && b != "" && a + 0 == b + 0) }'
}

part_values() {
    start_simulator values
    station values read "$simulated" 6
    local kind ours theirs
    for kind in "Analog input" "Analog output"; do
        theirs=$(reference values "$kind")
        ours=$(field "point	2005	$kind	1	" 5)
        [ "$ours" = "${theirs%	*}" ] || fail "$kind 1 is named '$ours', bacnetio says '${theirs%	*}'"
        ours=$(field "point	2005	$kind	1	" 6)
        same_number "$ours" "${theirs#*	}" || fail "$kind 1 is $ours, bacnetio says ${theirs#*	}"
    done
    echo "ok: search and read over MS/TP find what bacnetio finds"

    station values write "$simulated" 6 42
    same_number "$(field written 2)" 42 || fail "after the write it reads '$found'"
    theirs=$(reference written "Analog output")
    same_number "${theirs#*	}" 42 || fail "bacnetio reads ${theirs#*	} after the write of 42"
    echo "ok: a write over MS/TP is read back, also by bacnetio"
    station values release "$simulated" 6
    theirs=$(reference released "Analog output")
    same_number "${theirs#*	}" 0 || fail "bacnetio reads ${theirs#*	} after the release"
    echo "ok: the release brings the old value back"
}

part_pause() {
    start_simulator pause
    station pause pause "$simulated" 6 4
    # an idle ring passes the token many times a second; a station that fell out gets none
    [ "$(field paused 3)" -ge 20 ] || fail "in a pause of 4 s the station got $(field paused 3) tokens"
    same_number "$(field paused 2)" "$(field paused 4)" || fail "the value changed over the pause: $found"
    echo "ok: a pause of 4 s does not lose the ring ($(field paused 3) tokens in it)"
}

part_echo() {
    start_simulator echo
    pair echoing
    hub echo echo "$work/echoing.bus" "$simulated"
    station echo read "$work/echoing" 6 echo
    [ "$(field "point	2005" 2 | wc -l)" -eq 2 ] || fail "with the echo taken out, read shows: $found"
    if timeout 40 "$check" read "$work/echoing" 6 >"$work/echo.out" 2>"$work/echo.err"; then
        fail "an echo that was not announced went unnoticed: $(cat "$work/echo.out")"
    fi
    grep -q "address in use" "$work/echo.err" || fail "the echo is not told as a second station: $(cat "$work/echo.err")"
    echo "ok: an echoing adapter works when the caller says so, and is else told as address in use"
}

part_unplug() {
    start_simulator unplug
    pair plug
    local cable=$pair_pid started
    hub unplug quiet "$work/plug.bus" "$simulated"
    timeout 60 "$check" stay "$work/plug" 6 50 >"$work/unplug.out" 2>"$work/unplug.err" &
    local program=$!
    remember_pid "$program"
    for _ in $(seq 150); do
        grep -q ready "$work/unplug.out" && break
        sleep 0.1
    done
    grep -q ready "$work/unplug.out" || fail "the station did not start: $(cat "$work/unplug.err")"
    started=$SECONDS
    kill "$cable"
    local status=0
    wait "$program" || status=$?
    [ "$status" -eq 1 ] || fail "after the port went away the program ended with status $status: $(cat "$work/unplug.err")"
    [ $((SECONDS - started)) -le 5 ] || fail "the program took $((SECONDS - started)) s to notice that the port went away"
    echo "ok: a port that goes away ends the station with an error: $(head -1 "$work/unplug.err")"
}

part_others() {
    local stack_bin=${stack_server%/*} capture router
    capture=$stack_bin/mstpcap
    router=$stack_bin/router-mstp
    if [ ! -x "$capture" ] || [ ! -x "$router" ] || [ ! -x "$stack_server" ]; then
        echo "skipped: ${0##*/}: the MS/TP programs of bacnet-stack are not checked: $capture or $router is missing (docs/testing.md)"
        return 0
    fi
    start_simulator others
    local name
    for name in ours record route; do pair "$name"; done
    hub others quiet "$work/ours.bus" "$simulated" "$work/record.bus" "$work/route.bus"
    mkdir "$work/capture"
    (cd "$work/capture" && exec timeout 120 "$capture" --extcap-interface "$(readlink "$work/record")" --baud "$speed" >"$work/capture.log" 2>&1) &
    local recorder=$!
    remember_pid "$recorder"

    # the router's other side: network 1, with the server of bacnet-stack as device 3007
    unshare -n sleep 150 &
    local far=$!
    remember_pid "$far"
    for _ in $(seq 50); do
        [ "$(readlink /proc/$far/ns/net)" != "$(readlink /proc/$$/ns/net)" ] && break
        sleep 0.1
    done
    ip link add veth_router type veth peer name veth_device
    ip link set veth_device netns "$far"
    ip addr add 10.41.0.1/24 brd + dev veth_router
    ip link set veth_router up
    nsenter -t "$far" -n sh -c "ip link set lo up; ip addr add 10.41.0.2/24 brd + dev veth_device; ip link set veth_device up"
    nsenter -t "$far" -n env BACNET_IFACE=veth_device BACNET_IP_PORT=47808 timeout 150 "$stack_server" 3007 Behind-3007 >"$work/device.log" 2>&1 &
    remember_pid "$!"
    # an IPC namespace of its own: the router leaves System V message queues behind (tests/routers.sh)
    env BACNET_IFACE=veth_router BACNET_IP_PORT=47808 BACNET_IP_NET=1 BACNET_MSTP_IFACE="$(readlink "$work/route")" \
        BACNET_MSTP_BAUD="$speed" BACNET_MSTP_MAC=3 BACNET_MSTP_NET=2 unshare --ipc timeout -k 1 120 "$router" >"$work/router.log" 2>&1 &
    remember_pid "$!"

    station others behind "$work/ours" 6 1
    [ "$(field behind 2)" = 3007 ] && [ "$(field behind 3)" = Behind-3007 ] \
        || fail "behind router-mstp the station finds '$found' ($(cat "$work/others.err")) $(cat "$work/router.log")"
    echo "ok: in a ring with router-mstp of bacnet-stack, the device behind it is found and named"
    station others read "$work/ours" 6
    [ "$(field "point	2005" 2 | wc -l)" -eq 2 ] || fail "read in the ring with router-mstp shows: $found"

    kill -INT "$recorder" 2>/dev/null || true
    wait "$recorder" || true
    "$capture" --scan "$work"/capture/*.cap 2>&1 | tr '\r' '\n' >"$work/scan"
    grep -q "^Node Count: 3" "$work/scan" || fail "mstpcap did not record the three stations: $(tail -20 "$work/scan")"
    grep -q "^Invalid Frame Count: 0" "$work/scan" || fail "mstpcap found bad frames: $(sed -n '/====/,$p' "$work/scan")"
    echo "ok: mstpcap records the three stations and no bad frame"
}

parts=(values pause echo unplug others)
part_pids=()
for part in "${parts[@]}"; do
    (
        # a part stops what it started itself, and keeps its files until the script ends
        pids=""
        trap '[ -z "$pids" ] || kill $pids 2>/dev/null || true' EXIT
        "part_$part"
    ) >"$work/$part.log" 2>&1 &
    part_pids+=("$!")
    remember_pid "$!"
done
failed=""
for index in "${!parts[@]}"; do
    wait "${part_pids[$index]}" || failed="$failed ${parts[$index]}"
    cat "$work/${parts[$index]}.log"
done
[ -z "$failed" ] || fail "these parts failed:$failed"
