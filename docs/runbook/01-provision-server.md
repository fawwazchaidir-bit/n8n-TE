# Runbook 01: Provision dan pengerasan server

Pelaksana: admin server yang ditunjuk pemilik. Semua langkah di server dijalankan
admin, bukan sesi AI (A-08). Hasil akhirnya: SSH hanya menerima kunci, firewall
hanya membuka 22, 80, dan 443, serta Docker siap dipakai untuk F0-3.

Repo ini public. Jangan tulis IP server, IP admin, atau isi `authorized_keys` di
repo, PR, issue, atau chat. Di runbook ini keduanya ditulis `<IP-SERVER>` dan
`<IP-ADMIN>`.

## Sebelum mulai

- [ ] VPS Hostinger di data center Indonesia: 2 vCPU, 8 GB RAM, 100 GB NVMe,
      Ubuntu 26.04 LTS polos tanpa template (A-01, A-02).
- [ ] Backup mingguan bawaan Hostinger aktif.
- [ ] DNS record A `n8n` dan `n8n-staging` mengarah ke IP VPS (A-03, dipakai di F0-3).
- [ ] Password manager siap untuk tiga rahasia: password root VPS, password sudo
      `ops`, dan passphrase kunci SSH.
- [ ] **Konsol darurat sudah dicoba.** Buka konsol web VPS di hPanel Hostinger dan
      pastikan bisa login sebagai root. Itu satu-satunya jalan masuk kalau SSH
      bermasalah. Jangan lanjut sebelum ini berhasil.

Perintah di langkah 1, 2, 3, 5, dan 6 berjalan di Terminal (Mac, Linux) maupun
PowerShell (Windows).

## 1. Buat kunci SSH di komputer admin

```bash
ssh-keygen -t ed25519 -f "$HOME/.ssh/integrasi_ops" -C ops-integrasi
```

Isi passphrase dan simpan di password manager. Berkas tanpa akhiran `.pub` adalah
kunci privat: jangan dikirim atau disalin ke mana pun.

## 2. Kirim kunci publik ke server

```bash
scp "$HOME/.ssh/integrasi_ops.pub" root@<IP-SERVER>:/root/ops.pub
```

Saat pertama tersambung, SSH menampilkan sidik jari server. Cocokkan dengan keluaran
perintah ini di konsol hPanel, baru jawab `yes`:

```bash
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
```

## 3. Sesi A: masuk sebagai root dan ambil repo

```bash
ssh root@<IP-SERVER>
```

**Jangan tutup sesi A sampai langkah 6 selesai.** Di dalam sesi A:

```bash
apt-get update && apt-get install -y git
```

```bash
git clone https://github.com/fawwazchaidir-bit/n8n-TE.git /opt/n8n-TE
```

```bash
git -C /opt/n8n-TE checkout <COMMIT-YANG-DIAUDIT>
```

`<COMMIT-YANG-DIAUDIT>` adalah commit yang dinyatakan layak di
`docs/audit/AUDIT-F0-2.md`.

## 4. Sesi A: pengerasan tahap 1

```bash
bash /opt/n8n-TE/infra/scripts/harden.sh --kunci-publik /root/ops.pub
```

Saat diminta, ketik password sudo baru untuk `ops` dua kali dan simpan di password
manager. Password ini hanya untuk `sudo`, bukan untuk login SSH.

Tahap 1 berakhir dengan pesan **SSH BELUM DIKUNCI**. Itu memang disengaja: root dan
password masih bisa dipakai sampai login `ops` dengan kunci terbukti berhasil.

## 5. Sesi B: masuk sebagai ops dengan kunci, lalu kunci SSH

Buka terminal baru di komputer admin:

```bash
ssh -i "$HOME/.ssh/integrasi_ops" -o IdentitiesOnly=yes ops@<IP-SERVER>
```

Di dalam sesi B:

```bash
sudo bash /opt/n8n-TE/infra/scripts/harden.sh
```

Harus muncul `Mengunci SSH`, lalu `Selesai`. Kalau tetap **SSH BELUM DIKUNCI**,
pastikan sesi ini memang masuk sebagai `ops` memakai kunci, bukan password.

## 6. Sesi C: buktikan masih bisa masuk

Buka terminal ketiga, ulangi perintah `ssh` dari langkah 5, lalu di dalamnya:

```bash
sudo -v
```

Kalau berhasil, baru tutup sesi A dan B. Dari komputer admin, pastikan juga login
password ditolak:

```bash
ssh -o PubkeyAuthentication=no -o PreferredAuthentications=password,keyboard-interactive root@<IP-SERVER>
```

Jawaban yang benar: `Permission denied (publickey).`

## 7. Reboot lalu verifikasi

Di sesi `ops`:

```bash
sudo reboot
```

Tunggu sekitar satu menit, masuk lagi dengan perintah langkah 5, lalu:

```bash
sudo bash /opt/n8n-TE/infra/scripts/verify-host.sh
```

Hasil yang benar: `HASIL: semua pemeriksaan lolos`. Kalau hanya "jam tersinkron"
yang gagal, tunggu beberapa menit lalu jalankan lagi.

## 8. Catat bukti di PR

Salin seluruh keluaran `verify-host.sh` ke bagian Bukti di PR F0-2. Keluarannya sudah
menyamarkan alamat IP. Jangan tambahkan tangkapan layar hPanel atau isi
`authorized_keys`.

## Kalau bermasalah

| Gejala | Langkah |
| --- | --- |
| Tidak bisa masuk lewat SSH sama sekali | Masuk lewat konsol hPanel sebagai root, lalu lihat bagian di bawah |
| `Connection refused` setelah beberapa kali gagal login | IP Anda diblokir fail2ban selama 10 menit. Tunggu, atau jalankan `fail2ban-client set sshd unbanip <IP-ADMIN>` di server |
| `Too many authentication failures` | Pakai `-i <kunci>` bersama `-o IdentitiesOnly=yes` seperti di langkah 5 |
| Kunci admin hilang atau harus diganti | Buat kunci baru (langkah 1), lewat konsol jalankan `harden.sh --kunci-publik`, lalu hapus baris kunci lama di `/home/ops/.ssh/authorized_keys` |

## Membatalkan perubahan

Jalankan sebagai root (konsol hPanel atau `sudo`). Hanya untuk pemulihan.

| Perubahan | Cara membatalkan |
| --- | --- |
| SSH dikunci | `rm /etc/ssh/sshd_config.d/00-integrasi.conf && systemctl restart ssh`. Login root dan password terbuka lagi, jadi segera kunci ulang |
| Firewall | `ufw disable` |
| fail2ban | `systemctl disable --now fail2ban` |
| Pembaruan otomatis | `systemctl disable --now unattended-upgrades apt-daily-upgrade.timer` |
| Zona waktu | `timedatectl set-timezone Etc/UTC` |
| Swap | `swapoff /swapfile`, hapus baris `/swapfile` di `/etc/fstab`, lalu `rm /swapfile` |
| Docker | `systemctl disable --now docker docker.socket` |
| User `ops` | `userdel -r ops`, hanya setelah ada jalan masuk lain |

## Catatan untuk paket berikutnya

- Port yang dipublikasikan Docker **melewati ufw**. Di F0-3 hanya Caddy yang boleh
  membuka port ke publik. Layanan lain tidak membuka port, atau hanya di `127.0.0.1`.
- Penerusan port SSH tetap aktif karena editor n8n dibuka lewat SSH tunnel (D-04).
- Menjalankan ulang `harden.sh` tidak memutakhirkan Docker. Versi yang terpasang
  dicatat lewat `verify-host.sh`.
