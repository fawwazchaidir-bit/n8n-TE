# Runbook 01: Provision dan pengerasan server

Pelaksana: admin server yang ditunjuk pemilik. Semua langkah di server dijalankan
admin, bukan sesi AI (A-08). Hasil akhirnya: SSH hanya menerima kunci, firewall
hanya membuka 22, 80, dan 443, serta Docker siap dipakai untuk F0-3.

Repo ini public. Jangan tulis IP server, IP admin, atau isi `authorized_keys` di
repo, PR, issue, atau chat. Di runbook ini keduanya ditulis `<IP-SERVER>` dan
`<IP-ADMIN>`.

## Sebelum mulai

- [ ] VPS Hostinger di data center Malaysia (D-65): 2 vCPU, 8 GB RAM, 100 GB NVMe,
      Ubuntu 26.04 LTS polos tanpa template (A-01, A-02).
- [ ] Backup mingguan bawaan Hostinger aktif.
- [ ] DNS record A `n8n` dan `n8n-staging` mengarah ke IP VPS (A-03, dipakai di F0-3).
- [ ] Password manager siap untuk tiga rahasia: password root VPS, password sudo
      `ops`, dan passphrase kunci SSH.
- [ ] Password root VPS diketahui. Kalau ragu, atur ulang di halaman VPS di hPanel.
- [ ] **Konsol darurat sudah dicoba.** Buka terminal browser (Web console) VPS di
      hPanel dan pastikan bisa masuk sebagai root. Jangan lanjut sebelum berhasil.

Tentang konsol darurat: terminal browser Hostinger biasanya masuk otomatis lewat SSH
sebagai root. Cara itu **ditolak** setelah langkah 5. Jalan darurat sesudahnya adalah
konsol serial di terminal yang sama, yang meminta username dan password. Menurut
dokumentasi Hostinger, terminal beralih ke konsol serial bila sambungan SSH gagal.
Kalau muncul pesan `serial0`, tekan Enter beberapa kali sampai ada prompt login.
Perilaku ini belum bisa diuji developer, jadi langkah 6 wajib mengujinya.

Perintah yang dijalankan di komputer admin berjalan di Terminal (Mac, Linux) maupun
PowerShell (Windows).

## 1. Buat kunci SSH di komputer admin

```bash
ssh-keygen -t ed25519 -f "$HOME/.ssh/integrasi_ops" -C ops-integrasi
```

Isi passphrase dan simpan di password manager. Berkas tanpa akhiran `.pub` adalah
kunci privat: jangan dikirim atau disalin ke mana pun.

## 2. Kirim kunci publik ke server

```bash
scp -o HostKeyAlgorithms=ssh-ed25519 "$HOME/.ssh/integrasi_ops.pub" root@<IP-SERVER>:/root/ops.pub
```

Saat pertama tersambung, SSH menampilkan sidik jari server. Cocokkan dengan keluaran
perintah ini di konsol hPanel, baru jawab `yes`. Jalankan di konsol:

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

Pastikan kunci publik dari langkah 2 sudah sampai:

```bash
ssh-keygen -l -f /root/ops.pub
```

Harus muncul satu baris berisi `SHA256:` dan `ops-integrasi`. Kalau jawabannya
`No such file or directory` atau `is not a public key file`, ulangi langkah 2 di terminal
komputer admin, bukan di dalam sesi server.

## 4. Sesi A: pengerasan tahap 1

```bash
bash /opt/n8n-TE/infra/scripts/harden.sh --kunci-publik /root/ops.pub
```

Saat diminta, ketik password sudo baru untuk `ops` dua kali dan simpan di password
manager. Password ini dipakai untuk `sudo` dan untuk login di konsol serial, bukan
untuk login SSH. Kalau dua ketikan tidak sama, skrip berhenti dengan `GAGAL`. Jalankan
ulang perintah yang sama.

Kalau apt sedang dipakai pembaruan otomatis (sering terjadi di VPS yang baru menyala),
skrip menulis `apt sedang dipakai proses lain` dan menunggu sendiri sampai 10 menit.

Kalau sesi A mendadak membeku di akhir tahap ini, IP Anda kemungkinan diblokir
fail2ban karena beberapa kali salah password sebelumnya. Tunggu 10 menit, masuk lagi,
dan jalankan ulang perintah yang sama.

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

**Sebelum menutup sesi A, uji lagi konsol darurat.** Buka terminal browser di hPanel.
Di konsol serial, masuk sebagai `ops` dengan password sudo, lalu jalankan `sudo -v`.
Kalau konsol tidak bisa dipakai, jangan tutup sesi A dan laporkan ke pemilik.

Kalau SSH dan konsol sama-sama berhasil, tutup sesi A dan B. Dari komputer admin,
pastikan juga login password ditolak:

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
| Tidak bisa masuk lewat SSH sama sekali | Masuk lewat konsol serial sebagai `ops`, lalu lihat "Membatalkan perubahan" atau "Mengganti kunci admin". Kalau konsol serial juga tidak bisa, hPanel punya Reset SSH configuration (belum diuji developer; sesudahnya periksa dan kunci ulang) |
| `Connection reset by peer` atau `kex_exchange_identification` setelah salah login | sshd menahan sementara. Berhenti mencoba dan tunggu 1 sampai 10 menit |
| `Connection refused` setelah beberapa kali gagal login | IP Anda diblokir fail2ban selama 10 menit. Tunggu, atau di server lihat daftarnya dengan `sudo fail2ban-client status sshd` lalu `sudo fail2ban-client set sshd unbanip <IP-ADMIN>` |
| `Too many authentication failures` | Pakai `-i <kunci>` bersama `-o IdentitiesOnly=yes` seperti di langkah 5 |
| `Could not get lock /var/lib/apt/lists/lock` | Proses apt lain masih jalan. Tunggu beberapa menit, lalu ulangi perintah yang sama. Jangan hapus berkas lock atau mematikan prosesnya |
| Skrip berhenti dengan `dpkg was interrupted` | Jalankan `dpkg --configure -a` (di sesi `ops` pakai `sudo`), lalu ulangi skrip |
| Lupa password sudo `ops` | Atur ulang password root di hPanel, masuk konsol serial sebagai root, jalankan `passwd ops` (belum diuji developer; bila tidak berhasil, jangan tutup sesi yang masih terbuka dan laporkan ke pemilik) |
| `verify-host.sh` gagal di "hanya 22, 80, atau 443" | Cari programnya dengan `sudo ss -tlnp`, lalu laporkan ke pemilik. Jangan menambah aturan firewall |
| Kunci admin hilang atau harus diganti | Ikuti bagian di bawah |

## Mengganti kunci admin

Jangan menimpa kunci yang sedang dipakai, dan jangan mencabutnya sebelum kunci baru
terbukti. Ganti dua nama ini di semua perintah di bawah:

- `<KUNCI-LAMA>`: berkas kunci yang sekarang dipakai. Sebelum penggantian pertama,
  namanya `integrasi_ops`.
- `<KUNCI-BARU>`: nama yang belum pernah dipakai, misalnya `integrasi_ops_2027_03`.

1. Di komputer admin, buat kunci baru:

```bash
ssh-keygen -t ed25519 -f "$HOME/.ssh/<KUNCI-BARU>" -C ops-integrasi
```

   Kalau muncul `Overwrite (y/n)?`, jawab `n` dan pilih nama lain.

2. Kirim kunci publiknya. Pilih salah satu.

   Kunci lama masih bisa dipakai, jalankan di komputer admin:

```bash
scp -i "$HOME/.ssh/<KUNCI-LAMA>" -o IdentitiesOnly=yes "$HOME/.ssh/<KUNCI-BARU>.pub" ops@<IP-SERVER>:ops-baru.pub
```

   Kunci lama hilang: tampilkan dulu isi kunci publik baru di komputer admin.

```bash
cat "$HOME/.ssh/<KUNCI-BARU>.pub"
```

   Lalu masuk konsol serial sebagai `ops`, jalankan perintah ini, tempel baris tadi,
   tekan Enter, lalu Ctrl-D:

```bash
cat > ~/ops-baru.pub
```

3. Di server, sebagai `ops`:

```bash
sudo bash /opt/n8n-TE/infra/scripts/harden.sh --kunci-publik /home/ops/ops-baru.pub
```

   Harus muncul `Kunci publik ditambahkan`. Kalau muncul `Tidak ada kunci baru`,
   berkas yang dikirim masih kunci lama.

4. Dari terminal baru di komputer admin, masuk dengan kunci baru, lalu jalankan
   `sudo -v`:

```bash
ssh -i "$HOME/.ssh/<KUNCI-BARU>" -o IdentitiesOnly=yes ops@<IP-SERVER>
```

5. Hanya setelah langkah 4 berhasil: di sesi itu, ganti seluruh daftar kunci dengan
   kunci baru. Perintah ini **mencabut semua kunci lain**. Biarkan sesi ini dan sesi
   yang dipakai di langkah 3 tetap terbuka sampai kunci baru teruji lagi di langkah 6.

```bash
tr -d '\r' < ~/ops-baru.pub > ~/.ssh/authorized_keys
```

```bash
ssh-keygen -l -f ~/.ssh/authorized_keys
```

   Harus tepat satu baris, dengan sidik jari yang sama seperti keluaran perintah ini di
   komputer admin:

```bash
ssh-keygen -l -f "$HOME/.ssh/<KUNCI-BARU>.pub"
```

6. Ulangi langkah 4 sekali lagi, lalu bersihkan berkas sisa di server:

```bash
sudo rm -f /root/ops.pub /home/ops/ops-baru.pub
```

Catat di password manager bahwa kunci aktif sekarang `<KUNCI-BARU>`. Semua perintah
`ssh` dan `scp` di runbook ini memakai nama itu, bukan lagi nama lama.

## Membatalkan perubahan

Jalankan sebagai root (konsol hPanel atau `sudo`). Hanya untuk pemulihan.

| Perubahan | Cara membatalkan |
| --- | --- |
| SSH dikunci | `rm /etc/ssh/sshd_config.d/00-integrasi.conf && systemctl restart ssh`. Login root dan password terbuka lagi. Kunci ulang dengan `sudo bash /opt/n8n-TE/infra/scripts/harden.sh` sebagai `ops`, hanya setelah kunci `ops` terbukti bisa dipakai, lalu uji dengan langkah 6. Dari sesi root skrip tidak akan mengunci |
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
- Versi Docker dikunci di `infra/docker-versi.txt` (D-29). Menjalankan ulang `harden.sh`
  tidak memutakhirkannya. Cara memutakhirkannya ada di
  [runbook 02](02-deploy-stack.md#memutakhirkan-docker-engine).
