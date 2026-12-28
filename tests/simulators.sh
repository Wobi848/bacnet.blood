#!/usr/bin/env bash
# Builds bacnet_reader, starts the simulated plant (device 1001 "AHU-01", port 47808) and the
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
#   - binary objects: bacnetio says inactive/active, bacnet_reader prints the enumeration 0/1;
#   - multi-state objects: bacnetio prints the state text, bacnet_reader the state number, so only
#     "bacnet_reader shows a state number (a whole number from 1 up) and bacnetio shows some text, which
#     is not a "(not supported ..." note" is compared;
#   - the unit column of the CSV is not compared: bacnet_reader does not read units.
# The comparison is itself tested: a doctored list must be refused.
#
# Usage: tests/simulators.sh        (BACNET_SIMULATORS=DIR to use simulators elsewhere)
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
simulators=${BACNET_SIMULATORS:-$HOME/.cache/bacnet-blood-simulators/debug}
reader=$root/bacnet_reader
outer_ip=10.77.0.2
inner_ip=10.77.0.1
inner_broadcast=10.77.0.255
value_drift=1.0

fail() {
    echo "tests/simulators.sh: FAILED: $*" >&2
    exit 1
}

for program in examples/simulated_plant examples/simulated_controller bacnetio; do
    [ -x "$simulators/$program" ] || fail "$simulators/$program is missing; build the bacnetio simulators first (set BACNET_SIMULATORS to their folder)"
done
for tool in unshare nsenter ip awk socat; do
    command -v "$tool" >/dev/null || fail "$tool is needed and not installed"
done

if [ -z "${BACNET_BLOOD_IN_NAMESPACE:-}" ]; then
    export PATH="$HOME/.blood/bin:$PATH"
    (cd "$root" && blood build bacnet_reader.main -o bacnet_reader >/dev/null) || fail "blood build failed"
    exec unshare -Urn env BACNET_BLOOD_IN_NAMESPACE=1 "$0" "$@"
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/bacnet-blood-sim.XXXXXX")
pids=""
cleanup() {
    # shellcheck disable=SC2086
    [ -z "$pids" ] || kill $pids 2>/dev/null || true
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

# --- the two networks -------------------------------------------------------------------------
ip link set lo up
unshare -n sleep 300 &
holder=$!
pids="$holder"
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
pids="$pids $!"
nsenter -t "$holder" -n timeout 120 "$simulators/examples/simulated_controller" "$inner_ip" 47809 >"$work/controller.log" 2>&1 &
pids="$pids $!"
for _ in $(seq 50); do
    grep -q "Simulated device" "$work/plant.log" && grep -q "Simulated controller" "$work/controller.log" && break
    sleep 0.1
done
grep -q "Simulated device" "$work/plant.log" || fail "the simulated plant did not start: $(cat "$work/plant.log")"
grep -q "Simulated controller" "$work/controller.log" || fail "the simulated controller did not start: $(cat "$work/controller.log")"

# --- the comparison ---------------------------------------------------------------------------
# compare_objects MINE CSV: prints the differences, and fails when there are any.
compare_objects() {
    awk -F'\t' -v drift="$value_drift" '
        function number(text) { return text ~ /^-?[0-9]+(\.[0-9]+)?$/ }
        function absolute(x) { return x < 0 ? -x : x }
        function kind_of(type) { type = tolower(type); gsub(/ /, "-", type); return type }
        function value_differs(kind, mine, theirs) {
            if (mine == "" || theirs == "") return mine != theirs
            if (kind ~ /^multi-state/) return !(mine ~ /^[1-9][0-9]*$/ && theirs != "" && theirs !~ /not supported/)
            if (kind ~ /^binary/) return (mine == 0 ? "inactive" : "active") != theirs
            if (number(mine) && number(theirs)) {
                limit = kind ~ /^analog-(input|output)$/ ? drift : 0.0001
                return absolute(mine - theirs) > limit
            }
            return mine != theirs
        }
        NR == FNR { count++; line[count] = $0; next }
        FNR == 1 { next }
        {
            row++
            split($0, field, ";")
            kind = kind_of(field[2])
            split(line[row], mine, "\t")
            if (row > count) { print "missing line for " kind " " field[3]; bad++; next }
            if (mine[1] != kind " " field[3]) { print "object " mine[1] " where bacnetio has " kind " " field[3]; bad++; next }
            if (mine[2] != field[4]) { print kind " " field[3] ": name \"" mine[2] "\" against \"" field[4] "\""; bad++ }
            if (value_differs(kind, mine[3], field[6])) { print kind " " field[3] ": value \"" mine[3] "\" against \"" field[6] "\""; bad++ }
        }
        END {
            if (row != count) { print count " lines against " row " objects in bacnetio"; bad++ }
            exit bad ? 1 : 0
        }' "$1" "$2"
}

# --- the checks -------------------------------------------------------------------------------
check_device() {
    local id=$1 port=$2 name=$3
    local csv="$work/$id.csv" mine="$work/$id.mine"
    timeout 30 "$simulators/bacnetio" read "$id" --address "$inner_ip" --port "$port" --interface "$outer_ip" \
        --data-dir "$work/data" --csv "$csv" >/dev/null 2>&1 || fail "bacnetio could not read device $id"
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
    found=$(timeout 30 "$reader" scan --target "$inner_ip" --unicast --bind "$outer_ip" --port "$port" --wait 1 2>"$work/scan.err") \
        || fail "bacnet_reader scan failed: $(cat "$work/scan.err")"
    [ "$found" = "$(printf '%s\t%s\t%s\t' "$id" "$name" "$inner_ip")" ] || fail "scan of $inner_ip:$port shows '$found'"
    grep -q "^1 device" "$work/scan.err" || fail "scan did not count its device on stderr: $(cat "$work/scan.err")"
    # ... must be the device bacnetio finds there
    timeout 30 "$simulators/bacnetio" scan --interface "$outer_ip" --port "$port" --data-dir "$work/data" >"$work/bacnetio-scan.txt" 2>&1 || true
    awk -v id="$id" -v ip="$inner_ip" -v port="$port" '$1 == id && ($2 == ip || $2 == ip ":" port) { found = 1 } END { exit !found }' "$work/bacnetio-scan.txt" \
        || fail "bacnetio does not find device $id at $inner_ip: $(cat "$work/bacnetio-scan.txt")"
    echo "ok: scan finds device $id ($name) at $inner_ip, as bacnetio does"
}

check_broadcast_scan() {
    local found
    found=$(timeout 30 "$reader" scan --bind "$outer_ip" --wait 2 2>"$work/broadcast.err") \
        || fail "broadcast scan failed: $(cat "$work/broadcast.err")"
    [ "$found" = "$(printf '1001\tAHU-01\t%s\t' "$inner_ip")" ] || fail "broadcast scan shows '$found' (stderr: $(cat "$work/broadcast.err"))"
    echo "ok: a broadcast scan finds the plant"
}

# Real devices answer a search by a broadcast to the subnet's broadcast address. A socket bound to
# our own address does not get those on Linux, so the reader also listens on the broadcast address
# it is given (`--target`). This sends one from a second address of the inner network (as device
# 4242) while the scan runs.
check_broadcast_answer() {
    local announcer_ip=10.77.0.9 found sender
    nsenter -t "$holder" -n ip addr add "$announcer_ip/24" dev veth1
    (
        for _ in $(seq 12); do
            printf '\x81\x0b\x00\x18\x01\x20\xff\xff\x00\xff\x10\x00\xc4\x02\x00\x10\x92\x22\x05\xc4\x91\x00\x21\x0f' \
                | nsenter -t "$holder" -n socat -u - "UDP-DATAGRAM:$inner_broadcast:47808,broadcast,bind=$announcer_ip:47808" 2>/dev/null || true
            sleep 0.25
        done
    ) &
    sender=$!
    found=$(timeout 30 "$reader" scan --target "$inner_broadcast" --bind "$outer_ip" --wait 3 2>"$work/announce.err") \
        || fail "scan failed while a device announced itself by broadcast: $(cat "$work/announce.err")"
    wait "$sender" || true
    printf '%s\n' "$found" | grep -q "^4242	.*	$announcer_ip	\$" \
        || fail "scan --bind $outer_ip did not list the device that announced itself by broadcast: '$found'"
    echo "ok: a device that answers by broadcast is found by scan --bind $outer_ip"
}

check_silence() {
    local code=0 started ended
    started=$(date +%s)
    timeout 30 "$reader" read "$inner_ip" --bind "$outer_ip" --port 47810 >"$work/silent.out" 2>"$work/silent.err" || code=$?
    ended=$(date +%s)
    [ "$code" = 1 ] || fail "reading from a port nobody listens on ended with exit code $code, not 1"
    [ ! -s "$work/silent.out" ] || fail "reading from a silent address printed '$(cat "$work/silent.out")'"
    grep -q "does not answer" "$work/silent.err" || fail "the timeout is not reported in plain words: $(cat "$work/silent.err")"
    [ $((ended - started)) -lt 10 ] || fail "the timeout took $((ended - started)) s"
    echo "ok: a silent address is reported ($(cat "$work/silent.err")), exit code 1"
}

# The port is not shared: a second program on the same address and port fails at once, with a plain
# message, and cannot take the answers of the first.
check_port_not_shared() {
    local first code=0
    timeout 30 "$reader" scan --target "$inner_broadcast" --bind "$outer_ip" --wait 3 >/dev/null 2>&1 &
    first=$!
    sleep 1
    timeout 30 "$reader" scan --bind "$outer_ip" --wait 1 >"$work/second.out" 2>"$work/second.err" || code=$?
    [ "$code" = 1 ] || fail "a second program on the same port ended with exit code $code, not 1"
    grep -q "another program is using the address" "$work/second.err" || fail "the port in use is not reported in plain words: $(cat "$work/second.err")"
    [ ! -s "$work/second.out" ] || fail "the second program printed '$(cat "$work/second.out")'"
    # the first search ends by itself, so the next check finds its port free
    wait "$first" || fail "the first program was disturbed by the second"
    echo "ok: a second program on the same port fails ($(cat "$work/second.err"))"
}

# A search lists only devices of its own network: a broadcast on another interface is not heard.
check_other_network_not_heard() {
    local other_ip=10.88.0.2 found sender
    # a veth pair, because a dummy interface has no broadcast address; the peer only has to be up
    ip link add other0 type veth peer name other1
    ip addr add "$other_ip/24" dev other0
    ip link set other0 up
    ip link set other1 up
    (
        for _ in $(seq 12); do
            printf '\x81\x0b\x00\x18\x01\x20\xff\xff\x00\xff\x10\x00\xc4\x02\x00\x10\x93\x22\x05\xc4\x91\x00\x21\x0f' \
                | socat -u - "UDP-DATAGRAM:10.88.0.255:47808,broadcast,bind=$other_ip" 2>/dev/null || true
            sleep 0.25
        done
    ) &
    sender=$!
    found=$(timeout 30 "$reader" scan --target "$inner_broadcast" --bind "$outer_ip" --wait 3 2>"$work/other.err") \
        || fail "scan failed while a device announced itself on another network: $(cat "$work/other.err")"
    wait "$sender" || true
    printf '%s\n' "$found" | grep -q "^4243" && fail "scan --bind $outer_ip listed a device of another network: '$found'"
    echo "ok: a device announcing itself on another network is not listed"
}

# Reading needs no broadcasts, so a program that holds the broadcast address does not stop it.
check_read_without_broadcast_listener() {
    local holder_pid
    socat -u UDP-RECV:47808,bind=255.255.255.255 - >/dev/null 2>&1 &
    holder_pid=$!
    sleep 0.5
    kill -0 "$holder_pid" 2>/dev/null || fail "could not hold 255.255.255.255:47808 for the test"
    timeout 30 "$reader" read "$inner_ip" --bind "$outer_ip" --port 47808 >"$work/held.out" 2>"$work/held.err" \
        || fail "read failed while another program held the broadcast address: $(cat "$work/held.err")"
    kill "$holder_pid" 2>/dev/null || true
    wait "$holder_pid" 2>/dev/null || true
    grep -q "^device 1001	AHU-01	" "$work/held.out" || fail "read did not list the device while the broadcast address was held"
    echo "ok: read works while another program holds the broadcast address"
}

check_device 1001 47808 AHU-01
check_device 21 47809 'DDC_#21'
check_scan 1001 47808 AHU-01
check_scan 21 47809 'DDC_#21'
check_broadcast_scan
check_broadcast_answer
check_silence
check_port_not_shared
check_other_network_not_heard
check_read_without_broadcast_listener
