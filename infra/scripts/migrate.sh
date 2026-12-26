#!/usr/bin/env bash
# Menjalankan migrasi db/migrations/ ke database "integration" (paket F0-5).
#
#   sudo bash infra/scripts/migrate.sh staging|prod   di server, lewat container postgres
#   bash infra/scripts/migrate.sh                     psql biasa memakai variabel PG* (CI)
#
# Berjalan sebagai integ_owner. Satu berkas satu transaksi, dicatat di schema_migrations,
# dan berkas yang sudah tercatat tidak dijalankan lagi. Perintah transaksi (BEGIN, COMMIT,
# ROLLBACK, END) dan perintah psql (\...) di berkas migrasi membuatnya gagal. Aman diulang.
set -euo pipefail

INFRA=$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")
readonly INFRA
readonly MIGRASI=$INFRA/../db/migrations
export SECRETS_DIR=${SECRETS_DIR:-/etc/integrasi}

# Nilai dari shell tidak boleh menimpa berkas konfigurasi instance.
unset INSTANCE INTEG_ENV N8N_DOMAIN EDITOR_PORT EDITOR_URL N8N_IMAGE RUNNERS_IMAGE POSTGRES_IMAGE \
  N8N_CPUS N8N_MEMORY RUNNER_CPUS RUNNER_MEMORY POSTGRES_CPUS POSTGRES_MEMORY \
  COMPOSE_PROJECT_NAME COMPOSE_FILE COMPOSE_PROFILES COMPOSE_ENV_FILES

gagal() {
  printf 'GAGAL: %s\n' "$*" >&2
  exit 1
}

instance=${1:-}
case $instance in
  "") command -v psql >/dev/null || gagal "psql tidak ada. Di server, sebutkan instance: staging atau prod." ;;
  staging | prod) ;;
  *) gagal "Instance tidak dikenal: $instance (pilih staging atau prod)." ;;
esac

# Di dalam container, sambungan lewat soket lokal tidak memakai password.
sambung() {
  if [[ -n $instance ]]; then
    docker compose --env-file "$INFRA/instance/$instance.conf" -f "$INFRA/docker-compose.yml" \
      exec -T postgres psql -U integ_owner -d integration -X -v ON_ERROR_STOP=1 "$@"
  else
    psql -X -v ON_ERROR_STOP=1 "$@"
  fi
}

shopt -s nullglob
berkas=("$MIGRASI"/*.sql)
((${#berkas[@]} > 0)) || gagal "Tidak ada berkas migrasi di db/migrations/."

# Semua berkas diperiksa dulu, sebelum satu pun dijalankan. Isi berkas dibungkus tanda
# kutip dolar bertag acak (lihat di bawah), jadi tag itu tidak boleh ada di dalamnya.
pembatas="n8nte_$(od -An -tx4 -N4 /dev/urandom | tr -d ' \n')"
readonly pembatas
nomor=""
for jalur in "${berkas[@]}"; do
  nama=$(basename "$jalur" .sql)
  [[ $nama =~ ^([0-9]{4})_[a-z0-9_]+$ ]] || gagal "Nama migrasi harus NNNN_nama.sql: $nama.sql"
  [[ ${BASH_REMATCH[1]} != "$nomor" ]] || gagal "Nomor migrasi ganda: ${BASH_REMATCH[1]}"
  nomor=${BASH_REMATCH[1]}
  [[ -r $jalur ]] || gagal "Tidak bisa membaca $nama.sql."
  ! grep -qF "$pembatas" "$jalur" || gagal "$nama.sql memuat tag pembungkus. Ulangi."
done

# Pemilik tabel menentukan hak integ_app, jadi peran dan database harus tepat.
siapa=$(sambung -Atqc "select current_user || '@' || current_database()") ||
  gagal "Tidak bisa tersambung ke database integration."
[[ $siapa == integ_owner@integration ]] ||
  gagal "Harus berjalan sebagai integ_owner di database integration, bukan $siapa."

# Isi berkas tidak dibaca psql sebagai naskah, tetapi dikirim utuh sebagai teks untuk
# EXECUTE di server. Dengan begitu Postgres sendiri yang menolak COMMIT, ROLLBACK, dan END
# di dalam berkas (termasuk yang tersembunyi di blok DO atau prosedur), dan perintah psql
# seperti \q atau \! menjadi galat sintaks biasa (temuan m-1 audit F0-5). Sesudah tiap
# berkas, versinya dipastikan benar-benar tercatat.
#
# Naskah disusun utuh dulu, baru dikirim: kalau berkas gagal dibaca, tidak ada yang sampai
# ke database. Isi berkas dan pencatatannya ada di dalam \if ... \endif, sehingga aliran
# yang terputus di tengah dibatalkan, bukan di-commit separuh.
for jalur in "${berkas[@]}"; do
  nama=$(basename "$jalur" .sql)
  isi=$(cat "$jalur") || gagal "Tidak bisa membaca $nama.sql."
  # Kunci: hanya satu penjalan pada satu waktu. Tanpa menunggu, supaya kunci yang ditahan
  # sesi lain tidak membuat "naik" menggantung tanpa pesan.
  naskah=$(
    cat <<'SQL'
select pg_try_advisory_xact_lock(hashtext('n8n-te:migrasi')) as terkunci \gset
\if :terkunci
\else
do $$ begin raise exception 'kunci migrasi dipegang sesi lain. Ulangi sesaat lagi; kalau tetap, lihat runbook 02'; end $$;
\endif
select to_regclass('public.schema_migrations') is not null as ada_catatan \gset
\if :ada_catatan
select exists (select 1 from public.schema_migrations where version = :'versi') as sudah \gset
\else
\set sudah false
\endif
\if :sudah
\echo 'sudah ada  ' :versi
\else
SQL
    printf 'do $%s_blok$ begin execute $%s_isi$\n' "$pembatas" "$pembatas"
    printf '%s\n' "$isi"
    printf '$%s_isi$; end $%s_blok$;\n' "$pembatas" "$pembatas"
    cat <<'SQL'
insert into public.schema_migrations (version) values (:'versi');
\echo 'dijalankan ' :versi
\endif
SQL
  ) || gagal "Tidak bisa menyusun naskah untuk $nama."
  printf '%s\n' "$naskah" | sambung -q -v versi="$nama" --single-transaction -f - ||
    gagal "Migrasi $nama gagal (baris ERROR di atas). Satu berkas satu transaksi, jadi berkas itu tidak tersimpan."
  tercatat=$(printf "select count(*) from public.schema_migrations where version = :'versi';\n" |
    sambung -Atq -v versi="$nama" -f -) || gagal "Tidak bisa memeriksa catatan $nama."
  [[ $tercatat == 1 ]] || gagal "$nama.sql selesai tetapi tidak tercatat di schema_migrations."
done

# Versi yang tercatat tanpa berkas berarti kode di server lebih lama daripada databasenya.
daftar=$(printf '%s\n' "${berkas[@]}" | sed -E 's|.*/||; s|\.sql$||' | paste -sd ,)
asing=$(sambung -Atq -v daftar="$daftar" -f - <<'SQL'
select string_agg(version, ', ' order by version) from public.schema_migrations
where version <> all (string_to_array(:'daftar', ','));
SQL
)
[[ -z $asing ]] || printf 'PERHATIAN: tercatat di database tetapi berkasnya tidak ada: %s\n' "$asing"
