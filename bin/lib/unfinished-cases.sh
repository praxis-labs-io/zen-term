# Sourced by bin/check and bin/ci-test: names the test cases a swift test log shows started with no result.

# Prints nothing and returns 0 when every started case logged a result.
report_unfinished_cases() {
    local log="$1" why="$2" unfinished
    unfinished=$(awk '
        /^Test Case .* started\.$/ { sub(/^Test Case /, ""); sub(/ started\.$/, ""); running[$0] = 1; next }
        /^Test Case .* (passed|failed|skipped) / { sub(/^Test Case /, ""); sub(/ (passed|failed|skipped) .*$/, ""); delete running[$0] }
        END { for (name in running) print "    " name }
    ' "$log")
    [[ -z "$unfinished" ]] && return 0
    echo "✗ $why, with no result logged:" >&2
    echo "$unfinished" >&2
    return 1
}
