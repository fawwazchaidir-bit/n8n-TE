#!/usr/bin/env bash
# Menarik perubahan dari editor n8n ke berkas untuk repo (paket F0-9).
# Alur lengkap: docs/runbook/04-promosi-workflow.md
#
#   sudo bash export-workflows.sh staging
#
# Hanya workflow yang berbeda dari yang terakhir diimpor yang ditulis, ke folder di home
# pengguna sudo. Hasilnya disaring: tanpa pemilik, pinData, dan ID kredensial. Workflow yang
# tampak memuat rahasia atau data pribadi ditahan. Kredensial tidak pernah diekspor, dan
# server tidak pernah push ke Git: berkasnya diunggah lewat PR.
set -uo pipefail
umask 077
export LC_ALL=C.UTF-8 TZ=Asia/Jakarta

# shellcheck source-path=SCRIPTDIR source=lib-workflows.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib-workflows.sh"

pilih_instance "${1:-}" || {
  printf 'Cara pakai: sudo bash %s <staging|prod>\n' "$0" >&2
  exit 2
}
wajib_root

tmp=""
trap '[[ -z $tmp ]] || rm -rf "$tmp"' EXIT
tmp=$(mktemp -d) || gagal "Folder sementara tidak bisa dibuat."
mkdir "$tmp/dasar" "$tmp/utama" || gagal "Folder sementara tidak bisa dibuat."

ambil_main || gagal "main tidak bisa diambil dari GitHub. Tidak ada yang diekspor."
ekstrak FETCH_HEAD "$tmp/utama" || gagal "Isi main tidak bisa dibaca."
# Pembanding: yang terakhir diimpor. Selisih terhadapnya adalah perubahan di editor.
if dasar=$(commit_terimpor); then
  :
else
  dasar=FETCH_HEAD
  printf 'CATATAN belum ada catatan impor untuk %s; dibandingkan dengan main. Periksa diff PR baik-baik.\n' "$instance"
fi
ekstrak "$dasar" "$tmp/dasar" || gagal "Isi commit yang terakhir diimpor tidak bisa dibaca."
isi=$(isi_instance) || gagal "Database n8n $instance tidak bisa dibaca."

pemilik=${SUDO_USER:-root}
rumah=${INTEGRASI_EKSPOR:-$(getent passwd "$pemilik" | cut -d: -f6)}
[[ -d $rumah ]] || gagal "Folder home $pemilik tidak ada."
keluaran=$rumah/ekspor-workflows-$instance-$(date +%Y%m%d-%H%M%S)
install -d -m 700 "$keluaran" || gagal "$keluaran tidak bisa dibuat."

printf '%s' "$isi" | alat ekspor "$tmp/dasar/workflows" "$tmp/utama/workflows" "$keluaran"
status=$?
if rmdir "$keluaran" 2>/dev/null; then
  keluaran=""
elif ((EUID == 0)); then
  chown -R "$pemilik:" "$keluaran" || gagal "Pemilik $keluaran tidak bisa diubah."
fi
((status == 0 || status == 3)) || gagal "Ekspor gagal."
if [[ -n $keluaran ]]; then
  printf 'Berkas ada di %s\n' "$keluaran"
  printf 'Salin ke komputer kamu dengan scp, lalu unggah ke folder workflows/ di GitHub lewat PR (runbook 04).\n'
fi
exit "$status"
