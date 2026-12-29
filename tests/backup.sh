#!/usr/bin/env bash
# The checks of backup and restore (clause 19.1) against both reference devices: the server of bacnet-stack 1.8.0
# (device 3001, port 47811), which does both, and bacnetio's simulated plant (device 1001, port 47808), which has no
# backup and restore and refuses to start them.
#
#   - `backup save` and `backup restore` without --yes change nothing;
#   - a backup of bacnet-stack is stored; a wrong password is refused and appears in no output;
#   - over a longer file in the device (a second backup) the file is emptied first;
#   - an object made after the backup, which `bacnetio read` shows, is gone after the restore, and the objects are as
#     before (the value of its load control object aside, which bacnet-stack changes by restoring);
#   - the device is out of backup and restore mode afterwards: it takes the next backup;
#   - the backup of another device is restored into none without --other-device, and the plant refuses both.
#
# Everything runs in a network namespace of its own (`unshare -Urn`), in two: see tests/devices.sh.
#
# Usage: tests/backup.sh   (the variables of tests/devices.sh say where the simulators are)
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib.sh
. "$root/tests/lib.sh"
reader=${BACNET_READER:-$root/bacnet_reader}
outer_ip=10.77.0.2
inner_ip=10.77.0.1
# the password of bacnet-stack's server
password=filister

for program in $simulator_programs; do
    [ -x "$simulators/$program" ] || fail "$simulators/$program is missing; build the bacnetio simulators first (set BACNET_SIMULATORS to their folder)"
done
[ -x "$stack_server" ] || fail "$stack_server is missing; build bacnet-stack first (set BACNET_STACK to its folder)"
require_tools unshare nsenter ip ss
[ -x "$reader" ] || fail "$reader is missing; run tests/simulators.sh, which builds it"
enter_namespace "$@"

start_work_dir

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
# the server keeps its backup file in its working folder
(cd "$work" && exec nsenter -t "$holder" -n env BACNET_IP_PORT=47811 BACNET_IFACE=veth1 timeout 120 "$stack_server" 3001 Stack-3001 >"$work/stack.log" 2>&1) &
remember_pid "$!"
for _ in $(seq 50); do
    grep -q "Simulated device" "$work/plant.log" && nsenter -t "$holder" -n ss -uln | grep -q ":47811 " && break
    sleep 0.1
done
grep -q "Simulated device" "$work/plant.log" || fail "the simulated plant did not start: $(cat "$work/plant.log")"
nsenter -t "$holder" -n ss -uln | grep -q ":47811 " || fail "the server of bacnet-stack did not start: $(cat "$work/stack.log")"

# run_reader PORT WORDS...: WORDS are the command and its arguments after the address; the output is in $work/out and
# $work/err, the exit code in $code, and all of it in $work/all
run_reader() {
    local port=$1 first=$2 second=$3
    shift 3
    code=0
    timeout 40 "$reader" "$first" "$second" "$inner_ip" "$@" --bind "$outer_ip" --port "$port" >"$work/out" 2>"$work/err" || code=$?
    cat "$work/out" "$work/err" >>"$work/all"
}

# objects FILE: the objects of bacnet-stack with names and values, as bacnetio reads them, without the load control's value
objects() {
    timeout 30 "$simulators/bacnetio" read 3001 --address "$inner_ip" --port 47811 --interface "$outer_ip" \
        --data-dir "$work/data" >"$work/listing" 2>&1 && grep -q "Device 3001 " "$work/listing" || fail "bacnetio cannot list device 3001: $(cat "$work/listing")"
    sed 's/^\( *Load control 1 .*\) [0-9]*$/\1/' "$work/listing" >"$1"
}

stored=$work/stack.backup

# --- the backup -----------------------------------------------------------------------------------
run_reader 47811 backup save --output "$stored" --password "$password"
[ "$code" -eq 0 ] && grep -q "add --yes" "$work/err" && [ ! -e "$stored" ] || fail "the dry run of a backup: $(cat "$work/out" "$work/err")"
run_reader 47811 backup save --output "$stored" --password not-the-password --yes
[ "$code" -ne 0 ] && grep -q "password-failure; the device was not put into backup mode" "$work/err" && [ ! -e "$stored" ] ||
    fail "a backup with a wrong password: $(cat "$work/out" "$work/err")"
objects "$work/before"
run_reader 47811 backup save --output "$stored" --password "$password" --yes
[ "$code" -eq 0 ] && grep -q "^saved" "$work/out" && [ -s "$stored" ] || fail "the backup: $(cat "$work/out" "$work/err")"
grep -q "^file.file 1.[1-9][0-9]* octets$" "$work/out" || fail "the backup holds no file: $(cat "$work/out")"
echo "device 3001: backed up, a wrong password refused"

# --- the restore ----------------------------------------------------------------------------------
code=0
timeout 30 "$reader" object create "$inner_ip" analog-value,77 object-name=text:Made --yes --bind "$outer_ip" --port 47811 >"$work/out" 2>&1 || code=$?
[ "$code" -eq 0 ] || fail "making an object to be restored away: $(cat "$work/out")"
objects "$work/changed"
grep -q "Analog value 77 " "$work/changed" || fail "bacnetio does not see the object made after the backup: $(cat "$work/changed")"
# a second backup, with the object: the file in the device is now longer than the one to restore, and has to be emptied
run_reader 47811 backup save --output "$work/longer.backup" --password "$password" --yes
[ "$code" -eq 0 ] && [ "$(wc -c <"$work/longer.backup")" -gt "$(wc -c <"$stored")" ] ||
    fail "the backup with one object more is not longer: $(cat "$work/out" "$work/err")"

run_reader 47811 backup restore "$stored" --password "$password"
[ "$code" -eq 0 ] && grep -q "nothing was written" "$work/err" || fail "the dry run of a restore: $(cat "$work/out" "$work/err")"
objects "$work/dry"
cmp -s "$work/changed" "$work/dry" || fail "a dry run changed the device: $(diff "$work/changed" "$work/dry")"

run_reader 47811 backup restore "$stored" --password "$password" --yes
[ "$code" -eq 0 ] && grep -q "^restored" "$work/out" || fail "the restore: $(cat "$work/out" "$work/err")"
objects "$work/after"
cmp -s "$work/before" "$work/after" || fail "the device is not as before the backup: $(diff "$work/before" "$work/after")"
run_reader 47811 backup save --output "$work/again.backup" --password "$password" --yes
[ "$code" -eq 0 ] || fail "a backup after the restore, so the device is still in a mode: $(cat "$work/out" "$work/err")"
echo "device 3001: restored, an object made after the backup gone (read by bacnetio), out of the mode"

# --- the plant ------------------------------------------------------------------------------------
run_reader 47808 backup save --output "$work/plant.backup" --yes
[ "$code" -ne 0 ] && grep -q "service-request-denied; the device was not put into backup mode" "$work/err" && [ ! -e "$work/plant.backup" ] ||
    fail "a backup of the plant: $(cat "$work/out" "$work/err")"
run_reader 47808 backup restore "$stored" --yes
[ "$code" -ne 0 ] && grep -q "this is another device" "$work/err" || fail "the backup of another device: $(cat "$work/out" "$work/err")"
# the plant's file is read by record, the backup holds octets: found before the restore starts
run_reader 47808 backup restore "$stored" --other-device --yes
[ "$code" -ne 0 ] && grep -q "accessed in another way than the backup's; the device was not put into restore mode" "$work/err" ||
    fail "a file of the other access: $(cat "$work/out" "$work/err")"
# a backup without a file, so that the start itself is reached: device 1001, vendor 7, no model name
printf 'BACBKUP1\002\000\003\351\000\000\000\007\000\000\000\000\000\000\000\000' >"$work/empty.backup"
run_reader 47808 backup restore "$work/empty.backup" --other-device --yes
[ "$code" -ne 0 ] && grep -q "service-request-denied; the device was not put into restore mode" "$work/err" ||
    fail "a restore into the plant: $(cat "$work/out" "$work/err")"
echo "device 1001: refuses backup and restore; the backup of another device not restored without --other-device"

! grep -q -e "$password" -e not-the-password "$work/all" || fail "a password was printed"
echo "ok: backup"
