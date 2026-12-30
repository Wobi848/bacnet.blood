#!/usr/bin/env bash
# MS/TP against other implementations, over pseudo-terminals that this script makes (it never opens another serial
# device). `mstp_check` (examples/mstp_check) is the station of the library, station 6: the library opens and sets
# its port itself; the script sets only other sides, where a hub joins them. A pseudo-terminal has no real speed:
# the speeds below change what the station counts, not how fast the octets go.
#
#   values   against simulated_mstp of bacnetio: search and read, compared with what bacnetio reads over the same
#            trunk; a write, read back by bacnetio; its release
#   pause    the program does nothing for 4 s and the station stays in the ring
#   echo     an adapter that gives back what is sent: works when the caller says so, else the own frames are taken
#            for a second station
#   unplug   the port goes away: the program ends with an error at once
#   speeds   search and read with the station at 76800 and 115200 against simulated_mstp, which is fixed at 38400
#            (38400 is `values`; at 9600 the station did not get into the ring with it, so 9600 is in `others` only)
#   others   optional, with the MS/TP programs of bacnet-stack (run, never read), at each of the four speeds: its
#            router-mstp is a second station with a device behind it, its mstpcap records the trunk, and no frame
#            in the record is bad
#
#   reader   bacnet_reader (examples/reader) with --mstp as station 6: scan, read compared with bacnetio, a write
#            only with --yes and its release, watch ended by Ctrl-C; a wrong port, a trunk without anyone and a
#            taken address end with a plain error; so does a port that goes away during a watch
#   report   bacnet_reader report over the trunk: every step, no name in it, and Ctrl-C ends it with what it has
#
# The parts run at the same time, each with its own simulator. Everything runs in a network namespace of its own.
#
# Usage: tests/mstp.sh
#   BACNET_SIMULATORS=DIR     bacnetio and examples/simulated_mstp, built (tests/lib.sh)
#   BACNET_MSTP_CHECK=FILE    the built example
#   BACNET_READER=FILE        the built bacnet_reader
#   BACNET_STACK=DIR          bacnet-stack: its bin/mstpcap, bin/router-mstp and bin/bacserv are used
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib.sh
. "$root/tests/lib.sh"
check=${BACNET_MSTP_CHECK:-$root/mstp_check}
reader=${BACNET_READER:-$root/bacnet_reader}
simulator=$simulators/$mstp_simulator_program
speed=38400
speeds=(9600 38400 76800 115200)

[ -x "$simulator" ] || fail "$simulator is missing; build it in bacnetio (cargo build --example simulated_mstp)"
[ -x "$simulators/bacnetio" ] || fail "$simulators/bacnetio is missing; build the bacnetio simulators first"
require_tools unshare nsenter ip socat stty awk
[ -x "$reader" ] || fail "$reader is missing; run tests/simulators.sh, which builds it"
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
}

# set_other_side: the simulator's terminal, where a hub and not the library opens it.
set_other_side() {
    stty -F "$simulated" raw -echo clocal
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
    found=$(BACNET_MSTP_BAUD=$speed timeout 40 "$check" "$@" 2>"$work/$name.err") || fail "mstp_check $* failed at $speed baud: $(cat "$work/$name.err")"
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
    set_other_side
    pair echoing
    hub echo echo "$work/echoing.bus" "$simulated"
    station echo read "$work/echoing" 6 echo
    [ "$(field "point	2005" 2 | wc -l)" -eq 2 ] || fail "with the echo taken out, read shows: $found"
    if BACNET_MSTP_BAUD=$speed timeout 40 "$check" read "$work/echoing" 6 >"$work/echo.out" 2>"$work/echo.err"; then
        fail "an echo that was not announced went unnoticed: $(cat "$work/echo.out")"
    fi
    grep -q "address in use" "$work/echo.err" || fail "the echo is not told as a second station: $(cat "$work/echo.err")"
    echo "ok: an echoing adapter works when the caller says so, and is else told as address in use"
}

part_unplug() {
    start_simulator unplug
    set_other_side
    pair plug
    local cable=$pair_pid started
    hub unplug quiet "$work/plug.bus" "$simulated"
    BACNET_MSTP_BAUD=$speed timeout 60 "$check" stay "$work/plug" 6 50 >"$work/unplug.out" 2>"$work/unplug.err" &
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

part_speeds() {
    local found_points
    for speed in 76800 115200; do
        start_simulator "speed$speed"
        station "speed$speed" read "$simulated" 6
        found_points=$(field "point	2005" 2 | wc -l)
        [ "$found_points" -eq 2 ] || fail "at $speed baud read shows: $found"
    done
    echo "ok: search and read with the station at 76800 and 115200 baud"
}

# on_trunk ARGUMENTS...: bacnet_reader as station 6 of the simulator's trunk; standard output in `found`, standard
# error in $work/reader.err.
on_trunk() {
    found=$(timeout 40 "$reader" "$@" --mstp "$simulated" --baud "$speed" --station 6 2>"$work/reader.err") \
        || fail "bacnet_reader $* over MS/TP failed: $(cat "$work/reader.err")"
}

# refused WHAT ARGUMENTS...: bacnet_reader ends with status 1 and one line with WHAT on standard error.
refused() {
    local what=$1 status=0
    shift
    timeout 40 "$reader" "$@" >"$work/refused.out" 2>"$work/refused.err" || status=$?
    [ "$status" -eq 1 ] && [ "$(wc -l <"$work/refused.err")" -eq 1 ] && grep -qF -- "$what" "$work/refused.err" \
        || fail "bacnet_reader $* ended with status $status and said: $(cat "$work/refused.err")"
}

part_reader() {
    start_simulator reader
    on_trunk scan
    [ "$(field 2005 3)" = 5 ] || fail "scan over MS/TP shows: $found"
    echo "ok: scan --mstp finds the device of the trunk at its station"

    on_trunk read 5
    local listed=$found kind word theirs
    for word in analog-input analog-output; do
        kind="Analog ${word#analog-}"
        theirs=$(reference reader "$kind")
        found=$listed
        [ "$(field "$word 1	" 2)" = "${theirs%	*}" ] || fail "$word 1 is named '$(field "$word 1	" 2)', bacnetio says '${theirs%	*}'"
        same_number "$(field "$word 1	" 3)" "${theirs#*	}" || fail "$word 1 is $(field "$word 1	" 3), bacnetio says ${theirs#*	}"
    done
    echo "ok: read --mstp lists what bacnetio reads"

    on_trunk write 5 analog-output,1 42 --priority 8
    grep -qF "shall this go to station 5 on $simulated?" "$work/reader.err" || fail "the question does not name station and port: $(cat "$work/reader.err")"
    theirs=$(reference dry "Analog output")
    same_number "${theirs#*	}" 0 || fail "without --yes the value became ${theirs#*	}"
    on_trunk write 5 analog-output,1 42 --priority 8 --yes
    theirs=$(reference written_by_reader "Analog output")
    same_number "${theirs#*	}" 42 || fail "bacnetio reads ${theirs#*	} after the write of 42: $found"
    on_trunk release 5 analog-output,1 --priority 8 --yes
    theirs=$(reference released_by_reader "Analog output")
    same_number "${theirs#*	}" 0 || fail "bacnetio reads ${theirs#*	} after the release: $found"
    echo "ok: write --mstp asks without --yes, writes and releases with it"

    on_trunk watch 5 analog-input,1 --seconds 2
    grep -q "subscription cancelled" "$work/reader.err" || fail "watch did not cancel: $(cat "$work/reader.err")"
    timeout -k 10 -s INT 6 "$reader" watch 5 analog-input,1 --mstp "$simulated" --station 6 >"$work/watch.out" 2>"$work/watch.err" || true
    grep -q "subscription cancelled" "$work/watch.err" || fail "Ctrl-C did not end watch with a cancel: $(cat "$work/watch.err")"
    echo "ok: watch --mstp cancels its subscription, also at Ctrl-C"

    refused "cannot open the serial port $work/no-port: there is no such port" scan --mstp "$work/no-port" --station 6
    : >"$work/a-file"
    refused "it is not a serial port" read 5 --mstp "$work/a-file" --station 6
    pair lonely
    refused "nobody else is heard on $work/lonely" read 5 --mstp "$work/lonely" --station 6
    refused "has the address 5" read 7 --mstp "$simulated" --station 5
    echo "ok: a wrong port, an empty trunk and a taken address end with one plain sentence"
}

part_report() {
    start_simulator report
    local theirs status=0
    theirs=$(reference report "Analog input")
    on_trunk report 5 --pause 20
    printf '%s\n' "$found" >"$work/report.txt"
    grep -q "over MS/TP" "$work/report.txt" && grep -q "^identify: ok" "$work/report.txt" && grep -q " 0 failed" "$work/report.txt" \
        || fail "report --mstp shows: $found"
    ! grep -qF -- "${theirs%	*}" "$work/report.txt" && ! grep -q "2005" "$work/report.txt" || fail "the report names the device: $found"
    echo "ok: report --mstp goes through every step, without names"

    timeout -k 10 -s INT 4 "$reader" report 5 --pause 1000 --mstp "$simulated" --baud "$speed" --station 6 >"$work/report.stopped" 2>"$work/report.err" || status=$?
    grep -q "stopped: interrupted by Ctrl-C" "$work/report.stopped" || fail "Ctrl-C did not end report with what it has (status $status): $(cat "$work/report.stopped" "$work/report.err")"
    echo "ok: Ctrl-C ends report --mstp with what is known so far"
}

part_reader_unplug() {
    start_simulator reader_unplug
    set_other_side
    pair reader_plug
    local cable=$pair_pid program status=0
    hub reader_unplug quiet "$work/reader_plug.bus" "$simulated"
    timeout 60 "$reader" watch 5 analog-input,1 --seconds 50 --mstp "$work/reader_plug" --station 6 \
        >"$work/reader_unplug.out" 2>"$work/reader_unplug.err" &
    program=$!
    remember_pid "$program"
    for _ in $(seq 200); do
        [ -s "$work/reader_unplug.out" ] && break
        sleep 0.1
    done
    [ -s "$work/reader_unplug.out" ] || fail "watch showed nothing: $(cat "$work/reader_unplug.err")"
    kill "$cable"
    wait "$program" || status=$?
    [ "$status" -eq 1 ] && grep -qF "the serial port $work/reader_plug is gone" "$work/reader_unplug.err" \
        || fail "after the port went away watch ended with status $status: $(cat "$work/reader_unplug.err")"
    echo "ok: watch --mstp says that the port is gone when it goes away"
}

part_others() {
    local index
    local speed_pids=()
    for index in "${!speeds[@]}"; do
        (
            speed=${speeds[$index]}
            pids=""
            trap '[ -z "$pids" ] || kill $pids 2>/dev/null || true' EXIT
            others_at "$index"
        ) >"$work/others$index.log" 2>&1 &
        speed_pids+=("$!")
        remember_pid "$!"
    done
    local bad=""
    for index in "${!speeds[@]}"; do
        wait "${speed_pids[$index]}" || bad="$bad ${speeds[$index]}"
        cat "$work/others$index.log"
    done
    [ -z "$bad" ] || fail "the programs of bacnet-stack failed at:$bad"
}

# others_at INDEX: a ring of three stations at `speed`; INDEX keeps its files, links and network apart.
others_at() {
    local n=$1
    local stack_bin=${stack_server%/*} capture router
    capture=$stack_bin/mstpcap
    router=$stack_bin/router-mstp
    if [ ! -x "$capture" ] || [ ! -x "$router" ] || [ ! -x "$stack_server" ]; then
        echo "skipped: ${0##*/}: the MS/TP programs of bacnet-stack are not checked: $capture or $router is missing (docs/testing.md)"
        return 0
    fi
    start_simulator "others$n"
    set_other_side
    local name
    for name in ours record route; do pair "$name$n"; done
    hub "others$n" quiet "$work/ours$n.bus" "$simulated" "$work/record$n.bus" "$work/route$n.bus"
    mkdir "$work/capture$n"
    (cd "$work/capture$n" && exec timeout 120 "$capture" --extcap-interface "$(readlink "$work/record$n")" --baud "$speed" >"$work/capture$n.log" 2>&1) &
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
    ip link add vr$n type veth peer name vd$n
    ip link set vd$n netns "$far"
    ip addr add 10.41.$n.1/24 brd + dev vr$n
    ip link set vr$n up
    nsenter -t "$far" -n sh -c "ip link set lo up; ip addr add 10.41.$n.2/24 brd + dev vd$n; ip link set vd$n up"
    nsenter -t "$far" -n env BACNET_IFACE=vd$n BACNET_IP_PORT=$((47808 + n)) timeout 150 "$stack_server" 3007 Behind-3007 >"$work/device$n.log" 2>&1 &
    remember_pid "$!"
    # it does not end on SIGTERM, so `timeout -k` ends it; an IPC namespace of its own: the router leaves System V message queues behind (tests/routers.sh)
    env BACNET_IFACE=vr$n BACNET_IP_PORT=$((47808 + n)) BACNET_IP_NET=1 BACNET_MSTP_IFACE="$(readlink "$work/route$n")" \
        BACNET_MSTP_BAUD="$speed" BACNET_MSTP_MAC=3 BACNET_MSTP_NET=2 unshare --ipc timeout -k 1 120 "$router" >"$work/router$n.log" 2>&1 &
    remember_pid "$!"

    station "others$n" behind "$work/ours$n" 6 1
    [ "$(field behind 2)" = 3007 ] && [ "$(field behind 3)" = Behind-3007 ] \
        || fail "behind router-mstp the station finds '$found' ($(cat "$work/others$n.err")) $(cat "$work/router$n.log")"
    echo "ok: in a ring with router-mstp of bacnet-stack, the device behind it is found and named at $speed baud"
    station "others$n" read "$work/ours$n" 6
    [ "$(field "point	2005" 2 | wc -l)" -eq 2 ] || fail "read in the ring with router-mstp shows: $found"

    kill -INT "$recorder" 2>/dev/null || true
    wait "$recorder" || true
    "$capture" --scan "$work/capture$n"/*.cap 2>&1 | tr '\r' '\n' >"$work/scan$n"
    grep -q "^Node Count: 3" "$work/scan$n" || fail "mstpcap did not record the three stations: $(tail -20 "$work/scan$n")"
    grep -q "^Invalid Frame Count: 0" "$work/scan$n" || fail "mstpcap found bad frames: $(sed -n '/====/,$p' "$work/scan$n")"
    echo "ok: mstpcap records the three stations and no bad frame at $speed baud"
}

parts=(values pause echo unplug speeds reader reader_unplug report others)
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
