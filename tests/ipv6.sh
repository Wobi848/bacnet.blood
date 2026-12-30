#!/usr/bin/env bash
# BACnet/IPv6 (`Wire.Udp6`) against the server of bacnet-stack 1.8.0 built with `BACDL=bip6` (docs/testing.md):
# a search of the group of the site, and reading a device by its global and by its link-local address. What is read
# over IPv6 is compared with what `bacnet_reader` reads over IPv4 from the same server built for IPv4. A device that
# nobody answers for ends in time. It says that it is skipped when the IPv6 server is not built.
#
# Multicast needs a real link, not loopback: the server is in a network namespace of its own, joined by a veth pair.
#
# Usage: tests/ipv6.sh
#   BACNET_STACK6=DIR       the copy of bacnet-stack built for IPv6 (its bin/bacserv is used)
#   BACNET_STACK=DIR        bacnet-stack built for IPv4
#   BACNET_READER=FILE      the built example bacnet_reader
#   BACNET_IPV6_CHECK=FILE  the built example ipv6_check
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib.sh
. "$root/tests/lib.sh"
reader=${BACNET_READER:-$root/bacnet_reader}
check=${BACNET_IPV6_CHECK:-$root/ipv6_check}

if [ ! -x "$stack6_server" ]; then
    echo "ipv6.sh: skipped: $stack6_server is not built (docs/testing.md; set BACNET_STACK6)"
    exit 0
fi
[ -x "$stack_server" ] || fail "$stack_server is missing; build bacnet-stack first (set BACNET_STACK to its folder)"
require_tools unshare nsenter ip awk ss timeout
[ -x "$reader" ] || fail "$reader is missing; run tests/simulators.sh, which builds it"
[ -x "$check" ] || fail "$check is missing; run tests/simulators.sh, which builds it"
enter_namespace "$@"

start_work_dir

# --- the two networks -------------------------------------------------------------------------
ip link set lo up
unshare -n sleep 120 &
holder=$!
remember_pid "$holder"
for _ in $(seq 50); do
    [ "$(readlink /proc/$holder/ns/net)" != "$(readlink /proc/$$/ns/net)" ] && break
    sleep 0.1
done
ip link add veth0 type veth peer name veth1
ip link set veth1 netns "$holder"
ip addr add fd00:77::2/64 dev veth0 nodad
ip addr add 10.77.0.2/24 dev veth0
ip link set veth0 up
nsenter -t "$holder" -n sh -c "ip link set lo up; ip addr add fd00:77::1/64 dev veth1 nodad; ip addr add 10.77.0.1/24 dev veth1; ip link set veth1 up"

# the link-local addresses are usable once duplicate address detection is through
usable() { grep -v tentative | awk '{ sub("/.*", "", $4); print $4; exit }'; }
server_link=""
for _ in $(seq 100); do
    server_link=$(nsenter -t "$holder" -n ip -6 -o addr show dev veth1 scope link | usable)
    [ -n "$server_link" ] && [ -n "$(ip -6 -o addr show dev veth0 scope link | usable)" ] && break
    sleep 0.1
done
[ -n "$server_link" ] || fail "veth1 got no link-local address"
client_link=$(ip -6 -o addr show dev veth0 scope link | usable)
[ -n "$client_link" ] || fail "veth0 got no link-local address"
interface=$(ip -o link show veth0 | awk -F: '{ print $1; exit }')

nsenter -t "$holder" -n env BACNET_IFACE=veth1 BACNET_BIP6_PORT=47808 timeout 90 "$stack6_server" 3001 Stack-3001 >"$work/stack6.log" 2>&1 &
remember_pid "$!"
nsenter -t "$holder" -n env BACNET_IP_PORT=47811 BACNET_IFACE=veth1 timeout 90 "$stack_server" 3001 Stack-3001 >"$work/stack4.log" 2>&1 &
remember_pid "$!"
for _ in $(seq 50); do
    nsenter -t "$holder" -n ss -uln | grep -q ":47808 " && nsenter -t "$holder" -n ss -uln | grep -q ":47811 " && break
    sleep 0.1
done
nsenter -t "$holder" -n ss -uln | grep -q ":47808 " || fail "the IPv6 server of bacnet-stack did not start: $(cat "$work/stack6.log")"
nsenter -t "$holder" -n ss -uln | grep -q ":47811 " || fail "the IPv4 server of bacnet-stack did not start: $(cat "$work/stack4.log")"

# --- the checks -------------------------------------------------------------------------------
timeout 20 "$check" search >"$work/search" 2>"$work/search.err" || fail "the search failed: $(cat "$work/search.err")"
awk -F'\t' '$1 == 3001 && $2 ~ /47808/ { found = 1 } END { exit !found }' "$work/search" \
    || fail "the search of the group of the site did not find device 3001: $(cat "$work/search")"

# the same objects, names and present values over IPv4
timeout 30 "$reader" read 10.77.0.1 --bind 10.77.0.2 --port 47811 >"$work/four" 2>"$work/four.err" \
    || fail "bacnet_reader read failed over IPv4: $(cat "$work/four.err")"
# the columns of both: the object as type and instance, the name, the present value
awk -F'\t' '{ print $1 "\t" $2 "\t" $3 }' "$work/four" >"$work/four.columns"
[ "$(wc -l <"$work/four.columns")" -gt 20 ] || fail "too few objects over IPv4: $(cat "$work/four")"

read_over() {
    local how=$1
    shift
    timeout 30 "$check" read "$@" >"$work/six-$how" 2>"$work/six-$how.err" || fail "reading over IPv6 ($how) failed: $(cat "$work/six-$how.err")"
    # the one thing that differs: the server names its network port after its datalink
    sed -i 's|BACnet/IPv6 Port|BACnet/IP Port|' "$work/six-$how"
    cmp -s "$work/four.columns" "$work/six-$how" || fail "IPv6 ($how) and IPv4 read differently:
$(diff "$work/four.columns" "$work/six-$how" | head -20)"
}
read_over global fd00:77::1
read_over link-local "$server_link" "$interface"
read_over link-local-bound "$server_link" "$interface" "$client_link"

# nobody has this address: three resolutions of a second for each attempt, and then the client gives up
started=$(date +%s)
if timeout 30 "$check" read fd00:77::99 >"$work/nobody" 2>&1; then
    fail "reading from an address that nobody has succeeded"
else
    status=$?
fi
[ "$status" -ne 124 ] || fail "reading from an address that nobody has did not end"
[ $(($(date +%s) - started)) -lt 20 ] || fail "reading from an address that nobody has took too long"
grep -q "ipv6_check:" "$work/nobody" || fail "no words for an address that nobody has: $(cat "$work/nobody")"

echo "ok: IPv6: search of the site group, $(wc -l <"$work/four.columns") objects read by global and link-local address as over IPv4, an address without a device ends"
