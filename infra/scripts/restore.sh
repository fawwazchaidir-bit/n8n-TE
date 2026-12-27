#!/usr/bin/env bash
# Memulihkan satu backup ke project Docker sementara "restore-test" (paket F0-8).
# Cara pakai lengkap: docs/runbook/03-backup-restore.md
#
#   sudo bash restore.sh uji <folder>   folder berisi manifest.txt, n8n.dump, integration.dump
#                                       yang SUDAH didekripsi di komputer pemilik (D-16)
#   sudo bash restore.sh bersihkan      hapus restore-test, nyalakan staging lagi
#
# Kunci privat backup tidak pernah dibawa ke server: skrip ini tidak menerimanya sama
# sekali. Yang diminta hanya kunci enkripsi n8n dari password manager.
set -uo pipefail
umask 077
export LC_ALL=C.UTF-8 TZ=Asia/Jakarta

SKRIP=$(readlink -f "${BASH_SOURCE[0]}")
readonly SKRIP
INFRA=$(dirname "$(dirname "$SKRIP")")
readonly INFRA
readonly SECRETS=${INTEGRASI_SECRETS:-/etc/integrasi}
export RESTORE_RAHASIA=${INTEGRASI_RESTORE:-/run/integrasi-restore}
export SECRETS_DIR=$SECRETS
# Catatan yang harus bertahan sesudah server reboot (rahasianya tetap di /run).
readonly CATATAN=${INTEGRASI_RESTORE_CATATAN:-/var/lib/integrasi-restore}
# Folder kiriman yang disebut runbook: selalu ikut dibersihkan.
readonly PULIH_BAKU=${INTEGRASI_PULIH:-/home/ops/pulih}
readonly PROYEK=restore-test
readonly BATAS_TUNGGU=600
readonly TAHAN=30 # n8n harus tetap hidup selama ini sesudah sehat
readonly TABEL_N8N=(workflow_entity credentials_entity execution_entity user)
readonly TABEL_INTEGRATION=(config api_clients event_inbox processed_events failed_events alert_log)

unset INSTANCE INTEG_ENV N8N_DOMAIN EDITOR_PORT EDITOR_URL N8N_IMAGE RUNNERS_IMAGE POSTGRES_IMAGE \
  N8N_CPUS N8N_MEMORY N8N_CONCURRENCY RUNNER_CPUS RUNNER_MEMORY POSTGRES_CPUS POSTGRES_MEMORY \
  COMPOSE_PROJECT_NAME COMPOSE_FILE COMPOSE_PROFILES COMPOSE_ENV_FILES

instance_asal=prod
gagal_cek=0
dump_di=""

info() { printf '==> %s\n' "$*"; }
gagal() {
  printf 'GAGAL: %s\n' "$*" >&2
  exit 1
}
lulus() { printf 'OK     %s\n' "$*"; }
tidak_lulus() {
  printf 'GAGAL  %s\n' "$*"
  gagal_cek=$((gagal_cek + 1))
}

# Dijalankan saat "uji" berhenti dengan cara apa pun, termasuk Ctrl+C.
ingatkan_dump() {
  compgen -G "$dump_di/*.dump" >/dev/null || return 0
  printf 'CATATAN dump yang belum terenkripsi masih ada di %s. Ulangi "uji", atau hapus dengan: sudo bash %s bersihkan\n' \
    "$dump_di" "$SKRIP" >&2
}

# Image diambil dari konfigurasi instance asal, supaya versinya sama.
dc() {
  docker compose --env-file "$INFRA/instance/$instance_asal.conf" \
    -f "$INFRA/docker-compose.restore.yml" "$@"
}
sql() { dc exec -T postgres psql -U postgres -d "$1" -qAtX -v ON_ERROR_STOP=1 "${@:2}"; }

staging() {
  docker compose --env-file "$INFRA/instance/staging.conf" -f "$INFRA/docker-compose.yml" "$@"
}

ambil_manifest() { sed -n "s/^$1 //p" "$2" | head -n 1; }

# cek_berkas <folder> <jenis>: isi yang diterima server sama dengan yang dibackup.
cek_berkas() {
  local folder=$1 jenis=$2 harapan nyata
  harapan=$(awk -v j="$jenis" '$1 == "berkas" && $2 == j {print $5}' "$folder/manifest.txt")
  [[ $harapan =~ ^[0-9a-f]{64}$ ]] || gagal "manifest.txt tidak memuat $jenis."
  [[ -s $folder/$jenis ]] || gagal "$folder/$jenis tidak ada atau kosong."
  nyata=$(sha256sum <"$folder/$jenis" | cut -d' ' -f1)
  [[ $nyata == "$harapan" ]] ||
    gagal "$folder/$jenis tidak cocok dengan manifest (terpotong, atau bukan berkas backup ini). Kirim ulang."
}

uji() {
  local folder=${1:-} env kunci="" db berkas tabel harapan nyata n peserta
  ((EUID == 0)) || [[ -n ${INTEGRASI_RESTORE:-} ]] || gagal "Jalankan dengan sudo."
  [[ -n $folder && -d $folder ]] || gagal "Sebutkan folder berisi manifest.txt, n8n.dump, dan integration.dump."
  # Dicatat paling awal, supaya "bersihkan" tahu di mana ada dump polos walau "uji"
  # berhenti di pemeriksaan mana pun atau server mati di tengah.
  folder=$(readlink -f "$folder")
  if ! install -d -m 700 "$CATATAN" || ! printf '%s\n' "$folder" >>"$CATATAN/folder"; then
    gagal "$CATATAN tidak bisa ditulis."
  fi
  dump_di=$folder
  trap ingatkan_dump EXIT
  ! compgen -G "$folder/*.age" >/dev/null ||
    gagal "Di $folder ada berkas .age yang masih terenkripsi. Dekripsi di komputer kamu, bukan di server."
  [[ -s $folder/manifest.txt ]] || gagal "$folder/manifest.txt tidak ada."
  env=$(ambil_manifest env "$folder/manifest.txt")
  case $env in
    production) instance_asal=prod ;;
    staging) instance_asal=staging ;;
    *) gagal "manifest.txt tidak menyebut env yang dikenal." ;;
  esac
  cek_berkas "$folder" n8n.dump
  cek_berkas "$folder" integration.dump
  [[ -z $(docker ps -aq --filter "label=com.docker.compose.project=$PROYEK") ]] ||
    gagal "Project $PROYEK sudah ada. Jalankan dulu: sudo bash $SKRIP bersihkan"

  if [[ -t 0 ]]; then
    read -rsp "Kunci enkripsi n8n $env dari password manager (tidak tampil): " kunci
    printf '\n'
  else
    # read gagal bila masukan tidak diakhiri baris baru, tetapi isinya tetap terbaca.
    IFS= read -r kunci || true
  fi
  [[ $kunci =~ ^[0-9a-f]{64}$ ]] || gagal "Kunci enkripsi harus 64 karakter heksa. Tidak ada yang diubah."

  install -d -m 700 "$RESTORE_RAHASIA"
  for berkas in db_admin_password db_n8n_password db_integ_owner_password db_integ_app_password; do
    openssl rand -hex 32 | tr -d '\n' >"$RESTORE_RAHASIA/$berkas"
    chmod 444 "$RESTORE_RAHASIA/$berkas"
  done
  printf '%s' "$kunci" >"$RESTORE_RAHASIA/n8n_encryption_key"
  chmod 444 "$RESTORE_RAHASIA/n8n_encryption_key"
  unset kunci

  # RAM VPS tidak cukup untuk staging dan restore-test sekaligus (F0-8).
  if [[ -n $(staging ps -q --status running n8n 2>/dev/null) ]]; then
    info "Menghentikan staging selama uji pemulihan (akan ada alert [STAGING], itu wajar)"
    : >"$CATATAN/staging-dihentikan"
    staging stop >/dev/null || gagal "Staging tidak bisa dihentikan."
  fi

  info "Menjalankan Postgres sementara (jaringan tertutup)"
  dc up -d --wait --wait-timeout "$BATAS_TUNGGU" postgres || gagal "Postgres $PROYEK tidak sehat."
  for db in n8n integration; do
    info "Memulihkan database $db"
    dc exec -T postgres pg_restore -U postgres --clean --if-exists --create --exit-on-error -d postgres \
      <"$folder/$db.dump" || gagal "Pemulihan database $db gagal (pesan di atas)."
  done
  # Isinya sudah ada di database sementara; berkas yang belum terenkripsi tidak disimpan.
  rm -f -- "$folder/n8n.dump" "$folder/integration.dump"

  info "Menghitung baris (sebelum n8n dinyalakan)"
  printf '\n  %-32s %10s %10s\n' "Tabel" "Backup" "Pulih"
  for db in n8n integration; do
    local -a daftar=("${TABEL_N8N[@]}")
    [[ $db == n8n ]] || daftar=("${TABEL_INTEGRATION[@]}")
    for tabel in "${daftar[@]}"; do
      harapan=$(awk -v t="$db.$tabel" '$1 == "baris" && $2 == t {print $3}' "$folder/manifest.txt")
      nyata=$(sql "$db" -c "select count(*) from public.\"$tabel\"")
      printf '  %-32s %10s %10s %s\n' "$db.$tabel" "${harapan:-?}" "${nyata:-?}" \
        "$([[ -n $harapan && $harapan == "$nyata" ]] && echo cocok || echo BEDA)"
      [[ -n $harapan && $harapan == "$nyata" ]] || gagal_cek=$((gagal_cek + 1))
    done
  done
  printf '\n'
  peserta=$(sql n8n -c 'select count(*) from credentials_entity')

  info "Mematikan semua workflow lewat SQL sebelum n8n dinyalakan"
  sql n8n -f - <"$INFRA/postgres/restore-nonaktifkan.sql" >/dev/null ||
    gagal "Workflow gagal dimatikan. n8n TIDAK dinyalakan."
  n=$(docker network inspect -f '{{.Internal}}' "${PROYEK}_tertutup" 2>/dev/null)
  [[ $n == true ]] || gagal "Jaringan $PROYEK tidak tertutup. n8n TIDAK dinyalakan."

  info "Menyalakan n8n sementara"
  if dc up -d --wait --wait-timeout "$BATAS_TUNGGU" n8n && sleep "${INTEGRASI_TAHAN:-$TAHAN}" &&
    [[ -n $(dc ps -q --status running n8n) ]]; then
    lulus "n8n hidup dan sehat dengan data hasil pemulihan"
  else
    tidak_lulus "n8n tidak bertahan hidup (kunci enkripsi salah?). Lihat: sudo docker logs $PROYEK-n8n-1"
  fi
  # Membuktikan kunci enkripsi cocok. Keluaran (kredensial polos) langsung dibuang.
  if [[ $peserta == 0 ]]; then
    printf 'CATATAN backup ini tidak memuat kredensial, jadi kunci enkripsi hanya teruji lewat start n8n\n'
  elif dc exec -T n8n n8n export:credentials --all --decrypted </dev/null >/dev/null 2>&1; then
    lulus "kredensial terbuka dengan kunci enkripsi ini ($peserta kredensial)"
  else
    tidak_lulus "kredensial tidak bisa dibuka dengan kunci enkripsi ini"
  fi
  n=$(sql n8n -c 'select (select count(*) from workflow_entity where active or "activeVersionId" is not null)
    + (select count(*) from webhook_entity)
    + (select count(*) from scheduled_job where "ownerType" = '\''workflow'\'')')
  if [[ $n == 0 ]]; then
    lulus "tidak ada workflow, webhook, atau jadwal yang aktif"
  else
    tidak_lulus "masih ada $n workflow, webhook, atau jadwal aktif"
  fi
  if dc exec -T n8n wget -q -T 5 -O /dev/null https://api.telegram.org </dev/null >/dev/null 2>&1 ||
    dc exec -T n8n wget -q -T 5 -O /dev/null http://1.1.1.1 </dev/null >/dev/null 2>&1; then
    tidak_lulus "n8n sementara bisa menghubungi internet"
  else
    lulus "n8n sementara tidak bisa menghubungi internet"
  fi
  n=$(sql integration -f - <"$INFRA/postgres/hak-integ-app.sql")
  if [[ $n == sesuai ]]; then
    lulus "hak integ_app pada database hasil pemulihan sesuai"
  else
    tidak_lulus "hak integ_app tidak sesuai: $n"
  fi

  printf '\nBackup: %s %s\n' "$env" "$(ambil_manifest cap "$folder/manifest.txt")"
  if ((gagal_cek == 0)); then
    printf 'HASIL: pemulihan lolos. Catat buktinya, lalu jalankan: sudo bash %s bersihkan\n' "$SKRIP"
  else
    printf 'HASIL: %d pemeriksaan GAGAL. Sesudah diperiksa, jalankan: sudo bash %s bersihkan\n' \
      "$gagal_cek" "$SKRIP"
    exit 1
  fi
}

bersihkan() {
  ((EUID == 0)) || [[ -n ${INTEGRASI_RESTORE:-} ]] || gagal "Jalankan dengan sudo."
  local folder
  local -a diperiksa
  # Dump polos dibuang lebih dulu, supaya tidak tertinggal walau langkah sesudahnya gagal.
  mapfile -t diperiksa < <({
    printf '%s\n' "$PULIH_BAKU"
    cat "$CATATAN/folder" 2>/dev/null
  } | sort -u)
  for folder in "${diperiksa[@]}"; do
    rm -f -- "$folder/n8n.dump" "$folder/integration.dump" || gagal "Dump di $folder tidak bisa dihapus."
  done
  info "Menghapus project $PROYEK beserta datanya"
  # Berkas rahasia sementara tidak perlu ada untuk menghapus.
  dc down -v --remove-orphans || gagal "Project $PROYEK tidak bisa dihapus."
  rm -rf -- "$RESTORE_RAHASIA"
  if [[ -e $CATATAN/staging-dihentikan ]]; then
    info "Menyalakan staging lagi"
    staging start >/dev/null || gagal "Staging tidak bisa dinyalakan. Jalankan: sudo bash $INFRA/scripts/deploy.sh naik staging"
  fi
  rm -rf -- "$CATATAN"
  printf 'Bersih. Dump polos sudah dihapus dari: %s\n' "${diperiksa[*]}"
  printf 'Kalau kamu menaruh dump di folder lain, hapus sendiri.\n'
}

case ${1:-} in
  uji) uji "${2:-}" ;;
  bersihkan) bersihkan ;;
  *) gagal "Pakai: sudo bash $SKRIP uji <folder> | bersihkan" ;;
esac
