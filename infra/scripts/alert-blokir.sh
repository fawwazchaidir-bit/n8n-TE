#!/usr/bin/env bash
# Alert Telegram setiap kali fail2ban memblokir IP (D-37, paket F0-7).
#
#   alert-blokir.sh catat <jail> <ip>   dipanggil action fail2ban "integrasi-alert"
#   alert-blokir.sh kirim               kirim catatan yang belum terkirim (juga dipanggil
#                                       monitor.sh, sebagai jalur coba ulang)
#
# Setiap blokir dicatat lalu dikirim saat itu juga. Saat blokir datang beruntun, pesan
# paling sering satu per menit dan memuat semua blokir yang terkumpul, supaya batas
# Telegram tidak menahan alert lain. IP ditulis tanpa bagian akhirnya (data pribadi); daftar
# lengkap dilihat di server.
#
# Mematikan alert blokir (blokirnya tetap jalan): sudo touch /etc/integrasi/alert-blokir.mati
set -uo pipefail
umask 077
export LC_ALL=C.UTF-8 TZ=Asia/Jakarta

readonly DISK=${INTEGRASI_STATE:-/var/lib/integrasi/monitor}
STATE=$DISK
# Antrean di memori, dipakai saat disk penuh supaya alert blokir tetap terkirim.
readonly MEMORI=${INTEGRASI_CADANGAN:-/run/integrasi-monitor}-blokir
readonly SAKLAR=${INTEGRASI_SECRETS:-/etc/integrasi}/alert-blokir.mati
readonly JEDA=${INTEGRASI_JEDA_BLOKIR:-60}
readonly BARIS_MAKS=15
readonly IP_UJI=192.0.2.1 # dipakai "deploy.sh periksa"; alamat khusus dokumentasi

SKRIP=$(readlink -f "${BASH_SOURCE[0]}")
INFRA=$(dirname "$(dirname "$SKRIP")")

samarkan() {
  python3 -I - "$1" <<'PY'
import ipaddress, sys

a = ipaddress.ip_address(sys.argv[1])
if a.version == 6 and a.ipv4_mapped:
    a = a.ipv4_mapped
if a.version == 4:
    print(str(a).rsplit(".", 1)[0] + ".x")
else:
    print(ipaddress.ip_network((a, 48), strict=False))
PY
}

catat() {
  local jail=$1 ip=$2 samar
  # Tidak dikirim. Hanya ditandai, supaya periksa tahu rantai fail2ban ke skrip ini jalan.
  if [[ $ip == "$IP_UJI" ]]; then
    touch "$STATE/blokir.uji"
    return
  fi
  [[ $jail =~ ^[A-Za-z0-9_.-]+$ ]] || return 1
  samar=$(samarkan "$ip" 2>/dev/null) || samar="(alamat tidak dikenal)"
  (
    flock -w 30 7 || exit 1
    printf '%s %s %s\n' "$(date +%s)" "$jail" "$samar" >>"$ANTRE"
  ) 7>"$STATE/blokir.antre.lock"
}

# Memindahkan antrean ke berkas "sedang dikirim", di belakang sisa yang gagal sebelumnya.
ambil_antrean() {
  (
    flock -w 30 7 || exit 1
    if [[ -s $ANTRE ]]; then
      cat "$ANTRE" >>"$DIKIRIM" && rm -f "$ANTRE"
    fi
  ) 7>"$STATE/blokir.antre.lock"
}

# Antrean yang sudah ada di disk sebelum disk penuh dipindah ke memori: membaca dan
# menghapus tetap bisa. Kunci di disk dibuka baca saja, supaya tidak perlu menulis.
ambil_disk() {
  [[ $STATE == "$MEMORI" && -e $DISK/blokir.kirim.lock && -e $DISK/blokir.antre.lock ]] || return 0
  (
    flock -n 5 || exit 0 # pengirim yang masih memakai disk sedang jalan
    flock -w 30 6 || exit 0
    for f in "$DISK/blokir.dikirim" "$DISK/blokir.antre"; do
      [[ ! -s $f ]] || { cat "$f" >>"$DIKIRIM" && rm -f "$f"; }
    done
  ) 5<"$DISK/blokir.kirim.lock" 6<"$DISK/blokir.antre.lock"
}

susun() {
  local jumlah waktu jail ip baris=0
  jumlah=$(wc -l <"$DIKIRIM")
  printf '[SERVER] ALERT fail2ban memblokir %s alamat IP [FAIL2BAN]\n' "$jumlah"
  # Blokir web ditaruh di atas: bisa jadi sistem sendiri, sedangkan blokir SSH biasanya
  # pemindai yang membanjiri daftar.
  while read -r waktu jail ip; do
    ((++baris <= BARIS_MAKS)) || break
    printf -- '- %s jail %s: %s\n' "$(date -d "@$waktu" '+%d-%m %H:%M')" "$jail" "$ip"
  done < <(grep -v ' sshd ' "$DIKIRIM"; grep ' sshd ' "$DIKIRIM")
  ((jumlah <= BARIS_MAKS)) || printf -- '- dan %s lainnya\n' $((jumlah - BARIS_MAKS))
  printf 'Daftar lengkap dan cara membuka blokir: docs/runbook/05-insiden.md\n'
}

kirim() {
  local terakhir sisa
  exec 8>"$STATE/blokir.kirim.lock" || return 1
  # Pengirim lain sedang jalan: ia yang mengambil catatan baru.
  flock -n 8 || return 0
  # Sisa antrean dari masa disk penuh ikut dikirim begitu disk bisa ditulis lagi.
  if [[ $STATE != "$MEMORI" && -d $MEMORI ]]; then
    local f
    for f in "$MEMORI/blokir.dikirim" "$MEMORI/blokir.antre"; do
      [[ ! -s $f ]] || { cat "$f" >>"$DIKIRIM" && rm -f "$f"; }
    done
  fi
  ambil_disk
  while [[ -s $ANTRE || -s $DIKIRIM ]]; do
    terakhir=0
    [[ ! -f $STATE/blokir.terakhir ]] || read -r terakhir <"$STATE/blokir.terakhir"
    sisa=$((JEDA - ($(date +%s) - terakhir)))
    if ((sisa > 0 && sisa <= JEDA)); then sleep "$sisa"; fi
    ambil_antrean || return 1
    [[ -s $DIKIRIM ]] || break
    susun | bash "$INFRA/scripts/kirim-telegram.sh" || return 1
    rm -f "$DIKIRIM"
    date +%s >"$STATE/blokir.terakhir"
  done
}

install -d -m 700 "$STATE" || exit 1
# Diuji dengan 64 KB: disk yang tinggal beberapa blok tidak cukup untuk memindahkan antrean.
if ! head -c 65536 /dev/zero 2>/dev/null >"$STATE/.uji-blokir"; then
  STATE=$MEMORI
  install -d -m 700 "$STATE" || exit 1
fi
rm -f "$STATE/.uji-blokir" 2>/dev/null
readonly STATE
readonly ANTRE=$STATE/blokir.antre
readonly DIKIRIM=$STATE/blokir.dikirim # sedang dikirim; tersisa bila pengiriman gagal
# Selama dimatikan, tidak mencatat dan tidak mengirim.
[[ ! -e $SAKLAR ]] || exit 0
case ${1:-} in
  catat)
    [[ $# == 3 ]] || exit 2
    catat "$2" "$3" || exit 1
    kirim
    ;;
  kirim) kirim ;;
  *)
    printf 'Cara pakai: %s catat <jail> <ip> | kirim\n' "$0" >&2
    exit 2
    ;;
esac
