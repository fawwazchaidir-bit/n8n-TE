#!/usr/bin/env bash
# Impor workflow dari repo ke satu instance n8n, lalu atur aktif atau mati sesuai
# workflows/manifest.json (paket F0-9). Alur lengkap: docs/runbook/04-promosi-workflow.md
#
#   sudo bash import-workflows.sh staging
#   sudo bash import-workflows.sh prod      hanya dari commit yang sudah ada di main
#
# Repo adalah satu-satunya sumber: isi workflow dengan ID yang sama ditimpa. ID dipertahankan.
# Hanya workflow yang berbeda yang diimpor, karena n8n mematikan setiap workflow yang
# diimpor sampai diaktifkan lagi. Mengulang perintah ini aman.
set -uo pipefail
umask 077
export LC_ALL=C.UTF-8 TZ=Asia/Jakarta

# shellcheck source-path=SCRIPTDIR source=lib-workflows.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib-workflows.sh"

readonly CRON_DRIFT=${INTEGRASI_CRON_DRIFT:-/etc/cron.d/integrasi-drift}
readonly TAUTAN_DRIFT=${INTEGRASI_TAUTAN_DRIFT:-/usr/local/sbin/integrasi-drift}
readonly BATAS_AKTIF=${INTEGRASI_BATAS_AKTIF:-180}
readonly FOLDER=$REPO/workflows
readonly KUNCI=${INTEGRASI_LOCK_IMPOR:-/run/lock/integrasi-impor}

pilih_instance "${1:-}" || {
  printf 'Cara pakai: sudo bash %s <staging|prod>\n' "$0" >&2
  exit 2
}
wajib_root

# Impor yang SSH-nya putus tetap berjalan; yang kedua harus menunggu, bukan menimpanya.
exec 9>"$KUNCI-$instance.lock" || gagal "Berkas kunci $KUNCI-$instance.lock tidak bisa dibuat."
flock -n 9 ||
  gagal "Impor $instance sebelumnya masih berjalan. Tunggu beberapa menit, lalu ulangi perintah ini."

# --- Sebelum mengubah apa pun -------------------------------------------------------

[[ -z $(git -C "$REPO" status --porcelain -- workflows) ]] ||
  gagal "workflows/ di server punya perubahan lokal. Yang boleh diimpor hanya isi commit (git -C $REPO status)."
kepala=$(git -C "$REPO" rev-parse HEAD) || gagal "Commit di server tidak terbaca."
if [[ $instance == prod ]]; then
  ambil_main || gagal "main tidak bisa diambil dari GitHub. Tidak ada yang diubah."
  # Hanya commit di garis utama main. Commit di dalam cabang PR (mungkin sudah dikoreksi audit)
  # ikut menjadi leluhur main sesudah merge, tetapi tidak boleh masuk produksi.
  utama=$(git -C "$REPO" rev-list --first-parent FETCH_HEAD) ||
    gagal "Riwayat main tidak bisa dibaca. Tidak ada yang diubah."
  grep -qxF "$kepala" <<<"$utama" ||
    gagal "Commit $(commit_pendek HEAD) belum ada di main sebagai hasil merge. Pakai commit merge-nya, bukan commit di cabang PR."
  git -C "$REPO" diff --quiet "$kepala" FETCH_HEAD -- workflows ||
    printf 'CATATAN main punya workflows/ yang lebih baru (%s); yang diimpor %s.\n' \
      "$(commit_pendek FETCH_HEAD)" "$(commit_pendek HEAD)"
fi

butuh=$(alat kredensial "$FOLDER") || gagal "Berkas workflow tidak terbaca."
webhook=$(alat webhook "$FOLDER" "$lingkungan") || gagal "Berkas workflow tidak terbaca."

dc exec -T n8n true </dev/null >/dev/null 2>&1 ||
  gagal "Container n8n $instance tidak jalan. Jalankan dulu: deploy.sh naik $instance"
sql n8n "select 1" >/dev/null 2>&1 || gagal "Database n8n $instance tidak bisa dihubungi."

# n8n mencocokkan kredensial berdasarkan nama saat impor, jadi harus sudah ada.
kurang=()
while IFS=$'\t' read -r jenis nama; do
  [[ -n $jenis ]] || continue
  jumlah=$(sql n8n "select count(*) from credentials_entity
    where type = '${jenis//\'/\'\'}' and name = '${nama//\'/\'\'}'") || gagal "Daftar kredensial tidak terbaca."
  [[ $jumlah == 1 ]] || kurang+=("$nama (jenis $jenis, ditemukan $jumlah)")
done <<<"$butuh"
if ((${#kurang[@]})); then
  printf 'Kredensial: %s\n' "${kurang[@]}" >&2
  gagal "Buat dulu di editor $instance dengan nama persis itu, tepat satu (runbook 04). Tidak ada yang diubah."
fi

jumlah=$(sql integration "select count(*) from config
  where key = 'alert.telegram_chat_id' and env = '$lingkungan'") || gagal "Integration DB tidak bisa dibaca."
[[ $jumlah == 1 ]] ||
  printf 'CATATAN chat ID Telegram untuk %s belum diisi: alert dari n8n tidak akan terkirim.\n' "$lingkungan"

# --- Rencana ------------------------------------------------------------------------

isi=$(isi_instance) || gagal "Database n8n $instance tidak bisa dibaca."
rencana=$(printf '%s' "$isi" | alat rencana "$FOLDER" "$lingkungan") || gagal "Rencana impor tidak bisa disusun."

berkas=()
diimpor=()
diarsipkan=()
jumlah=0
while IFS=$'\t' read -r id f perlu _ _ _ arsip _; do
  jumlah=$((jumlah + 1))
  if [[ $arsip == ya ]]; then diarsipkan+=("$id"); fi
  if [[ $perlu == ya ]]; then
    berkas+=("$f")
    diimpor+=("$id")
  fi
done <<<"$rencana"
# n8n menimpa isi workflow yang diarsipkan tetapi menolak mengaktifkannya.
((${#diarsipkan[@]} == 0)) ||
  gagal "Diarsipkan di editor $instance: ${diarsipkan[*]}. Unarchive dulu (runbook 04). Tidak ada yang diubah."

# --- Impor --------------------------------------------------------------------------

salin() {
  dc exec -T -u root n8n rm -rf /tmp/wf </dev/null || return 1
  dc exec -T n8n mkdir /tmp/wf </dev/null || return 1
  tar -C "$FOLDER" -cf - -- "${berkas[@]}" | dc exec -T n8n tar -xf - -C /tmp/wf
}

# terbitkan <publish|unpublish> <id> [versi]
terbitkan() {
  local keluaran argumen=(n8n "$1:workflow" --id="$2")
  [[ -z ${3:-} ]] || argumen+=(--versionId="$3")
  if ! keluaran=$(dc exec -T n8n "${argumen[@]}" </dev/null 2>&1); then
    printf '%s\n' "$keluaran" >&2
    return 1
  fi
  info "$2: $([[ $1 == publish ]] && echo aktif || echo mati)"
}

# Impor yang gagal sesudah n8n mematikan workflow meninggalkannya mati. Yang dinyalakan lagi
# adalah versi yang tadi berjalan, bukan draf di editor (yang mungkin belum pernah diaudit).
aktifkan_lagi() {
  local id perlu sekarang versi
  while IFS=$'\t' read -r id _ perlu _ sekarang _ _ versi; do
    if [[ $perlu == ya && $sekarang == ya && $versi != - ]]; then
      terbitkan publish "$id" "$versi" || printf 'PERHATIAN %s masih mati.\n' "$id" >&2
    fi
  done <<<"$rencana"
}

# Mulai di sini workflow bisa mati sebentar. SSH putus atau Ctrl+C tidak boleh memotongnya:
# sinyalnya diabaikan, dan docker dijalankan di sesi sendiri supaya tidak ikut menerimanya.
trap '' HUP INT TERM PIPE
AWALAN=(setsid --wait)

if ((${#berkas[@]})); then
  salin || gagal "Berkas tidak bisa disalin ke container. Tidak ada workflow yang diubah."
  info "Mengimpor ${#berkas[@]} dari $jumlah workflow ke $instance: ${diimpor[*]}"
  info "Jangan tutup terminal sampai muncul Selesai atau GAGAL"
  if ! keluaran=$(dc exec -T n8n n8n import:workflow --separate --input=/tmp/wf </dev/null 2>&1); then
    printf '%s\n' "$keluaran" >&2
    info "Impor gagal; menyalakan lagi versi yang tadi berjalan"
    aktifkan_lagi
    gagal "Impor gagal. Periksa pesan di atas, lalu ulangi perintah ini."
  fi
  printf '%s\n' "$keluaran"
else
  info "Isi $jumlah workflow sudah sama dengan repo; tidak ada yang diimpor"
fi

# Urutan manifest: yang dipanggil lebih dulu daripada pemanggilnya.
gagal_terbit=()
while IFS=$'\t' read -r id _ perlu aktif sekarang sehat _ _; do
  if [[ $aktif == ya && ($perlu == ya || $sekarang == tidak || $sehat == tidak) ]]; then
    terbitkan publish "$id" || gagal_terbit+=("$id")
  elif [[ $aktif == tidak && $perlu == tidak && ($sekarang == ya || $sehat == tidak) ]]; then
    terbitkan unpublish "$id" || gagal_terbit+=("$id")
  fi
done <<<"$rencana"
trap - INT TERM
AWALAN=()
# Yang lain tetap diteruskan supaya sebanyak mungkin kembali menyala.
((${#gagal_terbit[@]} == 0)) ||
  gagal "Gagal diaktifkan atau dimatikan: ${gagal_terbit[*]}. Perbaiki sebabnya (pesan di atas), lalu ulangi perintah ini."

# --- Buktikan hasilnya --------------------------------------------------------------

# Dibaca dari daftar webhook milik n8n sendiri. Webhook produksi tidak dipanggil: permintaan
# uji bisa menjalankan workflow.
webhook_belum() {
  local ada id metode jalur
  ada=$(sql n8n "select \"workflowId\" || chr(9) || method || chr(9) || \"webhookPath\" from webhook_entity") || {
    printf 'daftar webhook n8n tidak terbaca\n'
    return
  }
  while IFS=$'\t' read -r id metode jalur; do
    [[ -n $jalur ]] || continue
    grep -qxF "$id"$'\t'"$metode"$'\t'"$jalur" <<<"$ada" || printf 'webhook %s %s (%s) belum terdaftar\n' "$metode" "$jalur" "$id"
  done <<<"$webhook"
}

info "Memeriksa hasil impor (paling lama $BATAS_AKTIF detik)"
mulai=$SECONDS
while :; do
  selisih=$(isi_instance | alat banding "$FOLDER" "$lingkungan")
  (($? <= 1)) || gagal "Hasil impor tidak bisa diperiksa. Ulangi perintah ini."
  # "publish" yang sukses baru masuk antrean; banding menilai apa yang sungguh dijalankan.
  sisa=$(
    grep -v '^ID ' <<<"$selisih" | sed '/^$/d'
    webhook_belum
  )
  [[ -z $sisa ]] && break
  if grep -q 'gagal dijalankan n8n' <<<"$selisih" && ! grep -q 'sedang diterapkan n8n' <<<"$selisih"; then
    printf '%s\n' "$sisa" >&2
    gagal "n8n gagal menjalankan sebagian workflow. Lihat log n8n, perbaiki sebabnya, lalu ulangi perintah ini."
  fi
  if ((SECONDS - mulai >= BATAS_AKTIF)); then
    printf '%s\n' "$sisa" >&2
    gagal "$instance belum sama dengan repo. Ulangi perintah ini; kalau tetap, lihat runbook 04."
  fi
  sleep 5
done

dc exec -T -u root n8n rm -rf /tmp/wf </dev/null >/dev/null 2>&1

if ! install -d -m 700 "$CATATAN" || ! printf '%s\n' "$kepala" >"$CATATAN/$lingkungan.commit"; then
  printf 'CATATAN commit yang diimpor tidak bisa dicatat di %s.\n' "$CATATAN"
fi

if grep -q '^ID ' <<<"$selisih"; then
  printf 'CATATAN ada workflow di %s yang tidak ada di repo (tidak disentuh):\n' "$instance"
  grep '^ID ' <<<"$selisih"
fi

if [[ $instance == prod ]]; then
  if ! ln -sfn "$INFRA/scripts/cek-drift.sh" "$TAUTAN_DRIFT" ||
    ! install -m 644 "$INFRA/cron/integrasi-drift" "$CRON_DRIFT"; then
    gagal "Impor berhasil, tetapi jadwal pemeriksa drift tidak bisa dipasang."
  fi
  info "Pemeriksa drift harian terpasang ($CRON_DRIFT)"
fi

info "Selesai: $instance sama dengan workflows/ di commit $(commit_pendek HEAD): $jumlah workflow, ${#diimpor[@]} diimpor."
