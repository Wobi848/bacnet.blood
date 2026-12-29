#!/usr/bin/env bash
# The checks of trend logs against both reference devices: bacnetio's simulated plant (device 1001, port 47808; a Trend
# Log and a Trend Log Multiple) and the server of bacnet-stack 1.8.0 (device 3001, port 47811; a Trend Log whose buffer
# of 1000 records is full). `bacnet_reader trend` must list the records, times and values, that bacnetio's own trend
# export (its local web server, inside this namespace) holds, all of them in order, and `--last` the newest of them.
#
# Everything runs in a network namespace of its own (`unshare -Urn`), in two: see tests/devices.sh.
#
# Usage: tests/logs.sh   (the variables of tests/devices.sh say where the simulators are)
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
for _ in $(seq 50); do
    grep -q "Simulated device" "$work/plant.log" && nsenter -t "$holder" -n ss -uln | grep -q ":47811 " && break
    sleep 0.1
done
grep -q "Simulated device" "$work/plant.log" || fail "the simulated plant did not start: $(cat "$work/plant.log")"
nsenter -t "$holder" -n ss -uln | grep -q ":47811 " || fail "the server of bacnet-stack did not start: $(cat "$work/stack.log")"

# --- helpers ------------------------------------------------------------------------------------
# bacnetio_trend ID PORT TYPE INSTANCE FILE [PATH]: the trend as bacnetio's web server exports it (or what it says at PATH of the object). It has the reader's own
# address and port, so it runs only while this function does.
bacnetio_trend() {
    local id=$1 port=$2 type=$3 instance=$4 file=$5 path=${6:-trend.csv} server found=""
    timeout 60 "$simulators/bacnetio" --no-browser --web-port 8081 --data-dir "$work/web-$id-$type" >"$work/web.log" 2>&1 &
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
    curl -sf "$web/devices/$id/objects/$type/$instance/$path" >"$file" || fail "bacnetio could not read $path of $type,$instance of device $id: $(curl -s "$web/devices/$id/objects/$type/$instance/$path")"
    kill "$server" 2>/dev/null || true
    wait "$server" 2>/dev/null || true
}

# same_records READER BACNETIO: the same times and numbers, line for line
same_records() {
    awk '
        FNR == 1 && NR != FNR { next }
        {
            sub(/\r$/, "")
            if (NR == FNR) {
                # "2026-11-01 (Sun) 00:00:00.00<TAB>18.0"
                split($0, f, "\t"); split(f[1], t, " ")
                line = t[1] " " substr(t[3], 1, 8)
                for (i = 2; i in f; i++) line = line ";" (f[i] + 0)
                delete f
                mine[++count] = line
            } else {
                n = split($0, f, ";")
                line = f[1]
                for (i = 2; i <= n; i++) line = line ";" (f[i] + 0)
                theirs++
                if (mine[theirs] != line) { print "record " theirs ": " mine[theirs] " / " line; differs = 1; exit }
            }
        }
        END { exit differs || theirs != count || count == 0 }
    ' "$1" "$2"
}

check_trend() {
    local id=$1 port=$2 type=$3 instance=$4 records=$5 label="device $1 log $3,$4"
    local csv="$work/$id-$type.csv" mine="$work/$id-$type.mine"
    bacnetio_trend "$id" "$port" "$type" "$instance" "$csv"
    timeout 60 "$reader" trend "$inner_ip" "$type,$instance" --bind "$outer_ip" --port "$port" >"$mine" 2>"$work/err" || fail "trend of $label failed: $(cat "$work/err")"
    [ "$(wc -l <"$mine")" -eq "$records" ] || fail "trend of $label lists $(wc -l <"$mine") records, not $records"
    ! grep -q "overwrote" "$work/err" || fail "trend of $label reports a gap"
    same_records "$mine" "$csv" >"$work/diff" || fail "trend of $label differs from bacnetio: $(cat "$work/diff")"

    # the comparison must refuse records that differ
    sed '3s/\t[^\t]*/\t-1/' "$mine" >"$work/doctored"
    if same_records "$work/doctored" "$csv" >/dev/null; then fail "the comparison does not notice a changed value"; fi
    sed '$d' "$mine" >"$work/short"
    if same_records "$work/short" "$csv" >/dev/null; then fail "the comparison does not notice a missing record"; fi

    timeout 30 "$reader" trend "$inner_ip" "$type,$instance" --last 3 --bind "$outer_ip" --port "$port" >"$work/last" 2>"$work/err" || fail "trend --last of $label failed: $(cat "$work/err")"
    tail -3 "$mine" | cmp -s - "$work/last" || fail "trend --last 3 of $label shows: $(cat "$work/last")"
    echo "ok: $label: $records records, times and values agree with bacnetio; --last 3 gives the newest three"
}

check_trend 1001 47808 20 1 96
check_trend 1001 47808 27 1 96
check_trend 3001 47811 20 0 1000

# The Event Log of bacnetio's plant (event-log,1, "Alarm history"): bacnetio's web server has no export of its records (it reads the buffer with
# ReadProperty, which a Log_Buffer refuses), so its counts are what it witnesses: Record_Count and Total_Record_Count. The records are those
# that the plant is built to hold (its fixture: the filter at 02:10, the supply air too warm at 03:40 and normal again at 04:05, an
# acknowledgement at 07:30), in words. The server of bacnet-stack has no Event Log: the object is refused as unknown.
check_event_log() {
    local properties="$work/event-log.json" mine="$work/event-log.mine"
    bacnetio_trend 1001 47808 25 1 "$properties" properties
    [ "$(jq -r '.[] | select(.property == "record-count") | .value' "$properties")" = 4 ] || fail "bacnetio does not say that the event log holds 4 records: $(jq -c '.[] | select(.property == "record-count")' "$properties")"
    [ "$(jq -r '.[] | select(.property == "total-record-count") | .value' "$properties")" = 4 ] || fail "bacnetio does not say that 4 records were written to the event log"
    timeout 60 "$reader" trend "$inner_ip" event-log,1 --bind "$outer_ip" --port 47808 >"$mine" 2>"$work/err" || fail "trend of the event log failed: $(cat "$work/err")"
    printf '%s\n' \
        "2026-11-01 (Sun) 02:10:00.00	binary-input 1 normal to off-normal	out-of-range	alarm	Filter dirty" \
        "2026-11-01 (Sun) 03:40:00.00	analog-input 1 normal to high-limit	out-of-range	alarm	Supply air too warm" \
        "2026-11-01 (Sun) 04:05:00.00	analog-input 1 high-limit to normal	out-of-range	alarm	Supply air normal" \
        "2026-11-01 (Sun) 07:30:00.00	analog-input 1 ? to normal	out-of-range	ack-notification	" >"$work/event-log.expected"
    cmp -s "$mine" "$work/event-log.expected" || fail "the event log is not what the plant holds: $(cat "$mine")"
    grep -q "^4 record(s)" "$work/err" || fail "the reader does not count 4 records: $(cat "$work/err")"
    timeout 60 "$reader" trend "$inner_ip" event-log,1 --last 2 --bind "$outer_ip" --port 47808 >"$work/event-log.last" 2>"$work/err" || fail "trend --last of the event log failed: $(cat "$work/err")"
    tail -2 "$mine" | cmp -s - "$work/event-log.last" || fail "trend --last 2 of the event log shows: $(cat "$work/event-log.last")"
    if timeout 60 "$reader" trend "$inner_ip" event-log,1 --bind "$outer_ip" --port 47811 >/dev/null 2>"$work/err"; then fail "bacnet-stack has no event log, and the reader lists one"; fi
    grep -q "code unknown-object" "$work/err" || fail "the refusal of a missing event log is not in the device's words: $(cat "$work/err")"
    echo "ok: the event log of the plant has the 4 records bacnetio counts, in words, oldest first; --last 2 gives the newest two; bacnet-stack has none"
}

check_event_log
