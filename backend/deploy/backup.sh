#!/bin/sh
# Run from backend/ on the Linux deployment host. No destructive restore action.
set -eu
umask 077
layout=separate
if [ "${1:-}" = --unified ]; then layout=unified; shift; fi
verify_bin=
if [ "${1:-}" = --verify ]; then
    verify_bin=${2:?Specify an absolute PostgreSQL bin directory after --verify}
    case "$verify_bin" in /*) ;; *) echo 'PostgreSQL bin directory must be absolute.' >&2; exit 1 ;; esac
    shift 2
fi
[ "$#" -eq 1 ] || { echo 'Usage: sh deploy/backup.sh [--unified] [--verify /postgres/bin] /backup-directory' >&2; exit 1; }
destination=$1
case "$destination" in /*) ;; *) echo 'An absolute backup directory is required.' >&2; exit 1 ;; esac
mkdir -p "$destination"
destination=$(cd "$destination" && pwd -P)
checkout=$(cd .. && pwd -P)
case "$destination/" in "$checkout/"*) echo 'Use a directory outside the checkout.' >&2; exit 1 ;; esac
stamp=$(date -u +%Y%m%dT%H%M%SZ)
# Publish a complete pair atomically. A failed dump/archive must never look
# like an accepted backup, or overwrite a previous one in the same second.
stage=$(mktemp -d "$destination/.snackup-$stamp.XXXXXX")
cleanup() { if [ -d "$stage" ]; then rm -rf -- "$stage"; fi; }
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
database_file="$stage/database.dump"
media_file="$stage/media.tar.gz"
if [ "$layout" = unified ]; then
    docker compose -f compose.unified.yaml exec -T db sh -c 'exec pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > "$database_file"
    docker compose -f compose.unified.yaml exec -T app tar -C /data/media -czf - . > "$media_file"
    docker compose -f compose.unified.yaml exec -T db pg_restore --list < "$database_file" > /dev/null
else
    docker compose exec -T db sh -c 'exec pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > "$database_file"
    docker compose run --rm --no-deps -T api tar -C /data/media -czf - . > "$media_file"
    docker compose exec -T db pg_restore --list < "$database_file" > /dev/null
fi
[ -s "$database_file" ]
[ -s "$media_file" ]
tar -tzf "$media_file" > /dev/null
(cd "$stage" && sha256sum database.dump media.tar.gz > SHA256SUMS && sha256sum --check --status SHA256SUMS)
if [ -n "$verify_bin" ]; then
    python3 -I deploy/verify_backup.py --pg-bin "$verify_bin" "$stage"
fi
bundle=${stage##*/}
bundle=${bundle#.}
mv -T -- "$stage" "$destination/$bundle"
trap - EXIT HUP INT TERM
printf '%s\n' "Backup bundle: $destination/$bundle"
if [ -z "$verify_bin" ]; then
    printf '%s\n' 'Archive validation passed; this is not a restoration test.'
fi
printf '%s\n' 'Encrypt the bundle and keep an independent copy off the server.'
