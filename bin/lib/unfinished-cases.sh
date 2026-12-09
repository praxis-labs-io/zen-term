# Sourced by bin/check and bin/ci-test: reads which test cases a swift test log shows started, finished, or cut off by their test process dying.

# Prints "died<TAB>bundle<TAB>signal<TAB>case" for each case running when its test process died by a signal, with an empty case when none was, then "running<TAB>case" for each case that never logged a result.
_case_states() {
    awk '
        function start(name) { running[name]++ }
        function finish(name) { running[name]-- }
        /^Test Case .* started\.$/ { sub(/^Test Case /, ""); sub(/ started\.$/, ""); start($0); next }
        /^Test Case .* (passed|failed|skipped) / { sub(/^Test Case /, ""); sub(/ (passed|failed|skipped) .*$/, ""); finish($0); next }
        / Test run (started\.|with )/ { next }
        /^[^ ]+ +Test .* started\.$/ { sub(/^[^ ]+ +Test /, ""); sub(/ started\.$/, ""); start($0); next }
        /^[^ ]+ +Test .* (passed|failed|skipped)( after |\.$|: )/ { sub(/^[^ ]+ +Test /, ""); sub(/ (passed|failed|skipped)( after .*|\.|: .*)$/, ""); finish($0); next }
        /^error: Process .* exited with unexpected signal code [0-9]+/ {
            signal = $0; sub(/.* exited with unexpected signal code /, "", signal); sub(/[^0-9].*$/, "", signal)
            bundle = match($0, /[^\/ ]+\.xctest/) ? substr($0, RSTART, RLENGTH) : "A test process"
            cut = 0
            for (name in running) if (running[name] > 0) {
                print "died\t" bundle "\t" signal "\t" name; cut++; died[name] += running[name]; running[name] = 0
            }
            if (!cut) print "died\t" bundle "\t" signal "\t"
        }
        END {
            for (name in died) running[name] += died[name]
            for (name in running) if (running[name] > 0) print "running\t" name
        }
    ' "$1"
}

# Prints nothing and returns 0 when every started case logged a result.
report_unfinished_cases() {
    local log="$1" why="$2" unfinished
    unfinished=$(_case_states "$log" | awk -F'\t' '$1 == "running" { print "    " $2 }')
    [[ -z "$unfinished" ]] && return 0
    echo "✗ $why, with no result logged:" >&2
    echo "$unfinished" >&2
    return 1
}

# Prints a CI error naming the case and the signal for each test process the log shows died by a signal, and returns 1 when one did.
report_crashed_cases() {
    local log="$1" kind bundle signal name found=0 what
    while IFS=$'\t' read -r kind bundle signal name; do
        [[ "$kind" == died ]] || continue
        found=1
        name=${name#"'-["}
        name=${name%"]'"}
        what=${name:+"while running $name"}
        echo "::error::$bundle died by signal $signal (SIG$(kill -l "$signal" 2>/dev/null || echo "?")) ${what:-between tests}."
    done < <(_case_states "$log")
    ((!found))
}

# Returns 0 when the log's bytes from offset $3 up to offset $4 hold a result for the test named $2, or show its test process ended: one died, or the next one started.
finished_between() {
    local log="$1" name="$2" from="$3" to="$4" matches
    matches=$(head -c "$to" "$log" | tail -c +$((from + 1)) | grep -cF \
        -e "'-[$name]' passed" -e "'-[$name]' failed" -e "'-[$name]' skipped" \
        -e "Test $name passed" -e "Test $name failed" -e "Test $name skipped" -e "Test $name with " \
        -e "' exited with unexpected signal code " -e "Test Suite 'Selected tests' started" \
        -e "Test Suite 'All tests' started" -e " Test run started.")
    ((matches > 0))
}
