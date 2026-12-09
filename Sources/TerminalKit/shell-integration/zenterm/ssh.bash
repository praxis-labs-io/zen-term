# Sets TERM=xterm-256color for ssh when this terminal's TERM is xterm-ghostty.
# A function or alias the user already defined stays in place.
__zenterm_ssh_kind=$(builtin type -t ssh 2>/dev/null || true)
if [[ $__zenterm_ssh_kind != function && $__zenterm_ssh_kind != alias ]]; then
    # eval: an alias named ssh would expand `ssh()` while this file is parsed.
    builtin eval 'ssh() {
        if [[ ${TERM-} == xterm-ghostty ]]; then
            TERM=xterm-256color builtin command ssh "$@"
        else
            builtin command ssh "$@"
        fi
    }'
fi
unset __zenterm_ssh_kind
