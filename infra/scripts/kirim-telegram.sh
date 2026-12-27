#!/usr/bin/env bash
# Kirim pesan Telegram dari server, di luar n8n (paket F0-7).
# Dipakai monitor.sh dan alert-blokir.sh.
#
#   sudo bash kirim-telegram.sh pasang    simpan token dan chat ID (token tidak tampil)
#   sudo bash kirim-telegram.sh periksa   periksa berkasnya tanpa menampilkan isinya
#   sudo bash kirim-telegram.sh uji       kirim pesan uji
#   ... | sudo bash kirim-telegram.sh     kirim pesan dari stdin
#
# Token tidak pernah menjadi argumen perintah (argumen terlihat di "ps"): alamat API yang
# memuat token diberikan ke curl lewat stdin.
set -euo pipefail
umask 077
export LC_ALL=C.UTF-8

readonly BERKAS=${INTEGRASI_TELEGRAM_ENV:-/etc/integrasi/telegram.env}
readonly BATAS_PESAN=4000 # batas Telegram 4096 karakter
readonly PERCOBAAN=3
readonly JEDA=${INTEGRASI_JEDA_KIRIM:-5}

token=""
chat=""

gagal() {
  printf 'GAGAL: %s\n' "$*" >&2
  exit 1
}

token_sah() { [[ $1 =~ ^[0-9]+:[A-Za-z0-9_-]+$ ]]; }
chat_sah() { [[ $1 =~ ^-?[0-9]+$ ]]; }

# Berkas dibaca, tidak di-"source": isinya tidak pernah dijalankan sebagai perintah.
ambil() { sed -n "s/^$1=//p" "$BERKAS" | tail -n 1 | tr -d '\r"'"'"; }

muat() {
  local izin
  [[ -f $BERKAS ]] || gagal "$BERKAS belum ada. Jalankan: sudo bash $0 pasang"
  izin=$(stat -c '%u %a' "$BERKAS")
  [[ $izin == "$EUID 600" || $izin == "$EUID 400" ]] ||
    gagal "$BERKAS harus milik root dengan mode 600 (sekarang uid dan mode: $izin)."
  token=$(ambil TELEGRAM_BOT_TOKEN)
  chat=$(ambil TELEGRAM_CHAT_ID)
  token_sah "$token" || gagal "TELEGRAM_BOT_TOKEN di $BERKAS kosong atau bentuknya salah."
  chat_sah "$chat" || gagal "TELEGRAM_CHAT_ID di $BERKAS kosong atau bukan angka."
}

# Mengirim $1. Gagal sementara (jaringan, 429, 5xx) dicoba ulang. Penolakan lain (token atau
# chat ID salah) langsung dilaporkan tanpa dicoba ulang.
# Isi pesan dan jawaban lewat pipa, tanpa berkas sementara: saat disk atau /tmp penuh,
# berkas itu kosong dan pesannya ditolak Telegram.
kirim() {
  local teks=$1 jawaban="" ke kode alasan
  ((${#teks} <= BATAS_PESAN)) || teks="${teks:0:BATAS_PESAN} (dipotong)"
  for ((ke = 1; ke <= PERCOBAAN; ke++)); do
    # printf adalah perintah bawaan bash, jadi token tidak muncul di daftar proses.
    if jawaban=$(printf '%s' "$teks" |
      curl -sS --config <(printf 'url = "https://api.telegram.org/bot%s/sendMessage"\n' "$token") \
        --connect-timeout 5 --max-time 15 -w '\n%{http_code}' \
        --data-urlencode "chat_id=$chat" \
        --data-urlencode "disable_web_page_preview=true" \
        --data-urlencode "text@-" 2>&1); then
      kode=${jawaban##*$'\n'}
    else
      kode=000
    fi
    case $kode in
      200) return 0 ;;
      000 | 429 | 5??) ((ke == PERCOBAAN)) || sleep "$JEDA" ;;
      *) break ;;
    esac
  done
  alasan=$(printf '%s\n' "$jawaban" | sed -n 's/.*"description":"\([^"]*\)".*/\1/p')
  [[ -n $alasan ]] || alasan=${jawaban%%$'\n'*}
  printf 'Telegram tidak menerima pesan (kode HTTP %s): %s\n' "$kode" "${alasan//"$token"/***}" >&2
  return 1
}

pasang() {
  local folder sementara baru_token baru_chat
  ((EUID == 0)) || [[ -n ${INTEGRASI_TELEGRAM_ENV:-} ]] || gagal "Jalankan dengan sudo."
  [[ -t 0 ]] || gagal "Jalankan dari terminal, supaya token bisa diketik atau ditempel."
  read -rsp "Token bot Telegram (tidak tampil saat ditempel): " baru_token
  printf '\n'
  token_sah "$baru_token" || gagal "Bentuk token salah. Tidak ada yang disimpan."
  read -rp "Chat ID grup (angka, grup biasanya diawali -100): " baru_chat
  chat_sah "$baru_chat" || gagal "Chat ID harus angka. Tidak ada yang disimpan."
  folder=$(dirname "$BERKAS")
  [[ -d $folder ]] || install -d -m 700 "$folder"
  sementara=$(mktemp "$folder/.telegram.XXXXXX")
  printf 'TELEGRAM_BOT_TOKEN=%s\nTELEGRAM_CHAT_ID=%s\n' "$baru_token" "$baru_chat" >"$sementara"
  chmod 600 "$sementara"
  mv -f "$sementara" "$BERKAS"
  printf 'Disimpan di %s (mode 600). Lanjutkan dengan: sudo bash %s uji\n' "$BERKAS" "$0"
}

case ${1:-kirim} in
  pasang) pasang ;;
  periksa)
    muat
    printf 'Berkas Telegram terbaca dan bentuknya sah.\n'
    ;;
  uji)
    muat
    kirim "[SERVER] UJI alert dari server, $(TZ=Asia/Jakarta date '+%d-%m %H:%M WIB'). Tidak perlu tindakan." ||
      exit 1
    printf 'Pesan uji terkirim.\n'
    ;;
  kirim)
    muat
    pesan=$(cat)
    [[ -n $pesan ]] || gagal "Pesan kosong."
    kirim "$pesan" || exit 1
    ;;
  *) gagal "Perintah tidak dikenal: $1 (pilih pasang, periksa, uji, atau kosong untuk mengirim stdin)." ;;
esac
