umask 022

unset HISTFILE
HISTCONTROL=ignoreboth
[ -z "${BASH_VERSION}" ] || shopt -s cmdhist
HISTSIZE=256
HISTFILESIZE=0
