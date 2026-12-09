
[private]
default:
    @just --list
    @exit 1

[private]
[positional-arguments]
run-on-host HOST *ARGS:
    #!/usr/bin/env bash
    set -euo pipefail

    target_host="$1"
    shift

    if [[ "$(hostname)" == "$target_host" ]]; then
        exec "$@"
    else
        echo "Running on host $target_host" >&2
        # preserve argument boundaries
        printf -v command '%q ' "$@"
        exec ssh -T "$target_host" "$command"
    fi


[positional-arguments]
pion *ARGS:
    @just run-on-host pion bash -c \
        'source "$HOME/.bash_env" && cd "$HOME/homelab/machines/home-server" && exec pixi run -- just --justfile /home/luca/homelab/machines/home-server/justfile "$@"' \
        bash "$@"
