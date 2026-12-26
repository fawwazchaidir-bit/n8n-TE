#!/usr/bin/env bash
# Pengerasan VPS integrasi (paket F0-2). Aman dijalankan ulang.
# Cara pakai: docs/runbook/01-provision-server.md
#
# Login root dan password SSH baru dimatikan kalau skrip ini dijalankan oleh "ops"
# lewat sudo, dan log sshd membuktikan "ops" sudah pernah masuk memakai kunci yang
# terpasang. Sebelum bukti itu ada, semua langkah lain tetap dikerjakan.
set -euo pipefail
umask 022

readonly PENGGUNA=ops
readonly DROPIN_SSH=/etc/ssh/sshd_config.d/00-integrasi.conf
readonly SWAP_BERKAS=/swapfile
readonly SWAP_KIB=$((4 * 1024 * 1024))
readonly KUNCI_DOCKER=/etc/apt/keyrings/docker.asc
readonly SIDIK_DOCKER=9DC858229FC7DD38854AE2D88D81803C0EBFCD88
readonly URL_DOCKER=https://download.docker.com/linux/ubuntu
readonly PAKET_DOCKER=(docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin)

SKRIP=$(readlink -f "${BASH_SOURCE[0]}")
readonly SKRIP
readonly VERSI_DOCKER=${SKRIP%/scripts/*}/docker-versi.txt

info() { printf '==> %s\n' "$*"; }
gagal() {
  printf 'GAGAL: %s\n' "$*" >&2
  exit 1
}

pakai() {
  cat <<EOF
Cara pakai: sudo bash $SKRIP [--kunci-publik /jalur/ops.pub]

--kunci-publik  Berkas kunci PUBLIK SSH untuk user "$PENGGUNA". Wajib pada
                pemakaian pertama, selanjutnya boleh dikosongkan.
EOF
}

terpasang() {
  [[ $(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null || true) == installed ]]
}

apt_get() { apt-get -o DPkg::Lock::Timeout=600 "$@"; }

# DPkg::Lock::Timeout tidak berlaku untuk lock daftar paket, jadi "update" diulang sendiri
# selama pembaruan otomatis atau proses apt lain masih memegangnya (paling lama 10 menit).
perbarui_daftar_paket() {
  local percobaan keluaran
  for ((percobaan = 1; percobaan <= 60; percobaan++)); do
    if keluaran=$(apt_get update 2>&1); then
      printf '%s\n' "$keluaran"
      return 0
    fi
    if [[ $keluaran != *"Could not get lock"* ]]; then
      printf '%s\n' "$keluaran" >&2
      gagal "apt-get update gagal."
    fi
    info "apt sedang dipakai proses lain, dicoba lagi dalam 10 detik ($percobaan/60)"
    sleep 10
  done
  gagal "apt masih terkunci setelah 10 menit. Tunggu proses lain selesai, lalu jalankan ulang."
}

# Menulis stdin ke $1 (mode $2). Kode keluar 0 bila isi berubah, 1 bila sudah sama.
pasang_berkas() {
  local tujuan=$1 mode=$2 sementara
  sementara=$(mktemp) || gagal "mktemp"
  cat >"$sementara" || gagal "menulis berkas sementara"
  if cmp -s "$sementara" "$tujuan"; then
    rm -f "$sementara"
    return 1
  fi
  install -D -m "$mode" "$sementara" "$tujuan" || gagal "menulis $tujuan"
  rm -f "$sementara"
}

# Baris kunci publik dari sebuah berkas, tanpa komentar, baris kosong, dan CR.
baris_kunci() { tr -d '\r' <"$1" | grep -vE '^[[:space:]]*(#|$)' || true; }

periksa_berkas_kunci() {
  local berkas=$1 baris jumlah=0
  [[ -f $berkas ]] || gagal "Berkas kunci publik tidak ada: $berkas"
  if grep -q 'PRIVATE KEY' "$berkas"; then
    gagal "Itu kunci PRIVAT. Hapus dari server, buat pasangan kunci baru, lalu kirim berkas .pub."
  fi
  while IFS= read -r baris; do
    [[ $baris =~ ^(ssh-ed25519|ssh-rsa|ecdsa-sha2-[a-z0-9-]+|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com)[[:space:]] ]] ||
      gagal "Baris di $berkas bukan kunci publik tanpa opsi."
    ssh-keygen -l -f - <<<"$baris" >/dev/null 2>&1 || gagal "Ada kunci publik rusak di $berkas."
    jumlah=$((jumlah + 1))
  done < <(baris_kunci "$berkas")
  ((jumlah > 0)) || gagal "Tidak ada kunci publik di $berkas."
}

sidik_kunci_ssh() {
  [[ -s $1 ]] || return 0
  ssh-keygen -l -f "$1" 2>/dev/null | awk '{print $2}'
}

rumah_pengguna() { getent passwd "$PENGGUNA" | cut -d: -f6; }

siapkan_pengguna() {
  local berkas_kunci=$1 rumah otorisasi baris isi ditambah=0
  if ! id "$PENGGUNA" >/dev/null 2>&1; then
    info "Membuat user $PENGGUNA"
    useradd --create-home --shell /bin/bash "$PENGGUNA"
  fi
  usermod -aG sudo "$PENGGUNA"

  rumah=$(rumah_pengguna)
  otorisasi=$rumah/.ssh/authorized_keys
  chmod go-w "$rumah"
  install -d -m 700 -o "$PENGGUNA" -g "$PENGGUNA" "$rumah/.ssh"
  [[ -e $otorisasi ]] || install -m 600 -o "$PENGGUNA" -g "$PENGGUNA" /dev/null "$otorisasi"

  if [[ -n $berkas_kunci ]]; then
    while IFS= read -r baris; do
      isi=$(awk '{print $2}' <<<"$baris")
      # Baris berkomentar tidak dihitung sebagai kunci yang sudah terpasang.
      if ! grep -vE '^[[:space:]]*#' "$otorisasi" | grep -F -- "$isi" >/dev/null; then
        # Jangan menyambung ke baris terakhir yang tidak diakhiri baris baru.
        if [[ -s $otorisasi && -n $(tail -c 1 "$otorisasi") ]]; then
          printf '\n' >>"$otorisasi"
        fi
        printf '%s\n' "$baris" >>"$otorisasi"
        info "Kunci publik ditambahkan untuk $PENGGUNA"
        ditambah=$((ditambah + 1))
      fi
    done < <(baris_kunci "$berkas_kunci")
    ((ditambah > 0)) || info "Tidak ada kunci baru: isi $berkas_kunci sudah terpasang untuk $PENGGUNA"
  fi
  chown "$PENGGUNA:$PENGGUNA" "$otorisasi"
  chmod 600 "$otorisasi"
  [[ -n $(sidik_kunci_ssh "$otorisasi") ]] || gagal "$PENGGUNA belum punya kunci publik yang valid."

  # Password hanya dipakai untuk sudo. Login SSH tetap hanya dengan kunci.
  if [[ $(passwd -S "$PENGGUNA" | awk '{print $2}') != P ]]; then
    [[ -t 0 ]] || gagal "$PENGGUNA belum punya password sudo. Jalankan dari terminal interaktif."
    info "Buat password sudo untuk $PENGGUNA, lalu simpan di password manager."
    passwd "$PENGGUNA" || gagal "Password sudo belum dibuat. Jalankan ulang perintah yang sama."
  fi
}

pasang_paket_dasar() {
  info "Memasang paket dasar"
  perbarui_daftar_paket
  apt_get install -y --no-upgrade openssh-server ufw fail2ban python3-systemd \
    unattended-upgrades ca-certificates cron curl gnupg python3 tzdata openssl age rclone
}

atur_waktu() {
  local layanan
  info "Zona waktu Asia/Jakarta dan sinkron waktu"
  timedatectl set-timezone Asia/Jakarta
  if terpasang chrony; then
    layanan=chrony
  elif terpasang systemd-timesyncd; then
    layanan=systemd-timesyncd
  else
    apt_get install -y chrony
    layanan=chrony
  fi
  systemctl enable --now "$layanan"
}

swap_aktif_kib() { awk 'NR > 1 {jumlah += $3} END {print jumlah + 0}' /proc/swaps; }
swapfile_aktif() { awk -v b="$SWAP_BERKAS" 'NR > 1 && $1 == b {ada = 1} END {exit !ada}' /proc/swaps; }

atur_swap() {
  # Berkas swap 4 GB terbaca sedikit lebih kecil di /proc/swaps (halaman header).
  local cukup=$((SWAP_KIB - 1024))
  if (($(swap_aktif_kib) < cukup)); then
    info "Membuat swap 4 GB di $SWAP_BERKAS"
    if swapfile_aktif; then
      swapoff "$SWAP_BERKAS"
    fi
    rm -f "$SWAP_BERKAS"
    fallocate -l "${SWAP_KIB}KiB" "$SWAP_BERKAS"
    chmod 600 "$SWAP_BERKAS"
    mkswap "$SWAP_BERKAS" >/dev/null
    swapon "$SWAP_BERKAS"
  else
    info "Swap sudah cukup"
  fi
  if [[ -f $SWAP_BERKAS ]] && ! grep -qE "^${SWAP_BERKAS}[[:space:]]" /etc/fstab; then
    if [[ -s /etc/fstab && -n $(tail -c 1 /etc/fstab) ]]; then
      printf '\n' >>/etc/fstab
    fi
    printf '%s none swap sw 0 0\n' "$SWAP_BERKAS" >>/etc/fstab
  fi
}

atur_pembaruan_otomatis() {
  info "Pembaruan keamanan otomatis"
  pasang_berkas /etc/apt/apt.conf.d/20auto-upgrades 0644 <<'EOF' || true
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF
  systemctl enable --now unattended-upgrades apt-daily.timer apt-daily-upgrade.timer
}

sidik_gpg() {
  local rumah_gpg hasil
  rumah_gpg=$(mktemp -d)
  hasil=$(gpg --homedir "$rumah_gpg" --show-keys --with-colons "$1" 2>/dev/null |
    awk -F: '$1 == "pub" {utama = 1; next} $1 == "fpr" && utama {print $10; utama = 0}') || hasil=""
  rm -rf "$rumah_gpg"
  printf '%s' "$hasil"
}

# Menggabungkan rotasi log dan alamat bawaan port (D-29) ke daemon.json. "ip" hanya berlaku
# untuk bridge bawaan, "default-network-opts" untuk jaringan yang dibuat sesudahnya, jadi
# keduanya dipasang. Port yang alamatnya ditulis eksplisit (Caddy 0.0.0.0) tidak terpengaruh.
atur_daemon_docker() {
  local sementara status=0
  install -d -m 755 /etc/docker
  sementara=$(mktemp)
  python3 - "$sementara" <<'PY' || status=$?
import json, os, sys

asal = "/etc/docker/daemon.json"
lama = {}
if os.path.exists(asal) and os.path.getsize(asal):
    with open(asal) as f:
        lama = json.load(f)
baru = dict(lama)
baru["log-driver"] = "json-file"
baru["log-opts"] = {**lama.get("log-opts", {}), "max-size": "10m", "max-file": "5"}
baru["ip"] = "127.0.0.1"
jaringan = dict(lama.get("default-network-opts", {}))
jaringan["bridge"] = {
    **jaringan.get("bridge", {}),
    "com.docker.network.bridge.host_binding_ipv4": "127.0.0.1",
}
baru["default-network-opts"] = jaringan
if baru == lama:
    sys.exit(3)
with open(sys.argv[1], "w") as f:
    json.dump(baru, f, indent=2)
    f.write("\n")
PY
  case $status in
    0) install -m 0644 "$sementara" /etc/docker/daemon.json || gagal "Tidak bisa menulis /etc/docker/daemon.json." ;;
    3) ;;
    *) gagal "/etc/docker/daemon.json tidak bisa dibaca sebagai JSON." ;;
  esac
  rm -f "$sementara"
}

# Benar bila daemon.json ditulis sesudah Docker mulai jalan, termasuk oleh pemakaian skrip
# yang sebelumnya terputus.
docker_belum_memuat_konfigurasi() {
  local mulai
  mulai=$(systemctl show --timestamp=unix -p ActiveEnterTimestamp --value docker)
  (($(stat -c %Y /etc/docker/daemon.json) > ${mulai#@}))
}

# Baris "paket=versi" lengkap untuk rilis Ubuntu server ini.
versi_docker() {
  local akhiran
  akhiran=$(. /etc/os-release && printf '~ubuntu.%s~%s' "$VERSION_ID" "$VERSION_CODENAME")
  sed -n "s/^[a-z].*=.*/&$akhiran/p" "$VERSI_DOCKER"
}

pasang_docker() {
  local paket sementara nama_rilis arsitektur baris ada
  local -a versi
  info "Docker Engine dan plugin Compose dari repositori resmi"
  for paket in docker.io docker-compose docker-compose-v2 docker-doc podman-docker containerd runc; do
    if terpasang "$paket"; then
      gagal "Paket $paket bentrok dengan Docker resmi. Hapus dulu, lalu jalankan ulang."
    fi
  done

  if [[ ! -f $KUNCI_DOCKER || $(sidik_gpg "$KUNCI_DOCKER") != "$SIDIK_DOCKER" ]]; then
    sementara=$(mktemp)
    curl -fsSL "$URL_DOCKER/gpg" -o "$sementara"
    [[ $(sidik_gpg "$sementara") == "$SIDIK_DOCKER" ]] ||
      gagal "Sidik jari kunci repositori Docker tidak cocok. Jangan diteruskan."
    install -D -m 0644 "$sementara" "$KUNCI_DOCKER"
    rm -f "$sementara"
  fi

  nama_rilis=$(. /etc/os-release && printf '%s' "$VERSION_CODENAME")
  arsitektur=$(dpkg --print-architecture)
  pasang_berkas /etc/apt/sources.list.d/docker.sources 0644 <<EOF || true
Types: deb
URIs: $URL_DOCKER
Suites: $nama_rilis
Components: stable
Architectures: $arsitektur
Signed-By: $KUNCI_DOCKER
EOF

  # Ditulis sebelum Docker dipasang supaya berlaku sejak pertama kali jalan.
  atur_daemon_docker

  perbarui_daftar_paket
  mapfile -t versi < <(versi_docker)
  ((${#versi[@]} == ${#PAKET_DOCKER[@]})) || gagal "$VERSI_DOCKER tidak memuat ${#PAKET_DOCKER[@]} paket."
  # --no-upgrade: paket yang sudah terpasang tidak disentuh, jadi menjalankan ulang skrip
  # tidak memutakhirkan Docker diam-diam. Yang belum ada dipasang dengan versi terkunci.
  apt_get install -y --no-upgrade "${versi[@]}"
  apt-mark hold "${PAKET_DOCKER[@]}" >/dev/null
  for baris in "${versi[@]}"; do
    ada=$(dpkg-query -W -f='${Version}' "${baris%%=*}")
    [[ $ada == "${baris#*=}" ]] ||
      info "PERHATIAN: ${baris%%=*} terpasang $ada, yang dikunci ${baris#*=}. Lihat runbook 02, Memutakhirkan Docker Engine."
  done
  systemctl enable --now docker

  if docker_belum_memuat_konfigurasi; then
    info "Pengaturan Docker berubah, Docker dimulai ulang (container ikut dimulai ulang)"
    # Docker menolak restart sesudah tiga kali dalam semenit sampai hitungannya dibersihkan.
    systemctl reset-failed docker.service docker.socket 2>/dev/null || true
    systemctl restart docker
  fi
}

pastikan_ssh_di_port_22() {
  local daftar
  install -d -m 755 /run/sshd
  daftar=$(sshd -T | awk '$1 == "port" {print $2}' | sort -u | paste -sd ' ')
  [[ $daftar == 22 ]] || gagal "sshd memakai port: $daftar. Firewall hanya membuka 22, jadi dibatalkan."
  [[ -n $(ss -Htln 'sport = :22') ]] || gagal "Tidak ada yang mendengarkan di port 22. Firewall dibatalkan."
}

atur_firewall() {
  info "Firewall: 22, 80, dan 443 terbuka, sisanya ditolak"
  pastikan_ssh_di_port_22
  ufw default deny incoming >/dev/null
  ufw default allow outgoing >/dev/null
  ufw allow 22/tcp >/dev/null
  ufw allow 80/tcp >/dev/null
  ufw allow 443/tcp >/dev/null
  ufw --force enable >/dev/null
}

atur_fail2ban() {
  info "fail2ban untuk SSH"
  pasang_berkas /etc/fail2ban/jail.d/integrasi.local 0644 <<'EOF' || true
# Dikelola infra/scripts/harden.sh. Batas ban memakai nilai bawaan Ubuntu.
# mode = aggressive: di server yang hanya menerima kunci, mode bawaan tidak menghitung
# percobaan ke root dengan kunci salah.
[sshd]
enabled = true
backend = systemd
mode = aggressive
EOF
  systemctl enable fail2ban
  # Selalu dimulai ulang supaya yang berjalan sama dengan berkas di disk, juga setelah
  # pemakaian skrip yang terputus. Daftar blokir tersimpan dan dipasang lagi.
  systemctl restart fail2ban
}

isi_dropin_ssh() {
  cat <<'EOF'
# Dikelola infra/scripts/harden.sh (paket F0-2, keputusan D-04).
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
AuthenticationMethods publickey
MaxAuthTries 3
EOF
}

# Nilai yang benar-benar dipakai sshd, untuk root dan user ops, dari loopback dan dari luar
# (192.0.2.1 alamat contoh), supaya blok Match tidak lolos.
ssh_sudah_terkunci() {
  local siapa asal hasil nilai
  for siapa in root "$PENGGUNA"; do
    for asal in 127.0.0.1 192.0.2.1; do
      hasil=$(sshd -T -C "user=$siapa,host=localhost,addr=$asal") || return 1
      for nilai in 'permitrootlogin no' 'passwordauthentication no' \
        'kbdinteractiveauthentication no' 'pubkeyauthentication yes' \
        'authenticationmethods publickey' 'maxauthtries 3'; do
        grep -qx -- "$nilai" <<<"$hasil" || return 1
      done
    done
  done
}

ops_sudah_terbukti_masuk() {
  local catatan sidik
  [[ ${SUDO_USER:-} == "$PENGGUNA" ]] || return 1
  catatan=$(journalctl -q --no-pager -o cat _COMM=sshd-session _COMM=sshd 2>/dev/null |
    grep -F "Accepted publickey for $PENGGUNA from " || true)
  [[ -n $catatan ]] || return 1
  while IFS= read -r sidik; do
    if grep -qF -- "$sidik" <<<"$catatan"; then
      return 0
    fi
  done < <(sidik_kunci_ssh "$(rumah_pengguna)/.ssh/authorized_keys")
  return 1
}

kunci_ssh() {
  local cadangan ada=0
  install -d -m 755 /run/sshd
  if cmp -s <(isi_dropin_ssh) "$DROPIN_SSH" && ssh_sudah_terkunci; then
    # sshd yang sedang jalan bisa masih memakai konfigurasi lama bila pemakaian sebelumnya
    # terputus setelah menulis berkas.
    sshd -t || gagal "Konfigurasi sshd tidak lolos uji (sshd -t)."
    systemctl try-reload-or-restart ssh || gagal "sshd gagal dimuat ulang."
    info "SSH sudah terkunci"
    return 0
  fi
  if ! ops_sudah_terbukti_masuk; then
    return 1
  fi

  info "Mengunci SSH: hanya kunci, tanpa root, tanpa password"
  cadangan=$(mktemp) || gagal "mktemp"
  if [[ -f $DROPIN_SSH ]]; then
    cp -p "$DROPIN_SSH" "$cadangan"
    ada=1
  fi
  kembalikan() {
    if ((ada)); then
      cp -p "$cadangan" "$DROPIN_SSH"
    else
      rm -f "$DROPIN_SSH"
    fi
    rm -f "$cadangan"
    systemctl try-reload-or-restart ssh || true
  }

  # Jangan memakai "install /dev/stdin": install bawaan Ubuntu 26.04 gagal bila berkas
  # tujuan sudah ada.
  pasang_berkas "$DROPIN_SSH" 0644 < <(isi_dropin_ssh) || true
  if ! sshd -t || ! ssh_sudah_terkunci; then
    kembalikan
    gagal "Konfigurasi SSH tidak berlaku seperti seharusnya. Sudah dikembalikan."
  fi
  if ! systemctl try-reload-or-restart ssh ||
    [[ -z $(ssh-keyscan -T 10 -p 22 127.0.0.1 2>/dev/null) ]]; then
    kembalikan
    gagal "sshd tidak menjawab setelah dimuat ulang. Sudah dikembalikan."
  fi
  rm -f "$cadangan"
}

main() {
  local berkas_kunci=""
  while (($#)); do
    case $1 in
      --kunci-publik)
        (($# >= 2)) || gagal "--kunci-publik butuh jalur berkas."
        berkas_kunci=$2
        shift 2
        ;;
      -h | --help)
        pakai
        return 0
        ;;
      *) gagal "Argumen tidak dikenal: $1" ;;
    esac
  done

  # Semua prasyarat diperiksa sebelum ada yang diubah.
  ((EUID == 0)) || gagal "Jalankan dengan sudo atau sebagai root."
  [[ $(. /etc/os-release && printf '%s %s' "$ID" "$VERSION_ID") == "ubuntu 26.04" ]] ||
    gagal "Skrip ini hanya untuk Ubuntu 26.04 LTS (A-02)."
  command -v sshd >/dev/null || gagal "openssh-server tidak ada."
  if [[ -n $berkas_kunci ]]; then
    periksa_berkas_kunci "$berkas_kunci"
  elif ! id "$PENGGUNA" >/dev/null 2>&1 ||
    [[ -z $(sidik_kunci_ssh "$(rumah_pengguna)/.ssh/authorized_keys") ]]; then
    gagal "$PENGGUNA belum punya kunci. Tambahkan --kunci-publik /jalur/ops.pub."
  fi

  export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l
  siapkan_pengguna "$berkas_kunci"
  pasang_paket_dasar
  atur_waktu
  atur_swap
  atur_pembaruan_otomatis
  pasang_docker
  atur_firewall
  atur_fail2ban

  if kunci_ssh; then
    info "Selesai. Sebelum menutup sesi ini, buka sesi SSH baru dan pastikan masih bisa masuk."
    info "Lanjutkan dengan verify-host.sh."
  elif ssh_sudah_terkunci; then
    info "Konfigurasi SSH sudah menolak root dan password, tetapi $DROPIN_SSH berbeda dari versi skrip ini."
    info "Untuk memperbaruinya, jalankan dengan sudo dari sesi SSH $PENGGUNA yang masuk memakai kunci."
  else
    cat <<EOF

SSH BELUM DIKUNCI. Login root dan password masih diizinkan.
Langkah berikutnya, tanpa menutup sesi ini:
  1. Dari komputer Anda: ssh -i <kunci-privat> -o IdentitiesOnly=yes $PENGGUNA@<IP-server>
  2. Di sesi itu jalankan: sudo bash $SKRIP
EOF
  fi
  if [[ -e /var/run/reboot-required ]]; then
    info "Server perlu reboot untuk menyelesaikan pembaruan. Lakukan setelah verifikasi."
  fi
}

main "$@"
