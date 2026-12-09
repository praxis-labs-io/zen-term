# Sets TERM=xterm-256color for ssh when this terminal's TERM is xterm-ghostty.
# A function the user already defined stays in place. A fish alias is a function.
function _zenterm_install_ssh
    set -l kind (type -t ssh 2>/dev/null; or echo none)
    if test "$kind" = function
        return
    end
    function ssh --wraps=ssh --description "Use xterm-256color when TERM is xterm-ghostty"
        if test "$TERM" = xterm-ghostty
            TERM=xterm-256color command ssh $argv
        else
            command ssh $argv
        end
    end
end
_zenterm_install_ssh
functions -e _zenterm_install_ssh
