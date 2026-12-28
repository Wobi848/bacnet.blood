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
# bacnetio_trend ID PORT TYPE INSTANCE FILE: the trend as bacnetio's web server exports it. It has the reader's own
# address and port, so it runs only while this function does.
bacnetio_trend() {
    local id=$1 port=$2 type=$3 instance=$4 file=$5 server found=""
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
    curl -sf "$web/devices/$id/objects/$type/$instance/trend.csv" >"$file" || fail "bacnetio could not read the trend $type,$instance of device $id: $(curl -s "$web/devices/$id/objects/$type/$instance/trend.csv")"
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
