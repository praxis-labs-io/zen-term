# Sourced by bin/check and bin/ci-test: reads which test cases a swift test log shows started, finished, or cut off by their test process dying.

_case_states() {
    awk '
        function start(name) { running[name]++ }
        function finish(name) { running[name]-- }
        function leave() { for (name in running) if (running[name] > 0) { left[name] += running[name]; running[name] = 0 } }
        /error: Process .* exited with unexpected signal code [0-9]+/ {
            signal = $0; sub(/.* exited with unexpected signal code /, "", signal); sub(/[^0-9].*$/, "", signal)
            bundle = match($0, /[^\/ ]+\.xctest/) ? substr($0, RSTART, RLENGTH) : "A test process"
            cases = ""
            for (name in running) if (running[name] > 0) cases = cases (cases == "" ? "" : ", ") name
            print "died\t" bundle "\t" signal "\t" cases
            leave()
            next
        }
        /^Test Case .* started\.$/ { sub(/^Test Case /, ""); sub(/ started\.$/, ""); start($0); next }
        /^Test Case .* (passed|failed|skipped) / { sub(/^Test Case /, ""); sub(/ (passed|failed|skipped) .*$/, ""); finish($0); next }
        /^Test Suite .(All tests|Selected tests). started/ || / Test run started\.$/ { leave(); next }
        / Test run with / { next }
        /^[^ ]+ +Test case / { next }
        /^[^ ]+ +Test .* started\.$/ { sub(/^[^ ]+ +Test /, ""); sub(/ started\.$/, ""); start($0); next }
        /^[^ ]+ +Test .* (passed|failed) after / { sub(/^[^ ]+ +Test /, ""); sub(/ (passed|failed) after .*$/, ""); sub(/ with [0-9]+ test cases?$/, ""); finish($0); next }
        END {
            for (name in left) running[name] += left[name]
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
        name=${name//"'-["/}
        name=${name//"]'"/}
        what=${name:+"while running $name"}
        echo "::error::$bundle died by signal $signal (SIG$(kill -l "$signal" 2>/dev/null || echo "?")) ${what:-between tests}."
    done < <(_case_states "$log")
    ((!found))
}

# Returns 0 when the test process ended between the offsets, or the log has a result and no case with that name remains active.
finished_between() {
    local log="$1" name="$2" from="$3" to="$4" span
    span=$(head -c "$to" "$log" | tail -c +$((from + 1)))
    if grep -qF -e "' exited with unexpected signal code " -e "Test Suite 'Selected tests' started" \
        -e "Test Suite 'All tests' started" -e " Test run started." <<<"$span"; then
        return 0
    fi
    grep -qF \
        -e "'-[$name]' passed" -e "'-[$name]' failed" -e "'-[$name]' skipped" \
        -e "Test $name passed" -e "Test $name failed" -e "Test $name with " <<<"$span" || return 1
    ! head -c "$to" "$log" | _case_states /dev/stdin | grep -Fx \
        -e $'running\t'"$name" -e $'running\t'"'-[$name]'" >/dev/null
}
