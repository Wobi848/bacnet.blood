#!/usr/bin/env bash
# The checks of alarms against both reference devices: bacnetio's simulated plant (device 1001, port 47808) and the server
# of bacnet-stack 1.8.0 (device 3001, port 47811), read by bacnetio's local web server as the independent reader.
#
#   - bacnetio's plant refuses GetEventInformation (error class device, code operational-problem) and answers
#     GetAlarmSummary with an empty list: `bacnet_reader alarms` lists nothing, as bacnetio does. The plant has no alarm,
#     so there is nothing to acknowledge in it: that is checked only as far as a refusal of the reader itself.
#   - The server of bacnet-stack has an alarm made in it by writing to analog input 1 (a limit, the notification class, the
#     enabled transitions, out of service, a present value above the limit). `alarms` must list it as bacnetio does (state,
#     acknowledged or not); `acknowledge` without --yes sends nothing; with --yes the device accepts it and both readers
#     see it acknowledged; the return to normal is a transition of its own, which is acknowledged too.
#   - What no reference device could check: receiving event notifications. The server of bacnet-stack sends them only to the
#     recipients of a notification class, a list that the library does not write, and bacnetio's plant has no
#     alarms. `bacnet_reader events` is run against frames that socat sends from a made-up address, over a real UDP socket:
#     a confirmed notification is answered, an unconfirmed one is not, those from another port or for another process are
#     neither shown nor answered. The frames are built from the standard by hand, not by a device.
#
# Everything runs in a network namespace of its own (`unshare -Urn`), in two: see tests/devices.sh. Only the simulators
# are written to; there is no other device on this network.
#
# Usage: tests/alarms.sh   (the variables of tests/devices.sh say where the simulators are)
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib.sh
. "$root/tests/lib.sh"
reader=${BACNET_READER:-$root/bacnet_reader}
outer_ip=10.77.0.2
sender_ip=10.77.0.3
inner_ip=10.77.0.1
web=http://127.0.0.1:8081/api
object=analog-input,1

for program in $simulator_programs; do
    [ -x "$simulators/$program" ] || fail "$simulators/$program is missing; build the bacnetio simulators first (set BACNET_SIMULATORS to their folder)"
done
[ -x "$stack_server" ] || fail "$stack_server is missing; build bacnet-stack first (set BACNET_STACK to its folder)"
require_tools unshare nsenter ip socat ss curl jq od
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
ip addr add "$sender_ip/24" dev veth0
ip link set veth0 up
nsenter -t "$holder" -n sh -c "ip link set lo up; ip addr add $inner_ip/24 dev veth1; ip link set veth1 up"

nsenter -t "$holder" -n timeout 200 "$simulators/examples/simulated_plant" "$inner_ip" 47808 >"$work/plant.log" 2>&1 &
remember_pid "$!"
nsenter -t "$holder" -n env BACNET_IP_PORT=47811 BACNET_IFACE=veth1 timeout 200 "$stack_server" 3001 Stack-3001 >"$work/stack.log" 2>&1 &
remember_pid "$!"
for _ in $(seq 50); do
    grep -q "Simulated device" "$work/plant.log" && nsenter -t "$holder" -n ss -uln | grep -q ":47811 " && break
    sleep 0.1
done
grep -q "Simulated device" "$work/plant.log" || fail "the simulated plant did not start: $(cat "$work/plant.log")"
nsenter -t "$holder" -n ss -uln | grep -q ":47811 " || fail "the server of bacnet-stack did not start: $(cat "$work/stack.log")"

# --- helpers ------------------------------------------------------------------------------------
# run_reader PORT ARGS...: the reader's command against the device of that port; output in $work/out and $work/err.
run_reader() {
    local port=$1 command=$2
    shift 2
    timeout 30 "$reader" "$command" "$inner_ip" "$@" --bind "$outer_ip" --port "$port" >"$work/out" 2>"$work/err"
}

# write_to PORT OBJECT PROPERTY VALUE: a write that makes the alarm, to the simulator.
write_to() {
    run_reader "$1" write "$2" "$4" --property "$3" --yes || fail "writing $4 to property $3 of $2 failed: $(cat "$work/err")"
}

# bacnetio_alarms ID PORT: what bacnetio lists, one line "TYPE INSTANCE state unacknowledged" for each object.
bacnetio_alarms() {
    local id=$1 port=$2 server found=""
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
    curl -sf "$web/devices/$id/alarms" | jq -r '.[] | "\(.type) \(.instance) \(.state) \(.unacknowledged)"' >"$work/theirs" ||
        fail "bacnetio could not read the alarms of device $id"
    kill "$server" 2>/dev/null || true
    wait "$server" 2>/dev/null || true
}

# alarms_agree: the reader's list (in $1, from the command before) is bacnetio's list ($work/theirs, from bacnetio_alarms):
# the same objects, states and acknowledgements. "analog-input 1<TAB>high-limit<TAB>time<TAB>unacknowledged: ...<TAB>name"
# against "0 1 high limit true". What differs is in $work/diff.
alarms_agree() {
    awk -F'\t' '
        function type_number(name) { return name == "analog-input" ? 0 : -1 }
        { split($1, o, " "); state = $2; gsub(/-/, " ", state); open = ($4 ~ /^unacknowledged/) ? "true" : "false"
          print type_number(o[1]) " " o[2] " " state " " open }
    ' "$1" | sort >"$work/mine"
    sort "$work/theirs" >"$work/theirs.sorted"
    cmp -s "$work/mine" "$work/theirs.sorted" || { echo "the reader lists [$(tr '\n' ';' <"$work/mine")] and bacnetio [$(tr '\n' ';' <"$work/theirs.sorted")]" >"$work/diff"; return 1; }
}

# same_alarms ID PORT: what the reader lists now is what bacnetio lists.
same_alarms() {
    run_reader "$2" alarms || fail "alarms of device $1 failed: $(cat "$work/err")"
    bacnetio_alarms "$1" "$2"
    alarms_agree "$work/out" || fail "device $1: $(cat "$work/diff")"
}

# --- the plant of bacnetio ------------------------------------------------------------------------
run_reader 47808 alarms || fail "alarms of the plant failed: $(cat "$work/err")"
[ ! -s "$work/out" ] || fail "the plant has no alarm, the reader lists: $(cat "$work/out")"
grep -q "GetAlarmSummary" "$work/err" || fail "the reader does not say that the list is from GetAlarmSummary: $(cat "$work/err")"
grep -q "^0 object" "$work/err" || fail "the reader does not say that it found nothing: $(cat "$work/err")"
same_alarms 1001 47808
if run_reader 47808 acknowledge "$object" --name Tester --yes; then fail "an acknowledgement of an object without alarm went through"; fi
grep -q "lists no alarm for analog-input 1" "$work/err" || fail "the refusal is not said: $(cat "$work/err")"
echo "ok: device 1001: no alarms, as bacnetio says (the plant refuses GetEventInformation, GetAlarmSummary is used); nothing to acknowledge"

# --- the server of bacnet-stack ---------------------------------------------------------------------
run_reader 47811 alarms || fail "alarms of the stack server failed: $(cat "$work/err")"
[ ! -s "$work/out" ] || fail "the stack server has no alarm yet, the reader lists: $(cat "$work/out")"
same_alarms 3001 47811

# a limit of 100, notification class 1 whose transitions need an acknowledgement, the high limit and all transitions
# enabled, out of service so that the present value can be written, and 500 written
write_to 47811 notification-class,1 1 111
write_to 47811 "$object" 17 1
write_to 47811 "$object" 45 100
write_to 47811 "$object" 52 01
write_to 47811 "$object" 35 111
write_to 47811 "$object" 81 true
write_to 47811 "$object" 85 500
sleep 3

run_reader 47811 alarms || fail "alarms of the stack server failed: $(cat "$work/err")"
[ "$(wc -l <"$work/out")" -eq 1 ] || fail "one alarm is expected: $(cat "$work/out")"
IFS=$'\t' read -r listed state since acknowledged name <"$work/out"
[ "$listed" = "analog-input 1" ] && [ "$state" = "high-limit" ] || fail "the alarm is not analog-input 1 in a high limit: $(cat "$work/out")"
[ "$acknowledged" = "unacknowledged: to-off-normal" ] || fail "the transition is not shown as unacknowledged: $acknowledged"
[ "$name" = "ANALOG-INPUT-1" ] && [ -n "$since" ] || fail "the name or the time is missing: $(cat "$work/out")"
same_alarms 3001 47811
# the comparison must refuse a list that differs
sed 's/high-limit/low-limit/' "$work/out" >"$work/doctored"
if alarms_agree "$work/doctored"; then fail "the comparison does not notice a changed state"; fi
sed 's/unacknowledged: to-off-normal/acknowledged/' "$work/out" >"$work/doctored"
if alarms_agree "$work/doctored"; then fail "the comparison does not notice a changed acknowledgement"; fi
: >"$work/doctored"
if alarms_agree "$work/doctored"; then fail "the comparison does not notice a missing alarm"; fi

run_reader 47811 acknowledge "$object" --name Tester || fail "acknowledge without --yes failed: $(cat "$work/err")"
grep -q "^will acknowledge	analog-input 1	to-off-normal	high-limit	.*	as Tester$" "$work/out" || fail "what would be sent is not shown: $(cat "$work/out")"
grep -q "nothing was sent" "$work/err" || fail "acknowledge without --yes does not say that nothing was sent: $(cat "$work/err")"
run_reader 47811 alarms
grep -q "unacknowledged: to-off-normal" "$work/out" || fail "acknowledge without --yes acknowledged: $(cat "$work/out")"
if run_reader 47811 acknowledge "$object" --yes; then fail "an acknowledgement without a name went through"; fi

run_reader 47811 acknowledge "$object" --name Tester --yes || fail "acknowledge failed: $(cat "$work/err")"
grep -q "^accepted$" "$work/out" && grep -q "^after	high-limit, acknowledged$" "$work/out" || fail "the acknowledgement is not accepted: $(cat "$work/out")"
run_reader 47811 alarms
grep -q "	acknowledged	" "$work/out" || fail "the alarm is not acknowledged after it: $(cat "$work/out")"
same_alarms 3001 47811
if run_reader 47811 acknowledge "$object" --name Tester --yes; then fail "a second acknowledgement was sent"; fi
grep -q "no transition that is not acknowledged" "$work/err" || fail "the second acknowledgement is not refused in words: $(cat "$work/err")"
echo "ok: device 3001: the alarm is listed as bacnetio lists it, a dry run sends nothing, the acknowledgement is accepted and seen by both"

# the return to normal is a transition of its own
write_to 47811 "$object" 85 50
sleep 3
run_reader 47811 alarms
grep -q "^analog-input 1	normal	.*	unacknowledged: to-normal	" "$work/out" || fail "the return to normal is not listed as unacknowledged: $(cat "$work/out")"
same_alarms 3001 47811
run_reader 47811 acknowledge "$object" --name Tester --transition to-normal --yes || fail "acknowledging the return to normal failed: $(cat "$work/err")"
grep -q "^after	no longer listed$" "$work/out" || fail "the return to normal is not acknowledged and gone from the list: $(cat "$work/out")"
same_alarms 3001 47811
echo "ok: device 3001: the return to normal is listed and acknowledged"

# an alarm that came and went: the object is normal again and the transition to off-normal is still not acknowledged,
# so the state it went to is not in the list and has to be named
write_to 47811 "$object" 85 500
sleep 3
write_to 47811 "$object" 85 50
sleep 3
run_reader 47811 alarms
grep -q "^analog-input 1	normal	.*	unacknowledged: to-off-normal" "$work/out" || fail "the alarm that went is not listed as normal with an open to-off-normal: $(cat "$work/out")"
same_alarms 3001 47811
if run_reader 47811 acknowledge "$object" --name Tester --transition to-off-normal; then fail "the state of an alarm that went was guessed"; fi
grep -q -- "--state" "$work/err" || fail "the dry run does not say that --state is needed: $(cat "$work/err")"
run_reader 47811 acknowledge "$object" --name Tester --transition to-off-normal --state high-limit || fail "the dry run with --state failed: $(cat "$work/err")"
grep -q "^will acknowledge	analog-input 1	to-off-normal	high-limit	.*	as Tester$" "$work/out" || fail "the state and time to send are not shown: $(cat "$work/out")"
run_reader 47811 acknowledge "$object" --name Tester --transition to-off-normal --state high-limit --yes || fail "acknowledging the alarm that went failed: $(cat "$work/err")"
grep -q "^accepted$" "$work/out" || fail "the acknowledgement of the alarm that went is not accepted: $(cat "$work/out")"
run_reader 47811 alarms
grep -q "^analog-input 1	normal	.*	unacknowledged: to-normal" "$work/out" || fail "only the return to normal should be open: $(cat "$work/out")"
same_alarms 3001 47811
run_reader 47811 acknowledge "$object" --name Tester --yes || fail "acknowledging the return to normal failed: $(cat "$work/err")"
echo "ok: device 3001: an alarm that came and went is acknowledged with the state named, and not without it"

# --- event notifications, from a made-up device ------------------------------------------------------
# What the made-up device 10.77.0.3 port 47808 says: process P, device 1001, analog input 5, at 14:03:20.00, class 3,
# priority 100, out of range, "Zone too warm", an alarm that needs an acknowledgement, from normal to high limit, exceeding
# value 100.0 above the limit 80.0 with a deadband of 5.0, the status flag in alarm.
notification_parameters() {
    echo "09${1}1c020003e92c000000053e0c0e0314003f4903596469057d0e005a6f6e6520746f6f207761726d890099" \
        "01a900b903ce5e0c42c800001a04802c40a000003c42a000005fcf" | tr -d ' '
}

# send_frame SOURCE_PORT HEX: sends the BACnet/IP frame (the header and its length are put before HEX) to the reader from
# the made-up device, and prints the octets that come back within a second, as hex.
send_frame() {
    local hex="810a$(printf '%04x' $((${#2} / 2 + 4)))$2"
    # shellcheck disable=SC2059
    printf "$(sed 's/../\\x&/g' <<<"$hex")" | socat -t 1 - "UDP4:$outer_ip:47808,sourceport=$1,bind=$sender_ip" | od -An -tx1 | tr -d ' \n'
}

"$reader" events "$sender_ip" --process 7 --seconds 9 --bind "$outer_ip" --port 47808 >"$work/events" 2>"$work/events.err" &
listening=$!
remember_pid "$listening"
for _ in $(seq 50); do
    ss -uln | grep -q "$outer_ip:47808 " && break
    sleep 0.1
done
ss -uln | grep -q "$outer_ip:47808 " || fail "events does not listen: $(cat "$work/events.err")"

# the network header 0100, then the APDU of a confirmed (invoke ID 1, 9) or an unconfirmed notification
confirmed() { echo "01000005${1}02$(notification_parameters "$2")"; }
unconfirmed() { echo "01001003$(notification_parameters "$1")"; }
[ -z "$(send_frame 47809 "$(confirmed 01 07)")" ] || fail "a notification from another port was answered"
[ -z "$(send_frame 47808 "$(confirmed 02 08)")" ] || fail "a notification of another process was answered"
reply=$(send_frame 47808 "$(confirmed 09 07)")
[ "$reply" = "810a00090100200902" ] || fail "the confirmed notification is not answered with its SimpleACK: [$reply]"
[ -z "$(send_frame 47808 "$(unconfirmed 07)")" ] || fail "an unconfirmed notification was answered"
wait "$listening" || fail "events failed: $(cat "$work/events.err")"
[ "$(wc -l <"$work/events")" -eq 2 ] || fail "two notifications are expected, events shows: $(cat "$work/events")"
while IFS= read -r line; do
    [ "$line" = "14:03:20.00	analog-input 5	out-of-range	normal -> high-limit	priority 100	alarm	acknowledgement required	Zone too warm	exceeding-value=100.0 exceeded-limit=80.0 deadband=5.0 status-flags=in-alarm" ] ||
        fail "a notification is not shown as expected: $line"
done <"$work/events"
grep -q "^2 event notification" "$work/events.err" || fail "events does not count what it heard: $(cat "$work/events.err")"
echo "ok: events: two notifications shown, the confirmed one answered, those of another port or process neither shown nor answered"
