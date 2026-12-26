#!/usr/bin/env bash
# Verifikasi VPS integrasi setelah harden.sh (paket F0-2).
# Cara pakai: sudo bash infra/scripts/verify-host.sh
#
# Keluarannya ditempel sebagai bukti di PR (repo public): alamat IP disamarkan dan
# isi authorized_keys tidak pernah dicetak. Satu-satunya perubahan sementara adalah
# kunci uji di authorized_keys root, yang dikembalikan saat skrip selesai.
set -euo pipefail

readonly PENGGUNA=ops
jumlah_gagal=0

bagian() { printf '\n== %s\n' "$*"; }
ok() { printf 'OK     %s\n' "$*"; }
tidak() {
  printf 'GAGAL  %s\n' "$*"
  jumlah_gagal=$((jumlah_gagal + 1))
}
# cek "keterangan" perintah...
cek() {
  local keterangan=$1
  shift
  if "$@"; then ok "$keterangan"; else tidak "$keterangan"; fi
}
sama() { [[ $1 == "$2" ]]; }

# Menyamarkan alamat IPv4 dan IPv6, termasuk bentuk ringkas (::). Jam seperti 08:00:00 dan
# nama seperti APT::Periodic tidak ikut.
saring() {
  sed -E \
    -e 's/([0-9]{1,3}\.){3}[0-9]{1,3}/***/g' \
    -e 's/([0-9A-Fa-f]{1,4}:){4,7}[0-9A-Fa-f]{1,4}/***/g' \
    -e 's/(^|[^0-9A-Za-z_:])(([0-9A-Fa-f]{1,4}:){0,6}[0-9A-Fa-f]{1,4})?::(([0-9A-Fa-f]{1,4}:){0,6}[0-9A-Fa-f]{1,4})?/\1***/g'
}

if ((EUID != 0)); then
  echo "Jalankan dengan sudo." >&2
  exit 2
fi
# Pesan galat juga disamarkan karena ikut tersalin ke bukti.
exec 2> >(saring >&2)

skrip_dir=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
versi=$(git -C "$skrip_dir" rev-parse --short HEAD 2>/dev/null || echo "tidak diketahui")
if [[ -n $(git -C "$skrip_dir" status --porcelain 2>/dev/null || true) ]]; then
  versi="$versi (ada perubahan lokal)"
fi
# shellcheck disable=SC1091
printf 'verify-host.sh | %s | %s | commit %s\n' "$(date -Iseconds)" "$(. /etc/os-release && echo "$PRETTY_NAME")" "$versi"

bagian "1. User $PENGGUNA"
if id "$PENGGUNA" >/dev/null 2>&1; then
  otorisasi=$(getent passwd "$PENGGUNA" | cut -d: -f6)/.ssh/authorized_keys
  cek "user $PENGGUNA anggota grup sudo" grep -qw sudo <<<"$(id -nG "$PENGGUNA")"
  cek "password sudo sudah dibuat" sama "$(passwd -S "$PENGGUNA" | awk '{print $2}')" P
  jumlah_kunci=0
  if [[ -s $otorisasi ]]; then
    jumlah_kunci=$(ssh-keygen -l -f "$otorisasi" 2>/dev/null | wc -l || true)
  fi
  cek "kunci publik terpasang: $jumlah_kunci" test "$jumlah_kunci" -ge 1
else
  tidak "user $PENGGUNA tidak ada"
fi

bagian "2. SSH: konfigurasi efektif"
install -d -m 755 /run/sshd
for siapa in root "$PENGGUNA"; do
  efektif=$(sshd -T -C "user=$siapa,host=localhost,addr=127.0.0.1" || true)
  # 192.0.2.1 alamat contoh, mewakili koneksi dari luar server.
  dari_luar=$(sshd -T -C "user=$siapa,host=localhost,addr=192.0.2.1" || true)
  for nilai in 'permitrootlogin no' 'passwordauthentication no' 'kbdinteractiveauthentication no' \
    'authenticationmethods publickey' 'maxauthtries 3'; do
    cek "$siapa: $nilai" sama "$(grep -cx -- "$nilai" <<<"$efektif"$'\n'"$dari_luar" || true)" 2
  done
done
# Editor n8n hanya dibuka lewat SSH tunnel (D-04), jadi penerusan port harus tetap hidup.
tunnel=$(sshd -T -C "user=$PENGGUNA,host=localhost,addr=192.0.2.1" || true)
for nilai in 'allowtcpforwarding yes' 'disableforwarding no'; do
  cek "$PENGGUNA: $nilai (SSH tunnel)" grep -qx -- "$nilai" <<<"$tunnel"
done
jumlah_match=$(cat /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf 2>/dev/null |
  grep -ciE '^[[:space:]]*match[[:space:]]' || true)
cek "tidak ada blok Match yang bisa melonggarkan aturan di atas" sama "$jumlah_match" 0

bagian "3. SSH: uji login langsung ke sshd server ini"
readonly OPSI_SSH=(-F /dev/null -p 22 -o BatchMode=yes -o ConnectTimeout=10 -o LogLevel=ERROR
  -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null)
pesan_ssh=""

# Menjalankan ssh ke 127.0.0.1. sshd menahan sumber yang baru saja gagal login
# (PerSourcePenalties), jadi jawaban selain "Permission denied" dicoba lagi.
coba_masuk() {
  local percobaan
  for percobaan in 1 2 3; do
    if pesan_ssh=$(ssh "${OPSI_SSH[@]}" "$@" true 2>&1); then
      return 0
    fi
    [[ $pesan_ssh == *"Permission denied"* ]] && return 1
    ((percobaan < 3)) && sleep 30
  done
  return 1
}

uji_tanpa_kunci() {
  local siapa=$1
  if coba_masuk -o PubkeyAuthentication=no -o PreferredAuthentications=password,keyboard-interactive \
    "$siapa@127.0.0.1"; then
    tidak "$siapa tanpa kunci BISA masuk"
  elif [[ $pesan_ssh == *"Permission denied (publickey)"* ]]; then
    ok "$siapa tanpa kunci (password saja) ditolak, server hanya menawarkan publickey"
  else
    tidak "$siapa tanpa kunci: jawaban server tidak seperti seharusnya: $(tail -n 1 <<<"$pesan_ssh" | saring)"
  fi
}

uji_tanpa_kunci root
uji_tanpa_kunci "$PENGGUNA"

# Kunci sah dipasang sementara di root. Kalau root masih boleh login, uji ini tembus.
sementara=$(mktemp -d)
auth_root=/root/.ssh/authorized_keys
ada_dir_root=0
ada_auth_root=0
[[ -d /root/.ssh ]] && ada_dir_root=1
if [[ -e $auth_root ]]; then
  ada_auth_root=1
  cp -p "$auth_root" "$sementara/authorized_keys.asli"
fi
pulihkan_root() {
  if ((ada_auth_root)); then
    cp -p "$sementara/authorized_keys.asli" "$auth_root"
  else
    rm -f "$auth_root"
    ((ada_dir_root)) || rmdir /root/.ssh 2>/dev/null || true
  fi
  rm -rf "$sementara"
}
trap pulihkan_root EXIT
# Sinyal diubah jadi exit biasa supaya pemulihan di atas pasti jalan.
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
ssh-keygen -q -t ed25519 -N '' -C verify-host-sementara -f "$sementara/kunci"
install -d -m 700 /root/.ssh
{
  printf '\n'
  cat "$sementara/kunci.pub"
} >>"$auth_root"
chmod 600 "$auth_root"
mulai=$(date +%s)
if coba_masuk -i "$sementara/kunci" -o IdentitiesOnly=yes root@127.0.0.1; then
  tidak "root dengan kunci sah BISA masuk"
else
  sleep 1
  catatan=$(journalctl -q --no-pager -o cat -u ssh.service --since "@$mulai" 2>/dev/null || true)
  if [[ $catatan == *"ROOT LOGIN REFUSED"* ]]; then
    ok "root dengan kunci sah ditolak (catatan sshd: ROOT LOGIN REFUSED)"
  else
    tidak "root ditolak, tetapi catatan sshd tidak menyebut ROOT LOGIN REFUSED"
  fi
fi
pulihkan_root
trap - EXIT HUP INT TERM

bagian "4. Firewall (ufw)"
status_ufw=$(ufw status verbose || true)
saring <<<"$status_ufw"
cek "ufw aktif" grep -qx 'Status: active' <<<"$status_ufw"
cek "koneksi masuk ditolak secara bawaan" grep -q '^Default: deny (incoming)' <<<"$status_ufw"
aturan=$(ufw show added | grep '^ufw ' | sort || true)
harapan=$(printf 'ufw allow %s/tcp\n' 22 443 80 | sort)
cek "aturan izin hanya 22, 80, dan 443 (tcp)" sama "$aturan" "$harapan"

bagian "5. fail2ban"
cek "layanan fail2ban aktif" systemctl is-active --quiet fail2ban
if status_jail=$(fail2ban-client status sshd 2>/dev/null); then
  ok "jail sshd aktif; $(awk -F'\t' '/Total failed|Currently banned/ {sub(/^.*- /, "", $1); printf "%s %s  ", $1, $2}' <<<"$status_jail")"
  # Mode bawaan tidak menghitung kunci salah ke root. Pola ini hanya ada di mode aggressive.
  cek "jail sshd yang berjalan memakai mode aggressive" \
    grep -q 'Did not receive identification string' <<<"$(fail2ban-client get sshd failregex 2>/dev/null)"
else
  tidak "jail sshd tidak aktif"
fi

bagian "6. Pembaruan keamanan otomatis"
otomatis="" daftar="" harian=""
eval "$(apt-config shell otomatis APT::Periodic::Unattended-Upgrade \
  daftar APT::Periodic::Update-Package-Lists harian APT::Periodic::Enable)"
cek "APT::Periodic::Unattended-Upgrade = 1" sama "$otomatis" 1
cek "APT::Periodic::Update-Package-Lists = 1" sama "$daftar" 1
cek "tugas harian apt tidak dimatikan (APT::Periodic::Enable)" test "$harian" != 0
for timer in apt-daily.timer apt-daily-upgrade.timer; do
  cek "$timer menyala sekarang" systemctl is-active --quiet "$timer"
  cek "$timer menyala setelah reboot" systemctl is-enabled --quiet "$timer"
done
cek "paket unattended-upgrades terpasang" \
  sama "$(dpkg-query -W -f='${db:Status-Status}' unattended-upgrades 2>/dev/null || true)" installed

bagian "7. Waktu (timedatectl)"
timedatectl | saring
cek "zona waktu Asia/Jakarta" sama "$(timedatectl show -p Timezone --value)" Asia/Jakarta
cek "jam tersinkron (NTP)" sama "$(timedatectl show -p NTPSynchronized --value)" yes

bagian "8. Swap"
swap_kib=$(awk 'NR > 1 {jumlah += $3} END {print jumlah + 0}' /proc/swaps)
cek "swap aktif ${swap_kib} KiB (minimal 4 GB)" test "$swap_kib" -ge $((4 * 1024 * 1024 - 1024))
cek "swap terpasang otomatis setelah reboot (/etc/fstab)" grep -qE '^[^#]+[[:space:]]swap[[:space:]]' /etc/fstab

bagian "9. Docker"
if command -v docker >/dev/null; then
  printf 'Docker Engine %s\n' "$(docker version --format '{{.Server.Version}}' 2>/dev/null || echo '?')"
  docker compose version 2>/dev/null || true
  cek "layanan docker aktif" systemctl is-active --quiet docker
  cek "docker menyala otomatis setelah reboot" systemctl is-enabled --quiet docker
  cek "log driver json-file" sama "$(docker info --format '{{.LoggingDriver}}' 2>/dev/null || true)" json-file
  cek "rotasi log max-size 10m, max-file 5" python3 -c '
import json, sys
opsi = json.load(open("/etc/docker/daemon.json")).get("log-opts", {})
sys.exit(0 if (opsi.get("max-size"), opsi.get("max-file")) == ("10m", "5") else 1)'
  mulai_docker=$(systemctl show --timestamp=unix -p ActiveEnterTimestamp --value docker)
  mulai_docker=${mulai_docker#@}
  cek "daemon.json: port tanpa alamat diikat ke 127.0.0.1 (D-29)" python3 -c '
import json, sys
d = json.load(open("/etc/docker/daemon.json"))
opsi = d.get("default-network-opts", {}).get("bridge", {})
ok = d.get("ip") == "127.0.0.1" and opsi.get("com.docker.network.bridge.host_binding_ipv4") == "127.0.0.1"
sys.exit(0 if ok else 1)'
  # shellcheck disable=SC1091
  akhiran=$(. /etc/os-release && printf '~ubuntu.%s~%s' "$VERSION_ID" "$VERSION_CODENAME")
  while IFS='=' read -r paket mau; do
    [[ $paket =~ ^[a-z] ]] || continue
    ada=$(dpkg-query -W -f='${Version} ${db:Status-Want}' "$paket" 2>/dev/null || true)
    printf '%s %s\n' "$paket" "${ada:-tidak terpasang}"
    cek "$paket terkunci di $mau (D-29)" sama "$ada" "$mau$akhiran hold"
  done <"$skrip_dir/../docker-versi.txt"
  cek "docker sudah memuat daemon.json terbaru" \
    test "$(stat -c %Y /etc/docker/daemon.json 2>/dev/null || echo 9999999999)" -le "${mulai_docker:-0}"
else
  tidak "docker tidak terpasang"
fi

bagian "10. Port TCP yang mendengarkan selain di loopback"
terbuka=$(ss -Htln | awk '$4 !~ /^(127\.|\[::1\]|\[::ffff:127\.)/ {n = split($4, a, ":"); print a[n]}' |
  sort -nu | paste -sd ' ')
printf 'port: %s\n' "${terbuka:-tidak ada}"
liar=""
for port in $terbuka; do
  [[ $port == 22 || $port == 80 || $port == 443 ]] || liar="$liar $port"
done
cek "hanya 22, 80, atau 443${liar:+ (tidak diharapkan:$liar)}" test -z "$liar"

bagian "11. Catatan"
if [[ -e /var/run/reboot-required ]]; then
  echo "Server perlu reboot untuk menyelesaikan pembaruan."
else
  echo "Tidak perlu reboot."
fi

if ((jumlah_gagal > 0)); then
  printf '\nHASIL: %d pemeriksaan GAGAL\n' "$jumlah_gagal"
  exit 1
fi
printf '\nHASIL: semua pemeriksaan lolos\n'
