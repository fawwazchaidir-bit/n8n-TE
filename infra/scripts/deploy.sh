#!/usr/bin/env bash
# Menjalankan stack n8n di server (paket F0-3), termasuk kontrol akses (paket F0-4) dan
# Integration DB (paket F0-5), dan pemantauan server (paket F0-7).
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
# Log akses Caddy (nama berkas sama dengan di infra/caddy/Caddyfile) dan jail yang
# membacanya.
readonly LOG_AKSES=/var/log/integrasi/caddy
readonly LOG_HOST=(n8n n8n-staging)
readonly JAIL=integrasi-web
readonly BERKAS_FAIL2BAN=(
  filter.d/integrasi-web.conf:/etc/fail2ban/filter.d/integrasi-web.conf
  jail.d/integrasi-web.local:/etc/fail2ban/jail.d/integrasi-web.local
  fail2ban.service.d/integrasi.conf:/etc/systemd/system/fail2ban.service.d/integrasi.conf
  # F0-7. Berkas action harus ada sebelum jail yang memakainya.
  action.d/integrasi-alert.conf:/etc/fail2ban/action.d/integrasi-alert.conf
  jail.d/zz-integrasi-alert.local:/etc/fail2ban/jail.d/zz-integrasi-alert.local
)

# D-83: batas sambungan serentak per IP, di tabel nftables sendiri. Unit systemd memuatnya
# lagi sesudah reboot.
readonly UNIT_BATAS=integrasi-batas-sambungan
readonly BERKAS_BATAS=(
  nftables/batas-sambungan.nft:/etc/nftables.d/integrasi-batas-sambungan.nft
  systemd/integrasi-batas-sambungan.service:/etc/systemd/system/integrasi-batas-sambungan.service
)

# Pemantauan (F0-7). Cron dan fail2ban memanggil tautan tetap, yang menunjuk ke repo ini.
readonly CRON_MONITOR=/etc/cron.d/integrasi-monitor
readonly STATE_MONITOR=/var/lib/integrasi/monitor
readonly TAUTAN_MONITOR=/usr/local/sbin/integrasi-monitor
readonly TAUTAN_BLOKIR=/usr/local/sbin/integrasi-alert-blokir

# D-29: port tanpa alamat di jaringan edge hanya diikat ke loopback.
readonly IKAT_BAWAAN=com.docker.network.bridge.host_binding_ipv4

# Nilai dari shell tidak boleh menimpa berkas konfigurasi instance.
unset INSTANCE INTEG_ENV N8N_DOMAIN EDITOR_PORT EDITOR_URL N8N_IMAGE RUNNERS_IMAGE POSTGRES_IMAGE \
  N8N_CPUS N8N_MEMORY N8N_CONCURRENCY RUNNER_CPUS RUNNER_MEMORY POSTGRES_CPUS POSTGRES_MEMORY \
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
  naik [staging|prod|edge]      jalankan atau perbarui stack (bawaan: semua), termasuk
                                migrasi database, lalu periksa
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

# Image Caddy dibuat di server dari infra/caddy-build/ (B0-3). Yang pertama beberapa menit
# (mengunduh modul Go lalu mengompilasi), selanjutnya dari cache.
bangun_caddy() {
  info "Membangun image Caddy"
  stack edge build caddy
}

# Caddyfile yang rusak baru ketahuan saat Caddy dimulai ulang, jadi diperiksa dulu.
caddyfile_sah() {
  docker run --rm --pull never --network none -v "$INFRA/caddy:/etc/caddy:ro" \
    "$(stack edge config --images)" \
    caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
}

naikkan_instance() {
  info "Menjalankan $1"
  segarkan "$1"
  stack "$1" up -d --wait --wait-timeout "$BATAS_TUNGGU"
  # Compose tidak memantau isi berkas yang di-mount, jadi runner selalu dibuat ulang
  # supaya perubahan n8n-task-runners.json ikut berlaku.
  stack "$1" up -d --no-deps --force-recreate --wait --wait-timeout "$BATAS_TUNGGU" runners
  siapkan_integration_db "$1"
}

# Migrasi, lalu batas sesi integ_app (D-31) sebagai superuser. Skrip init tidak berjalan
# lagi di database yang sudah ada, jadi keduanya dijalankan di setiap "naik".
siapkan_integration_db() {
  info "Migrasi database integration $1"
  bash "$INFRA/scripts/migrate.sh" "$1"
  sql_admin_berkas "$1" "$INFRA/postgres/batas-role.sql"
}

# Berkas log akses harus ada sebelum Caddy dan fail2ban jalan, dan milik root: Caddy
# (tanpa CAP_DAC_OVERRIDE) gagal start kalau berkasnya milik pengguna lain.
siapkan_log_akses() {
  local nama
  install -d -m 750 -o root -g root "$LOG_AKSES"
  for nama in "${LOG_HOST[@]}"; do
    [[ -e $LOG_AKSES/$nama.log ]] || (umask 077 && : >"$LOG_AKSES/$nama.log")
    chown root:root "$LOG_AKSES/$nama.log"
    chmod 600 "$LOG_AKSES/$nama.log"
  done
}

# Benar kalau ada berkas jail yang lebih baru daripada start terakhir fail2ban, misalnya
# karena pemasangan terputus sebelum restart. Pola yang sama dipakai harden.sh.
jail_belum_dimuat() {
  local butir mulai
  mulai=$(systemctl show --timestamp=unix -p ActiveEnterTimestamp --value fail2ban)
  for butir in "${BERKAS_FAIL2BAN[@]}"; do
    (($(stat -c %Y "${butir#*:}") <= ${mulai#@})) || return 0
  done
  return 1
}

# Benar kalau jail jalan. Server yang menolak konfigurasi mati dalam waktu kurang dari satu
# detik sesudah start, jadi ditunggu dulu sebelum ditanya.
jail_jalan() {
  local percobaan
  for ((percobaan = 1; percobaan <= 30; percobaan++)); do
    sleep 1
    if jail_aktif "$JAIL"; then
      return 0
    fi
  done
  return 1
}

# Berkas diuji dulu di salinan /etc/fail2ban: konfigurasi yang salah membuat seluruh
# fail2ban gagal start, termasuk jail SSH.
pasang_jail() {
  local butir dari tujuan salinan cadangan berubah=0
  salinan=$(mktemp -d)
  cp -a /etc/fail2ban/. "$salinan"
  for butir in "${BERKAS_FAIL2BAN[@]}"; do
    dari=$INFRA/fail2ban/${butir%%:*} tujuan=${butir#*:}
    if [[ $tujuan == /etc/fail2ban/* ]]; then
      install -m 0644 "$dari" "$salinan/${butir%%:*}"
    fi
    cmp -s "$dari" "$tujuan" || berubah=1
  done
  if ! fail2ban-client -c "$salinan" -t >/dev/null; then
    rm -rf "$salinan"
    gagal "Konfigurasi jail $JAIL tidak sah (pesan di atas). fail2ban tidak diubah."
  fi
  rm -rf "$salinan"
  if ((berubah == 0)) && jail_aktif "$JAIL" && ! jail_belum_dimuat; then
    return 0
  fi

  info "Memasang jail fail2ban $JAIL"
  # "-t" meloloskan kesalahan yang mematikan seluruh fail2ban, jail SSH ikut (misalnya
  # regex filter yang rusak). Karena itu berkas lama disimpan untuk dikembalikan.
  cadangan=$(mktemp -d)
  for butir in "${BERKAS_FAIL2BAN[@]}"; do
    tujuan=${butir#*:}
    [[ ! -e $tujuan ]] || install -D -p -m 0644 "$tujuan" "$cadangan/${butir%%:*}"
    install -D -m 0644 "$INFRA/fail2ban/${butir%%:*}" "$tujuan"
  done
  systemctl daemon-reload
  # Daftar blokir yang masih berlaku tersimpan dan dipasang lagi sesudah restart.
  if systemctl restart fail2ban && jail_jalan; then
    rm -rf "$cadangan"
    return 0
  fi
  for butir in "${BERKAS_FAIL2BAN[@]}"; do
    tujuan=${butir#*:}
    if [[ -e $cadangan/${butir%%:*} ]]; then
      cp -p "$cadangan/${butir%%:*}" "$tujuan"
    else
      rm -f "$tujuan"
    fi
  done
  rm -rf "$cadangan"
  systemctl daemon-reload
  systemctl restart fail2ban || true
  gagal "Jail $JAIL tidak jalan, berkas fail2ban dikembalikan. Lihat: sudo tail -n 50 /var/log/fail2ban.log"
}

# Benar kalau berkas yang terpasang sama dengan di repo, unit sudah dimuat sesudah berkas itu
# dipasang (pemasangan bisa terputus sebelum restart), dan aturannya ada di kernel.
batas_sambungan_terpasang() {
  local butir aturan mulai
  mulai=$(systemctl show --timestamp=unix -p ActiveEnterTimestamp --value "$UNIT_BATAS")
  [[ -n $mulai ]] || return 1
  for butir in "${BERKAS_BATAS[@]}"; do
    cmp -s "$INFRA/${butir%%:*}" "${butir#*:}" || return 1
    (($(stat -c %Y "${butir#*:}") <= ${mulai#@})) || return 1
  done
  aturan=$(nft list table ip integrasi_batas 2>/dev/null) || return 1
  [[ $aturan == *"hook prerouting"* &&
    $aturan == *"tcp dport { 80, 443 } ct state new"*"ct count over 200 }"*reject* ]]
}

pasang_batas_sambungan() {
  local butir
  if batas_sambungan_terpasang && systemctl is-enabled --quiet "$UNIT_BATAS"; then
    return 0
  fi
  info "Memasang batas sambungan serentak per IP"
  nft -c -f "$INFRA/nftables/batas-sambungan.nft" ||
    gagal "infra/nftables/batas-sambungan.nft ditolak nft (pesan di atas)."
  for butir in "${BERKAS_BATAS[@]}"; do
    install -D -m 0644 "$INFRA/${butir%%:*}" "${butir#*:}"
  done
  systemctl daemon-reload
  if ! { systemctl enable --quiet "$UNIT_BATAS" && systemctl restart "$UNIT_BATAS" &&
    batas_sambungan_terpasang; }; then
    gagal "Batas sambungan tidak terpasang. Lihat: sudo journalctl -u $UNIT_BATAS -n 20"
  fi
}

pasang_monitor() {
  info "Memasang pemantauan server (cron tiap 5 menit)"
  install -d -m 700 "$(dirname "$STATE_MONITOR")" "$STATE_MONITOR"
  ln -sfn "$INFRA/scripts/monitor.sh" "$TAUTAN_MONITOR"
  ln -sfn "$INFRA/scripts/alert-blokir.sh" "$TAUTAN_BLOKIR"
  install -m 0644 "$INFRA/cron/integrasi-monitor" "$CRON_MONITOR"
  systemctl enable --now cron >/dev/null 2>&1 || gagal "Layanan cron tidak bisa dijalankan."
}

ikatan_edge_sesuai() {
  [[ $(docker network inspect -f "{{index .Options \"$IKAT_BAWAAN\"}}" "edge_$1" 2>/dev/null) == 127.0.0.1 ]]
}

buat_jaringan_edge() {
  docker network inspect "edge_$1" >/dev/null 2>&1 ||
    docker network create -o "$IKAT_BAWAAN=127.0.0.1" "edge_$1" >/dev/null
}

# Jaringan yang dibuat sebelum F0-7 tetap memakai alamat bawaan lama, juga sesudah
# daemon.json diubah, jadi dibuat ulang sekali. Container yang menempel dihapus dulu (datanya
# di volume, tidak ikut terhapus). Dikerjakan untuk satu instance saja, tepat sebelum instance
# itu dinaikkan, dan Caddy langsung dinyalakan lagi: kalau staging gagal, produksi tidak
# tersentuh dan tetap terjangkau.
buat_ulang_jaringan_edge() {
  local instance=$1
  docker network inspect "edge_$instance" >/dev/null 2>&1 || return 0
  ! ikatan_edge_sesuai "$instance" || return 0
  info "Membuat ulang jaringan edge_$instance (D-29). Caddy dan n8n $instance terputus sebentar."
  stack edge rm -sf caddy
  stack "$instance" rm -sf n8n
  docker network rm "edge_$instance" >/dev/null ||
    info "edge_$instance masih dipakai, dibiarkan. Periksa: docker network inspect edge_$instance"
  buat_jaringan_edge "$instance"
  siapkan_log_akses
  stack edge up -d
}

naikkan_edge() {
  info "Menjalankan edge (Caddy)"
  siapkan_log_akses
  pasang_batas_sambungan
  segarkan edge
  stack edge up -d --wait --wait-timeout "$BATAS_TUNGGU"
  stack edge exec -T caddy caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile
  pasang_jail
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
  if [[ $bagian == semua || $bagian == edge ]]; then
    command -v fail2ban-client >/dev/null ||
      gagal "fail2ban belum terpasang. Jalankan runbook 01 (harden.sh) dulu."
  fi
  command -v cron >/dev/null ||
    gagal "cron belum terpasang. Jalankan harden.sh dulu (runbook 05 langkah 1.2)."
  for instance in "${INSTANCES[@]}" edge; do
    stack "$instance" config --quiet || gagal "Konfigurasi compose $instance tidak sah."
  done
  # /etc/caddy dibaca dari repo: kalau commit ini mengubah Caddyfile, Caddy lama yang masih
  # jalan belum tentu bisa membacanya pada restart berikutnya.
  local mundur="Tidak ada container yang diubah. Kembalikan commit sebelumnya sebelum restart atau reboot apa pun."
  if ! bangun_caddy; then
    # "naik staging" dan "naik prod" tidak mengganti Caddy: pemulihan instance tidak boleh
    # tertahan build yang gagal selama image yang sudah ada bisa memeriksa Caddyfile.
    if [[ $bagian != staging && $bagian != prod ]] ||
      ! docker image inspect "$(stack edge config --images)" >/dev/null 2>&1; then
      gagal "Image Caddy gagal dibangun (pesan di atas). $mundur"
    fi
    info "PERINGATAN: image Caddy gagal dibangun. Melanjutkan dengan image yang sudah ada."
  fi
  caddyfile_sah >/dev/null ||
    gagal "infra/caddy/Caddyfile tidak sah (pesan di atas). $mundur"
  for instance in "${INSTANCES[@]}"; do buat_jaringan_edge "$instance"; done
  pasang_monitor
  case $bagian in
    semua)
      # Membuat ulang jaringan hanya pada "naik" penuh, satu instance demi satu instance.
      for instance in "${INSTANCES[@]}"; do
        buat_ulang_jaringan_edge "$instance"
        naikkan_instance "$instance"
      done
      naikkan_edge
      ;;
    edge) naikkan_edge ;;
    *) naikkan_instance "$bagian" ;;
  esac
  # Satu putaran langsung, supaya masalah yang sudah ada ketahuan tanpa menunggu cron.
  bash "$TAUTAN_MONITOR" || info "monitor.sh melaporkan galat (lihat pemeriksaan di bawah)."
  case $bagian in
    staging | prod) perintah_periksa "$bagian" ;;
    *) perintah_periksa ;;
  esac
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

# D-24: nama maupun nilai kunci induk tidak ada di environment runner dan postgres.
kunci_induk_hanya_di_n8n() {
  local layanan id lingkungan nilai_kunci
  nilai_kunci=$(<"$SECRETS_DIR/$1/master.env")
  nilai_kunci=${nilai_kunci#INTEGRATION_MASTER_KEY=}
  [[ -n $nilai_kunci ]] || return 1
  for layanan in runners postgres; do
    id=$(id_container "$1" "$layanan")
    [[ -n $id ]] || return 1
    lingkungan=$(docker inspect -f '{{json .Config.Env}}' "$id") || return 1
    [[ $lingkungan != *INTEGRATION_MASTER_KEY* && $lingkungan != *"$nilai_kunci"* ]] || return 1
  done
}

sql_admin() {
  stack "$1" exec -T postgres psql -X -U postgres -d integration -v ON_ERROR_STOP=1 -Atqc "$2" 2>&1
}

# sql_admin_berkas <instance> <berkas sql>
sql_admin_berkas() {
  stack "$1" exec -T postgres psql -X -U postgres -d integration -v ON_ERROR_STOP=1 -Atq -f - <"$2" 2>&1
}

# Semua berkas di db/migrations/ tercatat di schema_migrations.
migrasi_lengkap() {
  local daftar
  daftar=$(cd "$INFRA/../db/migrations" && printf '%s\n' *.sql | sed 's/\.sql$//' | paste -sd ,)
  hasilnya 0 sql_admin "$1" "select count(*) from unnest(string_to_array('$daftar', ',')) as berkas
    where berkas not in (select version from schema_migrations)"
}

# Apakah container n8n berjalan dengan variabel persis ini.
lingkungan_n8n_memuat() {
  local id lingkungan
  id=$(id_container "$1" n8n)
  [[ -n $id ]] || return 1
  lingkungan=$(docker inspect -f '{{json .Config.Env}}' "$id") || return 1
  [[ $lingkungan == *"\"$2\""* ]]
}

# D-46: modul mcp-registry mati menurut n8n sendiri. Tanpa login, alamatnya dijawab 404;
# saat modulnya hidup dijawab 401.
mcp_registry_mati() {
  local port
  port=$(nilai "$1" EDITOR_PORT)
  [[ $(curl -s --noproxy '*' -m 15 -o /dev/null -w '%{http_code}' \
    "http://127.0.0.1:$port/rest/mcp-registry/servers") == 404 ]]
}

# D-26, diperiksa dari jawaban n8n sendiri lewat port editor di server, tanpa login.
# Yang terlihat tanpa login hanya community packages dan API publik; tiga lainnya
# diperiksa dari environment container.
fitur_n8n_dimatikan() {
  local id lingkungan butir pengaturan port
  id=$(id_container "$1" n8n)
  [[ -n $id ]] || return 1
  lingkungan=$(docker inspect -f '{{json .Config.Env}}' "$id") || return 1
  for butir in COMMUNITY_PACKAGES_ENABLED=false PUBLIC_API_DISABLED=true \
    PUBLIC_API_SWAGGERUI_DISABLED=true VERSION_NOTIFICATIONS_ENABLED=false \
    VERSION_NOTIFICATIONS_WHATS_NEW_ENABLED=false TEMPLATES_ENABLED=false; do
    [[ $lingkungan == *"\"N8N_$butir\""* ]] || return 1
  done
  port=$(nilai "$1" EDITOR_PORT)
  pengaturan=$(curl -s --noproxy '*' -m 15 "http://127.0.0.1:$port/rest/settings") || return 1
  [[ $pengaturan == *'"communityNodesEnabled":false'* ]] || return 1
  [[ $(curl -s --noproxy '*' -m 15 -o /dev/null -w '%{http_code}' \
    "http://127.0.0.1:$port/.well-known/oauth-protected-resource/api/v1") == 404 ]]
}

# Bedanya (nama tabel dan huruf hak) ditampilkan bila tidak sesuai.
hak_tabel_sesuai() {
  local hasil
  hasil=$(sql_admin_berkas "$1" "$INFRA/postgres/hak-integ-app.sql") || true
  [[ $hasil == sesuai ]] && return 0
  printf '       %s\n' "$hasil"
  return 1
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

sha_caddy() { stack edge exec -T caddy sha256sum /usr/bin/caddy 2>/dev/null | cut -d' ' -f1; }

# Biner Caddy yang berjalan sama dengan yang dikunci di Dockerfile (B0-3).
caddy_terkunci() {
  local mau
  mau=$(grep -oE "[0-9a-f]{64}  /caddy" "$INFRA/caddy-build/Dockerfile" | cut -d' ' -f1)
  [[ -n $mau && $(sha_caddy) == "$mau" ]]
}

# Batas laju dan batas koneksi ada di konfigurasi yang sedang dipakai Caddy, bukan hanya
# di berkas, dan angkanya sama. Dibaca dari API admin di dalam container.
caddy_berbatas() {
  local konfig zona batas
  konfig=$(stack edge exec -T caddy wget -qO- http://127.0.0.1:2019/config/ 2>/dev/null) || return 1
  batas='{"key":"{http.request.remote.host}","max_events":10,"window":10000000000}'
  for zona in webhook_prod webhook_staging; do
    [[ $konfig == *"\"$zona\":$batas"* ]] || return 1
  done
  [[ $konfig == *'"read_header_timeout":5000000000'* && $konfig == *'"read_timeout":10000000000'* &&
    $konfig == *'"write_timeout":60000000000'* && $konfig == *'"idle_timeout":60000000000'* ]]
}

# Jawaban 429 berarti kena batas laju (B0-3), misalnya periksa dijalankan tepat sesudah skrip
# uji. Jendelanya 10 detik, jadi tunggu sekali lalu ulangi.
ulangi_bila_429() {
  local kode
  kode=$("$@")
  if [[ $kode == 429 ]]; then
    sleep 11
    kode=$("$@")
  fi
  printf '%s' "$kode"
}

kode_http() { ulangi_bila_429 kode_http_sekali "$1"; }
kode_http_sekali() {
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

# Jawaban untuk badan permintaan text/plain sebesar <byte>.
# kode_badan <url> <byte> [tanpa-panjang|terkompresi] [jenis konten]
kode_badan() { ulangi_bila_429 kode_badan_sekali "$@"; }
kode_badan_sekali() {
  local -a kirim=(--data-binary @-)
  [[ ${3:-} != tanpa-panjang ]] || kirim=(-T -)
  [[ ${3:-} != terkompresi ]] || kirim=(-H 'Content-Encoding: gzip' --data-binary @-)
  head -c "$2" /dev/zero | tr '\0' a |
    curl -sS --noproxy '*' -m 15 -o /dev/null -w '%{http_code}' -X POST \
      -H "Content-Type: ${4:-text/plain}" "${kirim[@]}" "$1" 2>/dev/null || true
}

badan_harus() {
  local harapan=$1
  shift
  [[ $(kode_badan "$@") == "$harapan" ]]
}

# Header keamanan lengkap dan persis (tanpa includeSubDomains atau preload), tanpa
# Server dan Via.
header_aman() {
  local kepala baris
  kepala=$(curl -sS --noproxy '*' -m 15 -o /dev/null -D - "$1" 2>/dev/null |
    tr -d '\r' | tr '[:upper:]' '[:lower:]') || return 1
  for baris in 'strict-transport-security: max-age=31536000' 'x-content-type-options: nosniff' \
    'x-frame-options: deny' 'referrer-policy: no-referrer'; do
    grep -qxF "$baris" <<<"$kepala" || return 1
  done
  ! grep -qE '^(server|via):' <<<"$kepala"
}

# Nama host lain diputus tanpa jawaban. Permintaan pembanding memastikan 000 bukan
# karena Caddy mati.
host_asing_ditolak() {
  local -a umum=(-sS --noproxy '*' -m 15 -o /dev/null -w '%{http_code}' --resolve "$1:443:127.0.0.1")
  [[ $(curl "${umum[@]}" "https://$1/healthz" 2>/dev/null || true) == 200 ]] &&
    [[ $(curl "${umum[@]}" -H 'Host: asing.invalid' "https://$1/healthz" 2>/dev/null || true) == 000 ]] &&
    [[ $(curl "${umum[@]}" -H 'Host: asing.invalid' http://127.0.0.1/healthz 2>/dev/null || true) == 000 ]]
}

alih_https() {
  [[ $(curl -sS --noproxy '*' -m 15 -o /dev/null -w '%{http_code} %{redirect_url}' \
    "http://$1/webhook/uji" 2>/dev/null || true) == "308 https://$1/webhook/uji" ]]
}

log_akses_aman() {
  local nama
  for nama in "${LOG_HOST[@]}"; do
    [[ $(stat -c '%U %a' "$LOG_AKSES/$nama.log" 2>/dev/null) == "root 600" ]] || return 1
  done
}

# Mengirim satu permintaan bertanda acak (dijawab 403, tidak sampai ke n8n), lalu
# memeriksa baris lognya: tercatat, tanpa nilai header rahasia maupun query, tanpa
# X-Forwarded-For palsu, dan dikenali filter fail2ban kalau jawabannya 401. Baris log
# tidak dicetak.
jejak_log_aman() {
  local domain=$1 berkas=$LOG_AKSES/$2.log tanda rahasia baris percobaan hasil
  tanda=uji-log-$(openssl rand -hex 8)
  rahasia=rahasia-$(openssl rand -hex 8)
  curl -sS --noproxy '*' -m 15 -o /dev/null \
    -H "Authorization: Bearer $rahasia" -H "Cookie: sesi=$rahasia" \
    -H "X-FMS-Key: $rahasia" -H "X-FMS-Signature: $rahasia" \
    -H 'X-Forwarded-For: 203.0.113.9' "https://$domain/$tanda?token=$rahasia" 2>/dev/null || return 1
  for ((percobaan = 1; percobaan <= 10; percobaan++)); do
    baris=$(grep -F "/$tanda" "$berkas" | tail -n 1 || true)
    [[ -z $baris ]] || break
    sleep 1
  done
  [[ -n $baris && $baris != *"$rahasia"* && $baris != *203.0.113.9* ]] || return 1
  [[ $baris == *'"status":403'* ]] || return 1
  hasil=$(fail2ban-regex "${baris/'"status":403'/'"status":401'}" \
    /etc/fail2ban/filter.d/integrasi-web.conf 2>/dev/null) || return 1
  [[ $hasil == *'1 matched'* ]] || return 1
  # Jawaban 429 (kena batas laju, B0-3) tidak ikut dihitung sebagai 401.
  hasil=$(fail2ban-regex "${baris/'"status":403'/'"status":429'}" \
    /etc/fail2ban/filter.d/integrasi-web.conf 2>/dev/null) || return 1
  [[ $hasil == *'0 matched'* ]]
}

# Keluaran "status" memuat IP yang diblokir, jadi tidak diteruskan.
jail_aktif() { fail2ban-client status "$1" >/dev/null 2>&1; }

jail_sesuai() {
  [[ $(fail2ban-client get "$JAIL" maxretry 2>/dev/null) == 20 &&
    $(fail2ban-client get "$JAIL" findtime 2>/dev/null) == 600 &&
    $(fail2ban-client get "$JAIL" bantime 2>/dev/null) == 3600 ]]
}

jail_memantau() {
  local daftar nama
  daftar=$(fail2ban-client get "$JAIL" logpath 2>/dev/null) || return 1
  for nama in "${LOG_HOST[@]}"; do
    grep -qE "[[:space:]]$LOG_AKSES/$nama\.log$" <<<"$daftar" || return 1
  done
}

# Memblokir sebentar 192.0.2.1 (alamat khusus dokumentasi, bukan milik siapa pun) untuk
# membuktikan aturan drop 80 dan 443 benar-benar terpasang di prerouting.
uji_blokir() {
  local aturan="" percobaan
  fail2ban-client set "$JAIL" banip 192.0.2.1 >/dev/null 2>&1 || return 1
  for ((percobaan = 1; percobaan <= 10; percobaan++)); do
    aturan=$(nft list table inet "f2b-$JAIL" 2>/dev/null || true)
    [[ $aturan != *192.0.2.1* ]] || break
    sleep 1
  done
  fail2ban-client set "$JAIL" unbanip 192.0.2.1 >/dev/null 2>&1 || return 1
  [[ $aturan == *192.0.2.1* && $aturan == *"hook prerouting"* &&
    $aturan == *"tcp dport { 80, 443 }"*" drop"* ]]
}

# Cron benar-benar menjalankan monitor: putaran terakhir belum lewat 15 menit.
monitor_baru() {
  local terakhir=0 berkas=$STATE_MONITOR/terakhir
  # Saat disk penuh, catatan monitor ada di memori.
  [[ ! -f /run/integrasi-monitor/terakhir ]] || berkas=/run/integrasi-monitor/terakhir
  [[ -f $berkas ]] || return 1
  read -r terakhir <"$berkas"
  (($(date +%s) - terakhir <= 900))
}

diam() { "$@" >/dev/null 2>&1; }

# Blokir uji di bagian 7 benar-benar sampai ke alert-blokir.sh lewat fail2ban dan systemd-run.
alert_blokir_sampai() {
  local percobaan
  for ((percobaan = 1; percobaan <= 10; percobaan++)); do
    [[ -f $STATE_MONITOR/blokir.uji ]] &&
      (($(stat -c %Y "$STATE_MONITOR/blokir.uji") >= $1)) && return 0
    sleep 1
  done
  return 1
}

# Jail memakai action alert di samping nftables (D-37).
jail_beralert() {
  local daftar
  daftar=$(fail2ban-client get "$1" actions 2>/dev/null) || return 1
  grep -qw integrasi-alert <<<"$daftar" && grep -qw nftables <<<"$daftar"
}

# perintah_periksa [instance]
# Argumennya membatasi bagian 8 (pemeriksaan yang bergantung pada versi yang dipasang) ke
# instance yang baru dinaikkan. Tanpa argumen, keduanya diperiksa.
# Drift itu sendiri bukan kegagalan periksa (misalnya main belum diimpor); yang gagal hanya
# kalau tidak bisa diperiksa (kode 2).
drift_bisa_diperiksa() {
  local kode=0
  bash "$INFRA/scripts/cek-drift.sh" --cetak >/dev/null 2>&1 || kode=$?
  ((kode <= 1))
}

perintah_periksa() {
  local instance layanan port domain versi url mulai
  local -a kurang dinilai=("${INSTANCES[@]}")
  [[ -z ${1:-} ]] || dinilai=("$1")
  jumlah_gagal=0
  mulai=$(date +%s)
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
  cek "edge caddy memakai biner yang dikunci (infra/caddy-build)" caddy_terkunci
  cek "edge caddy: batas laju dan batas koneksi terpasang" caddy_berbatas
  printf 'sha256 biner Caddy: %s\n' "$(sha_caddy || true)"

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
    cek "https://$domain/healthz/readiness = 200" http_harus 200 "https://$domain/healthz/readiness"
    cek "https://$domain/ = 403" http_harus 403 "https://$domain/"
    cek "https://$domain/rest/login = 403" http_harus 403 "https://$domain/rest/login"
    cek "https://$domain/webhook-test/uji-deploy = 403" http_harus 403 "https://$domain/webhook-test/uji-deploy"
    cek "https://$domain/webhook/uji%00 = 403" http_harus 403 "https://$domain/webhook/uji%00"
    # n8n menjawab "/webhook/" tanpa nama dengan halaman editor.
    cek "https://$domain/webhook/ = 403" http_harus 403 "https://$domain/webhook/"
    # Webhook yang belum ada dijawab 404 oleh n8n: bukti /webhook/* diteruskan.
    cek "https://$domain/webhook/uji-deploy sampai ke n8n (404)" http_harus 404 "https://$domain/webhook/uji-deploy"
    url="https://$domain/webhook/uji-deploy"
    cek "$domain: badan 262144 byte diteruskan (404)" badan_harus 404 "$url" 262144
    cek "$domain: badan 262145 byte ditolak (413)" badan_harus 413 "$url" 262145
    cek "$domain: tanpa Content-Length, JSON ditolak (411)" \
      badan_harus 411 "$url" 100 tanpa-panjang application/json
    cek "$domain: tanpa Content-Length, octet-stream ditolak (411)" \
      badan_harus 411 "$url" 100 tanpa-panjang application/octet-stream
    cek "$domain: tanpa Content-Length, multipart ditolak (411)" \
      badan_harus 411 "$url" 100 tanpa-panjang 'multipart/form-data; boundary=x'
    cek "$domain: badan terkompresi ditolak (415)" badan_harus 415 "$url" 100 terkompresi
    cek "$domain: header keamanan pada 200" header_aman "https://$domain/healthz"
    cek "$domain: header keamanan pada 403" header_aman "https://$domain/"
    cek "$domain: nama host lain diputus tanpa jawaban" host_asing_ditolak "$domain"
    cek "http://$domain dialihkan ke https" alih_https "$domain"
    { timeout 15 openssl s_client -connect "$domain:443" -servername "$domain" </dev/null 2>/dev/null |
      openssl x509 -noout -issuer -enddate 2>/dev/null; } || true
  done

  judul "7. Log akses dan fail2ban"
  cek "berkas log akses ada, milik root, mode 600" log_akses_aman
  for instance in "${INSTANCES[@]}"; do
    domain=$(nilai "$instance" N8N_DOMAIN)
    cek "$domain: tercatat tanpa header rahasia, query, atau X-Forwarded-For palsu" \
      jejak_log_aman "$domain" "${domain%%.*}"
  done
  cek "layanan fail2ban aktif" systemctl is-active --quiet fail2ban
  cek "jail sshd tetap aktif" jail_aktif sshd
  cek "jail $JAIL: 20 kali dalam 600 detik, blokir 3600 detik" jail_sesuai
  cek "jail $JAIL memantau kedua berkas log" jail_memantau
  cek "uji blokir: drop 80 dan 443 di prerouting terpasang, lalu dibuka lagi" uji_blokir
  cek "batas 200 sambungan serentak per IP di port 80 dan 443 terpasang (D-83)" batas_sambungan_terpasang
  cek "batas sambungan dimuat lagi sesudah reboot" systemctl is-enabled --quiet "$UNIT_BATAS"
  # Hanya jumlah. Daftar IP yang diblokir tidak dicetak.
  fail2ban-client status "$JAIL" 2>/dev/null |
    awk -F'\t' '/Total failed|Currently banned/ {sub(/^.*- /, "", $1); print "       " $1, $2}' || true

  judul "8. Paket F0-5: Integration DB, kunci induk, dan fitur n8n"
  if ((${#dinilai[@]} < ${#INSTANCES[@]})); then
    printf '       hanya %s yang dinilai; jalankan "periksa" untuk menilai keduanya\n' "${dinilai[*]}"
  fi
  for instance in "${dinilai[@]}"; do
    cek "$instance: kunci induk hanya ada di container n8n (D-24)" \
      kunci_induk_hanya_di_n8n "$instance"
    cek "$instance: community packages, API publik, notifikasi, dan template mati (D-26)" \
      fitur_n8n_dimatikan "$instance"
    cek "$instance: semua migrasi tercatat di schema_migrations" migrasi_lengkap "$instance"
    cek "$instance: hak tabel dan fungsi integ_app persis sesuai daftar" hak_tabel_sesuai "$instance"
    cek "$instance: integ_app tidak bisa DELETE di failed_events" \
      ditolak "permission denied for table failed_events" \
      sql_app "$instance" integration "delete from failed_events where false"
    cek "$instance: integ_app tidak bisa DROP TABLE failed_events" \
      ditolak "must be owner of table failed_events" \
      sql_app "$instance" integration "begin; drop table failed_events; rollback"
    cek "$instance: integ_app tidak bisa mengubah tabel config" \
      ditolak "must be owner of table config" \
      sql_app "$instance" integration "begin; alter table config add column uji int; rollback"
    cek "$instance: batas sesi integ_app 60 detik, 60 detik, 1 GB (D-31)" \
      hasilnya "1min 1min 1GB" sql_app "$instance" integration \
      "select current_setting('statement_timeout') || ' ' || current_setting('idle_in_transaction_session_timeout') || ' ' || current_setting('temp_file_limit')"
  done

  judul "9. Paket F0-6: workflow dasar dan autentikasi"
  for instance in "${dinilai[@]}"; do
    cek "$instance: modul mcp-registry dimatikan (D-46)" mcp_registry_mati "$instance"
    cek "$instance: INTEG_ENV sama dengan berkas instance" \
      lingkungan_n8n_memuat "$instance" "INTEG_ENV=$(nilai "$instance" INTEG_ENV)"
    cek "$instance: batas eksekusi serentak sama dengan berkas instance" \
      lingkungan_n8n_memuat "$instance" "N8N_CONCURRENCY_PRODUCTION_LIMIT=$(nilai "$instance" N8N_CONCURRENCY)"
    cek "$instance: tidak ada baris mode untuk workflow sistem (D-44)" \
      hasilnya 0 sql_app "$instance" integration \
      "select count(*) from config where key ~ '^mode\.00-(error-handler|retry-failed|dispatcher|housekeeping|daily-summary)$'"
    cek "$instance: integ_app tidak bisa DELETE di event_inbox (D-43)" \
      ditolak "permission denied for table event_inbox" \
      sql_app "$instance" integration "delete from event_inbox where false"
  done

  judul "10. Paket F0-7: pemantauan"
  cek "jadwal cron monitor.sh terpasang" cmp -s "$INFRA/cron/integrasi-monitor" "$CRON_MONITOR"
  cek "layanan cron aktif" systemctl is-active --quiet cron
  for instance in "${INSTANCES[@]}"; do
    if ikatan_edge_sesuai "$instance" || [[ -z ${1:-} ]]; then
      cek "jaringan edge_$instance: port tanpa alamat diikat ke 127.0.0.1 (D-29; dibuat ulang oleh naik tanpa argumen)" \
        ikatan_edge_sesuai "$instance"
    else
      printf 'CATATAN jaringan edge_%s masih memakai bawaan lama; "deploy.sh naik" tanpa argumen membuatnya ulang\n' "$instance"
    fi
  done
  cek "tautan monitor menunjuk ke repo ini" \
    hasilnya "$INFRA/scripts/monitor.sh" readlink -f "$TAUTAN_MONITOR"
  cek "tautan alert blokir menunjuk ke repo ini" \
    hasilnya "$INFRA/scripts/alert-blokir.sh" readlink -f "$TAUTAN_BLOKIR"
  cek "token dan chat ID Telegram di server sah, mode 600 (isi: runbook 05 langkah 1.3)" \
    diam bash "$INFRA/scripts/kirim-telegram.sh" periksa
  # "naik staging" atau "naik prod" tidak memasang jail, jadi di server yang belum pernah
  # "naik" penuh sejak F0-7 hanya dicatat.
  if [[ -n ${1:-} && ! -e /etc/fail2ban/jail.d/zz-integrasi-alert.local ]]; then
    printf 'CATATAN alert blokir belum terpasang; dipasang oleh "deploy.sh naik" tanpa argumen\n'
  else
    cek "fail2ban: alert blokir terpasang di jail sshd (D-37)" jail_beralert sshd
    cek "fail2ban: alert blokir terpasang di jail $JAIL (D-37)" jail_beralert "$JAIL"
    if [[ -e $SECRETS_DIR/alert-blokir.mati ]]; then
      printf 'CATATAN alert blokir sedang dimatikan (%s)\n' "$SECRETS_DIR/alert-blokir.mati"
    else
      cek "fail2ban: blokir uji sampai ke pengirim alert" alert_blokir_sampai "$mulai"
    fi
  fi
  cek "monitor.sh berjalan dalam 15 menit terakhir" monitor_baru
  cek "monitor.sh bisa memeriksa tanpa galat (--cetak)" diam bash "$INFRA/scripts/monitor.sh" --cetak

  judul "11. Paket F0-8: backup"
  if [[ -e $SECRETS_DIR/backup.env ]]; then
    cek "jadwal cron backup.sh terpasang" cmp -s "$INFRA/cron/integrasi-backup" /etc/cron.d/integrasi-backup
    cek "konfigurasi backup sah dan Drive bisa dijangkau" diam bash "$INFRA/scripts/backup.sh" periksa
  else
    printf 'CATATAN backup belum dipasang (runbook 03)\n'
  fi

  judul "12. Paket F0-9: drift workflow"
  if hasilnya 0 sql_sebagai prod n8n db_n8n_password n8n "select count(*) from workflow_entity"; then
    printf 'CATATAN produksi belum punya workflow (runbook 04)\n'
  else
    cek "jadwal cron cek-drift.sh terpasang" cmp -s "$INFRA/cron/integrasi-drift" /etc/cron.d/integrasi-drift
    cek "tautan cek-drift menunjuk ke repo ini" \
      hasilnya "$INFRA/scripts/cek-drift.sh" readlink -f /usr/local/sbin/integrasi-drift
    cek "cek-drift.sh bisa memeriksa tanpa galat (--cetak)" drift_bisa_diperiksa
  fi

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
