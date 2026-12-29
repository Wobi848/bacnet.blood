#!/usr/bin/env bash
# The checks of setting the time against both reference devices: bacnetio's simulated plant (device 1001, port 47808) and the
# server of bacnet-stack 1.8.0 (device 3001, port 47811). bacnetio's own local web server (inside this namespace) reads the
# clock of each device as the independent witness: its Local_Date, Local_Time, UTC_Offset and Daylight_Savings_Status.
#
#   - `bacnet_reader clock` shows the clock that bacnetio reads (within a few seconds).
#   - `clock --set` without --yes sends nothing: the clock is not changed.
#   - `clock --set TIME --yes` (TimeSynchronization) sets the clock of both devices to that time.
#   - `clock --set-utc TIME --yes` (UTCTimeSynchronization) sets it to that time turned into local time by the device's own
#     UTC_Offset and daylight saving status, as bacnetio reads them: so the two services are not mixed up.
#   - a date that does not exist, and --set with --set-utc, are refused and change nothing.
#
# Everything runs in a network namespace of its own (`unshare -Urn`), in two: see tests/devices.sh. Only the clocks of the
# simulators are set, never a machine's, and no other device is on this network. TimeSynchronization is unconfirmed, so what
# is checked is the clock that is read back, not an answer.
#
# Usage: tests/clock.sh   (the variables of tests/devices.sh say where the simulators are)
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib.sh
. "$root/tests/lib.sh"
reader=${BACNET_READER:-$root/bacnet_reader}
outer_ip=10.77.0.2
inner_ip=10.77.0.1
web=http://127.0.0.1:8081/api

for program in $simulator_programs; do
    [ -x "$simulators/$program" ] || fail "$simulators/$program is missing; build the bacnetio simulators first (set BACNET_SIMULATORS to their folder)"
done
[ -x "$stack_server" ] || fail "$stack_server is missing; build bacnet-stack first (set BACNET_STACK to its folder)"
require_tools unshare nsenter ip awk ss curl jq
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
    grep -q "Simulated device" "$work/plant.log" && nsenter -t "$holder" -n ss -uln | grep -q ":47811 " && break
    sleep 0.1
done
grep -q "Simulated device" "$work/plant.log" || fail "the simulated plant did not start: $(cat "$work/plant.log")"
nsenter -t "$holder" -n ss -uln | grep -q ":47811 " || fail "the server of bacnet-stack did not start: $(cat "$work/stack.log")"

# --- helpers ------------------------------------------------------------------------------------
# bacnetio_clock ID PORT FILE: the properties of the device object as bacnetio's web server reads them (a JSON list). It has the
# reader's own address and port, so it runs only while this function does.
bacnetio_clock() {
    local id=$1 port=$2 file=$3 server found=""
    timeout 60 "$simulators/bacnetio" --no-browser --web-port 8081 --data-dir "$work/web-$id-$RANDOM" >"$work/web.log" 2>&1 &
    server=$!
    remember_pid "$server"
    for _ in $(seq 50); do
        curl -s "$web/info" >/dev/null && break
        sleep 0.1
    done
    curl -s -X POST "$web/scan" -H 'content-type: application/json' \
        -d "{\"interface\":\"$outer_ip\",\"port\":$port,\"address\":\"$inner_ip:$port\",\"sweep\":false}" >/dev/null || fail "bacnetio did not take the search for device $id"
    for _ in $(seq 100); do
        curl -s "$web/devices" | grep -q "\"instance\":$id," && found=yes && break
        sleep 0.1
    done
    [ -n "$found" ] || fail "bacnetio did not find device $id: $(curl -s "$web/devices")"
    curl -s "$web/devices/$id/objects/8/$id/properties" >"$file"
    kill "$server" 2>/dev/null || true
    wait "$server" 2>/dev/null || true
}

property_of() { jq -r --arg name "$2" '.[] | select(.property == $name) | .value' "$1"; }

# seconds_of DATE TIME: seconds since the epoch of a date and a time of day, whatever the zone: only differences are used
seconds_of() { date -u -d "$1 $2" +%s; }

# reader_clock ID: the clock as the reader shows it, "DATE TIME" (the fractions of a second cut off)
reader_clock() {
    timeout 60 "$reader" clock "$inner_ip" --bind "$outer_ip" --port "$1" 2>"$work/err" | awk -F'\t' '$1 == "clock" { split($2, f, " "); print f[1], substr(f[3], 1, 8) }' || fail "clock of port $1 failed: $(cat "$work/err")"
}

# same_moment "DATE TIME" "DATE TIME" SECONDS WHAT: the second is not earlier than the first and not more than SECONDS later
within() {
    local from from_seconds to_seconds
    from_seconds=$(seconds_of $1)
    to_seconds=$(seconds_of $2)
    [ "$to_seconds" -ge "$from_seconds" ] && [ $((to_seconds - from_seconds)) -le "$3" ] || fail "$4: the clock reads $2, expected $1 to $3 seconds later"
}

check_device() {
    local id=$1 port=$2 label="device $1"
    bacnetio_clock "$id" "$port" "$work/$id.before"
    local their_date their_time mine
    their_date=$(property_of "$work/$id.before" local-date)
    their_time=$(property_of "$work/$id.before" local-time)
    mine=$(reader_clock "$port")
    [ -n "$mine" ] || fail "$label: the reader shows no clock"
    within "$their_date $their_time" "$mine" 20 "$label: the reader's clock against bacnetio's"

    # without --yes nothing is sent
    timeout 60 "$reader" clock "$inner_ip" --bind "$outer_ip" --port "$port" --set "2026-11-02 06:30:15" >"$work/$id.dry" 2>"$work/err" || fail "$label: the dry run failed: $(cat "$work/err")"
    grep -q "^will send	local	2026-11-02" "$work/$id.dry" || fail "$label: the dry run does not say what it would send: $(cat "$work/$id.dry")"
    bacnetio_clock "$id" "$port" "$work/$id.dryrun"
    [ "$(property_of "$work/$id.dryrun" local-date)" != "2026-11-02" ] || fail "$label: a dry run changed the clock"

    # TimeSynchronization: the clock stands at the time that was sent
    timeout 60 "$reader" clock "$inner_ip" --bind "$outer_ip" --port "$port" --set "2026-11-02 06:30:15" --yes >"$work/$id.set" 2>"$work/err" || fail "$label: --set failed: $(cat "$work/err")"
    grep -q "^before	" "$work/$id.set" && grep -q "^sent	" "$work/$id.set" && grep -q "^after	" "$work/$id.set" || fail "$label: --set does not show before, sent and after: $(cat "$work/$id.set")"
    bacnetio_clock "$id" "$port" "$work/$id.after"
    [ "$(property_of "$work/$id.after" local-date)" = "2026-11-02" ] || fail "$label: the date after --set is $(property_of "$work/$id.after" local-date)"
    within "2026-11-02 06:30:15" "2026-11-02 $(property_of "$work/$id.after" local-time)" 60 "$label: the time after --set"

    # UTCTimeSynchronization: the time sent, as the device turns it into its local time
    local offset daylight shift expected
    timeout 60 "$reader" clock "$inner_ip" --bind "$outer_ip" --port "$port" --set-utc "2026-11-02 07:45:00" --yes >"$work/$id.utc" 2>"$work/err" || fail "$label: --set-utc failed: $(cat "$work/err")"
    bacnetio_clock "$id" "$port" "$work/$id.utc.after"
    offset=$(property_of "$work/$id.utc.after" utc-offset)
    daylight=$(property_of "$work/$id.utc.after" daylight-savings-status)
    shift=$((0 - offset))
    [ "$daylight" != "true" ] || shift=$((shift + 60))
    expected=$(date -u -d "2026-11-02 07:45:00 UTC $shift minutes" "+%Y-%m-%d %H:%M:%S")
    [ "$(property_of "$work/$id.utc.after" local-date)" = "${expected% *}" ] || fail "$label: the date after --set-utc is $(property_of "$work/$id.utc.after" local-date), expected ${expected% *} (utc-offset $offset, daylight saving $daylight)"
    within "$expected" "${expected% *} $(property_of "$work/$id.utc.after" local-time)" 60 "$label: the time after --set-utc (utc-offset $offset, daylight saving $daylight)"
    echo "$label: UTC_Offset $offset, daylight saving $daylight: 07:45 UTC became $(property_of "$work/$id.utc.after" local-time)"

    # a date that does not exist, and both options, are refused and change nothing
    if timeout 60 "$reader" clock "$inner_ip" --bind "$outer_ip" --port "$port" --set "2026-02-30 10:00" --yes >"$work/$id.bad" 2>"$work/err"; then
        fail "$label: a date that does not exist was sent"
    fi
    grep -q "no date and time that exists" "$work/err" || fail "$label: the refusal of a date that does not exist says: $(cat "$work/err")"
    if timeout 60 "$reader" clock "$inner_ip" --bind "$outer_ip" --port "$port" --set "2026-11-02 06:00" --set-utc "2026-11-02 06:00" --yes 2>"$work/err" >/dev/null; then
        fail "$label: --set and --set-utc together were taken"
    fi
    bacnetio_clock "$id" "$port" "$work/$id.refused"
    [ "$(property_of "$work/$id.refused" local-date)" = "${expected% *}" ] || fail "$label: a refused request changed the clock"
    echo "$label: the clock is shown, set as local time and as UTC, and refused when it must be"
}

check_device 1001 47808
check_device 3001 47811
echo "ok: clock"
