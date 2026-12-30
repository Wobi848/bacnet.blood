#!/usr/bin/env bash
# BACnet/IPv6 (`Wire.Udp6`) against the server of bacnet-stack 1.8.0 built with `BACDL=bip6` (docs/testing.md):
# `bacnet_reader` searches the group of the site and reads the device by its global and by its link-local address,
# compared with what it reads over IPv4 from the same server built for IPv4; writes and releases, takes a
# notification, and asks to register as a foreign device (the server is no BBMD). A device that nobody answers for
# ends in time. It says that it is skipped when the IPv6 server is not built.
#
# Multicast needs a real link, not loopback: the server is in a network namespace of its own, joined by a veth pair.
#
# Usage: tests/ipv6.sh
#   BACNET_STACK6=DIR       the copy of bacnet-stack built for IPv6 (its bin/bacserv is used)
#   BACNET_STACK=DIR        bacnet-stack built for IPv4
#   BACNET_READER=FILE      the built example bacnet_reader
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib.sh
. "$root/tests/lib.sh"
reader=${BACNET_READER:-$root/bacnet_reader}

if [ ! -x "$stack6_server" ]; then
    echo "ipv6.sh: skipped: $stack6_server is not built (docs/testing.md; set BACNET_STACK6)"
    exit 0
fi
[ -x "$stack_server" ] || fail "$stack_server is missing; build bacnet-stack first (set BACNET_STACK to its folder)"
require_tools unshare nsenter ip awk ss timeout
[ -x "$reader" ] || fail "$reader is missing; run tests/simulators.sh, which builds it"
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
timeout 20 "$reader" scan --target ff05::bac0 --wait 1 >"$work/search" 2>"$work/search.err" || fail "the search failed: $(cat "$work/search.err")"
awk -F'\t' '$1 == 3001 && $3 == "fd00:77::1" { found = 1 } END { exit !found }' "$work/search" \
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
    timeout 30 "$reader" read "$@" >"$work/raw-$how" 2>"$work/six-$how.err" || fail "reading over IPv6 ($how) failed: $(cat "$work/six-$how.err")"
    # the one thing that differs: the server names its network port after its datalink
    awk -F'\t' '{ print $1 "\t" $2 "\t" $3 }' "$work/raw-$how" | sed 's|BACnet/IPv6 Port|BACnet/IP Port|' >"$work/six-$how"
    cmp -s "$work/four.columns" "$work/six-$how" || fail "IPv6 ($how) and IPv4 read differently:
$(diff "$work/four.columns" "$work/six-$how" | head -20)"
}
read_over global fd00:77::1
read_over link-local "$server_link%$interface"
read_over link-local-bound "$server_link%$interface" --bind "$client_link%$interface"

# --- writing, only to this simulator ----------------------------------------------------------
# run_reader ARGUMENT...: the output in $work/out and $work/err, the exit status in $code
run_reader() {
    code=0
    timeout 30 "$reader" "$@" >"$work/out" 2>"$work/err" || code=$?
}
said() { cat "$work/out" "$work/err"; }

output=$(awk -F'\t' '$1 ~ /^analog-output / { sub(" ", ",", $1); print $1; exit }' "$work/four.columns")
[ -n "$output" ] || fail "the server has no analog output"
for target in fd00:77::1 "$server_link%$interface"; do
    run_reader write "$target" "$output" 42.5 --priority 8
    [ "$code" -eq 0 ] && grep -q "nothing was written" "$work/err" || fail "a write without --yes to $target: $(said)"
    run_reader write "$target" "$output" 42.5 --priority 8 --yes
    [ "$code" -eq 0 ] && grep -q "^accepted" "$work/out" && grep -q "^after	42.5" "$work/out" || fail "the write to $target: $(said)"
    run_reader release "$target" "$output" --priority 8 --yes
    [ "$code" -eq 0 ] && grep -q "^accepted" "$work/out" && ! grep -q "^after	42.5" "$work/out" || fail "the release at $target: $(said)"
done

run_reader write-many fd00:77::1 "$output=17.5" --priority 8 --yes
[ "$code" -eq 0 ] && grep -q "accepted" "$work/out" || fail "write-many over IPv6: $(said)"
run_reader release fd00:77::1 "$output" --priority 8 --yes
[ "$code" -eq 0 ] || fail "the release after write-many: $(said)"

input=$(awk -F'\t' '$1 ~ /^analog-input / { sub(" ", ",", $1); print $1; exit }' "$work/four.columns")
run_reader write fd00:77::1 "$input" 1 --yes
[ "$code" -eq 1 ] && grep -q "refused" "$work/err" || fail "a write to an input is not said to be refused: $(said)"

run_reader watch fd00:77::1 "$output" --seconds 2
[ "$code" -eq 0 ] && grep -q "present-value=" "$work/out" || fail "no notification over IPv6: $(said)"

run_reader report fd00:77::1 --pause 20
[ "$code" -eq 0 ] && grep -q "over BACnet/IPv6" "$work/out" && grep -q " 0 failed" "$work/out" && ! grep -q "Stack-3001\|fd00:77" "$work/out" \
    || fail "report over IPv6: $(said)"

# --- foreign device: the server is no BBMD, and says so ---------------------------------------
run_reader scan --bbmd "[fd00:77::1]:47808" --bind fd00:77::2 --wait 1
[ "$code" -eq 1 ] && grep -q "does not register foreign devices" "$work/err" || fail "registering over IPv6 at a server that is no BBMD: $(said)"

# nobody has this address: three resolutions of a second for each attempt, and then the client gives up
started=$(date +%s)
run_reader read fd00:77::99
[ "$code" -ne 0 ] || fail "reading from an address that nobody has succeeded"
[ "$code" -ne 124 ] || fail "reading from an address that nobody has did not end"
[ $(($(date +%s) - started)) -lt 20 ] || fail "reading from an address that nobody has took too long"
grep -q "does not answer" "$work/err" || fail "no words for an address that nobody has: $(said)"

echo "ok: IPv6: search of the site group, $(wc -l <"$work/four.columns") objects read by global and link-local address as over IPv4, writing and releasing, a notification, a report without names, a refused registration, an address without a device ends"
