#!/usr/bin/env bash
# Builds bacnet_blood, starts the simulated plant (device 1001 "AHU-01", port 47808) and the
# simulated controller (device 21, port 47809) from bacnetio's examples, and checks that
# `bacnet_blood scan` and `bacnet_blood read` show what `bacnetio` shows for the same devices.
#
# Everything runs in a network namespace of its own (`unshare -Urn`), so nothing reaches a real
# network. The namespace holds a second one, joined by a veth pair: the simulators sit at
# 10.77.0.1 in the inner one, bacnet_blood and bacnetio at 10.77.0.2 in the outer one. Two
# namespaces are needed because bacnetio refuses loopback adapters, and because the simulators
# answer only when a packet really crosses an interface.
#
# How the objects are compared (bacnetio's CSV against bacnet_blood's tab-separated lines):
#   - the object type and instance, and the name, must be equal, in the same order;
#   - an empty value must be empty on both sides;
#   - analog inputs and outputs may differ by up to 1.0, because the plant's values move with time;
#   - other numbers (including "35" against "35.0") must be equal as numbers;
#   - binary objects: bacnetio says inactive/active, bacnet_blood prints the enumeration 0/1;
#   - multi-state objects: bacnetio prints the state text, bacnet_blood the state number, so only
#     "bacnet_blood shows a state number (a whole number from 1 up) and bacnetio shows some text, which
#     is not a "(not supported ..." note" is compared;
#   - the unit column of the CSV is not compared: bacnet_blood does not read units.
# The comparison is itself tested: a doctored list must be refused.
#
# Usage: tests/simulators.sh        (BACNET_SIMULATORS=DIR to use simulators elsewhere)
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
simulators=${BACNET_SIMULATORS:-$HOME/.cache/bacnet-blood-simulators/debug}
reader=$root/bacnet_blood
outer_ip=10.77.0.2
inner_ip=10.77.0.1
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
    (cd "$root" && blood build >/dev/null) || fail "blood build failed"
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
        || fail "bacnet_blood read failed for device $id: $(cat "$work/$id.err")"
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
        || fail "bacnet_blood scan failed: $(cat "$work/scan.err")"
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
# our own address does not get those on Linux, so this sends one from a second address of the inner
# network (as device 4242) while `scan --bind` runs.
check_broadcast_answer() {
    local announcer_ip=10.77.0.9 found sender
    nsenter -t "$holder" -n ip addr add "$announcer_ip/24" dev veth1
    (
        for _ in $(seq 12); do
            printf '\x81\x0b\x00\x18\x01\x20\xff\xff\x00\xff\x10\x00\xc4\x02\x00\x10\x92\x22\x05\xc4\x91\x00\x21\x0f' \
                | nsenter -t "$holder" -n socat -u - "UDP-DATAGRAM:10.77.0.255:47808,broadcast,bind=$announcer_ip:47808" 2>/dev/null || true
            sleep 0.25
        done
    ) &
    sender=$!
    found=$(timeout 30 "$reader" scan --bind "$outer_ip" --wait 3 2>"$work/announce.err") \
        || fail "scan failed while a device announced itself by broadcast: $(cat "$work/announce.err")"
    wait "$sender" || true
    printf '%s\n' "$found" | grep -q "^4242	.*	$announcer_ip	\$" \
        || fail "scan --bind $outer_ip did not list the device that announced itself by broadcast: '$found'"
    printf '%s\n' "$found" | grep -q "^1001	AHU-01	$inner_ip	\$" || fail "the plant is missing next to the broadcasting device: '$found'"
    grep -q "^2 device" "$work/announce.err" || fail "the count is not 2: $(cat "$work/announce.err")"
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

check_device 1001 47808 AHU-01
check_device 21 47809 'DDC_#21'
check_scan 1001 47808 AHU-01
check_scan 21 47809 'DDC_#21'
check_broadcast_scan
check_broadcast_answer
check_silence
