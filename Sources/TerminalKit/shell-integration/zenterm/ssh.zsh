# Sets TERM=xterm-256color for ssh when this terminal's TERM is xterm-ghostty.
# A function or alias the user already defined stays in place.
function _zenterm_install_ssh() {
    builtin emulate -L zsh
    local line kind
    line=$(builtin whence -w ssh 2>/dev/null || true)
    kind=${line#ssh: }
    if [[ $kind == function || $kind == alias ]]; then
        return
    fi
    function ssh() {
        if [[ ${TERM-} == xterm-ghostty ]]; then
            TERM=xterm-256color builtin command ssh "$@"
        else
            builtin command ssh "$@"
        fi
    }
}
_zenterm_install_ssh
builtin unfunction _zenterm_install_ssh
