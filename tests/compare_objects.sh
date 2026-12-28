# Shared by tests/devices.sh (sourced, not run): the comparison of the objects that `bacnet_reader` lists
# with those of bacnetio. How they are compared is written at the top of tests/devices.sh.

# compare_objects MINE CSV: prints the differences, and fails when there are any.
compare_objects() {
    awk -F'\t' -v drift="$value_drift" '
        function number(text) { return text ~ /^-?[0-9]+(\.[0-9]+)?$/ }
        function absolute(x) { return x < 0 ? -x : x }
        function kind_of(type) { type = tolower(type); gsub(/ /, "-", type); return type }
        function value_differs(kind, mine, theirs) {
            # bacnetio shows no value of these, so only the shape of ours can be checked
            if (kind == "bitstring-value") return mine !~ /^bits [01]*$/
            if (kind == "octetstring-value") return mine !~ /^0x([0-9a-f][0-9a-f])*$/
            if (kind == "credential-data-input") return mine == ""
            # a colour is two real numbers (x and y), of which bacnetio shows one
            if (kind == "color") return mine !~ /^-?[0-9.]+, -?[0-9.]+$/
            # bacnetio leaves out the hundredths of a time
            if (kind == "time-value") sub(/\.[0-9]+$/, "", mine)
            if (mine == "" || theirs == "") return mine != theirs
            if (kind ~ /^multi-state/) return !(mine ~ /^[1-9][0-9]*$/ && theirs != "" && theirs !~ /not supported/)
            if (kind ~ /^binary-(input|output|value)$/) return (mine == 0 ? "inactive" : "active") != theirs
            if (number(mine) && number(theirs)) {
                limit = kind ~ /^analog-(input|output)$/ ? drift : 0.0001
                return absolute(mine - theirs) > limit
            }
            return mine != theirs
        }
        NR == FNR { count++; line[count] = $0; next }
        FNR == 1 { next }
        {
            row++
            split($0, field, ";")
            kind = kind_of(field[2])
            split(line[row], mine, "\t")
            if (row > count) { print "missing line for " kind " " field[3]; bad++; next }
            if (mine[1] != kind " " field[3]) { print "object " mine[1] " where bacnetio has " kind " " field[3]; bad++; next }
            if (mine[2] != field[4]) { print kind " " field[3] ": name \"" mine[2] "\" against \"" field[4] "\""; bad++ }
            if (value_differs(kind, mine[3], field[6])) { print kind " " field[3] ": value \"" mine[3] "\" against \"" field[6] "\""; bad++ }
        }
        END {
            if (row != count) { print count " lines against " row " objects in bacnetio"; bad++ }
            exit bad ? 1 : 0
        }' "$1" "$2"
}
