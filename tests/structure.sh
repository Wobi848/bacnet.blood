#!/usr/bin/env bash
# Checks the rules of the structure that the compiler does not check (see CLAUDE.md):
#   1. no .blood or .sh file has more than 400 lines;
#   2. the files of the layers `values` and `messages` do not use `Wire` or `Client`
#      (dependencies go one way: values -> messages -> network -> client -> services);
#   3. every page of docs/ is named in readme_tests.blood, which checks the Blood blocks of the pages;
#   4. every top-level item and every field of a struct in a library file says `pub` or `priv`
#      (a bare item is public in Blood today), and every library file is in a layer below.
# It needs no network and no compiler. Usage: tests/structure.sh
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"

max_lines=400

values="tag.blood object_id.blood value.blood error.blood"
messages="device.blood message.blood network_message.blood query.blood bvlc.blood multiple.blood segment.blood"
network="wire.blood"
client="client.blood request.blood"
services="search.blood read_many.blood names.blood several.blood foreign.blood router.blood who_has.blood entries.blood"

problems=0
complain() {
    echo "structure.sh: $*" >&2
    problems=$((problems + 1))
}

while IFS= read -r file; do
    lines=$(wc -l <"$file")
    [ "$lines" -le "$max_lines" ] || complain "$file has $lines lines, at most $max_lines are allowed: split it by what it is responsible for"
done < <(find . \( -name '*.blood' -o -name '*.sh' \) -not -path './.git/*' | sed 's|^\./||' | sort)

for file in $values $messages; do
    # comments may speak of them; only code may not use them
    if grep -v '^[[:space:]]*//' "$file" | grep -qwE 'Wire|Client'; then
        complain "$file is in the layer of values or messages and uses Wire or Client"
    fi
done

for page in docs/*.md; do
    grep -q "\"$page\"" readme_tests.blood || complain "$page is not in the list of readme_tests.blood: its Blood blocks would not be checked"
done

known=" $values $messages $network $client $services "
for file in *.blood; do
    case "$file" in *_tests.blood | package.blood | workspace.blood) continue ;; esac
    case "$known" in *" $file "*) ;; *) complain "$file is in no layer: add it to the lists in tests/structure.sh" ;; esac
    while IFS=: read -r number text; do
        complain "$file:$number: an item without pub or priv: $text"
    done < <(grep -nE '^(const|fn|struct|enum|service|layer|linear|type|trait) ' "$file" || true)
    while IFS=: read -r number text; do
        complain "$file:$number: a field without pub or priv:$text"
    done < <(awk '
        /^(pub |priv )?(linear )?struct .*\{$/ { inside = 1; next }
        /^}/ { inside = 0 }
        inside && /^    [a-z_]+:/ { printf "%d:%s\n", FNR, $0 }
    ' "$file")
done

[ "$problems" -eq 0 ] || { echo "structure.sh: FAILED: $problems problem(s)" >&2; exit 1; }
echo "ok: structure"
