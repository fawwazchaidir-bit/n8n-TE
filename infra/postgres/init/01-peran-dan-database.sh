#!/usr/bin/env bash
# Membuat peran dan database satu instance (paket F0-3).
# Dijalankan image postgres HANYA saat volume data masih kosong (pertama kali).
#
# Peran:
#   n8n          pemilik database "n8n" (dipakai n8n untuk datanya sendiri)
#   integ_owner  pemilik database "integration", dipakai migrasi (F0-5)
#   integ_app    dipakai workflow: baca-tulis data saja, tanpa hak mengubah skema
#
# Password dibaca dari berkas rahasia lewat psql, jadi tidak muncul di daftar proses,
# environment, atau log server.
set -euo pipefail

for berkas in /run/secrets/db_n8n_password /run/secrets/db_integ_owner_password /run/secrets/db_integ_app_password; do
  if [[ ! -s $berkas ]]; then
    echo "GAGAL: berkas rahasia kosong atau tidak ada: $berkas" >&2
    exit 1
  fi
done

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname postgres <<'SQL'
\set pw_n8n `cat /run/secrets/db_n8n_password`
\set pw_owner `cat /run/secrets/db_integ_owner_password`
\set pw_app `cat /run/secrets/db_integ_app_password`

-- Supaya password tidak ikut tercatat bila salah satu perintah di bawah gagal.
SET log_min_error_statement = panic;
SET log_statement = none;

CREATE ROLE n8n LOGIN PASSWORD :'pw_n8n';
CREATE ROLE integ_owner LOGIN PASSWORD :'pw_owner';
CREATE ROLE integ_app LOGIN PASSWORD :'pw_app';

CREATE DATABASE n8n OWNER n8n;
CREATE DATABASE integration OWNER integ_owner;

-- Bawaan Postgres memberi setiap peran hak CONNECT dan TEMPORARY. Dicabut, lalu
-- diberikan hanya kepada yang membutuhkan.
REVOKE ALL ON DATABASE postgres FROM PUBLIC;
REVOKE ALL ON DATABASE template1 FROM PUBLIC;
REVOKE ALL ON DATABASE n8n FROM PUBLIC;
REVOKE ALL ON DATABASE integration FROM PUBLIC;
GRANT CONNECT ON DATABASE integration TO integ_app;

\connect integration
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO integ_app;
-- Bawaan Postgres mengizinkan setiap peran membuat large object, yang bisa mengisi disk
-- tanpa lewat hak tabel.
REVOKE EXECUTE ON FUNCTION lo_creat(integer), lo_create(oid), lo_from_bytea(oid, bytea) FROM PUBLIC;

-- Berlaku untuk tabel dan sequence yang dibuat migrasi sesudah ini. DELETE diberikan
-- per tabel oleh migrasinya (F0-5).
ALTER DEFAULT PRIVILEGES FOR ROLE integ_owner IN SCHEMA public
  GRANT SELECT, INSERT, UPDATE ON TABLES TO integ_app;
ALTER DEFAULT PRIVILEGES FOR ROLE integ_owner IN SCHEMA public
  GRANT USAGE ON SEQUENCES TO integ_app;
SQL
