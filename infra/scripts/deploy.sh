#!/usr/bin/env bash
# Menjalankan stack n8n di server (paket F0-3).
# Cara pakai lengkap: docs/runbook/02-deploy-stack.md
#
# Nilai rahasia tidak pernah dicetak. Keluaran "periksa" aman ditempel di PR (repo
# public): alamat IP disamarkan.
set -euo pipefail

INFRA=$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")
readonly INFRA
SKRIP=$(readlink -f "${BASH_SOURCE[0]}")
readonly SKRIP
export SECRETS_DIR=${SECRETS_DIR:-/etc/integrasi}
# Urutan ini dipakai saat "naik": staging lebih dulu, supaya masalah terlihat sebelum prod.
readonly INSTANCES=(staging prod)
readonly RAHASIA_CONTAINER=(db_admin_password db_n8n_password db_integ_owner_password
  db_integ_app_password n8n_encryption_key runners_auth_token)
readonly BATAS_TUNGGU=600

# Nilai dari shell tidak boleh menimpa berkas konfigurasi instance.
unset INSTANCE N8N_DOMAIN EDITOR_PORT EDITOR_URL N8N_IMAGE RUNNERS_IMAGE POSTGRES_IMAGE \
  N8N_CPUS N8N_MEMORY RUNNER_CPUS RUNNER_MEMORY POSTGRES_CPUS POSTGRES_MEMORY \
  COMPOSE_PROJECT_NAME COMPOSE_FILE COMPOSE_PROFILES COMPOSE_ENV_FILES

info() { printf '==> %s\n' "$*"; }
gagal() {
  printf 'GAGAL: %s\n' "$*" >&2
  exit 1
}

pakai() {
  cat <<EOF
Cara pakai: sudo bash $SKRIP <perintah>

  rahasia                       buat berkas rahasia yang belum ada (tidak pernah menimpa)
  naik [staging|prod|edge]      jalankan atau perbarui stack (bawaan: semua), lalu periksa
  periksa                       periksa saja
EOF
}

# stack <prod|staging|edge> <argumen docker compose>
stack() {
  local bagian=$1
  shift
  if [[ $bagian == edge ]]; then
    docker compose -f "$INFRA/docker-compose.edge.yml" "$@"
  else
    docker compose --env-file "$INFRA/instance/$bagian.conf" -f "$INFRA/docker-compose.yml" "$@"
  fi
}

# nilai <instance> <VARIABEL>
nilai() { sed -n "s/^$2=//p" "$INFRA/instance/$1.conf"; }

# --- Rahasia -----------------------------------------------------------------------

rahasia_kurang() {
  local berkas
  for berkas in "${RAHASIA_CONTAINER[@]}" master.env; do
    [[ -s $SECRETS_DIR/$1/$berkas ]] || printf '%s\n' "$berkas"
  done
}

# Folder hanya bisa dibuka root. Berkasnya sendiri harus bisa dibaca pengguna di dalam
# container (n8n uid 1000, runner uid 65532), yang menerimanya sebagai mount.
atur_izin() {
  local berkas
  chmod 700 "$SECRETS_DIR" "$SECRETS_DIR/$1"
  for berkas in "${RAHASIA_CONTAINER[@]}"; do
    chmod 444 "$SECRETS_DIR/$1/$berkas"
  done
  chmod 400 "$SECRETS_DIR/$1/master.env"
}

rahasia_sama() {
  local berkas
  for berkas in "${RAHASIA_CONTAINER[@]}" master.env; do
    if cmp -s "$SECRETS_DIR/prod/$berkas" "$SECRETS_DIR/staging/$berkas"; then
      printf '%s\n' "$berkas"
    fi
  done
}

# Semua rahasia dibuat sebagai 64 karakter heksa. Bentuk lain berarti salah tempel saat
# memulihkan. Isinya tidak dicetak.
rahasia_rusak() {
  local berkas
  for berkas in "${RAHASIA_CONTAINER[@]}"; do
    [[ $(<"$SECRETS_DIR/$1/$berkas") =~ ^[0-9a-f]{64}$ ]] || printf '%s\n' "$berkas"
  done
  [[ $(<"$SECRETS_DIR/$1/master.env") =~ ^INTEGRATION_MASTER_KEY=[0-9a-f]{64}$ ]] ||
    printf '%s\n' master.env
}

wajib_rahasia_sah() {
  local instance rusak
  for instance in "${INSTANCES[@]}"; do
    rusak=$(rahasia_rusak "$instance" | paste -sd ' ')
    [[ -z $rusak ]] ||
      gagal "Isi rahasia $instance bukan 64 karakter heksa: $rusak. Pulihkan dari password manager (runbook 02)."
  done
}

wajib_rahasia_beda() {
  local sama
  sama=$(rahasia_sama | paste -sd ' ')
  [[ -z $sama ]] || gagal "Rahasia prod dan staging wajib berbeda, tetapi sama: $sama"
}

perintah_rahasia() {
  command -v openssl >/dev/null || gagal "openssl tidak ada."
  install -d -m 700 "$SECRETS_DIR"
  local instance berkas volume acak
  local -a kurang
  for instance in "${INSTANCES[@]}"; do
    install -d -m 700 "$SECRETS_DIR/$instance"
    mapfile -t kurang < <(rahasia_kurang "$instance")
    if ((${#kurang[@]} > 0)); then
      for volume in "${instance}_pg_data" "${instance}_n8n_data"; do
        if docker volume inspect "$volume" >/dev/null 2>&1; then
          gagal "Rahasia $instance tidak lengkap (${kurang[*]}), padahal volume $volume sudah ada. Jangan buat yang baru: pulihkan dari password manager (runbook 02, \"Memulihkan rahasia\")."
        fi
      done
    fi
    for berkas in "${kurang[@]}"; do
      acak=$(openssl rand -hex 32)
      if [[ $berkas == master.env ]]; then
        (umask 077 && printf 'INTEGRATION_MASTER_KEY=%s\n' "$acak" >"$SECRETS_DIR/$instance/$berkas")
      else
        (umask 077 && printf '%s' "$acak" >"$SECRETS_DIR/$instance/$berkas")
      fi
      info "Dibuat: $SECRETS_DIR/$instance/$berkas"
    done
    atur_izin "$instance"
  done
  wajib_rahasia_sah
  wajib_rahasia_beda
  info "Rahasia lengkap. Simpan ke password manager sebelum menjalankan \"naik\"."
}

# --- Menjalankan stack -------------------------------------------------------------

# Container yang sedang crash-loop dimulai ulang dulu: selama jeda restart Docker,
# "up --wait" langsung gagal walau penyebabnya sudah diperbaiki.
segarkan() {
  local id status
  for id in $(stack "$1" ps -aq 2>/dev/null); do
    status=$(docker inspect -f '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{end}}' "$id")
    case $status in
      restarting* | *unhealthy) docker restart "$id" >/dev/null ;;
    esac
  done
}

# Caddyfile yang rusak baru ketahuan saat Caddy dimulai ulang, jadi diperiksa dulu.
caddyfile_sah() {
  docker run --rm --network none -v "$INFRA/caddy:/etc/caddy:ro" "$(stack edge config --images)" \
    caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
}

naikkan_instance() {
  info "Menjalankan $1"
  segarkan "$1"
  stack "$1" up -d --wait --wait-timeout "$BATAS_TUNGGU"
  # Compose tidak memantau isi berkas yang di-mount, jadi runner selalu dibuat ulang
  # supaya perubahan n8n-task-runners.json ikut berlaku.
  stack "$1" up -d --no-deps --force-recreate --wait --wait-timeout "$BATAS_TUNGGU" runners
}

naikkan_edge() {
  info "Menjalankan edge (Caddy)"
  segarkan edge
  stack edge up -d --wait --wait-timeout "$BATAS_TUNGGU"
  stack edge exec -T caddy caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile
}

perintah_naik() {
  local bagian=${1:-semua} instance
  local -a kurang
  case $bagian in
    semua | staging | prod | edge) ;;
    *) gagal "Bagian tidak dikenal: $bagian (pilih staging, prod, atau edge)." ;;
  esac
  for instance in "${INSTANCES[@]}"; do
    mapfile -t kurang < <(rahasia_kurang "$instance")
    ((${#kurang[@]} == 0)) ||
      gagal "Rahasia $instance belum lengkap (${kurang[*]}). Jalankan dulu: sudo bash $SKRIP rahasia"
    atur_izin "$instance"
  done
  wajib_rahasia_sah
  wajib_rahasia_beda
  for instance in "${INSTANCES[@]}" edge; do
    stack "$instance" config --quiet || gagal "Konfigurasi compose $instance tidak sah."
  done
  caddyfile_sah >/dev/null ||
    gagal "infra/caddy/Caddyfile tidak sah (pesan di atas). Tidak ada yang diubah."
  for instance in "${INSTANCES[@]}"; do
    docker network inspect "edge_$instance" >/dev/null 2>&1 ||
      docker network create "edge_$instance" >/dev/null
  done
  case $bagian in
    semua)
      for instance in "${INSTANCES[@]}"; do naikkan_instance "$instance"; done
      naikkan_edge
      ;;
    edge) naikkan_edge ;;
    *) naikkan_instance "$bagian" ;;
  esac
  perintah_periksa
}

# --- Pemeriksaan -------------------------------------------------------------------

jumlah_gagal=0
judul() { printf '\n== %s\n' "$*"; }
ok() { printf 'OK     %s\n' "$*"; }
tidak() {
  printf 'GAGAL  %s\n' "$*"
  jumlah_gagal=$((jumlah_gagal + 1))
}
cek() {
  local keterangan=$1
  shift
  if "$@"; then ok "$keterangan"; else tidak "$keterangan"; fi
}

# Menyamarkan alamat IP selain loopback dan 0.0.0.0.
saring() {
  sed -E \
    -e 's/(127\.[0-9]+\.[0-9]+\.[0-9]+|0\.0\.0\.0)/<\1>/g' \
    -e 's/(^|[^<0-9.])([0-9]{1,3}\.){3}[0-9]{1,3}/\1***/g' \
    -e 's/<([0-9.]+)>/\1/g' \
    -e 's/([0-9A-Fa-f]{1,4}:){4,7}[0-9A-Fa-f]{1,4}/***/g' \
    -e 's/(^|[^0-9A-Za-z_:])([0-9A-Fa-f]{1,4}:){0,6}[0-9A-Fa-f]{1,4}::(([0-9A-Fa-f]{1,4}:){0,6}[0-9A-Fa-f]{1,4})?/\1***/g'
}

id_container() { stack "$1" ps -q "$2" 2>/dev/null || true; }

# Sesudah reboot atau pemutakhiran Docker, container butuh waktu. Ditunggu selama masih
# "starting", paling lama sekitar tiga menit.
tunggu_siap() {
  local percobaan
  for ((percobaan = 1; percobaan <= 36; percobaan++)); do
    docker ps --filter health=starting --format '{{.Label "com.docker.compose.project"}}' |
      grep -xE 'prod|staging|edge' >/dev/null || return 0
    sleep 5
  done
}

sehat() {
  local id
  id=$(id_container "$1" "$2")
  [[ -n $id && $(docker inspect -f '{{.State.Health.Status}}' "$id" 2>/dev/null) == healthy ]]
}

# Alamat yang mendengarkan di port tertentu, dipisah spasi.
pendengar() { ss -Htln | awk -v p=":$1" '$4 ~ p "$" {print $4}' | sort -u | paste -sd ' '; }

hanya_loopback() { [[ $(pendengar "$1") == "127.0.0.1:$1" ]]; }
tidak_mendengarkan() { [[ -z $(pendengar "$1") ]]; }

# Sambungan runner ke broker n8n di port 5679 (di dalam jaringan internal). Runner butuh
# beberapa detik setelah berstatus sehat, jadi ditunggu paling lama sekitar satu menit.
runner_tersambung() {
  local percobaan
  for ((percobaan = 1; percobaan <= 12; percobaan++)); do
    if stack "$1" exec -T n8n netstat -tn 2>/dev/null |
      grep -E ':5679[[:space:]]+[^[:space:]]+[[:space:]]+ESTABLISHED' >/dev/null; then
      return 0
    fi
    sleep 5
  done
  return 1
}

# Password dan kunci di bagian ini diambil dari berkas di server (yang akan dipakai pada
# restart berikutnya) dan dikirim lewat stdin, supaya tidak tampil di daftar proses.
# Koneksi lewat nama "postgres", bukan 127.0.0.1: di loopback image postgres menerima
# password apa pun.

# sql_sebagai <instance> <peran> <berkas rahasia> <database> <perintah>
sql_sebagai() {
  # shellcheck disable=SC2016
  printf '%s\n' "$(<"$SECRETS_DIR/$1/$3")" | stack "$1" exec -T postgres sh -c \
    'IFS= read -r PGPASSWORD && export PGPASSWORD && exec psql -X -h postgres -U "$1" -d "$2" -v ON_ERROR_STOP=1 -Atqc "$3"' \
    sh "$2" "$4" "$5" 2>&1
}

sql_app() { sql_sebagai "$1" integ_app db_integ_app_password "$2" "$3"; }

# Kunci di berkas harus sama dengan kunci yang dipakai data n8n.
kunci_enkripsi_cocok() {
  printf '%s' "$(<"$SECRETS_DIR/$1/n8n_encryption_key")" | stack "$1" exec -T n8n node -e '
const fs = require("fs");
const berkas = fs.readFileSync(0, "utf8").trim();
const data = JSON.parse(fs.readFileSync("/home/node/.n8n/config", "utf8")).encryptionKey;
process.exit(berkas === data ? 0 : 1);' >/dev/null 2>&1
}

# Kunci induk yang sedang dipakai n8n sama dengan isi master.env.
kunci_induk_cocok() {
  local id lingkungan
  id=$(id_container "$1" n8n)
  [[ -n $id ]] || return 1
  lingkungan=$(docker inspect -f '{{json .Config.Env}}' "$id") || return 1
  [[ $lingkungan == *"\"$(<"$SECRETS_DIR/$1/master.env")\""* ]]
}

sql_admin() {
  stack "$1" exec -T postgres psql -X -U postgres -d integration -v ON_ERROR_STOP=1 -Atqc "$2" 2>&1
}

# ditolak <pola pesan> <perintah...>: perintah harus gagal dengan pesan itu.
ditolak() {
  local pola=$1 keluaran
  shift
  if keluaran=$("$@"); then return 1; fi
  [[ $keluaran == *"$pola"* ]]
}

hasilnya() {
  local harapan=$1
  shift
  [[ $("$@") == "$harapan" ]]
}

# Ketiga fungsi pembuat large object harus ditolak. Transaksinya dibatalkan, jadi tidak ada
# sisa walau ternyata berhasil.
large_object_ditolak() {
  local panggilan
  for panggilan in "lo_creat(-1)" "lo_create(0)" "lo_from_bytea(0, '')"; do
    ditolak "permission denied for function" \
      sql_app "$1" integration "begin; select $panggilan; rollback" || return 1
  done
}

# Tidak ada nilai rahasia container (password, kunci enkripsi, token) di environment.
env_bersih() {
  local instance=$1 layanan id lingkungan berkas
  for layanan in postgres n8n runners; do
    id=$(id_container "$instance" "$layanan")
    [[ -n $id ]] || return 1
    lingkungan=$(docker inspect -f '{{json .Config.Env}}' "$id") || return 1
    for berkas in "${RAHASIA_CONTAINER[@]}"; do
      [[ $lingkungan != *"$(<"$SECRETS_DIR/$instance/$berkas")"* ]] || return 1
    done
  done
}

tanpa_aaaa() {
  [[ -z $(getent ahostsv6 "$1" 2>/dev/null | awk '$1 !~ /^::ffff:/' || true) ]]
}

caddyfile_sah_diam() { caddyfile_sah >/dev/null 2>&1; }

kode_http() {
  curl -sS --noproxy '*' -m 15 -o /dev/null -w '%{http_code}' "$1" 2>/dev/null || true
}

http_harus() { [[ $(kode_http "$2") == "$1" ]]; }

# Menunggu sampai alamat bisa dihubungi: sertifikat baru butuh waktu. Paling lama sekitar
# satu menit, dan hanya sekali per domain.
tunggu_https() {
  local percobaan
  for ((percobaan = 1; percobaan <= 12; percobaan++)); do
    [[ $(kode_http "$1") == 000 ]] || return 0
    sleep 5
  done
}

perintah_periksa() {
  local instance layanan port domain versi
  local -a kurang
  jumlah_gagal=0
  versi=$(git -C "$INFRA" rev-parse --short HEAD 2>/dev/null || echo "tidak diketahui")
  if [[ -n $(git -C "$INFRA" status --porcelain 2>/dev/null || true) ]]; then
    versi="$versi (ada perubahan lokal)"
  fi
  printf '\ndeploy.sh periksa | %s | commit %s\n' "$(date -Iseconds)" "$versi"

  for instance in "${INSTANCES[@]}"; do
    mapfile -t kurang < <(rahasia_kurang "$instance")
    ((${#kurang[@]} == 0)) || gagal "Rahasia $instance belum lengkap (${kurang[*]})."
  done
  wajib_rahasia_sah
  tunggu_siap

  judul "1. Container"
  for instance in "${INSTANCES[@]}" edge; do
    stack "$instance" ps --format 'table {{.Name}}\t{{.Status}}\t{{.Image}}' || true
  done
  for instance in "${INSTANCES[@]}"; do
    for layanan in postgres n8n runners; do
      cek "$instance $layanan sehat" sehat "$instance" "$layanan"
    done
  done
  cek "edge caddy sehat" sehat edge caddy
  cek "Caddyfile di repo sah" caddyfile_sah_diam

  judul "2. Port di server (ss -tln)"
  ss -Htlnp | awk '{print $4, $6}' | sort -u | saring
  cek "Postgres (5432) tidak mendengarkan di server" tidak_mendengarkan 5432
  for instance in "${INSTANCES[@]}"; do
    port=$(nilai "$instance" EDITOR_PORT)
    cek "editor $instance hanya di 127.0.0.1:$port" hanya_loopback "$port"
  done
  local terbuka liar="" p
  terbuka=$(ss -Htln | awk '$4 !~ /^(127\.|\[::1\]|\[::ffff:127\.)/ {n = split($4, a, ":"); print a[n]}' |
    sort -nu | paste -sd ' ')
  for p in $terbuka; do
    [[ $p == 22 || $p == 80 || $p == 443 ]] || liar="$liar $p"
  done
  cek "di luar loopback hanya 22, 80, 443${liar:+ (tidak diharapkan:$liar)}" test -z "$liar"

  judul "3. Editor lewat loopback dan task runner"
  for instance in "${INSTANCES[@]}"; do
    port=$(nilai "$instance" EDITOR_PORT)
    cek "$instance: n8n siap di 127.0.0.1:$port" http_harus 200 "http://127.0.0.1:$port/healthz/readiness"
    cek "$instance: runner tersambung ke n8n" runner_tersambung "$instance"
  done

  judul "4. Password dan hak database"
  for instance in "${INSTANCES[@]}"; do
    cek "$instance: password postgres cocok" \
      hasilnya 1 sql_sebagai "$instance" postgres db_admin_password postgres "select 1"
    cek "$instance: password n8n cocok" \
      hasilnya 1 sql_sebagai "$instance" n8n db_n8n_password n8n "select 1"
    cek "$instance: password integ_owner cocok" \
      hasilnya 1 sql_sebagai "$instance" integ_owner db_integ_owner_password integration "select 1"
    cek "$instance: password integ_app cocok" \
      hasilnya 1 sql_app "$instance" integration "select 1"
    cek "$instance: integ_app tidak bisa CREATE TABLE" ditolak "permission denied for schema public" \
      sql_app "$instance" integration "begin; create table uji_hak(x int); rollback"
    cek "$instance: integ_app tidak bisa CREATE TEMP TABLE" ditolak "permission denied to create temporary tables" \
      sql_app "$instance" integration "begin; create temp table uji_hak(x int); rollback"
    cek "$instance: integ_app tidak bisa CREATE SCHEMA" ditolak "permission denied for database" \
      sql_app "$instance" integration "begin; create schema uji_hak; rollback"
    # Tabel uji dibuat dan dibuang dalam satu transaksi yang dibatalkan.
    cek "$instance: integ_app tidak bisa DROP tabel milik integ_owner" ditolak "must be owner of table" \
      sql_admin "$instance" "begin; set local role integ_owner; create table uji_hak(x int); set local role integ_app; drop table uji_hak; rollback"
    cek "$instance: integ_app tidak bisa membuat large object" large_object_ditolak "$instance"
    cek "$instance: integ_app tanpa hak istimewa dan tidak memiliki objek" hasilnya t sql_admin "$instance" \
      "select not (rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls) and not pg_has_role('integ_app', 'integ_owner', 'member') and not exists (select 1 from pg_class where relowner = pg_roles.oid) and not exists (select 1 from pg_largeobject_metadata where lomowner = pg_roles.oid) from pg_roles where rolname = 'integ_app'"
    cek "$instance: integ_app tidak bisa membuka database n8n" ditolak "permission denied for database" \
      sql_app "$instance" n8n "select 1"
    cek "$instance: integ_app hanya bisa membuka database integration" hasilnya integration sql_admin "$instance" \
      "select string_agg(datname, ',' order by datname) from pg_database where datallowconn and has_database_privilege('integ_app', datname, 'connect')"
  done

  judul "5. Rahasia"
  for instance in "${INSTANCES[@]}"; do
    cek "$instance: password, kunci enkripsi, dan token tidak ada di environment container" \
      env_bersih "$instance"
    cek "$instance: kunci enkripsi cocok dengan data n8n" kunci_enkripsi_cocok "$instance"
    cek "$instance: n8n memakai kunci induk dari master.env" kunci_induk_cocok "$instance"
  done
  cek "semua rahasia prod berbeda dari staging" test -z "$(rahasia_sama)"

  judul "6. HTTPS dari alamat publik"
  for instance in "${INSTANCES[@]}"; do
    domain=$(nilai "$instance" N8N_DOMAIN)
    cek "$domain tanpa record AAAA (IPv6)" tanpa_aaaa "$domain"
    tunggu_https "https://$domain/healthz"
    cek "https://$domain/healthz = 200 dengan sertifikat sah" http_harus 200 "https://$domain/healthz"
    cek "https://$domain/ = 403" http_harus 403 "https://$domain/"
    cek "https://$domain/rest/login = 403" http_harus 403 "https://$domain/rest/login"
    # Webhook yang belum ada dijawab 404 oleh n8n: bukti /webhook/* diteruskan.
    cek "https://$domain/webhook/uji-deploy sampai ke n8n (404)" http_harus 404 "https://$domain/webhook/uji-deploy"
    { timeout 15 openssl s_client -connect "$domain:443" -servername "$domain" </dev/null 2>/dev/null |
      openssl x509 -noout -issuer -enddate 2>/dev/null; } || true
  done

  if ((jumlah_gagal > 0)); then
    printf '\nHASIL: %d pemeriksaan GAGAL\n' "$jumlah_gagal"
    return 1
  fi
  printf '\nHASIL: semua pemeriksaan lolos\n'
}

# --- Utama -------------------------------------------------------------------------

case ${1:-} in
  rahasia | naik | periksa) ;;
  *)
    pakai
    exit 2
    ;;
esac
((EUID == 0)) || gagal "Jalankan dengan sudo."
docker compose version >/dev/null 2>&1 || gagal "Docker Compose tidak ada. Jalankan runbook 01 dulu."
# Tanpa daemon, pemeriksaan "volume sudah ada" akan salah mengira server masih kosong.
docker info >/dev/null 2>&1 || gagal "Docker tidak jalan. Coba: sudo systemctl start docker"
perintah=$1
shift
"perintah_$perintah" "$@"
