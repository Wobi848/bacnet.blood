#!/usr/bin/env bash
# The checks of schedules and calendars against both reference devices: bacnetio's simulated plant (device 1001, port
# 47808; a Schedule with a week from Monday to Friday) and the server of bacnet-stack 1.8.0 (device 3001, port 47811; a
# Schedule with an empty week and a Calendar with no dates). bacnetio's own local web server is the independent reader.
#
#   - `bacnet_reader schedule` must show the week of each device as bacnetio reads it, day by day, with the same times
#     and values, and as many exceptions (neither device has one at first).
#   - The value that the reader works out for the device's own clock must be the Present_Value that the device itself
#     reports for the schedule, in both devices.
#   - With --at the value is that of hand-written cases (a change counts from its own second on; Friday night does not go
#     into Saturday; an empty day has the default).
#   - bacnetio's plant takes a new Saturday (its web server writes it, to the simulator only): the reader shows it as bacnetio
#     does, and the value on that Saturday follows it.
#   - `schedule ... calendar,1` lists the dates of the Calendar of bacnet-stack as bacnetio does; the plant has none, and
#     the reader says so in the device's words. An object that is neither a schedule nor a calendar is refused without
#     sending anything.
#
#   - Writing (the end of the script): `schedule-day` and `schedule-exception` write a Monday and an exception to both devices
#     and bacnetio reads them back; without --yes nothing is written. The Calendar of bacnet-stack refuses its dates
#     (write-access-denied) and the plant has no Calendar: both refusals are shown in the device's words.
#
# Everything runs in a network namespace of its own (`unshare -Urn`), in two: see tests/devices.sh. Only the simulators are
# written to (by bacnetio, once, the Saturday of the plant; by the reader, a Monday and an exception); there is no other device on this network.
#
# Usage: tests/schedules.sh   (the variables of tests/devices.sh say where the simulators are)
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
require_tools unshare nsenter ip awk ss curl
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


# --- helpers ------------------------------------------------------------------------------------
# bacnetio_get ID PORT PATH FILE: what bacnetio's web server says at PATH of the device (a JSON text). It has the reader's own
# address and port, so it runs only while this function does.
bacnetio_get() {
    local id=$1 port=$2 path=$3 file=$4 server found=""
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
    if [ -n "${BODY:-}" ]; then
        curl -s -X POST "$web/devices/$id/$path" -H 'content-type: application/json' -d "$BODY" >"$file"
    else
        curl -s "$web/devices/$id/$path" >"$file"
    fi
    kill "$server" 2>/dev/null || true
    wait "$server" 2>/dev/null || true
}

# schedule ID PORT ARGUMENTS...: what the reader shows, which must work
show() {
    local port=$1 object=$2
    shift 2
    timeout 60 "$reader" schedule "$inner_ip" "$object" --bind "$outer_ip" --port "$port" "$@" 2>"$work/err" || fail "schedule $object of port $port failed: $(cat "$work/err")"
}

# normal_changes: lines of "TIME VALUE|TIME VALUE", the times to the second and the values as numbers
normal_changes() {
    awk '{ n = split($0, c, "|"); out = ""
        for (i = 1; i <= n; i++) { split(c[i], f, " "); t = substr(f[1], 1, 8); v = f[2]; if (v ~ /^-?[0-9.]+$/) v = v + 0; out = out (i > 1 ? "|" : "") t " " v }
        print out }'
}

# reader_week: the week of the reader's text, a line for each day
reader_week() {
    awk '/^  (Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday): / { line = $0; sub(/^  [A-Za-z]+: /, "", line)
        if (line == "-") { print ""; next }
        n = split(line, c, ", "); out = ""
        for (i = 1; i <= n; i++) { split(c[i], f, " "); out = out (i > 1 ? "|" : "") f[1] " " f[2] }
        print out }' "$1" | normal_changes
}

# bacnetio_week FILE: the same from bacnetio's JSON
bacnetio_week() {
    jq -r '.week[] | map(.time + " " + .value) | join("|")' "$1" | normal_changes
}

reader_exceptions() { awk '/^exceptions:/ { on = 1; next } on && /^  [0-9]+: / { count++ } END { print count + 0 }' "$1"; }

# value_of TEXT: the value of a line "value at ...: 21.5 (weekly, Monday)" or "present value: 21.5; ..."
now_value() { sed -n 's/^value at [^:]*:[0-9:.]*: \([^ ]*\) .*/\1/p' "$1"; }
device_value() { sed -n 's/^present value: \([^;]*\);.*/\1/p' "$1"; }
same_number() { awk -v a="$1" -v b="$2" 'BEGIN { if (a == b) exit 0; if (a ~ /^-?[0-9.]+$/ && b ~ /^-?[0-9.]+$/ && a + 0 == b + 0) exit 0; exit 1 }'; }

check_schedule() {
    local id=$1 port=$2 label="device $1 schedule 1"
    local mine="$work/$id.schedule" theirs="$work/$id.json"
    show "$port" schedule,1 >"$mine"
    bacnetio_get "$id" "$port" objects/17/1/schedule "$theirs"
    jq -e . "$theirs" >/dev/null || fail "bacnetio could not read the $label: $(cat "$theirs")"
    reader_week "$mine" >"$work/$id.mine.week"
    bacnetio_week "$theirs" >"$work/$id.their.week"
    [ "$(wc -l <"$work/$id.mine.week")" -eq 7 ] || fail "the reader shows $(wc -l <"$work/$id.mine.week") days of the $label"
    # bacnetio leaves out the days of the end of the week that have no changes
    local day
    for day in $(seq 7); do
        [ "$(sed -n "${day}p" "$work/$id.mine.week")" = "$(sed -n "${day}p" "$work/$id.their.week")" ] || fail "day $day of the $label: the reader shows '$(sed -n "${day}p" "$work/$id.mine.week")', bacnetio '$(sed -n "${day}p" "$work/$id.their.week")'"
    done
    [ "$(reader_exceptions "$mine")" -eq "$(jq '.exceptions | length' "$theirs")" ] || fail "the exceptions of the $label differ from bacnetio's"
    same_number "$(now_value "$mine")" "$(device_value "$mine")" || fail "the $label: the value at the device's clock is $(now_value "$mine"), the device's Present_Value is $(device_value "$mine")"
    echo "ok: $label: the week and the exceptions agree with bacnetio; the value now is the device's own ($(device_value "$mine"))"
}

check_at() {
    local port=$1 object=$2 moment=$3 expected=$4
    show "$port" "$object" --at "$moment" >"$work/at"
    local found
    found=$(sed -n 's/^value at [^:]*:[0-9:.]*: //p' "$work/at")
    [ "$found" = "$expected" ] || fail "$object at $moment: the reader says '$found', not '$expected'"
}

# --- the checks ---------------------------------------------------------------------------------
check_schedule 1001 47808
check_schedule 3001 47811

# hand-written cases, from the week read from the plant: Monday to Friday 06:00 21.5 and 18:00 17, the default 17
check_at 47808 schedule,1 "2026-11-02 05:59:59" "17.0 (default)"
check_at 47808 schedule,1 "2026-11-02 06:00" "21.5 (weekly, Monday)"
check_at 47808 schedule,1 "2026-11-02 18:00" "17.0 (weekly, Monday)"
check_at 47808 schedule,1 "2026-11-06 23:59:59" "17.0 (weekly, Friday)"
check_at 47808 schedule,1 "2026-11-07 12:00" "17.0 (default)"
check_at 47808 schedule,1 "2026-11-02 25:00" "undecided: the moment is not one date and time"
check_at 47811 schedule,1 "2026-11-02 12:00" "null (default)"
echo "ok: the values at fixed moments are the ones written out by hand"

# a new Saturday, written by bacnetio to its simulated plant
BODY='{"day":5,"changes":"08:00 19; 12:00 17"}' bacnetio_get 1001 47808 objects/17/1/schedule "$work/written"
check_schedule 1001 47808
check_at 47808 schedule,1 "2026-11-07 07:59:59" "17.0 (default)"
check_at 47808 schedule,1 "2026-11-07 08:00" "19.0 (weekly, Saturday)"
check_at 47808 schedule,1 "2026-11-07 12:00" "17.0 (weekly, Saturday)"
grep -q "^  Saturday: 08:00:00.00 19.0, 12:00:00.00 17.0$" "$work/1001.schedule" || fail "the reader does not show the new Saturday: $(cat "$work/1001.schedule")"
echo "ok: a Saturday written by bacnetio is shown and decides the value"

# the Calendar of bacnet-stack, and the plant that has none
show 47811 calendar,1 >"$work/calendar"
bacnetio_get 3001 47811 objects/6/1/calendar "$work/calendar.json"
mine_dates=$(sed -n 's/^  [0-9]*: //p' "$work/calendar" | wc -l)
their_dates=$(jq 'if type == "array" then length else -1 end' "$work/calendar.json")
[ "$mine_dates" -eq "$their_dates" ] || fail "the calendar has $mine_dates dates for the reader and $their_dates for bacnetio: $(cat "$work/calendar" "$work/calendar.json")"
grep -q "^calendar 1$" "$work/calendar" || fail "the calendar is not named: $(cat "$work/calendar")"
echo "ok: the calendar of bacnet-stack has $mine_dates date(s) for both readers"
if timeout 60 "$reader" schedule "$inner_ip" calendar,1 --bind "$outer_ip" --port 47808 >"$work/none" 2>"$work/err"; then fail "a calendar that the plant does not have was shown: $(cat "$work/none")"; fi
grep -q "unknown-object" "$work/err" || fail "the plant has no calendar, and the reader does not say so in the device's words: $(cat "$work/err")"
if timeout 60 "$reader" schedule "$inner_ip" analog-input,1 --bind "$outer_ip" --port 47808 >"$work/none" 2>"$work/err"; then fail "an analog input was taken for a schedule"; fi
grep -q "schedule" "$work/err" || fail "an object that is no schedule is not refused in plain words: $(cat "$work/err")"
echo "ok: an object that is missing or no schedule is refused in words"

# --- writing -----------------------------------------------------------------------------------
# The reader writes a Monday and an exception to both devices, and bacnetio (the independent reader) says what they hold. What
# the devices refuse is said as it is: bacnet-stack does not let the dates of its Calendar be written (write-access-denied),
# and the plant has no Calendar.
# written TEST COMMAND...: runs the command of the reader, which must succeed, and keeps what it said in $work/said
written() {
    local port=$1 verb=$2
    shift 2
    timeout 60 "$reader" "$verb" "$inner_ip" "$@" --bind "$outer_ip" --port "$port" >"$work/said" 2>"$work/err" || fail "$verb $* at port $port failed: $(cat "$work/said" "$work/err")"
}

for device in "1001 47808 21.5 20 16" "3001 47811 - null null"; do
    set -- $device
    id=$1 port=$2
    # without --yes nothing is written (the stack's schedule has no value but null to take the type from, so null it is)
    bacnetio_get "$id" "$port" objects/17/1/schedule "$work/$id.start.json"
    written "$port" schedule-day schedule,1 monday "06:00=null"
    grep -q "^will write" "$work/said" && ! grep -q "^after" "$work/said" || fail "device $id: a write without --yes shows no plan, or writes: $(cat "$work/said")"
    grep -q "nothing was written" "$work/err" || fail "device $id: a write without --yes does not say that nothing was written"
    bacnetio_get "$id" "$port" objects/17/1/schedule "$work/$id.before.json"
    [ "$(bacnetio_week "$work/$id.before.json" | sed -n 1p)" = "$(bacnetio_week "$work/$id.start.json" | sed -n 1p)" ] || fail "device $id: Monday changed without --yes"
    # a Monday, accepted, and read back by bacnetio
    written "$port" schedule-day schedule,1 monday "06:00=$4,18:00=$5" --yes
    grep -q "^element 1	accepted" "$work/said" || fail "device $id: the Monday was not accepted: $(cat "$work/said")"
    bacnetio_get "$id" "$port" objects/17/1/schedule "$work/$id.after.json"
    [ "$(bacnetio_week "$work/$id.after.json" | sed -n 1p)" = "06:00:00 $4|18:00:00 $5" ] || fail "device $id: bacnetio reads '$(bacnetio_week "$work/$id.after.json" | sed -n 1p)' as Monday, not what was written"
    # one exception, added at the end, and read back
    written "$port" schedule-exception schedule,1 "00:00=$5" --date 2026-12-25 --priority 3 --yes
    bacnetio_get "$id" "$port" objects/17/1/schedule "$work/$id.exception.json"
    [ "$(jq '.exceptions | length' "$work/$id.exception.json")" -eq 1 ] || fail "device $id: bacnetio does not read the exception that was written: $(cat "$work/$id.exception.json")"
    show "$port" schedule,1 >"$work/$id.after"
    grep -q "priority 3" "$work/$id.after" && grep -q "2026-12-25" "$work/$id.after" || fail "device $id: the reader does not show the exception it wrote: $(cat "$work/$id.after")"
    echo "ok: device $id takes a Monday and an exception from the reader; bacnetio reads them"
done

# the dates of a calendar: bacnet-stack refuses them, in its words, and nothing is changed; the plant has no calendar
if timeout 60 "$reader" calendar-dates "$inner_ip" calendar,1 "2026-12-25" --yes --bind "$outer_ip" --port 47811 >"$work/said" 2>"$work/err"; then fail "bacnet-stack took the dates of its calendar"; fi
grep -q "write-access-denied" "$work/said" "$work/err" || fail "the refusal of the calendar of bacnet-stack is not in the device's words: $(cat "$work/said" "$work/err")"
if timeout 60 "$reader" calendar-dates "$inner_ip" calendar,1 "2026-12-25" --yes --bind "$outer_ip" --port 47808 >"$work/said" 2>"$work/err"; then fail "the plant took a calendar it does not have"; fi
grep -q "unknown-object" "$work/err" || fail "the plant has no calendar, and the reader does not say so: $(cat "$work/err")"
echo "ok: the dates of a calendar are refused in the device's words (bacnet-stack: write-access-denied; the plant has no calendar)"
