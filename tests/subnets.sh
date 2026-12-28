#!/usr/bin/env bash
# Finding devices in another subnet, against the server of bacnet-stack (C), which is a BBMD as well as a
# device, run as a program; its code is not read into ours.
#
# Three subnets in network namespaces (nothing reaches a real network), the host that runs the reader
# in the first:
#
#   host 10.30.1.2 --- router (ip forwarding) --- 10.30.2.0/24: bridge br0 with
#                      10.30.1.1 / 10.30.2.1                      device 3003 and the BBMD at 10.30.2.2,
#                                                                 device 3004 at 10.30.2.3 (second namespace)
#
# The router does not forward broadcasts, so a plain search from the host finds nothing. A search as a
# foreign device (`scan --bbmd`) registers with the BBMD, which broadcasts the search in the far subnet;
# both devices answer. The BBMD's tables are read with `bbmd` and compared with what was registered.
# There is no independent BACnet router here, so a search of one remote network is checked only as the
# frame that arrives (the unit tests have the answers from behind a router).
#
# Usage: tests/subnets.sh
#   BACNET_STACK=DIR        bacnet-stack elsewhere (its bin/bacserv is used)
#   BACNET_READER=FILE      the built example
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib.sh
. "$root/tests/lib.sh"
stack_server=${BACNET_STACK:-$HOME/.cache/bacnet-stack}/bin/bacserv
reader=${BACNET_READER:-$root/bacnet_reader}
host_ip=10.30.1.2
host_broadcast=10.30.1.255
bbmd_ip=10.30.2.2
device_ip=10.30.2.3

[ -x "$stack_server" ] || fail "$stack_server is missing; build bacnet-stack first (set BACNET_STACK to its folder)"
require_tools unshare nsenter ip socat od
[ -x "$reader" ] || fail "$reader is missing; run tests/simulators.sh, which builds it"
enter_namespace "$@"
start_work_dir

# --- the networks -----------------------------------------------------------------------------
ip link set lo up
unshare -n sleep 300 &
router=$!
remember_pid "$router"
unshare -n sleep 300 &
far=$!
remember_pid "$far"
unshare -n sleep 300 &
far_device=$!
remember_pid "$far_device"
for namespace in "$router" "$far" "$far_device"; do
    for _ in $(seq 50); do
        [ "$(readlink /proc/$namespace/ns/net)" != "$(readlink /proc/$$/ns/net)" ] && break
        sleep 0.1
    done
done
ip link add veth_host type veth peer name veth_router1
ip link set veth_router1 netns "$router"
ip addr add "$host_ip/24" dev veth_host
# more own addresses, so that checks that run at the same time do not share a port
for last in 3 4 5 6 7 8 9 10 11; do ip addr add "10.30.1.$last/24" dev veth_host; done
ip link set veth_host up
ip route add 10.30.2.0/24 via 10.30.1.1
nsenter -t "$router" -n sh -c "
    ip link set lo up
    ip addr add 10.30.1.1/24 dev veth_router1; ip link set veth_router1 up
    ip link add veth_router2 type veth peer name veth_far; ip link set veth_far netns $far
    ip addr add 10.30.2.1/24 dev veth_router2; ip link set veth_router2 up
    echo 1 > /proc/sys/net/ipv4/ip_forward"
nsenter -t "$far" -n sh -c "
    ip link set lo up
    ip link add br0 type bridge; ip link set br0 up
    ip link set veth_far master br0; ip link set veth_far up
    ip link add veth_bridge type veth peer name veth_device; ip link set veth_device netns $far_device
    ip link set veth_bridge master br0; ip link set veth_bridge up
    ip addr add $bbmd_ip/24 dev br0
    ip route add default via 10.30.2.1"
nsenter -t "$far_device" -n sh -c "
    ip link set lo up
    ip addr add $device_ip/24 dev veth_device; ip addr add 10.30.2.9/24 dev veth_device; ip addr add 10.30.2.8/24 dev veth_device; ip link set veth_device up
    ip route add default via 10.30.2.1"

# Both servers are BBMDs as well as devices; only the first is asked to be one.
nsenter -t "$far" -n env BACNET_IFACE=br0 BACNET_IP_PORT=47808 timeout 120 "$stack_server" 3003 BBMD-3003 >"$work/bbmd.log" 2>&1 &
remember_pid "$!"
nsenter -t "$far_device" -n env BACNET_IFACE=veth_device BACNET_IP_PORT=47808 timeout 120 "$stack_server" 3004 Far-3004 >"$work/device.log" 2>&1 &
remember_pid "$!"
for _ in $(seq 50); do
    nsenter -t "$far" -n ss -uln | grep -q "$bbmd_ip[%a-z0-9]*:47808 " && nsenter -t "$far_device" -n ss -uln | grep -q "$device_ip[%a-z0-9_]*:47808 " && break
    sleep 0.1
done
nsenter -t "$far" -n ss -uln | grep -q "$bbmd_ip[%a-z0-9]*:47808 " || fail "the BBMD of bacnet-stack did not start: $(cat "$work/bbmd.log")"
nsenter -t "$far_device" -n ss -uln | grep -q "$device_ip[%a-z0-9_]*:47808 " || fail "the second device of bacnet-stack did not start: $(cat "$work/device.log")"
timeout 10 ping -c1 -W2 "$bbmd_ip" >/dev/null || fail "the host cannot reach the far subnet through the router"

# --- the checks -------------------------------------------------------------------------------
# A search from the host's own subnet does not cross the router, so it finds nothing; the same search
# from the router, which is in the far subnet as well, finds both devices (so the silence is not a broken search).
check_plain_search() {
    local found
    found=$(timeout 30 "$reader" scan --bind "$host_ip" --broadcast "$host_broadcast" --wait 2 2>"$work/plain.err") \
        || fail "the plain search failed: $(cat "$work/plain.err")"
    [ -z "$found" ] || fail "a plain search from the other subnet found '$found'"
    grep -q "^0 device" "$work/plain.err" || fail "the plain search did not count 0 devices: $(cat "$work/plain.err")"
    found=$(nsenter -t "$router" -n timeout 30 "$reader" scan --bind 10.30.2.1 --broadcast 10.30.2.255 --wait 2 2>"$work/control.err") \
        || fail "the control search in the far subnet failed: $(cat "$work/control.err")"
    printf '%s\n' "$found" | grep -q "^3003	BBMD-3003	$bbmd_ip" || fail "the control search in the far subnet did not find 3003: '$found'"
    printf '%s\n' "$found" | grep -q "^3004	Far-3004	$device_ip" || fail "the control search in the far subnet did not find 3004: '$found'"
    echo "ok: a plain search from the other subnet finds nothing, the same search from the router in the far subnet finds both devices"
}

check_foreign_device_search() {
    local found
    found=$(timeout 30 "$reader" scan --bbmd "$bbmd_ip" --bind "$host_ip" --wait 3 2>"$work/foreign.err") \
        || fail "the search as a foreign device failed: $(cat "$work/foreign.err")"
    printf '%s\n' "$found" | grep -q "^3003	BBMD-3003	$bbmd_ip	\$" || fail "the search through the BBMD did not find 3003: '$found' ($(cat "$work/foreign.err"))"
    printf '%s\n' "$found" | grep -q "^3004	Far-3004	$device_ip	\$" || fail "the search through the BBMD did not find 3004: '$found' ($(cat "$work/foreign.err"))"
    grep -q "^2 device" "$work/foreign.err" || fail "the search through the BBMD did not count 2 devices: $(cat "$work/foreign.err")"
    echo "ok: a search as a foreign device through the BBMD finds both devices of the far subnet"
    # a range: only the device inside it is listed
    found=$(timeout 30 "$reader" scan --bbmd "$bbmd_ip" --bind "$host_ip" --wait 3 --from 3004 --to 3004 2>"$work/range.err") \
        || fail "the search through the BBMD with a range failed: $(cat "$work/range.err")"
    [ "$found" = "$(printf '3004\tFar-3004\t%s\t' "$device_ip")" ] || fail "--from 3004 --to 3004 shows '$found' ($(cat "$work/range.err"))"
    found=$(timeout 30 "$reader" scan --bbmd "$bbmd_ip" --bind "$host_ip" --wait 2 --from 10 --to 20 2>"$work/range.err") \
        || fail "the search through the BBMD with a range without devices failed: $(cat "$work/range.err")"
    [ -z "$found" ] || fail "--from 10 --to 20 shows '$found'"
    echo "ok: a range restricts the search through the BBMD"
    # the entry of this host was deleted at the end of the search
    timeout 30 "$reader" bbmd "$bbmd_ip" --bind "$host_ip" >"$work/tables.out" 2>"$work/tables.err" || fail "bbmd failed: $(cat "$work/tables.err")"
    grep -q "^fdt	$host_ip:47808	" "$work/tables.out" && fail "the entry of the search is still in the foreign device table: $(cat "$work/tables.out")"
    echo "ok: the search deleted its entry of the foreign device table"
}

# An entry made by hand (Register-Foreign-Device, time to live 60 s, from another port, so that it
# is not the entry of a search) shows in the BBMD's foreign device table, and its table of broadcast
# distribution has the BBMD itself, as bacnet-stack makes it.
check_tables() {
    local own=10.30.1.3 remaining
    printf '\x81\x05\x00\x06\x00\x3c' | socat -u - "UDP-DATAGRAM:$bbmd_ip:47808,bind=$own:47810" || fail "could not register by hand"
    sleep 0.5
    timeout 30 "$reader" bbmd "$bbmd_ip:47808" --bind "$own" --port 47811 >"$work/hand.out" 2>"$work/hand.err" || fail "bbmd failed: $(cat "$work/hand.err")"
    grep -q "^bdt	$bbmd_ip:47808	" "$work/hand.out" || fail "the broadcast distribution table is not shown: $(cat "$work/hand.out")"
    remaining=$(awk -F'\t' -v entry="$own:47810" '$1 == "fdt" && $2 == entry && $3 == 60 { print $4 }' "$work/hand.out")
    [ -n "$remaining" ] || fail "the foreign device table does not show the registered host with a time to live of 60: $(cat "$work/hand.out")"
    [ "$remaining" -ge 50 ] && [ "$remaining" -le 90 ] || fail "the remaining time of the entry is $remaining seconds, not 50 to 90"
    echo "ok: bbmd shows the registered host in the foreign device table ($remaining s left) and the broadcast distribution table"
}

# A BBMD that does not answer: the search says so plainly and sends no search.
check_silent_bbmd() {
    local code=0
    timeout 30 "$reader" scan --bbmd "$bbmd_ip:47999" --bind 10.30.1.4 --wait 1 >"$work/silent.out" 2>"$work/silent.err" || code=$?
    [ "$code" = 1 ] || fail "a silent BBMD ended with exit code $code, not 1"
    [ ! -s "$work/silent.out" ] || fail "a silent BBMD printed '$(cat "$work/silent.out")'"
    grep -q "does not answer" "$work/silent.err" || fail "a silent BBMD is not reported in plain words: $(cat "$work/silent.err")"
    echo "ok: a BBMD that does not answer is reported ($(cat "$work/silent.err"))"
}

# What goes out for a search of one remote network and for a range: the frame that arrives in the far
# subnet, as the standard writes it (clause 6.2.2 destination network 42 with a broadcast address, 255
# hops; clause 16.10 the limits). No device there is a router, so nothing answers.
check_frames_on_the_wire() {
    local captured=$work/network.bin
    nsenter -t "$far_device" -n timeout 6 socat -u UDP-RECV:47900,bind=10.30.2.9 "CREATE:$captured" 2>/dev/null &
    local receiver=$!
    sleep 0.5
    timeout 30 "$reader" scan --target 10.30.2.9 --unicast --network 42 --bind 10.30.1.5 --port 47900 --wait 1 >/dev/null 2>"$work/network.err" \
        || fail "scan --network 42 failed: $(cat "$work/network.err")"
    wait "$receiver" || true
    [ "$(od -An -tx1 "$captured" | tr -d ' \n')" = "810a000c0120002a00ff1008" ] || fail "the search of network 42 arrived as '$(od -An -tx1 "$captured" | tr -d ' \n')'"
    rm -f "$captured"
    nsenter -t "$far_device" -n timeout 6 socat -u UDP-RECV:47900,bind=10.30.2.9 "CREATE:$captured" 2>/dev/null &
    receiver=$!
    sleep 0.5
    timeout 30 "$reader" scan --target 10.30.2.9 --unicast --network 1000 --hops 3 --from 7 --to 300 --bind 10.30.1.5 --port 47900 --wait 1 >/dev/null 2>"$work/network.err" \
        || fail "scan --network 1000 --hops 3 --from 7 --to 300 failed: $(cat "$work/network.err")"
    wait "$receiver" || true
    [ "$(od -An -tx1 "$captured" | tr -d ' \n')" = "810a0011012003e80003100809071a012c" ] || fail "the search of network 1000 with a range arrived as '$(od -An -tx1 "$captured" | tr -d ' \n')'"
    echo "ok: a search of one remote network, with hops and a range, arrives as the standard encodes it"
    # Who-Is-Router-To-Network for network 42 (clause 6.4.1: network layer message 0x80, type 0), and a
    # Who-Has for an object name with the range and the network (clause 16.9, tag 3 holds the character set octet and the name)
    rm -f "$captured"
    nsenter -t "$far_device" -n timeout 6 socat -u UDP-RECV:47900,bind=10.30.2.9 "CREATE:$captured" 2>/dev/null &
    receiver=$!
    sleep 0.5
    timeout 30 "$reader" routers --target 10.30.2.9 --unicast --network 42 --bind 10.30.1.5 --port 47900 --wait 1 >/dev/null 2>"$work/network.err" \
        || fail "routers --network 42 failed: $(cat "$work/network.err")"
    wait "$receiver" || true
    [ "$(od -An -tx1 "$captured" | tr -d ' \n')" = "810a0009018000002a" ] || fail "the question for routers to network 42 arrived as '$(od -An -tx1 "$captured" | tr -d ' \n')'"
    rm -f "$captured"
    nsenter -t "$far_device" -n timeout 6 socat -u UDP-RECV:47900,bind=10.30.2.9 "CREATE:$captured" 2>/dev/null &
    receiver=$!
    sleep 0.5
    timeout 30 "$reader" find AHU --target 10.30.2.9 --unicast --network 42 --from 7 --to 300 --bind 10.30.1.5 --port 47900 --wait 1 >/dev/null 2>"$work/network.err" \
        || fail "find AHU in network 42 failed: $(cat "$work/network.err")"
    wait "$receiver" || true
    [ "$(od -An -tx1 "$captured" | tr -d ' \n')" = "810a00160120002a00ff100709071a012c3c00414855" ] || fail "the question for the name AHU arrived as '$(od -An -tx1 "$captured" | tr -d ' \n')'"
    echo "ok: the question for routers to one network and the question for an object by name arrive as the standard encodes them"
}

# The reader deletes its entry at the BBMD right after the search, so that neither the naming of the
# devices nor the output can let it run out: also when the output cannot be written (stdout is /dev/full, so the
# first line fails to be written), and when the search fails (a BBMD that registers the host and refuses
# to distribute the search, as one that forgot the host does).
check_entry_deleted_early() {
    local own=10.30.1.7 code=0 table
    timeout 30 "$reader" scan --bbmd "$bbmd_ip" --bind "$own" --wait 2 >/dev/full 2>"$work/cut.err" || code=$?
    [ "$code" = 1 ] || fail "a search whose output cannot be written ended with exit code $code, not 1: $(cat "$work/cut.err")"
    timeout 30 "$reader" bbmd "$bbmd_ip:47808" --bind 10.30.1.8 --port 47812 >"$work/cut.out" 2>"$work/cut.err" || fail "bbmd failed: $(cat "$work/cut.err")"
    grep -q "^fdt	$own:47808	" "$work/cut.out" && fail "the entry is still in the foreign device table after a search whose output could not be written: $(cat "$work/cut.out")"
    echo "ok: the entry at the BBMD is deleted although the output of the search could not be written"
}

# A BBMD of our own in the far subnet, made of socat and a shell script: it logs the function of each
# frame it gets, accepts a registration and a deletion, and refuses to distribute.
check_entry_deleted_after_failed_search() {
    local own=10.30.1.8 code=0 functions
    cat >"$work/refusing_bbmd.sh" <<'SCRIPT'
#!/bin/sh
frame=$(dd bs=64 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')
function=$(printf '%s' "$frame" | cut -c3-4)
echo "$function" >>"$LOG"
case "$function" in
    05|08) printf '\201\000\000\006\000\000' ;;
    09) printf '\201\000\000\006\000\140' ;;
esac
SCRIPT
    chmod +x "$work/refusing_bbmd.sh"
    nsenter -t "$far_device" -n env LOG="$work/refusing.log" timeout 20 socat -T5 "UDP-RECVFROM:47808,bind=10.30.2.9,fork" "SYSTEM:$work/refusing_bbmd.sh" 2>"$work/socat.err" &
    sleep 0.5
    : >"$work/refusing.log"
    timeout 30 "$reader" scan --bbmd 10.30.2.9:47808 --bind "$own" --port 47813 --wait 2 >"$work/refused-search.out" 2>"$work/refused-search.err" || code=$?
    [ "$code" = 1 ] || fail "a search that the BBMD refuses ended with exit code $code, not 1: $(cat "$work/refused-search.err")"
    functions=$(tr '\n' ' ' <"$work/refusing.log")
    [ "$functions" = "05 09 08 " ] || fail "the BBMD got the functions '$functions', not registration, search, deletion (05 09 08): $(cat "$work/refused-search.err")"
    echo "ok: the entry at the BBMD is deleted when the search fails (the BBMD saw the registration, the search and the deletion in that order)"
}

# A router of our own in the far subnet, made of socat and a shell script; every question comes from an own address of its own, as
# socat gives all datagrams of one sender to one child (the installed bacnet-stack has no
# router program built, so there is no independent one): it answers a Who-Is-Router-To-Network for every
# network or for network 42 with an I-Am-Router-To-Network naming 42 and 1000, and for any other network
# with a Reject-Message-To-Network (reason 1). This checks what the reader asks, hears and shows from end
# to end, not whether the standard is read right: the unit tests have the bytes of the standard.
check_routers() {
    local found code=0
    cat >"$work/fake_router.sh" <<'SCRIPT'
#!/bin/sh
frame=$(dd bs=64 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')
iam='\201\012\000\013\001\200\001\000\052\003\350'
case "$frame" in
    810a00070180??) printf "$iam" ;;
    810a0009018000002a) printf "$iam" ;;
    810a00090180000???*)
        high=$(printf '%s' "$frame" | cut -c15-16)
        low=$(printf '%s' "$frame" | cut -c17-18)
        # one printf, so that the reply is one datagram
        printf "\\201\\012\\000\\012\\001\\200\\003\\001\\$(printf '%03o' "0x$high")\\$(printf '%03o' "0x$low")" ;;
esac
SCRIPT
    chmod +x "$work/fake_router.sh"
    nsenter -t "$far_device" -n timeout 25 socat -T5 "UDP-RECVFROM:47814,bind=10.30.2.8,fork" "SYSTEM:$work/fake_router.sh" 2>"$work/fake_router.err" &
    sleep 0.5
    found=$(timeout 30 "$reader" routers --target 10.30.2.8 --unicast --bind 10.30.1.9 --broadcast 10.30.1.255 --port 47814 --wait 1 2>"$work/routers.err") \
        || fail "routers failed: $(cat "$work/routers.err")"
    [ "$found" = "$(printf '10.30.2.8\t42,1000')" ] || fail "routers shows '$found' ($(cat "$work/routers.err"))"
    grep -q "^1 router" "$work/routers.err" || fail "routers did not count 1 router: $(cat "$work/routers.err")"
    found=$(timeout 30 "$reader" routers --target 10.30.2.8 --unicast --bind 10.30.1.10 --broadcast 10.30.1.255 --port 47814 --wait 1 --network 42 2>"$work/routers.err") \
        || fail "routers --network 42 failed: $(cat "$work/routers.err")"
    [ "$found" = "$(printf '10.30.2.8\t42,1000')" ] || fail "routers --network 42 shows '$found'"
    found=$(timeout 30 "$reader" routers --target 10.30.2.8 --unicast --bind 10.30.1.11 --broadcast 10.30.1.255 --port 47814 --wait 1 --network 7 2>"$work/routers.err") \
        || fail "routers --network 7 failed: $(cat "$work/routers.err")"
    [ -z "$found" ] || fail "routers --network 7 lists '$found'"
    grep -q "rejected a message to network 7: the router is not directly connected" "$work/routers.err" || fail "the rejection is not said in plain words: $(cat "$work/routers.err")"
    grep -q "^0 router" "$work/routers.err" || fail "routers --network 7 did not count 0 routers: $(cat "$work/routers.err")"
    timeout 30 "$reader" routers --bind 10.30.1.9 --broadcast 10.30.1.255 --port 47814 --wait 1 --network 0 >/dev/null 2>"$work/routers.err" || code=$?
    [ "$code" = 1 ] || fail "routers --network 0 ended with exit code $code, not 1"
    grep -q "out of range" "$work/routers.err" || fail "routers --network 0 does not say that something is out of range: $(cat "$work/routers.err")"
    echo "ok: routers lists a router with its networks, says a rejection in plain words, and refuses a network that cannot be asked for"
}

# Out of range values are refused before anything is sent.
check_refused_input() {
    local arguments code
    for arguments in "--from 5 --to 4" "--from 4194304" "--network 0" "--network 65535" "--network 5 --hops 0"; do
        code=0
        # shellcheck disable=SC2086
        timeout 30 "$reader" scan --bind 10.30.1.6 --wait 1 $arguments >"$work/refused.out" 2>"$work/refused.err" || code=$?
        [ "$code" = 1 ] || fail "scan $arguments ended with exit code $code, not 1"
        grep -q "out of range" "$work/refused.err" || fail "scan $arguments does not say that something is out of range: $(cat "$work/refused.err")"
    done
    echo "ok: a range, a network or a hop count that cannot be used is refused"
}

group() {
    local name=$1
    shift
    ( "$@" ) >"$work/group-$name.log" 2>&1 &
    group_pids+=("$!")
    group_names+=("$name")
}

# Every search that hears broadcasts is in the first group: it listens on 255.255.255.255, which no other
# search of this host may do at the same time. The checks of the second group send from addresses of their own.
search_checks() {
    check_plain_search
    check_foreign_device_search
    check_frames_on_the_wire
}

other_checks() {
    check_tables
    check_silent_bbmd
    check_refused_input
}

entry_checks() {
    check_entry_deleted_early
    check_entry_deleted_after_failed_search
}

group_pids=()
group_names=()
group search search_checks
group other other_checks
group entry entry_checks
group routers check_routers
failed=""
for index in "${!group_pids[@]}"; do
    wait "${group_pids[$index]}" || failed="$failed ${group_names[$index]}"
done
for name in "${group_names[@]}"; do
    cat "$work/group-$name.log"
done
[ -z "$failed" ] || fail "checks of these groups failed:$failed"
