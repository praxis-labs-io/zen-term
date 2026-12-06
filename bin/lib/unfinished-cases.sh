# Sourced by bin/check and bin/ci-test: names the test cases a swift test log shows started with no result.

# Prints nothing and returns 0 when every started case logged a result.
report_unfinished_cases() {
    local log="$1" why="$2" unfinished
    unfinished=$(awk '
        /^Test Case .* started\.$/ { sub(/^Test Case /, ""); sub(/ started\.$/, ""); running[$0]++; next }
        /^Test Case .* (passed|failed|skipped) / { sub(/^Test Case /, ""); sub(/ (passed|failed|skipped) .*$/, ""); running[$0]--; next }
        / Test run (started\.|with )/ { next }
        /^[^ ]+ +Test .* started\.$/ { sub(/^[^ ]+ +Test /, ""); sub(/ started\.$/, ""); running[$0]++; next }
        /^[^ ]+ +Test .* (passed|failed|skipped)( after |\.$|: )/ { sub(/^[^ ]+ +Test /, ""); sub(/ (passed|failed|skipped)( after .*|\.|: .*)$/, ""); running[$0]-- }
        END { for (name in running) if (running[name] > 0) print "    " name }
    ' "$log")
    [[ -z "$unfinished" ]] && return 0
    echo "✗ $why, with no result logged:" >&2
    echo "$unfinished" >&2
    return 1
}
