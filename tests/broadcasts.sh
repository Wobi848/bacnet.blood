# Shared by tests/devices.sh (sourced, not run): the checks of what the scan hears, with real broadcasts, and
# that a port is not shared. They use the variables of devices.sh (`work`, `reader`, the addresses).

check_broadcast_scan() {
    local found
    found=$(timeout 30 "$reader" scan --bind "$outer_ip" --wait 2 2>"$work/broadcast.err") \
        || fail "broadcast scan failed: $(cat "$work/broadcast.err")"
    [ "$found" = "$(printf '1001\tAHU-01\t%s\t' "$inner_ip")" ] || fail "broadcast scan shows '$found' (stderr: $(cat "$work/broadcast.err"))"
    echo "ok: a broadcast scan finds the plant"
}

# Real devices answer a search by a broadcast to the subnet's broadcast address. A socket bound to
# our own address does not get those on Linux, so the reader also listens on the broadcast address
# it is given (`--broadcast`, also the default target). This sends one from a second address of the inner network (as device
# 4242) while the scan runs.
# announce_in_background LAST_BYTE ADDRESS: for 3 s, the device at ADDRESS (of the inner network)
# sends an I-Am to the inner network's broadcast address. Its instance is 4096 plus LAST_BYTE (two
# hex digits): 92 is 4242, 93 is 4243. Sets `announcer` to the pid of the sender.
announce_in_background() {
    local last_byte=$1 announcer_ip=$2
    (
        for _ in $(seq 12); do
            printf "\x81\x0b\x00\x18\x01\x20\xff\xff\x00\xff\x10\x00\xc4\x02\x00\x10\x$last_byte\x22\x05\xc4\x91\x00\x21\x0f" \
                | nsenter -t "$holder" -n socat -u - "UDP-DATAGRAM:$inner_broadcast:47808,broadcast,bind=$announcer_ip:47808" 2>/dev/null || true
            sleep 0.25
        done
    ) &
    announcer=$!
}

check_broadcast_answer() {
    local announcer_ip=10.77.0.9 found
    nsenter -t "$holder" -n ip addr add "$announcer_ip/24" dev veth1
    announce_in_background 92 "$announcer_ip"
    found=$(timeout 30 "$reader" scan --broadcast "$inner_broadcast" --bind "$outer_ip" --wait 3 2>"$work/announce.err") \
        || fail "scan failed while a device announced itself by broadcast: $(cat "$work/announce.err")"
    wait "$announcer" || true
    printf '%s\n' "$found" | grep -q "^4242	.*	$announcer_ip	\$" \
        || fail "scan --bind $outer_ip --broadcast $inner_broadcast did not list the device that announced itself by broadcast: '$found'"
    # The plant is not listed here, and that is right: the simulator listens on its own address and
    # on 255.255.255.255 only (bacnetio's `broadcast()`), so a Who-Is to the subnet's broadcast
    # address never reaches it.
    grep -q "^1 device" "$work/announce.err" || fail "the same scan did not count 1 device: $(cat "$work/announce.err")"
    ! grep -q -- "--broadcast" "$work/announce.err" || fail "scan warned about --broadcast although it was given: $(cat "$work/announce.err")"
    echo "ok: a device that answers by broadcast is found by scan --bind $outer_ip --broadcast $inner_broadcast"
    # a search sent to one device (--unicast) hears the broadcast answers as well, with --broadcast
    announce_in_background 92 "$announcer_ip"
    found=$(timeout 30 "$reader" scan --target "$inner_ip" --unicast --broadcast "$inner_broadcast" --bind "$outer_ip" --wait 3 2>"$work/announce.err") \
        || fail "scan --unicast --broadcast failed: $(cat "$work/announce.err")"
    wait "$announcer" || true
    printf '%s\n' "$found" | grep -q "^4242	" || fail "scan --unicast --broadcast did not hear the device that announced itself by broadcast: '$found'"
    printf '%s\n' "$found" | grep -q "^1001	AHU-01	$inner_ip	\$" || fail "scan --unicast --broadcast did not list the plant it asked: '$found'"
    grep -q "^2 device" "$work/announce.err" || fail "scan --unicast --broadcast did not count 2 devices: $(cat "$work/announce.err")"
    echo "ok: --unicast with --broadcast hears a broadcast answer as well"
}

# Without --broadcast, --bind cannot hear answers to the subnet's broadcast address; the program says so.
check_warning_without_broadcast() {
    timeout 30 "$reader" scan --bind "$outer_ip" --wait 1 >/dev/null 2>"$work/warn.err" || fail "scan --bind failed: $(cat "$work/warn.err")"
    grep -q "give that address with --broadcast" "$work/warn.err" || fail "scan --bind without --broadcast does not say what is not heard: $(cat "$work/warn.err")"
    echo "ok: scan --bind without --broadcast says that answers to the subnet's broadcast address are not heard"
}

# A directed broadcast into another subnet is only a place to send to: the listener never depends on
# it. The packet is routed through the inner network, which owns that subnet's broadcast address; a
# receiver there shows that the Who-Is arrived as a broadcast frame.
check_directed_broadcast() {
    local captured=$work/directed.bin code=0
    nsenter -t "$holder" -n ip addr add 10.99.0.1/24 dev veth1
    ip route add 10.99.0.0/24 via "$inner_ip"
    nsenter -t "$holder" -n timeout 6 socat -u UDP-RECV:47808,bind=10.99.0.255 "CREATE:$captured" 2>/dev/null &
    local receiver=$!
    sleep 0.5
    timeout 30 "$reader" scan --target 10.99.0.255 --bind "$outer_ip" --wait 1 >"$work/directed.out" 2>"$work/directed.err" || code=$?
    [ "$code" = 0 ] || fail "scan --target 10.99.0.255 (another subnet's broadcast address) ended with exit code $code: $(cat "$work/directed.err")"
    wait "$receiver" || true
    [ "$(head -c 4 "$captured" | od -An -tx1 | tr -d ' \n')" = "810b000c" ] || fail "the directed broadcast Who-Is did not arrive: '$(od -An -tx1 "$captured" 2>&1 | head -2)'"
    echo "ok: a directed broadcast to another subnet is sent, and the listener does not depend on it"
}

check_silence() {
    local code=0 started ended
    started=$(date +%s)
    timeout 30 "$reader" read "$inner_ip" --bind "$outer_ip" --port 47810 >"$work/silent.out" 2>"$work/silent.err" || code=$?
    ended=$(date +%s)
    [ "$code" = 1 ] || fail "reading from a port nobody listens on ended with exit code $code, not 1"
    [ ! -s "$work/silent.out" ] || fail "reading from a silent address printed '$(cat "$work/silent.out")'"
    grep -q "does not answer" "$work/silent.err" || fail "the timeout is not reported in plain words: $(cat "$work/silent.err")"
    [ $((ended - started)) -lt 10 ] || fail "the timeout took $((ended - started)) s"
    echo "ok: a silent address is reported ($(cat "$work/silent.err")), exit code 1"
}

# The port is not shared: a second program on the same address and port fails at once, with a plain
# message, and cannot take the answers of the first. A second search from another own address of
# the host collides on 255.255.255.255, which every search hears, and says so.
check_port_not_shared() {
    local first code=0
    timeout 30 "$reader" scan --broadcast "$inner_broadcast" --bind "$outer_ip" --wait 3 >/dev/null 2>&1 &
    first=$!
    sleep 1
    timeout 30 "$reader" scan --bind "$outer_ip" --wait 1 >"$work/second.out" 2>"$work/second.err" || code=$?
    [ "$code" = 1 ] || fail "a second program on the same port ended with exit code $code, not 1"
    grep -q "another program is using the address" "$work/second.err" || fail "the port in use is not reported in plain words: $(cat "$work/second.err")"
    [ ! -s "$work/second.out" ] || fail "the second program printed '$(cat "$work/second.out")'"
    code=0
    ip addr add 10.77.0.3/24 dev veth0
    timeout 30 "$reader" scan --bind 10.77.0.3 --broadcast "$inner_broadcast" --wait 1 >"$work/third.out" 2>"$work/third.err" || code=$?
    [ "$code" = 1 ] || fail "a second search from another own address ended with exit code $code, not 1"
    grep -q "another search on this host already listens for broadcasts to 255.255.255.255" "$work/third.err" \
        || fail "the collision on 255.255.255.255 is not reported in plain words: $(cat "$work/third.err")"
    # the first search ends by itself, so the next check finds its port free
    wait "$first" || fail "the first program was disturbed by the second"
    echo "ok: a second program on the same port fails ($(tail -1 "$work/second.err")); so does a second search from another address"
}

# A device announcing itself on another network (a veth pair, because a dummy interface has no
# broadcast address) for 3 s, from the host that runs the search.
announce_on_other_network() {
    local other_ip=10.88.0.2
    (
        for _ in $(seq 12); do
            printf '\x81\x0b\x00\x18\x01\x20\xff\xff\x00\xff\x10\x00\xc4\x02\x00\x10\x93\x22\x05\xc4\x91\x00\x21\x0f' \
                | socat -u - "UDP-DATAGRAM:10.88.0.255:47808,broadcast,bind=$other_ip:47900" 2>/dev/null || true
            sleep 0.25
        done
    ) &
    announcer=$!
}

# A search lists only devices of its own network: a broadcast on another interface is not heard.
# Positive control: the same announcement is heard by a search that hears every interface (bound
# to 0.0.0.0), so the test cannot pass because nothing was sent.
check_other_network_not_heard() {
    local found
    ip link add other0 type veth peer name other1
    ip addr add 10.88.0.2/24 dev other0
    ip link set other0 up
    ip link set other1 up
    announce_on_other_network
    # --target 255.255.255.255 reaches the plant (see check_broadcast_answer), which shows that the
    # search itself works while the foreign announcement goes unheard
    found=$(timeout 30 "$reader" scan --target 255.255.255.255 --broadcast "$inner_broadcast" --bind "$outer_ip" --wait 3 2>"$work/other.err") \
        || fail "scan failed while a device announced itself on another network: $(cat "$work/other.err")"
    wait "$announcer" || true
    printf '%s\n' "$found" | grep -q "^1001	AHU-01	$inner_ip	\$" || fail "scan --bind $outer_ip did not list the plant: '$found'"
    grep -q "^1 device" "$work/other.err" || fail "scan --bind $outer_ip did not count exactly its own device: $(cat "$work/other.err")"
    printf '%s\n' "$found" | grep -q "^4243" && fail "scan --bind $outer_ip listed a device of another network: '$found'"
    announce_on_other_network
    found=$(timeout 30 "$reader" scan --target "$inner_broadcast" --wait 3 2>"$work/control.err") \
        || fail "the control scan on 0.0.0.0 failed: $(cat "$work/control.err")"
    wait "$announcer" || true
    printf '%s\n' "$found" | grep -q "^4243" \
        || fail "the announcement on the other network is not heard even by a scan on 0.0.0.0, so the test proves nothing: '$found' ($(cat "$work/control.err"))"
    echo "ok: a device announcing itself on another network is not listed (and a scan on 0.0.0.0 does hear it)"
}

# Reading needs no broadcasts, so a program that holds the broadcast address does not stop it.
check_read_without_broadcast_listener() {
    local holder_pid
    socat -u UDP-RECV:47808,bind=255.255.255.255 - >/dev/null 2>&1 &
    holder_pid=$!
    sleep 0.5
    kill -0 "$holder_pid" 2>/dev/null || fail "could not hold 255.255.255.255:47808 for the test"
    timeout 30 "$reader" read "$inner_ip" --bind "$outer_ip" --port 47808 >"$work/held.out" 2>"$work/held.err" \
        || fail "read failed while another program held the broadcast address: $(cat "$work/held.err")"
    kill "$holder_pid" 2>/dev/null || true
    wait "$holder_pid" 2>/dev/null || true
    grep -q "^device 1001	AHU-01	" "$work/held.out" || fail "read did not list the device while the broadcast address was held"
    echo "ok: read works while another program holds the broadcast address"
}
