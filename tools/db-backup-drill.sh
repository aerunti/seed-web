#!/usr/bin/env bash
# Backup/restore drill for SeedWeb databases (Phase 0 of the gap plan).
#
# Proves recoverability, not just that a dump command runs:
#   PostgreSQL (Podman): create known rows, pg_dump, restore into a recovery
#     database, verify exact content, then confirm a tampered restore fails.
#   MySQL/MariaDB (Podman): mysqldump inside the container, restore into a
#     recovery database, verify exact content.
#   SQLite (host, embedded): online .backup of a live database, verify exact
#     content, then confirm a tampered copy fails.
#
# Usage: bash tools/db-backup-drill.sh [postgres|mysql|sqlite|all]
set -euo pipefail

ONLY="${1:-all}"
WORK="$(mktemp -d /tmp/opencode/seedweb-backup.XXXXXX)"
PG="seedweb-backup-pg"
MY="seedweb-backup-mysql"
PG_IMAGE="${SEEDWEB_TEST_PG_IMAGE:-docker.io/library/postgres:16-alpine}"
MY_IMAGE="${SEEDWEB_TEST_MYSQL_IMAGE:-docker.io/library/mysql:8.0}"

cleanup() {
  command -v podman >/dev/null 2>&1 &&
    podman rm -f "$PG" "$MY" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() { echo "backup-drill: FAIL - $*" >&2; exit 1; }

port_free() {
  if ss -ltn 2>/dev/null | grep -q ":$1 "; then
    fail "loopback port $1 is in use; stop the owning service first"
  fi
}

wait_pg() {
  local i
  for i in $(seq 1 90); do
    podman exec "$PG" psql -U seed -d seed -tAc "select 1" >/dev/null 2>&1 &&
      return 0
    sleep 1
  done
  fail "PostgreSQL container did not become ready"
}

wait_mysql() {
  local i
  for i in $(seq 1 120); do
    podman exec "$MY" mysqladmin ping -h127.0.0.1 -useed -pseed \
      >/dev/null 2>&1 && return 0
    sleep 1
  done
  fail "MySQL container did not become ready"
}

drill_postgres() {
  command -v podman >/dev/null 2>&1 || fail "podman not on PATH"
  port_free 5432
  podman rm -f "$PG" >/dev/null 2>&1 || true
  podman run -d --name "$PG" -e POSTGRES_USER=seed \
    -e POSTGRES_PASSWORD=seed -e POSTGRES_DB=seed \
    -p 127.0.0.1:5432:5432 "$PG_IMAGE" >/dev/null
  wait_pg
  # Dump and restore run inside the container so client and server versions
  # match (a newer host pg_restore emits settings an older server rejects).
  podman exec "$PG" psql -U seed -d seed -q -c \
    "create table backup_check (id int primary key, note text)" \
    -c "insert into backup_check values (1,'one'),(2,'two'),(3,'three')"
  podman exec "$PG" pg_dump -U seed -d seed -Fc -f /tmp/seed.dump
  podman exec "$PG" psql -U seed -d postgres -q -c \
    "create database seed_recovery"
  podman exec "$PG" pg_restore -U seed -d seed_recovery --no-owner \
    /tmp/seed.dump
  local count content
  count=$(podman exec "$PG" psql -U seed -d seed_recovery -tAc \
    "select count(*) from backup_check")
  content=$(podman exec "$PG" psql -U seed -d seed_recovery -tAc \
    "select string_agg(id || note, ',' order by id) from backup_check")
  [ "$count" = "3" ] || fail "PostgreSQL restore lost rows (count=$count)"
  [ "$content" = "1one,2two,3three" ] ||
    fail "PostgreSQL restore content mismatch ($content)"
  # Negative control: a tampered recovery database must not pass the check.
  podman exec "$PG" psql -U seed -d seed_recovery -q -c \
    "delete from backup_check where id = 2"
  count=$(podman exec "$PG" psql -U seed -d seed_recovery -tAc \
    "select count(*) from backup_check")
  [ "$count" != "3" ] || fail "tampered restore still reports 3 rows"
  echo "backup-drill: postgres ok (dump/restore verified, tamper detected)"
}

drill_mysql() {
  port_free 3306
  podman rm -f "$MY" >/dev/null 2>&1 || true
  podman run -d --name "$MY" -e MYSQL_ROOT_PASSWORD=rootseed \
    -e MYSQL_DATABASE=seed -e MYSQL_USER=seed -e MYSQL_PASSWORD=seed \
    -p 127.0.0.1:3306:3306 "$MY_IMAGE" >/dev/null
  wait_mysql
  podman exec "$MY" mysql -useed -pseed seed -e \
    "create table backup_check (id int primary key, note varchar(16)); \
     insert into backup_check values (1,'one'),(2,'two'),(3,'three');" \
    >/dev/null 2>&1
  podman exec "$MY" sh -c \
    'mysqldump -useed -pseed seed backup_check > /tmp/seed.dump' \
    >/dev/null 2>&1
  # The application user owns only its database; root creates the recovery
  # database and grants the application user access to it.
  podman exec "$MY" sh -c \
    "mysql -uroot -prootseed -e \"create database seed_recovery; grant all on seed_recovery.* to 'seed'@'%'\"" \
    >/dev/null 2>&1
  podman exec "$MY" sh -c \
    'mysql -useed -pseed seed_recovery < /tmp/seed.dump' >/dev/null 2>&1
  local count content
  count=$(podman exec "$MY" sh -c \
    'mysql -useed -pseed -N -e "select count(*) from seed_recovery.backup_check"' \
    2>/dev/null)
  content=$(podman exec "$MY" sh -c \
    'mysql -useed -pseed -N -e "select group_concat(concat(id,note) order by id) from seed_recovery.backup_check"' \
    2>/dev/null)
  [ "$count" = "3" ] || fail "MySQL restore lost rows (count=$count)"
  [ "$content" = "1one,2two,3three" ] ||
    fail "MySQL restore content mismatch ($content)"
  echo "backup-drill: mysql ok (dump/restore verified)"
}

drill_sqlite() {
  command -v sqlite3 >/dev/null 2>&1 || fail "sqlite3 CLI not on PATH"
  sqlite3 "$WORK/app.db" \
    "create table backup_check (id integer primary key, note text); \
     insert into backup_check values (1,'one'),(2,'two'),(3,'three');"
  # Online backup API through the CLI: safe while the database is open.
  sqlite3 "$WORK/app.db" ".backup '$WORK/app-backup.db'"
  local count content
  count=$(sqlite3 "$WORK/app-backup.db" "select count(*) from backup_check")
  content=$(sqlite3 "$WORK/app-backup.db" \
    "select group_concat(id || note, ',') from (select id, note from backup_check order by id)")
  [ "$count" = "3" ] || fail "SQLite backup lost rows (count=$count)"
  [ "$content" = "1one,2two,3three" ] ||
    fail "SQLite backup content mismatch ($content)"
  sqlite3 "$WORK/app-backup.db" "delete from backup_check where id = 2"
  count=$(sqlite3 "$WORK/app-backup.db" "select count(*) from backup_check")
  [ "$count" != "3" ] || fail "tampered SQLite backup still reports 3 rows"
  echo "backup-drill: sqlite ok (online backup verified, tamper detected)"
}

case "$ONLY" in
  postgres) drill_postgres ;;
  mysql) drill_mysql ;;
  sqlite) drill_sqlite ;;
  all) drill_sqlite; drill_postgres; drill_mysql ;;
  *) echo "usage: $0 [postgres|mysql|sqlite|all]" >&2; exit 2 ;;
esac
echo "backup-drill: ok ($ONLY)"
