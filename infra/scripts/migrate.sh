#!/usr/bin/env bash
# Menjalankan migrasi db/migrations/ ke database "integration" (paket F0-5).
#
#   sudo bash infra/scripts/migrate.sh staging|prod   di server, lewat container postgres
#   bash infra/scripts/migrate.sh                     psql biasa memakai variabel PG* (CI)
#
# Berjalan sebagai integ_owner. Satu berkas satu transaksi, dicatat di schema_migrations,
# dan berkas yang sudah tercatat tidak dijalankan lagi. Karena itu berkas migrasi tidak
# boleh memuat BEGIN, COMMIT, atau ROLLBACK. Aman diulang.
set -euo pipefail

INFRA=$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")
readonly INFRA
readonly MIGRASI=$INFRA/../db/migrations
export SECRETS_DIR=${SECRETS_DIR:-/etc/integrasi}

# Nilai dari shell tidak boleh menimpa berkas konfigurasi instance.
unset INSTANCE N8N_DOMAIN EDITOR_PORT EDITOR_URL N8N_IMAGE RUNNERS_IMAGE POSTGRES_IMAGE \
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

# Perintah yang membuka atau mengakhiri transaksi, di awal berkas atau sesudah titik koma.
readonly PERINTAH_TRANSAKSI='(^|;)[[:space:]]*(commit|rollback|abort|start[[:space:]]+transaction|end([[:space:]]+(work|transaction))?[[:space:]]*;|begin([[:space:]]+(work|transaction|isolation|read)[^;]*)?[[:space:]]*;)'

# Isi berkas tanpa komentar, string, dan badan $$...$$, dijadikan satu baris. Dengan begitu
# "begin" dan "end" milik blok plpgsql atau CASE tidak dikira perintah transaksi.
# \047 adalah tanda petik tunggal.
hanya_perintah() {
  awk '
    {
      sisa = $0
      while (sisa != "") {
        if (tutup != "") {
          i = index(sisa, tutup)
          if (!i) break
          sisa = substr(sisa, i + length(tutup))
          tutup = ""
        } else if (match(sisa, /--|\/\*|\047|\$([A-Za-z_][A-Za-z_0-9]*)?\$/)) {
          tanda = substr(sisa, RSTART, RLENGTH)
          hasil = hasil substr(sisa, 1, RSTART - 1) " "
          sisa = substr(sisa, RSTART + RLENGTH)
          if (tanda == "--") break
          tutup = tanda == "/*" ? "*/" : tanda
        } else {
          hasil = hasil sisa
          break
        }
      }
      hasil = hasil " "
    }
    END { print hasil }
  ' "$1"
}

# Semua berkas diperiksa dulu, sebelum satu pun dijalankan.
nomor=""
for jalur in "${berkas[@]}"; do
  nama=$(basename "$jalur" .sql)
  [[ $nama =~ ^([0-9]{4})_[a-z0-9_]+$ ]] || gagal "Nama migrasi harus NNNN_nama.sql: $nama.sql"
  [[ ${BASH_REMATCH[1]} != "$nomor" ]] || gagal "Nomor migrasi ganda: ${BASH_REMATCH[1]}"
  nomor=${BASH_REMATCH[1]}
  bersih=$(hanya_perintah "$jalur") || gagal "Tidak bisa membaca $nama.sql."
  ! grep -iqE "$PERINTAH_TRANSAKSI" <<<"$bersih" ||
    gagal "$nama.sql memuat perintah transaksi. Pelari sudah membungkus tiap berkas."
done

# Pemilik tabel menentukan hak integ_app, jadi peran dan database harus tepat.
siapa=$(sambung -Atqc "select current_user || '@' || current_database()") ||
  gagal "Tidak bisa tersambung ke database integration."
[[ $siapa == integ_owner@integration ]] ||
  gagal "Harus berjalan sebagai integ_owner di database integration, bukan $siapa."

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
select pg_current_xact_id() as transaksi \gset
SQL
    printf '%s\n' "$isi"
    cat <<'SQL'
;
-- Nomor transaksi berubah berarti berkasnya mengakhiri transaksinya sendiri.
select pg_current_xact_id() = :'transaksi'::xid8 as utuh \gset
\if :utuh
insert into public.schema_migrations (version) values (:'versi');
\echo 'dijalankan ' :versi
\else
do $$ begin raise exception 'berkas migrasi mengakhiri transaksinya sendiri'; end $$;
\endif
\endif
SQL
  ) || gagal "Tidak bisa menyusun naskah untuk $nama."
  printf '%s\n' "$naskah" | sambung -q -v versi="$nama" --single-transaction -f - ||
    gagal "Migrasi $nama gagal (baris ERROR di atas). Satu berkas satu transaksi, jadi berkas itu tidak tersimpan, kecuali ada peringatan \"there is no transaction in progress\"."
done

# Versi yang tercatat tanpa berkas berarti kode di server lebih lama daripada databasenya.
daftar=$(printf '%s\n' "${berkas[@]}" | sed -E 's|.*/||; s|\.sql$||' | paste -sd ,)
asing=$(sambung -Atq -v daftar="$daftar" -f - <<'SQL'
select string_agg(version, ', ' order by version) from public.schema_migrations
where version <> all (string_to_array(:'daftar', ','));
SQL
)
[[ -z $asing ]] || printf 'PERHATIAN: tercatat di database tetapi berkasnya tidak ada: %s\n' "$asing"
