#!/usr/bin/env bash
# Devices behind a router, with a router that is not ours: the router program of bacnet-stack (C), run as
# a program; its code is not read into ours. It is optional: without it this part says so and passes.
#
# Two networks in network namespaces (nothing reaches a real network), the host that runs the reader in
# network 1:
#
#   host 10.40.1.2 --- 10.40.1.1 router 10.40.2.1 --- 10.40.2.2 device 3005 (server of bacnet-stack)
#             (network 1)                                       (network 2)
#
# The host has no IP route to network 2 and the router's namespace does not forward IP, so only the router
# program carries anything across.
#
# A trick for broadcasts: the router binds its sockets to its own unicast addresses, so Linux never hands it a
# broadcast. In the router's namespace nftables rewrites the destination of broadcasts to UDP port 47808 to the
# router's address on that side. The rewrite is stateless (no NAT: with NAT the router's answers would leave with the
# broadcast address as their source and the device's port would be changed). Without it the router hears neither a broadcast question of the host nor the
# broadcast I-Am of the device. A question sent to the router's address needs no rewriting and is checked first.
#
# Usage: tests/routers.sh
#   BACNET_ROUTER=FILE      the router program (docs/testing.md says how to build it)
#   BACNET_STACK=DIR        bacnet-stack elsewhere (its bin/bacserv is used)
#   BACNET_READER=FILE      the built example
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib.sh
. "$root/tests/lib.sh"
reader=${BACNET_READER:-$root/bacnet_reader}
# nft is in a folder that the PATH of a user often does not have
nft=$(PATH="$PATH:/usr/sbin:/sbin" command -v nft || true)

skip() {
    echo "skipped: ${0##*/}: a router that is not ours is not checked: $*"
    exit 0
}

[ -x "$router_program" ] || skip "$router_program is missing (set BACNET_ROUTER; docs/testing.md says how to build it)"
[ -n "$nft" ] || skip "the program nft (nftables) is not installed"
[ -x "$stack_server" ] || fail "$stack_server is missing; build bacnet-stack first (set BACNET_STACK to its folder)"
require_tools unshare nsenter ip ss socat
[ -x "$reader" ] || fail "$reader is missing; run tests/simulators.sh, which builds it"
enter_namespace "$@"
start_work_dir

host_ip=10.40.1.2
host_broadcast=10.40.1.255
router_ip=10.40.1.1
router_far_ip=10.40.2.1
device_ip=10.40.2.2
far_broadcast=10.40.2.255

# --- the networks -----------------------------------------------------------------------------
ip link set lo up
unshare -n sleep 300 &
router=$!
remember_pid "$router"
unshare -n sleep 300 &
far=$!
remember_pid "$far"
for namespace in "$router" "$far"; do
    for _ in $(seq 50); do
        [ "$(readlink /proc/$namespace/ns/net)" != "$(readlink /proc/$$/ns/net)" ] && break
        sleep 0.1
    done
done
ip link add veth_host type veth peer name veth_near
ip link set veth_near netns "$router"
ip addr add "$host_ip/24" brd + dev veth_host
ip link set veth_host up
nsenter -t "$router" -n sh -c "
    ip link set lo up
    ip addr add $router_ip/24 brd + dev veth_near; ip link set veth_near up
    ip link add veth_far type veth peer name veth_device; ip link set veth_device netns $far
    ip addr add $router_far_ip/24 brd + dev veth_far; ip link set veth_far up"
nsenter -t "$far" -n sh -c "
    ip link set lo up
    ip addr add $device_ip/24 brd + dev veth_device; ip link set veth_device up"
nsenter -t "$router" -n "$nft" -f - <<RULES || fail "nft could not set up the rewriting of broadcasts"
table ip broadcasts {
    chain arriving {
        type filter hook prerouting priority raw;
        iifname "veth_near" ip daddr { $host_broadcast, 255.255.255.255 } udp dport 47808 ip daddr set $router_ip
        iifname "veth_far" ip daddr { $far_broadcast, 255.255.255.255 } udp dport 47808 ip daddr set $router_far_ip
    }
}
RULES

cat >"$work/router.cfg" <<CONFIG
ports = (
    { device_type = "bip"; device = "veth_near"; port = 47808; network = 1; },
    { device_type = "bip"; device = "veth_far"; port = 47808; network = 2; }
);
CONFIG
# Some time after its sockets are open the router announces itself (I-Am-Router-To-Network, naming both networks)
# and passes on what it has heard by then; a question asked before that gets these as answers too. So the first
# broadcast is awaited here.
timeout 20 socat -u "UDP-RECV:47808,bind=$host_broadcast" "CREATE:$work/announcement" 2>"$work/listener.err" &
listener=$!
remember_pid "$listener"
# An IPC namespace of its own: the router talks to its threads through System V message queues and never removes them.
nsenter -t "$router" -n unshare --ipc timeout 120 "$router_program" -c "$work/router.cfg" </dev/null >"$work/router.log" 2>&1 &
remember_pid "$!"
nsenter -t "$far" -n env BACNET_IFACE=veth_device BACNET_IP_PORT=47808 timeout 120 "$stack_server" 3005 Behind-3005 >"$work/device.log" 2>&1 &
remember_pid "$!"

listening() {
    nsenter -t "$1" -n ss -uln | grep -q "$2[%a-z0-9_]*:47808 "
}
for _ in $(seq 50); do
    listening "$router" "$router_ip" && listening "$router" "$router_far_ip" && listening "$far" "$device_ip" && break
    sleep 0.1
done
listening "$router" "$router_ip" && listening "$router" "$router_far_ip" || fail "the router did not start: $(cat "$work/router.log")"
listening "$far" "$device_ip" || fail "the device of bacnet-stack did not start: $(cat "$work/device.log")"
for _ in $(seq 100); do
    [ -s "$work/announcement" ] && break
    sleep 0.1
done
[ -s "$work/announcement" ] || fail "the router did not announce itself (one built with optimisation reads nothing, docs/testing.md): $(cat "$work/router.log")"
kill "$listener"
wait "$listener" || true

# --- the checks -------------------------------------------------------------------------------
# run_reader NAME ARGUMENTS: standard output in `found`, the rest in $work/NAME.err.
run_reader() {
    local name=$1
    shift
    found=$(timeout 30 "$reader" "$@" --bind "$host_ip" --broadcast "$host_broadcast" --wait 2 2>"$work/$name.err") \
        || fail "$* failed: $(cat "$work/$name.err")"
}

expected_router=$(printf '%s\t2' "$router_ip")

run_reader unicast routers --target "$router_ip" --unicast
[ "$found" = "$expected_router" ] || fail "the router asked at its address shows as '$found' ($(cat "$work/unicast.err"))"
echo "ok: routers, asked at its address, shows the router of bacnet-stack with network 2"

run_reader broadcast routers
[ "$found" = "$expected_router" ] || fail "routers shows '$found' ($(cat "$work/broadcast.err"))"
run_reader wanted routers --network 2
[ "$found" = "$expected_router" ] || fail "routers --network 2 shows '$found' ($(cat "$work/wanted.err"))"
run_reader unknown routers --network 7
[ -z "$found" ] || fail "routers --network 7 lists '$found'"
grep -q "^0 router" "$work/unknown.err" || fail "routers --network 7 did not count 0 routers: $(cat "$work/unknown.err")"
echo "ok: routers, asked by broadcast, lists the router for every network and for network 2, and none for network 7"

# The name is not in the I-Am: the reader asks the device for it with a ReadProperty through the router.
run_reader scan scan --network 2
[ "$found" = "$(printf '3005\tBehind-3005\t%s\t2' "$router_ip")" ] || fail "scan --network 2 shows '$found' ($(cat "$work/scan.err"))"
grep -q "^1 device" "$work/scan.err" || fail "scan --network 2 did not count 1 device: $(cat "$work/scan.err")"
echo "ok: scan of network 2 finds the device behind the router and reads its name through the router"
run_reader other scan --network 7
[ -z "$found" ] || fail "scan --network 7 lists '$found'"
echo "ok: scan of a network that the router does not have finds nothing"

run_reader holder find Behind-3005 --network 2
printf '%s\n' "$found" | grep -q "^3005	" || fail "find Behind-3005 --network 2 shows '$found' ($(cat "$work/holder.err"))"
echo "ok: find by name (Who-Has) is answered through the router"
