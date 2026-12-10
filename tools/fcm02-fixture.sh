#!/usr/bin/env bash
set -euo pipefail
umask 077

# Dedicated disposable cluster. Never accepts a database or port argument.
fixture="$HOME/.cache/etf-fcm02-fixture"
port=55451
action=${1:-}

if [[ "$action" == init ]]; then
    bin=${FCM02_PG_BIN:-$(pg_config --bindir)}
    test -x "$bin/pg_ctl" && test -x "$bin/initdb"
    mkdir -p "$HOME/.cache"
    mkdir -m 700 "$fixture"
    printf '%s\n' "$bin" > "$fixture/bin"
    openssl rand -hex 32 > "$fixture/owner"
    openssl rand -hex 32 > "$fixture/runtime"
    "$bin/initdb" -D "$fixture/data" -U fcm02_owner --pwfile="$fixture/owner" \
        -A scram-sha-256 --no-locale -E UTF8 >/dev/null
    "$bin/pg_ctl" start -D "$fixture/data" -l "$fixture/postgres.log" \
        -o "-h 127.0.0.1 -p $port -k $fixture -c shared_buffers=32MB" -w
else
    bin=$(cat "$fixture/bin")
    case "$action" in
        start)
            "$bin/pg_ctl" start -D "$fixture/data" -l "$fixture/postgres.log" \
                -o "-h 127.0.0.1 -p $port -k $fixture -c shared_buffers=32MB" -w
            ;;
        stop)
            "$bin/pg_ctl" stop -D "$fixture/data" -m fast -w
            ;;
        *)
            printf 'Usage: bash tools/fcm02-fixture.sh {init|start|stop}\n' >&2
            exit 2
            ;;
    esac
fi
