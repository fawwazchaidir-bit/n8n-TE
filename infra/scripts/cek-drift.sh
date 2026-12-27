#!/usr/bin/env bash
# Pemeriksa drift: apakah workflow di n8n masih sama dengan branch main (paket F0-9).
# Dijalankan cron harian di server; arti alert: docs/runbook/04-promosi-workflow.md
#
#   sudo bash cek-drift.sh                    periksa produksi, kirim alert Telegram kalau berbeda
#   sudo bash cek-drift.sh --cetak [staging]  tampilkan saja, tanpa Telegram
#
# Kode keluar: 0 sama, 1 berbeda, 2 tidak bisa diperiksa.
# Server hanya mengambil (fetch) main; tidak pernah push.
set -uo pipefail
umask 077
export LC_ALL=C.UTF-8 TZ=Asia/Jakarta

# shellcheck source-path=SCRIPTDIR source=lib-workflows.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib-workflows.sh"

cetak=0
if [[ ${1:-} == --cetak ]]; then
  cetak=1
  shift
fi
# Alert hanya untuk produksi: staging memang tempat mengubah workflow di editor.
if ! pilih_instance "${1:-prod}" || { [[ $instance != prod ]] && ((!cetak)); }; then
  printf 'Cara pakai: sudo bash %s [--cetak [staging|prod]]\n' "$0" >&2
  exit 2
fi
wajib_root

label="[STAGING]"
[[ $instance != prod ]] || label="[PRODUKSI]"
tmp=""
trap '[[ -z $tmp ]] || rm -rf "$tmp"' EXIT

kirim() {
  printf '%s\n' "$1"
  ((cetak)) || printf '%s\n' "$1" | bash "$INFRA/scripts/kirim-telegram.sh"
}

tidak_bisa() {
  kirim "$label ALERT pemeriksa drift gagal: $1. Periksa: sudo journalctl -t integrasi-drift (runbook 04). [DRIFT]"
  exit 2
}

tmp=$(mktemp -d) || tidak_bisa "folder sementara tidak bisa dibuat (disk penuh?)"
ambil_main || tidak_bisa "main tidak bisa diambil dari GitHub"
ekstrak FETCH_HEAD "$tmp" 2>/dev/null || tidak_bisa "isi main tidak bisa dibaca"
isi=$(isi_instance 2>/dev/null) || tidak_bisa "database n8n tidak bisa dibaca"
selisih=$(printf '%s' "$isi" | alat banding "$tmp/workflows" "$lingkungan")
case $? in
  0)
    printf 'Tidak ada drift: n8n %s sama dengan main %s.\n' "$instance" "$(commit_pendek FETCH_HEAD)"
    exit 0
    ;;
  1) ;;
  *) tidak_bisa "perbandingan gagal" ;;
esac

impor=$(commit_terimpor) && impor=$(commit_pendek "$impor") || impor="belum tercatat"
kirim "$label ALERT drift $lingkungan: workflow di n8n tidak sama dengan main.
main: $(commit_pendek FETCH_HEAD) | terakhir diimpor: $impor
$selisih
Tindakan: runbook 04, bagian alert drift. [DRIFT]"
exit 1
