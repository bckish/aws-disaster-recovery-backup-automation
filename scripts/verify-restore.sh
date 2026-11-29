#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
project="restore-lab-$(date +%s)-$$"
tmp=$(mktemp -d)
c(){ docker compose -p "$project" "$@"; }
trap 'c down -v >/dev/null 2>&1; rm -f "$tmp/lab.dump" "$tmp/lab.sha"; rmdir "$tmp"' EXIT
c up -d --wait
query(){ c exec -T "$1" psql -U lab -d lab -v ON_ERROR_STOP=1 -Atc "$2"; }
query source "create table records(id int primary key, label text not null); insert into records values (1,'synthetic-alpha'),(2,'synthetic-beta');"
expected=$(query source "select count(*) || ':' || md5(string_agg(id || ':' || label, ',' order by id)) from records;")
c exec -T source pg_dump -U lab -d lab --format=custom > "$tmp/lab.dump"
if command -v sha256sum >/dev/null; then hash=$(sha256sum "$tmp/lab.dump" | awk '{print $1}'); else hash=$(shasum -a 256 "$tmp/lab.dump" | awk '{print $1}'); fi
test -s "$tmp/lab.dump"
printf '%s\n' "$hash" > "$tmp/lab.sha"
start=$(date +%s)
c exec -T restore pg_restore -U lab -d lab --exit-on-error < "$tmp/lab.dump"
actual=$(query restore "select count(*) || ':' || md5(string_agg(id || ':' || label, ',' order by id)) from records;")
test "$actual" = "$expected"
echo "PASS: restored synthetic row count and content digest match; archive sha256=$hash; elapsed seconds=$(($(date +%s)-start))"
