# Shared by the parts of tests/simulators.sh (sourced, not run).
#
# Every part runs in a network namespace of its own (`unshare -Urn`), so nothing reaches a real
# network and the parts do not disturb each other: the broadcast listeners and the interface
# counters of one part are not seen by another. A part stops only the processes it started itself.

fail() {
    echo "${0##*/}: FAILED: $*" >&2
    exit 1
}

require_tools() {
    local tool
    for tool in "$@"; do
        command -v "$tool" >/dev/null || fail "$tool is needed and not installed"
    done
}

# enter_namespace "$@": runs the script again in a namespace of its own, unless it is in one.
enter_namespace() {
    [ -z "${BACNET_BLOOD_IN_NAMESPACE:-}" ] || return 0
    exec unshare -Urn env BACNET_BLOOD_IN_NAMESPACE=1 "$0" "$@"
}

pids=""

# remember_pid PID: a process this script started, to be stopped when it ends.
remember_pid() {
    pids="$pids $1"
}

# start_work_dir: sets `work` to a folder of its own that is removed at the end, and stops the
# remembered processes (never by name).
start_work_dir() {
    work=$(mktemp -d "${TMPDIR:-/tmp}/bacnet-blood-sim.XXXXXX")
    trap cleanup EXIT
    trap 'exit 130' INT TERM HUP
}

cleanup() {
    # shellcheck disable=SC2086
    [ -z "$pids" ] || kill $pids 2>/dev/null || true
    rm -rf "$work"
}
