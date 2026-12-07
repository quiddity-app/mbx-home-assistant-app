#!/usr/bin/with-contenv bashio
# shellcheck shell=bash
# Makes the app's own PostgreSQL the first time, unless another is configured.
# Run as root, which owns /data, so that what postgres will use is its own.

set -euo pipefail

readonly PGDATA=/data/postgres

mkdir -p /data/blobs /run/postgresql
chown postgres:postgres /run/postgresql

if bashio::config.has_value 'database_url'; then
  exit 0
fi

# A cluster is made beside and renamed into place, so that one which was cut
# short (a kill after initdb wrote PG_VERSION but before it finished) is never
# mistaken for a complete one.
if [[ ! -f "${PGDATA}/PG_VERSION" ]]; then
  bashio::log.info "Making the database"
  rm -rf "${PGDATA}" "${PGDATA}.new"
  mkdir -p "${PGDATA}.new"
  chown postgres:postgres "${PGDATA}.new"
  chmod 700 "${PGDATA}.new"
  # The socket is the only way in, and only for this container, so it trusts it.
  s6-setuidgid postgres initdb --pgdata "${PGDATA}.new" --username postgres \
    --auth-local=trust --encoding UTF8 > /dev/null
  mv "${PGDATA}.new" "${PGDATA}"
fi

# The role and database are made on every start, when missing, and not only with
# the cluster: a first start that was interrupted, or a creation that failed,
# would otherwise leave a cluster that is never fixed.
# Stopped whatever happens next, so a failed step can't leave this server
# holding the data directory and socket that the supervised one needs.
stop_postgres() {
  s6-setuidgid postgres pg_ctl --pgdata "${PGDATA}" --mode fast stop > /dev/null 2>&1 || true
}
trap stop_postgres EXIT
s6-setuidgid postgres pg_ctl --pgdata "${PGDATA}" --wait \
  --options "-c listen_addresses= -c unix_socket_directories=/run/postgresql" start > /dev/null
psql() { s6-setuidgid postgres psql --host /run/postgresql --username postgres --no-psqlrc --tuples-only --no-align "$@"; }
if [[ "$(psql --dbname postgres --command "SELECT 1 FROM pg_roles WHERE rolname = 'mbx_cache'")" != 1 ]]; then
  psql --dbname postgres --command 'CREATE ROLE mbx_cache LOGIN'
fi
if [[ "$(psql --dbname postgres --command "SELECT 1 FROM pg_database WHERE datname = 'mbx_cache'")" != 1 ]]; then
  psql --dbname postgres --command 'CREATE DATABASE mbx_cache OWNER mbx_cache'
fi
s6-setuidgid postgres pg_ctl --pgdata "${PGDATA}" --wait --mode fast stop > /dev/null
