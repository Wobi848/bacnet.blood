# Shared by the parts of tests/simulators.sh (sourced, not run).
#
# Every part runs in a network namespace of its own (`unshare -Urn`), so nothing reaches a real
# network and the parts do not disturb each other: the broadcast listeners and the interface
# counters of one part are not seen by another. A part stops only the processes it started itself.

# The programs of other projects that the parts run. The environment says where they are; the folders
# below are where the maintainer has them (see docs/testing.md for how to get them).
simulators=${BACNET_SIMULATORS:-$HOME/.cache/bacnet-blood-simulators/debug}
stack_server=${BACNET_STACK:-$HOME/.cache/bacnet-stack}/bin/bacserv
# optional: the part that needs it says so and passes without it
stack6_server=${BACNET_STACK6:-$HOME/.cache/bacnet-stack-bip6}/bin/bacserv
# optional too
router_program=${BACNET_ROUTER:-$HOME/.cache/bacnet-stack-router/bin/router}
simulator_programs="examples/simulated_plant examples/simulated_controller bacnetio"
# only tests/mstp.sh runs this one
mstp_simulator_program=examples/simulated_mstp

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

# missing_requirements: prints what the parts need and does not find, one line each, and nothing when all is there.
missing_requirements() {
    local tool program
    for tool in blood unshare nsenter ip socat stty ss awk od timeout mktemp curl openssl; do
        command -v "$tool" >/dev/null || echo "the program $tool is not installed (or not on PATH)"
    done
    for program in $simulator_programs $mstp_simulator_program; do
        [ -x "$simulators/$program" ] || echo "$simulators/$program: the bacnetio simulators are not built there (set BACNET_SIMULATORS to their folder)"
    done
    [ -x "$stack_server" ] || echo "$stack_server: bacnet-stack 1.8.0 is not built there (set BACNET_STACK to its folder)"
    unshare -Urn true 2>/dev/null || echo "unshare -Urn does not work: user and network namespaces are not allowed for you here"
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
