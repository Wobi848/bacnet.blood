#!/usr/bin/env bash
# The checks of reading files (AtomicReadFile) against both reference devices: bacnetio's simulated plant (device 1001,
# port 47808; file,1 is a file of records) and the server of bacnet-stack 1.8.0 (device 3001, port 47811; file,1 is a
# file with stream access, which it keeps in files/backup_1.bin below its working folder, as the file's Description
# says). `bacnet_reader file` must give the octets that bacnetio's own file export (its local web server, inside this
# namespace) gives, and for the server those of the file on disk.
#
# No reference device has a file of records larger than one answer, and none answers in segments here: that is checked
# in memory only (file_read_tests.blood).
#
# Everything runs in a network namespace of its own (`unshare -Urn`), in two: see tests/devices.sh.
#
# Usage: tests/files.sh   (the variables of tests/devices.sh say where the simulators are)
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
require_tools unshare nsenter ip ss curl cmp head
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

# the file of the server: many answers long, every octet value in it
mkdir -p "$work/stack/files"
head -c 20000 /dev/urandom >"$work/stack/files/backup_1.bin"

nsenter -t "$holder" -n timeout 120 "$simulators/examples/simulated_plant" "$inner_ip" 47808 >"$work/plant.log" 2>&1 &
remember_pid "$!"
(cd "$work/stack" && exec nsenter -t "$holder" -n --wd="$work/stack" env BACNET_IP_PORT=47811 BACNET_IFACE=veth1 timeout 120 "$stack_server" 3001 Stack-3001) >"$work/stack.log" 2>&1 &
remember_pid "$!"
for _ in $(seq 50); do
    grep -q "Simulated device" "$work/plant.log" && nsenter -t "$holder" -n ss -uln | grep -q ":47811 " && break
    sleep 0.1
done
grep -q "Simulated device" "$work/plant.log" || fail "the simulated plant did not start: $(cat "$work/plant.log")"
nsenter -t "$holder" -n ss -uln | grep -q ":47811 " || fail "the server of bacnet-stack did not start: $(cat "$work/stack.log")"

# --- helpers ------------------------------------------------------------------------------------
# bacnetio_file ID PORT FILE: file,1 of the device as bacnetio's web server gives it. It has the reader's own address
# and port, so it runs only while this function does.
bacnetio_file() {
    local id=$1 port=$2 file=$3 server found=""
    timeout 60 "$simulators/bacnetio" --no-browser --web-port 8081 --data-dir "$work/web-$id" >"$work/web.log" 2>&1 &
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
    curl -sf "$web/devices/$id/objects/10/1/file" >"$file" || fail "bacnetio could not read file,1 of device $id: $(curl -s "$web/devices/$id/objects/10/1/file")"
    kill "$server" 2>/dev/null || true
    wait "$server" 2>/dev/null || true
}

# read_file PORT ARGS...: the reader's file command for file,1
read_file() {
    local port=$1
    shift
    timeout 60 "$reader" file "$inner_ip" file,1 --bind "$outer_ip" --port "$port" "$@"
}

check_file() {
    local id=$1 port=$2 said=$3 label="device $1 file,1"
    local theirs="$work/$id.theirs" mine="$work/$id.mine"
    bacnetio_file "$id" "$port" "$theirs"
    [ -s "$theirs" ] || fail "bacnetio read nothing of $label"
    read_file "$port" >"$mine" 2>"$work/err" || fail "reading $label failed: $(cat "$work/err")"
    cmp "$mine" "$theirs" >"$work/diff" 2>&1 || fail "$label differs from what bacnetio reads: $(cat "$work/diff")"
    grep -qx "$said" "$work/err" || fail "the reader says of $label: $(cat "$work/err")"

    read_file "$port" --output "$work/$id.out" >"$work/stdout" 2>"$work/err" || fail "--output of $label failed: $(cat "$work/err")"
    cmp -s "$work/$id.out" "$theirs" || fail "--output of $label wrote other octets"
    [ ! -s "$work/stdout" ] || fail "--output of $label also writes to standard output"

    echo "mine" >"$work/$id.kept"
    if read_file "$port" --output "$work/$id.kept" >/dev/null 2>"$work/err"; then fail "a local file that is there was overwritten"; fi
    [ "$(cat "$work/$id.kept")" = "mine" ] || fail "a local file that is there was changed"
    grep -q "is there already" "$work/err" || fail "the refusal to overwrite says: $(cat "$work/err")"
    read_file "$port" --output "$work/$id.kept" --overwrite 2>"$work/err" || fail "--overwrite failed: $(cat "$work/err")"
    cmp -s "$work/$id.kept" "$theirs" || fail "--overwrite did not replace the file"

    if read_file "$port" --max-octets 50 --output "$work/$id.short" >/dev/null 2>"$work/err"; then fail "a file longer than --max-octets was taken"; fi
    grep -q "larger than --max-octets (50)" "$work/err" || fail "the refusal of a long file says: $(cat "$work/err")"
    [ ! -e "$work/$id.short" ] || fail "a part of a file that was refused was written"
    echo "ok: $label: $(wc -c <"$theirs") octets as bacnetio reads them; no file is overwritten unasked, a limit holds"
}

check_file 1001 47808 "5 record(s), 105 octets"
check_file 3001 47811 "20000 octets"
cmp -s "$work/3001.mine" "$work/stack/files/backup_1.bin" || fail "what was read of the server is not its file on disk"
echo "ok: the 20000 octets of the server are those of its file on disk"
