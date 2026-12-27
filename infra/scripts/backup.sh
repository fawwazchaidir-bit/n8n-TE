#!/usr/bin/env bash
# Backup terenkripsi kedua instance ke Google Drive (paket F0-8).
# Cara pakai lengkap: docs/runbook/03-backup-restore.md
#
#   sudo bash backup.sh pasang    simpan kunci PUBLIK age, tujuan rclone, URL heartbeat, jadwal
#   sudo bash backup.sh periksa   periksa konfigurasi dan sambungan ke Drive
#   sudo bash backup.sh           backup sekarang (dipanggil cron pukul 02.00 WIB)
#
# Server hanya memegang kunci PUBLIK, jadi server yang dibobol pun tidak bisa membuka
# backup-nya sendiri. Berkas ditulis terenkripsi ke disk lebih dulu dan baru diunggah sesudah
# semua langkah pembuatnya berhasil: akun rclone (Contributor, D-17) tidak bisa menghapus
# unggahan yang rusak.
set -uo pipefail
umask 077
export LC_ALL=C.UTF-8 TZ=Asia/Jakarta
# Menulis ke proses yang sudah mati menjadi galat biasa, bukan mematikan skrip.
trap '' PIPE

SKRIP=$(readlink -f "${BASH_SOURCE[0]}")
readonly SKRIP
INFRA=$(dirname "$(dirname "$SKRIP")")
readonly INFRA
readonly SECRETS=${INTEGRASI_SECRETS:-/etc/integrasi}
readonly KONFIG=$SECRETS/backup.env
readonly RCLONE_KONFIG=$SECRETS/rclone.conf
readonly LOKAL=${INTEGRASI_BACKUP:-/var/backups/integrasi}
readonly KUNCI=${INTEGRASI_LOCK_BACKUP:-/run/lock/integrasi-backup.lock}
readonly CRON=/etc/cron.d/integrasi-backup
readonly TAUTAN=/usr/local/sbin/integrasi-backup
readonly SIMPAN_HARI=7 # retensi di server (F0-8)
readonly BATAS_UNGGAH=3600
readonly INSTANCES=(staging prod)
# Tabel yang barisnya dicatat di manifest, untuk dibandingkan sesudah pemulihan.
readonly TABEL_N8N=(workflow_entity credentials_entity execution_entity user)
readonly TABEL_INTEGRATION=(config api_clients event_inbox processed_events failed_events alert_log)
export SECRETS_DIR=$SECRETS

# Nilai dari shell tidak boleh menimpa berkas konfigurasi instance.
unset INSTANCE INTEG_ENV N8N_DOMAIN EDITOR_PORT EDITOR_URL N8N_IMAGE RUNNERS_IMAGE POSTGRES_IMAGE \
  N8N_CPUS N8N_MEMORY N8N_CONCURRENCY RUNNER_CPUS RUNNER_MEMORY POSTGRES_CPUS POSTGRES_MEMORY \
  COMPOSE_PROJECT_NAME COMPOSE_FILE COMPOSE_PROFILES COMPOSE_ENV_FILES

AGE_PUBLIK=""
TUJUAN=""
HEARTBEAT=""
LANGKAH=""
BARIS=""

info() { printf '==> %s\n' "$*"; }
gagal() {
  printf 'GAGAL: %s\n' "$*" >&2
  exit 1
}

nilai() { sed -n "s/^$2=//p" "$INFRA/instance/$1.conf"; }

stack() {
  local instance=$1
  shift
  docker compose --env-file "$INFRA/instance/$instance.conf" -f "$INFRA/docker-compose.yml" "$@"
}

# --- Konfigurasi ---------------------------------------------------------------------

publik_sah() { [[ $1 =~ ^age1[qpzry9x8gf2tvdw0s3jn54khce6mua7l]{58}$ ]]; }
tujuan_sah() { [[ $1 =~ ^[A-Za-z0-9_][A-Za-z0-9_\ -]*:[A-Za-z0-9_./\ -]*$ ]]; }
url_sah() { [[ $1 =~ ^https://[A-Za-z0-9._~:/?#@!\$\&\(\)*+,\;=%-]+$ ]]; }

# Berkas dibaca, tidak di-"source": isinya tidak pernah dijalankan sebagai perintah.
ambil() { sed -n "s/^$1=//p" "$KONFIG" | tail -n 1 | tr -d '\r"'"'"; }

muat_konfigurasi() {
  local izin
  [[ -f $KONFIG ]] || {
    printf 'GAGAL: %s belum ada. Jalankan: sudo bash %s pasang\n' "$KONFIG" "$SKRIP" >&2
    return 1
  }
  izin=$(stat -c '%u %a' "$KONFIG")
  [[ $izin == "$EUID 600" || $izin == "$EUID 400" ]] || {
    printf 'GAGAL: %s harus milik root dengan mode 600 (sekarang: %s).\n' "$KONFIG" "$izin" >&2
    return 1
  }
  if grep -q 'AGE-SECRET-KEY' "$KONFIG"; then
    printf 'GAGAL: %s memuat kunci PRIVAT. Hapus, lalu buat pasangan kunci baru.\n' "$KONFIG" >&2
    return 1
  fi
  AGE_PUBLIK=$(ambil BACKUP_AGE_PUBLIK)
  TUJUAN=$(ambil BACKUP_TUJUAN)
  HEARTBEAT=$(ambil BACKUP_HEARTBEAT_URL)
  publik_sah "$AGE_PUBLIK" || {
    printf 'GAGAL: BACKUP_AGE_PUBLIK bukan kunci publik age (age1...).\n' >&2
    return 1
  }
  tujuan_sah "$TUJUAN" || {
    printf 'GAGAL: BACKUP_TUJUAN harus berbentuk remote:folder.\n' >&2
    return 1
  }
  url_sah "$HEARTBEAT" || {
    printf 'GAGAL: BACKUP_HEARTBEAT_URL kosong atau bukan https (D-18).\n' >&2
    return 1
  }
  [[ -s $RCLONE_KONFIG ]] || {
    printf 'GAGAL: %s belum ada (runbook 03).\n' "$RCLONE_KONFIG" >&2
    return 1
  }
}

rc() { timeout "$BATAS_UNGGAH" rclone --config "$RCLONE_KONFIG" "$@"; }

gabung() {
  case $1 in
    *: | */) printf '%s%s' "$1" "$2" ;;
    *) printf '%s/%s' "$1" "$2" ;;
  esac
}

# --- Membuat berkas backup -----------------------------------------------------------

# Membaca stdin, menulis hasil terenkripsi ke $1 dan SHA-256 isi aslinya ke $2.
enkripsi() {
  local hasil=$1 sha=$2 pipa="$1.pipa" pid rc=0
  mkfifo "$pipa" || return 1
  sha256sum <"$pipa" | cut -d' ' -f1 >"$sha" &
  pid=$!
  tee "$pipa" | age -r "$AGE_PUBLIK" >"$hasil" || rc=1
  wait "$pid" || rc=1
  rm -f "$pipa"
  return "$rc"
}

# dump_db <container> <database> <hasil> <sha> <tabel...>
# Satu sesi psql memegang snapshot: pg_dump dan hitungan baris melihat data yang sama
# persis, jadi angka di manifest bisa dicocokkan dengan hasil pemulihan.
dump_db() {
  local pg=$1 db=$2 hasil=$3 sha=$4 snapshot="" tabel baris ke dari sesi status=0
  shift 4
  coproc SESI { exec docker exec -i "$pg" psql -U postgres -d "$db" -qAtX -v ON_ERROR_STOP=1; }
  sesi=$SESI_PID
  exec {ke}>&"${SESI[1]}" {dari}<&"${SESI[0]}"
  printf '%s\n' 'begin isolation level repeatable read read only;' 'select pg_export_snapshot();' >&"$ke"
  IFS= read -r -t 60 snapshot <&"$dari" || status=1
  [[ $snapshot =~ ^[0-9A-Fa-f-]+$ ]] || status=1
  if ((status == 0)); then
    docker exec "$pg" pg_dump -U postgres -d "$db" -Fc --snapshot="$snapshot" |
      enkripsi "$hasil" "$sha" || status=1
  fi
  if ((status == 0)); then
    for tabel; do
      printf 'select count(*) from public."%s";\n' "$tabel" >&"$ke"
      if IFS= read -r -t 120 baris <&"$dari" && [[ $baris =~ ^[0-9]+$ ]]; then
        printf 'baris %s.%s %s\n' "$db" "$tabel" "$baris" >>"$BARIS"
      else
        status=1
        break
      fi
    done
    printf 'commit;\n' >&"$ke"
  fi
  printf '%s\n' '\q' 1>&"$ke"
  exec {ke}>&- {dari}<&-
  wait "$sesi" || status=1
  return "$status"
}

# Volume data n8n, tanpa kunci enkripsinya (D-60): kunci itu hanya boleh ada di server aktif
# dan di password manager. Yang dikecualikan: "config" dan salinannya di akar volume, serta
# berkas apa pun yang memuat kunci itu. Arsip yang jadi diperiksa lagi (daftar namanya dan
# isinya); kalau ternyata masih memuat, backup gagal dan arsipnya tidak diunggah.
# tar keluar 1 bila ada berkas yang berubah saat dibaca (n8n tetap berjalan); itu bukan
# kegagalan.
arsip_volume() {
  local instance=$1 hasil=$2 sha=$3 kerja=$4 titik kunci pid temu=0 nama
  local -a kode saring=()
  titik=$(docker volume inspect -f '{{.Mountpoint}}' "${instance}_n8n_data") || return 1
  [[ -d $titik ]] || return 1
  # Kunci dibaca ke variabel dan diteruskan lewat berkas semu, tidak pernah jadi argumen.
  kunci=$(cat "$SECRETS/$instance/n8n_encryption_key") && [[ -n $kunci ]] || return 1
  # Berkas sementara n8n bisa hilang di tengah pencarian; yang menentukan pemeriksaan di bawah.
  (cd "$titik" && grep -rlsZF -D skip -f <(printf '%s\n' "$kunci") .) >"$kerja/buang"
  while IFS= read -r -d '' nama; do
    # Lewat argumen satu per satu: --exclude-from membuang spasi di ujung nama.
    saring+=(--exclude="$nama")
    [[ $nama == ./config ]] ||
      printf 'PERHATIAN: %s di volume %s memuat kunci enkripsi n8n; tidak diarsipkan. Hapus.\n' \
        "$nama" "$instance" >&2
  done <"$kerja/buang"

  mkfifo "$kerja/alir" || return 1
  # Pemeriksaan isi. grep -c (bukan -q) membaca sampai habis, supaya tr tidak gagal menulis.
  # Status yang dipakai adalah status grep, kecuali tr gagal (keluar 2): arsip yang belum
  # selesai dibaca tidak boleh tampak bersih.
  {
    tr '\0' '\n' <"$kerja/alir" | grep -cF -f <(printf '%s\n' "$kunci") >/dev/null
    kode=("${PIPESTATUS[@]}")
    ((kode[0] == 0)) || exit 2
    exit "${kode[1]}"
  } &
  pid=$!
  tar -C "$titik" --anchored --wildcards --no-wildcards-match-slash --exclude='./config*' \
    --no-wildcards "${saring[@]}" \
    --quoting-style=literal --index-file="$kerja/isi" -cvf - . |
    tee "$kerja/alir" | gzip | enkripsi "$hasil" "$sha"
  kode=("${PIPESTATUS[@]}")
  wait "$pid" || temu=$?
  rm -f "$kerja/alir"
  ((kode[0] <= 1 && kode[1] == 0 && kode[2] == 0 && kode[3] == 0)) || return 1
  # grep keluar 1 = kunci tidak ada di dalam arsip.
  if ((temu != 1)) || [[ ! -s $kerja/isi ]] || grep -q '^\./config' "$kerja/isi"; then
    printf 'GAGAL: arsip volume %s memuat config atau kunci enkripsi n8n (D-60).\n' "$instance" >&2
    return 1
  fi
}

# backup_instance <instance> <cap> <folder kerja>: semua berkas satu instance di folder kerja.
backup_instance() {
  local instance=$1 cap=$2 kerja=$3 env pg nama berkas
  env=$(nilai "$instance" INTEG_ENV)
  BARIS=$kerja/baris
  : >"$BARIS"

  LANGKAH="mencari container database"
  pg=$(stack "$instance" ps -q postgres) && [[ -n $pg ]] || return 1
  LANGKAH="dump database n8n"
  dump_db "$pg" n8n "$kerja/${env}_${cap}_n8n.dump.age" "$kerja/n8n.dump.sha" "${TABEL_N8N[@]}" || return 1
  LANGKAH="dump database integration"
  dump_db "$pg" integration "$kerja/${env}_${cap}_integration.dump.age" "$kerja/integration.dump.sha" \
    "${TABEL_INTEGRATION[@]}" || return 1
  LANGKAH="arsip volume n8n"
  arsip_volume "$instance" "$kerja/${env}_${cap}_volume.tar.gz.age" "$kerja/volume.tar.gz.sha" \
    "$kerja" || return 1

  LANGKAH="menulis manifest"
  {
    printf 'versi 1\nenv %s\ncap %s\n' "$env" "$cap"
    printf 'n8n_image %s\n' "$(nilai "$instance" N8N_IMAGE)"
    printf 'postgres_image %s\n' "$(nilai "$instance" POSTGRES_IMAGE)"
    # berkas <jenis> <ukuran> <sha256 terenkripsi> <sha256 isi asli>
    for nama in n8n.dump integration.dump volume.tar.gz; do
      berkas=$kerja/${env}_${cap}_$nama.age
      printf 'berkas %s %s %s %s\n' "$nama" "$(stat -c %s "$berkas")" \
        "$(sha256sum <"$berkas" | cut -d' ' -f1)" "$(cat "$kerja/$nama.sha")"
    done
    cat "$BARIS"
  } >"$kerja/${env}_${cap}_manifest.txt" || return 1
}

# Berkas penanda: set ini sudah dicocokkan di Drive, jadi salinan lokalnya boleh dibuang.
tanda() { printf '%s/.%s_%s.terunggah' "$1" "$2" "$3"; }

# Semua cap waktu yang berkasnya ada di folder lokal, lama ke baru.
daftar_cap() {
  local dir=$1 env=$2 berkas cap
  for berkas in "$dir/${env}_"????-??-??T??????_*; do
    [[ -e $berkas ]] || continue
    cap=${berkas##*/"${env}"_}
    printf '%s\n' "${cap:0:17}"
  done | sort -u
}

unggah() {
  local dir=$1 env=$2 cap=$3 tujuan
  tujuan=$(gabung "$TUJUAN" "$env/${cap:0:4}/${cap:5:2}")
  # Nama unik bercap waktu dan --ignore-existing: unggahan lama tidak pernah ditimpa.
  rc copy --ignore-existing --include "/${env}_${cap}_*" "$dir" "$tujuan" || return
  rc check --one-way --include "/${env}_${cap}_*" "$dir" "$tujuan" || return
  : >"$(tanda "$dir" "$env" "$cap")"
}

# Set dari malam yang gagal diunggah disusulkan.
susulkan() {
  local dir=$1 env=$2 cap kode status=0
  for cap in $(daftar_cap "$dir" "$env"); do
    [[ ! -e $(tanda "$dir" "$env" "$cap") ]] || continue
    unggah "$dir" "$env" "$cap"
    kode=$?
    ((kode == 0)) || status=1
    # 124: batas waktu habis. Set berikutnya akan macet juga, jangan menahan dump malam ini.
    ((kode != 124)) || break
  done
  return "$status"
}

# Catatan untuk ringkasan harian (00-daily-summary), di database integration instance itu.
catat() {
  local instance=$1 env=$2 cap=$3 ukuran=$4 pg
  pg=$(stack "$instance" ps -q postgres) && [[ -n $pg ]] || return 1
  printf "insert into backup_log (ukuran_byte, berkas) values (%d, :'berkas');\n" "$ukuran" |
    docker exec -i "$pg" psql -U postgres -d integration -qX -v ON_ERROR_STOP=1 -v berkas="${env}_${cap}"
}

# Menyimpan berkas dari SIMPAN_HARI tanggal backup terbaru. Dihitung per tanggal backup,
# bukan umur, supaya backup terakhir tidak ikut terbuang kalau backup berhari-hari gagal.
# Set yang belum sampai ke Drive tidak pernah dibuang: itu satu-satunya salinannya.
rapikan_lokal() {
  local dir=$1 env=$2 cap tanggal
  local -a lama
  mapfile -t lama < <(daftar_cap "$dir" "$env" | cut -c1-10 | sort -ru | tail -n +$((SIMPAN_HARI + 1)))
  for tanggal in "${lama[@]}"; do
    [[ -n $tanggal ]] || continue
    for cap in $(daftar_cap "$dir" "$env"); do
      [[ ${cap:0:10} == "$tanggal" && -e $(tanda "$dir" "$env" "$cap") ]] || continue
      rm -f -- "$dir/${env}_${cap}_"* "$(tanda "$dir" "$env" "$cap")"
    done
  done
}

# --- Menjalankan ---------------------------------------------------------------------

kirim_alert() {
  local label=$1 pesan=$2
  printf '[%s] ALERT server integrasi\n- %s [BACKUP]\nWaktu %s WIB\nPanduan: docs/runbook/03-backup-restore.md' \
    "$label" "$pesan" "$(date '+%d-%m %H:%M')" |
    bash "$INFRA/scripts/kirim-telegram.sh" ||
    printf 'Alert backup tidak terkirim ke Telegram.\n' >&2
}

detak() {
  # URL diberikan lewat stdin, supaya tidak terlihat di daftar proses.
  printf 'url = "%s"\n' "$HEARTBEAT" |
    curl -fsS --config - --connect-timeout 10 --max-time 30 --retry 3 -o /dev/null
}

satu_instance() {
  local instance=$1 env label cap dir kerja ukuran status=0 susulan=0
  env=$(nilai "$instance" INTEG_ENV)
  case $env in
    production) label=PRODUKSI ;;
    *) label=STAGING ;;
  esac
  dir=$LOKAL/$env
  # Sebelum dump baru, dan apa pun hasilnya nanti: backup lama yang belum sampai ke Drive
  # tidak boleh menunggu, dan yang sudah sampai memberi ruang bila disk hampir penuh.
  if [[ -d $dir ]]; then
    susulkan "$dir" "$env" || susulan=1
    rapikan_lokal "$dir" "$env"
  fi
  cap=$(date +%Y-%m-%dT%H%M%S)
  LANGKAH="menyiapkan folder"
  if install -d -m 700 "$LOKAL" "$dir" && kerja=$(mktemp -d "$dir/.kerja.XXXXXX"); then
    if backup_instance "$instance" "$cap" "$kerja"; then
      LANGKAH="memindahkan berkas"
      mv "$kerja/${env}_${cap}_"* "$dir/" || status=1
    else
      status=1
    fi
    rm -rf "$kerja"
  else
    status=1
  fi
  if ((status == 0)); then
    LANGKAH="unggah dan cocokkan di Drive"
    unggah "$dir" "$env" "$cap" || status=1
  fi
  if ((status == 0)); then
    ukuran=$(du -cb "$dir/${env}_${cap}_"* | tail -n 1 | cut -f1)
    LANGKAH="mencatat hasil di database"
    catat "$instance" "$env" "$cap" "$ukuran" || status=1
  fi
  # Juga saat gagal: yang dibuang hanya set yang sudah terbukti ada di Drive.
  [[ ! -d $dir ]] || rapikan_lokal "$dir" "$env"
  if ((status == 0 && susulan != 0)); then
    LANGKAH="unggah susulan backup yang dulu gagal"
    status=1
  elif ((susulan != 0)); then
    LANGKAH="$LANGKAH; backup lama juga belum terunggah"
  fi
  if ((status != 0)); then
    printf 'GAGAL: backup %s gagal di langkah: %s\n' "$env" "$LANGKAH" >&2
    kirim_alert "$label" "Backup gagal di langkah: $LANGKAH"
    return 1
  fi
  info "Backup $env selesai: ${env}_${cap} ($ukuran byte)"
}

jalankan() {
  local instance berhasil=0 kendala=0
  exec 9>"$KUNCI" || gagal "Berkas kunci $KUNCI tidak bisa dibuat."
  if ! flock -n 9; then
    kirim_alert SERVER "Backup tidak dijalankan: putaran sebelumnya masih berjalan"
    gagal "Backup lain masih berjalan."
  fi
  if ! muat_konfigurasi; then
    kirim_alert SERVER "Backup tidak bisa dimulai: konfigurasi tidak lengkap atau tidak sah"
    exit 1
  fi
  for instance in "${INSTANCES[@]}"; do
    [[ -d $SECRETS/$instance ]] || continue
    # Sisa folder kerja dari putaran yang terputus (misalnya server mati).
    rm -rf "$LOKAL/$(nilai "$instance" INTEG_ENV)"/.kerja.* 2>/dev/null
    if satu_instance "$instance"; then berhasil=$((berhasil + 1)); else kendala=$((kendala + 1)); fi
  done
  if ((berhasil == 0 && kendala == 0)); then
    kirim_alert SERVER "Backup tidak menemukan satu instance pun untuk dibackup"
    exit 1
  fi
  ((kendala == 0)) || exit 1
  # D-18: hanya sesudah semua instance berhasil. Tidak ada detak 26 jam berarti alert.
  if ! detak; then
    kirim_alert SERVER "Backup berhasil, tetapi heartbeat gagal dipanggil"
    exit 1
  fi
  info "Semua backup selesai dan heartbeat terkirim."
}

periksa() {
  muat_konfigurasi || return 1
  if ! command -v age >/dev/null || ! command -v rclone >/dev/null; then
    printf 'GAGAL: age atau rclone belum terpasang.\n' >&2
    return 1
  fi
  printf 'uji' | age -r "$AGE_PUBLIK" >/dev/null || {
    printf 'GAGAL: age menolak kunci publik.\n' >&2
    return 1
  }
  if ! rc mkdir "$TUJUAN" || ! rc lsf --max-depth 1 "$TUJUAN" >/dev/null; then
    printf 'GAGAL: tujuan rclone tidak bisa dijangkau (pesan di atas).\n' >&2
    return 1
  fi
  printf 'Konfigurasi backup sah dan tujuan bisa dijangkau.\n'
}

pasang() {
  local publik tujuan url sementara
  ((EUID == 0)) || gagal "Jalankan dengan sudo."
  [[ -t 0 ]] || gagal "Jalankan dari terminal, supaya nilai bisa diketik atau ditempel."
  if ! command -v age >/dev/null || ! command -v rclone >/dev/null; then
    gagal "age dan rclone belum terpasang: sudo apt-get install -y age rclone"
  fi
  [[ -s $RCLONE_KONFIG ]] || gagal "$RCLONE_KONFIG belum ada. Buat dulu (runbook 03 bagian 3)."
  command -v cron >/dev/null || gagal "cron belum terpasang (runbook 05 langkah 1.2)."
  read -rp "Kunci PUBLIK age (diawali age1): " publik
  [[ $publik != *AGE-SECRET-KEY* ]] ||
    gagal "Itu kunci PRIVAT, jangan pernah ditaruh di server. Buat pasangan kunci baru, lalu tempel yang publik."
  publik_sah "$publik" || gagal "Bentuk kunci publik salah. Tidak ada yang disimpan."
  read -rp "Tujuan rclone [backup:integrasi]: " tujuan
  tujuan=${tujuan:-backup:integrasi}
  tujuan_sah "$tujuan" || gagal "Tujuan harus berbentuk remote:folder. Tidak ada yang disimpan."
  read -rsp "URL heartbeat pemantau eksternal (tidak tampil): " url
  printf '\n'
  url_sah "$url" || gagal "URL heartbeat harus diawali https://. Tidak ada yang disimpan."
  install -d -m 700 "$SECRETS"
  sementara=$(mktemp "$SECRETS/.backup.XXXXXX") || gagal "Tidak bisa menulis di $SECRETS."
  printf 'BACKUP_AGE_PUBLIK=%s\nBACKUP_TUJUAN=%s\nBACKUP_HEARTBEAT_URL=%s\n' \
    "$publik" "$tujuan" "$url" >"$sementara"
  chmod 600 "$sementara"
  mv -f "$sementara" "$KONFIG"
  periksa || gagal "Konfigurasi disimpan tetapi belum jalan; jadwal belum dipasang. Perbaiki lalu ulangi."
  ln -sfn "$SKRIP" "$TAUTAN"
  install -m 0644 "$INFRA/cron/integrasi-backup" "$CRON"
  systemctl enable --now cron >/dev/null 2>&1 || gagal "Layanan cron tidak bisa dijalankan."
  printf 'Jadwal backup terpasang (tiap hari 02.00 WIB). Jalankan sekali sekarang: sudo bash %s\n' "$SKRIP"
}

case ${1:-jalankan} in
  jalankan)
    ((EUID == 0)) || [[ -n ${INTEGRASI_BACKUP:-} ]] || gagal "Jalankan dengan sudo."
    jalankan
    ;;
  periksa) periksa || exit 1 ;;
  pasang) pasang ;;
  *) gagal "Perintah tidak dikenal: $1 (pilih pasang, periksa, atau kosong untuk backup sekarang)." ;;
esac
