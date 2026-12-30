#!/usr/bin/env bash
# BACnet/SC (the package in sc/): its own check, lint and tests, then search, read, write and SubscribeCOV through a
# hub on loopback in a network namespace of its own (`unshare -Urn`).
#
# The hub is a stand-in written in Blood (sc/check), which demands NO client certificate: the TLS of Blood has
# none to give yet, so this says nothing about a real hub (docs/sc.md). Its certificates are made for the run.
#
#   the client     finds the device behind the hub, reads, writes, is told of the change, stays connected over
#                  heartbeats, and both connect again after the hub was stopped and started
#   failover       the primary hub is not there, the failover hub is used
#   refused        a certificate for another name; a hub that is not on loopback
#
# This is one part of tests/simulators.sh. It needs no simulators; Blood must have fetched the packages of sc/.
#
# Usage: tests/sc.sh
#   BACNET_SC_CHECK=FILE   the built program of sc/check; then the package is not checked and built here
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=tests/lib.sh
. "$root/tests/lib.sh"
export PATH="$HOME/.blood/bin:$PATH"

if [ -z "${BACNET_BLOOD_IN_NAMESPACE:-}" ]; then
    require_tools blood unshare ip openssl timeout
    (cd "$root/sc" && blood check && blood lint && blood test) || fail "the check of the package in sc/ failed"
    if [ -z "${BACNET_SC_CHECK:-}" ]; then
        (cd "$root/sc" && blood build sc_check.main -o "$root/sc_check" >/dev/null) || fail "blood build failed"
    fi
fi
program=${BACNET_SC_CHECK:-$root/sc_check}
[ -x "$program" ] || fail "$program is missing"
require_tools unshare ip openssl timeout
enter_namespace "$@"
start_work_dir
ip link set lo up

# an authority of this run, and two certificates it signed: for the name of a stand-in and for another one
(
    cd "$work"
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout ca.key -out ca.pem -days 2 -subj "/CN=sc test CA" 2>/dev/null
    for name in bacnet-sc-stand-in.invalid other.invalid; do
        openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout "$name.rsa" -out "$name.csr" -subj "/CN=$name" 2>/dev/null
        openssl pkcs8 -topk8 -nocrypt -in "$name.rsa" -out "$name.key"
        printf 'subjectAltName=DNS:%s\nbasicConstraints=critical,CA:FALSE\nextendedKeyUsage=serverAuth\n' "$name" >"$name.ext"
        openssl x509 -req -in "$name.csr" -CA ca.pem -CAkey ca.key -CAcreateserial -days 2 -extfile "$name.ext" -out "$name.pem" 2>/dev/null
    done
) || fail "openssl made no certificates"

hub_port=47900
hub=wss://127.0.0.1:$hub_port
hub_pid=""
start_hub() {
    timeout 90 "$program" hub "$1" "$work/$2.pem" "$work/$2.key" >>"$work/hub$1.log" 2>&1 &
    hub_pid=$!
    remember_pid "$hub_pid"
    sleep 0.3
}
said() {
    for _ in $(seq 150); do
        grep -q "$2" "$1" 2>/dev/null && return 0
        sleep 0.1
    done
    return 1
}

start_hub "$hub_port" bacnet-sc-stand-in.invalid
primary_pid=$hub_pid
timeout 90 "$program" device "$hub" "$work/ca.pem" >"$work/device.log" 2>&1 &
remember_pid "$!"
said "$work/device.log" "device connected" || fail "the device did not connect: $(cat "$work/device.log" "$work/hub$hub_port.log")"

timeout 60 "$program" client "$hub" "$work/ca.pem" >"$work/client.log" 2>&1 &
client_pid=$!
remember_pid "$client_pid"
said "$work/client.log" "waiting for the hub" || fail "the client did not get through: $(cat "$work/client.log" "$work/device.log" "$work/hub$hub_port.log")"
kill "$primary_pid"
wait "$primary_pid" 2>/dev/null || true
sleep 1
start_hub "$hub_port" bacnet-sc-stand-in.invalid
wait "$client_pid" || fail "the client failed: $(cat "$work/client.log" "$work/device.log" "$work/hub$hub_port.log")"
cat "$work/client.log" | grep '^ok'

# nobody listens on port 1: the failover hub is the one in use
timeout 30 "$program" find wss://127.0.0.1:1 "$work/ca.pem" "$hub" >"$work/failover.log" 2>&1 || fail "no failover: $(cat "$work/failover.log")"
echo "ok: with the primary hub gone the failover hub is used"

start_hub 47901 other.invalid
if timeout 30 "$program" find wss://127.0.0.1:47901 "$work/ca.pem" >"$work/name.log" 2>&1; then
    fail "a certificate for another name was taken"
fi
grep -q "CertificateRefused" "$work/name.log" || fail "not refused for the certificate: $(cat "$work/name.log")"
echo "ok: a certificate for another name is refused"

if timeout 30 "$program" find wss://192.0.2.1:47900 "$work/ca.pem" >"$work/far.log" 2>&1; then
    fail "a hub elsewhere was taken"
fi
grep -q "NotALoopbackHub" "$work/far.log" || fail "not refused as elsewhere: $(cat "$work/far.log")"
echo "ok: a hub that is not on loopback is refused"
