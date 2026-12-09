# Sourced by bin/check and bin/ci-test: reads which test cases a swift test log shows started and finished.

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

# Returns 0 when the log's bytes from offset $3 up to offset $4 hold a result for the test named $2.
logged_result_between() {
    local log="$1" name="$2" from="$3" to="$4" matches
    matches=$(head -c "$to" "$log" | tail -c +$((from + 1)) | grep -cF \
        -e "'-[$name]' passed" -e "'-[$name]' failed" -e "'-[$name]' skipped" \
        -e "Test $name passed" -e "Test $name failed" -e "Test $name skipped" -e "Test $name with ")
    ((matches > 0))
}
