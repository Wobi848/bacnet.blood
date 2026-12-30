#!/usr/bin/env bash
# Checks the rules of the structure that the compiler does not check (see docs/layout.md):
#   1. no .blood or .sh file has more than 400 lines;
#   2. every library file (a .blood file that is no test, in any folder but examples/) is in a layer below, and a file
#      of a layer does not use a name that a file of a higher layer defines (values -> messages -> network -> client
#      -> services, one way); the packages in mstp/ and sc/ have layers of their own; the names come from `blood map`;
#   3. every page of docs/ is named in readme_tests.blood, which checks the Blood blocks of the pages;
#   4. every top-level item and every field of a struct in a library file says `pub` or `priv`
#      (a bare item is public in Blood today);
#   5. the version of package.blood is the one of the install lines (README.md, docs/install.md), of mstp/package.blood
#      and sc/package.blood,
#      of every example package and of the newest numbered section of CHANGELOG.md, and BLOOD_VERSION of the CI file is the
#      `toolchain` of workspace.blood.
# It needs Blood on the PATH and no network. Usage: tests/structure.sh
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"

max_lines=400

# The layers of the package bacnet, lowest first; each is a list of files.
layers=(
    "tag.blood object_id.blood value.blood error.blood encode.blood property_ids.blood schedule_fault.blood property_table.blood property_table_rest.blood property_names.blood unit_table.blood unit_symbol_table.blood unit_names.blood state_table.blood state_names.blood error_table.blood"
    "device.blood message.blood write_request.blood write_multiple.blood network_message.blood query.blood bvlc.blood bvlc6.blood multiple.blood segment.blood range_request.blood file_request.blood file_write_request.blood backup_value.blood log_record.blood event_log_record.blood cov_request.blood cov_property_request.blood time_stamp.blood event_types.blood event_information.blood alarm_summary.blood acknowledge_request.blood event_notification.blood event_values.blood time_request.blood password.blood reinitialize_request.blood communication_request.blood create_object_request.blood delete_object_request.blood list_element_request.blood served_request.blood served_search_request.blood served_range_request.blood served_event_request.blood served_answer.blood calendar_entry.blood schedule_object.blood schedule_now.blood schedule_check.blood schedule_encode.blood property_text.blood"
    "wire.blood vmac_table.blood wire6_node.blood wire6.blood fake.blood fake_device.blood fake_answer.blood fake_service.blood fake_clock.blood fake_cov.blood server.blood server_object.blood server_read.blood server_discovery.blood server_dispatch.blood server_limits.blood server_wire.blood server_write.blood server_write_many.blood server_cov.blood server_notify.blood server_segments.blood server_alarm.blood server_event_state.blood server_event_notify.blood server_event_read.blood server_event_services.blood server_schedule.blood server_schedule_now.blood server_schedule_read.blood server_schedule_write.blood server_log.blood server_log_record.blood server_log_read.blood server_log_range.blood"
    "client.blood request.blood cov_inbox.blood"
    "search.blood read_many.blood names.blood several.blood foreign.blood router.blood remote_search.blood who_has.blood entries.blood write_property.blood read_range.blood file_read.blood file_write.blood trend_log.blood event_log.blood cov.blood cov_property.blood alarms.blood acknowledge.blood events.blood schedules.blood write_schedules.blood write_many.blood time_sync.blood reinitialize.blood communication.blood create_object.blood delete_object.blood list_element.blood backup_mode.blood backup.blood restore.blood"
)

# The layers of the package bacnet_mstp (folder mstp/), in the same way.
mstp_layers=(
    "mstp/crc.blood mstp/timing.blood mstp/settings.blood"
    "mstp/frame.blood"
    "mstp/receiver.blood mstp/bvlc.blood mstp/queue.blood mstp/npdu.blood mstp/echo.blood"
    "mstp/master.blood mstp/on_frame.blood mstp/on_time.blood mstp/with_token.blood mstp/token_ring.blood"
    "mstp/feed.blood mstp/monitor.blood mstp/port.blood mstp/inbox.blood"
    "mstp/station_thread.blood"
    "mstp/wire.blood"
)

# The layers of the package bacnet_sc (folder sc/), in the same way.
sc_layers=(
    "sc/fault.blood sc/times.blood"
    "sc/octets.blood"
    "sc/address.blood sc/option.blood"
    "sc/payload.blood"
    "sc/frame.blood"
    "sc/connection.blood sc/connection_receive.blood"
    "sc/connector.blood"
    "sc/bvlc.blood sc/hub_uri.blood sc/inbox.blood"
    "sc/options.blood"
    "sc/link.blood"
    "sc/carrier.blood"
    "sc/runner.blood sc/sockets.blood"
    "sc/wire.blood"
)

problems=0
complain() {
    echo "structure.sh: $*" >&2
    problems=$((problems + 1))
}

# What a comment says is no use of a name.
code_of() { grep -v '^[[:space:]]*//' "$1" | sed 's|[[:space:]]//.*$||'; }

# 1
while IFS= read -r file; do
    lines=$(wc -l <"$file")
    [ "$lines" -le "$max_lines" ] || complain "$file has $lines lines, at most $max_lines are allowed: split it by what it is responsible for"
done < <(find . \( -name '*.blood' -o -name '*.sh' \) -not -path './.git/*' | sed 's|^\./||' | sort)

# 2
mapfile -t library < <(find . -name '*.blood' -not -name '*_tests.blood' -not -name package.blood -not -name workspace.blood \
    -not -path './examples/*' -not -path './sc/check/*' -not -path './.git/*' | sed 's|^\./||' | sort)
# The first part of the name of every item that a file defines ("bacnet.Client.read" is "Client"). sc/ is a
# workspace of its own, so it is mapped there.
map_names() { blood map --sig --all --json | jq -r --arg folder "$1" '.sigs[] | "\($folder)\(.file) \(.name | sub("^bacnet(_mstp|_sc)?\\."; "") | split(".")[0])"'; }
defined=$(set -o pipefail; { map_names "" && (cd sc && map_names "sc/"); } | sort -u) \
    || { echo "structure.sh: FAILED: blood map failed, so the layers cannot be checked" >&2; exit 1; }
declare -A in_a_layer
# The layers of one package, lowest first; a package is checked against its own names only.
check_layers() {
    local -a package_layers=("$@")
    local -A layer_of
    local number file own own_names code where name package_defined=""
    for number in "${!package_layers[@]}"; do
        for file in ${package_layers[$number]}; do
            layer_of[$file]=$number
            in_a_layer[$file]=1
        done
    done
    while read -r where name; do
        [ -z "${layer_of[$where]:-}" ] || package_defined+="$where $name"$'\n'
    done <<<"$defined"
    for file in "${!layer_of[@]}"; do
        if [ ! -f "$file" ]; then
            complain "$file is named in tests/structure.sh but does not exist"
            continue
        fi
        own=${layer_of[$file]}
        own_names=$(while read -r where name; do
            [ -n "$where" ] && [ "${layer_of[$where]}" -le "$own" ] && echo "$name"
        done <<<"$package_defined" | sort -u)
        code=$(code_of "$file")
        while read -r where name; do
            [ -n "$where" ] && [ "${layer_of[$where]}" -gt "$own" ] || continue
            # the variant `Error.Device` is no use of the type `Device`
            [ "$file:$name" != "error.blood:Device" ] || continue
            grep -qx "$name" <<<"$own_names" && continue
            # a dot before the name is a method or a field of something else
            if grep -qE "(^|[^.A-Za-z0-9_])$name([^A-Za-z0-9_]|\$)" <<<"$code"; then
                complain "$file is in a lower layer than $where and uses $name from it (dependencies go one way, docs/layout.md)"
            fi
        done <<<"$package_defined"
    done
}
check_layers "${layers[@]}"
check_layers "${mstp_layers[@]}"
check_layers "${sc_layers[@]}"
for file in "${library[@]}"; do
    [ -n "${in_a_layer[$file]:-}" ] || complain "$file is in no layer: add it to the lists of layers in tests/structure.sh (and say what it is for in docs/layout.md)"
done

# 3
for page in docs/*.md; do
    grep -q "\"$page\"" readme_tests.blood || complain "$page is not in the list of readme_tests.blood: its Blood blocks would not be checked"
done

# 4
item='^(@[A-Za-z_.]+(\([^)]*\))? *)*(const|fn|struct|enum|service|layer|linear|type|trait) '
for file in "${library[@]}"; do
    while IFS=: read -r number text; do
        complain "$file:$number: an item without pub or priv: $text"
    done < <(grep -nE "$item" "$file" || true)
    # the body of every struct, from its brace to the closing one, with the comments and the attributes taken out
    while IFS=: read -r number text; do
        complain "$file:$number: a field without pub or priv: $text"
    done < <(awk '
        function bare_fields(body,    rest, name) {
            rest = body
            while (match(rest, /(^|[{,])[ ]*(pub |priv )?[a-z_][a-z0-9_]*[ ]*:/)) {
                name = substr(rest, RSTART, RLENGTH)
                rest = substr(rest, RSTART + RLENGTH)
                if (name !~ /(pub|priv) /) { sub(/^[{,][ ]*/, "", name); print start ":" name; }
            }
        }
        inside == 0 && /^(@[^ ]+ )*(pub |priv )?(linear )?struct [A-Za-z0-9_<>, :]*[ ]*\{/ {
            inside = 1; depth = 0; body = ""; start = FNR
            line = $0; sub(/^[^{]*/, "", line)
            $0 = line
        }
        inside {
            line = $0
            if (line ~ /^[ ]*\/\//) next
            sub(/[ ]\/\/.*$/, "", line)
            gsub(/@[A-Za-z_.]+\([^)]*\)/, "", line)
            opened = gsub(/\{/, "{", line); closed = gsub(/\}/, "}", line)
            depth += opened - closed
            body = body line ","
            if (depth <= 0) { bare_fields(body); inside = 0 }
        }
    ' "$file")
done

# 5
quoted_after() { sed -n "s/^[[:space:]]*$1: \"\\([^\"]*\\)\".*/\\1/p" "$2" | head -1; }
version=$(quoted_after version package.blood)
[ -n "$version" ] || complain "package.blood has no version"
for file in mstp/package.blood sc/package.blood examples/*/package.blood; do
    [ "$(quoted_after version "$file")" = "$version" ] || complain "$file says version $(quoted_after version "$file"), package.blood says $version"
done
for file in README.md docs/install.md; do
    while read -r found; do
        [ "$found" = "v$version" ] || complain "$file has an install line for $found, package.blood says $version"
    done < <(grep -oE '(tag: "|bacnet\.blood@)v[0-9][^" ]*' "$file" | sed -E 's/^(tag: "|bacnet\.blood@)//')
done
newest=$(sed -n 's/^## \([0-9][0-9.]*\)\( .*\)\{0,1\}$/\1/p' CHANGELOG.md | head -1)
[ "$newest" = "$version" ] || complain "the newest numbered section of CHANGELOG.md is ${newest:-missing}, package.blood says $version"
toolchain=$(quoted_after toolchain workspace.blood)
ci_version=$(quoted_after BLOOD_VERSION .github/workflows/ci.yml)
[ "$ci_version" = "$toolchain" ] || complain ".github/workflows/ci.yml has BLOOD_VERSION ${ci_version:-missing}, workspace.blood has toolchain ${toolchain:-missing}"

[ "$problems" -eq 0 ] || { echo "structure.sh: FAILED: $problems problem(s)" >&2; exit 1; }
echo "ok: structure"
