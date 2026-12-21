#!/bin/bash
set -u
printf 'REPLAY-%s\n' "$1"
IFS= read -r key
if [[ $key == a ]]; then
    modes=$(stty -g)
    stty -icanon -echo min 1 time 0
    # A Kitty graphics capability query; it does not place an image.
    printf '\033_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\033\\'
    if IFS= read -rs -t 5 -d '\' reply && [[ $reply == $'\e_Gi=31;OK\e' ]] \
        && ! IFS= read -rs -t 1 -N 1 extra; then
        printf 'LIVE-%s\n' "$1"
    else
        printf 'BAD-REPLY %q %q\n' "${reply-}" "${extra-}"
    fi
    stty "$modes"
else
    printf 'BAD-KEY %q\n' "$key"
fi
exec /bin/bash --noprofile --norc -i
