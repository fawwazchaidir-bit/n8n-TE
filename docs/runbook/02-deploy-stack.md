# Runbook 02: Menjalankan stack n8n (paket F0-3)

Untuk pemilik atau admin. Hasil akhirnya: dua instance n8n (produksi dan staging)
berjalan di belakang Caddy, editor hanya bisa dibuka lewat SSH tunnel, dan akun owner
keduanya sudah dibuat. 2FA (MFA) untuk akun owner wajib paling lambat saat UAT
(keputusan pemilik 25 Des 2026, `docs/KEPUTUSAN.md`).

## Susunan

| Project | Isi | Yang bisa dijangkau dari luar |
| --- | --- | --- |
| `edge` | Caddy | Port 80 dan 443: hanya `/webhook/*` dan `/healthz`, sisanya 403 |
| `prod` | n8n, task runner, Postgres | Tidak ada. Editor di `127.0.0.1:5678` server |
| `staging` | n8n, task runner, Postgres | Tidak ada. Editor di `127.0.0.1:5679` server |

Rahasia ada di server, di `/etc/integrasi/prod/` dan `/etc/integrasi/staging/`. Tidak ada
yang masuk repo.

## Sebelum mulai

- [ ] [Runbook 01](01-provision-server.md) selesai dan `verify-host.sh` lolos semua.
- [ ] DNS: record **A** untuk `n8n.trilogikaedutama.id` dan
      `n8n-staging.trilogikaedutama.id` menunjuk ke IP server. Jangan buat record AAAA
      (IPv6): alamat asli pengirim webhook tidak akan terbaca.
- [ ] Password manager kantor siap menyimpan, terpisah untuk produksi dan staging:
      kunci enkripsi n8n, kunci induk integrasi, empat password Postgres, token runner,
      serta password dan kode pemulihan akun owner.
- [ ] Aplikasi authenticator di HP (untuk 2FA; boleh menyusul, wajib saat UAT).
- [ ] Browser Chrome, Edge, atau Firefox. Safari tidak bisa dipakai untuk editor lewat
      tunnel.

Ganti `<IP-SERVER>` dan `<COMMIT-YANG-DIAUDIT>` di perintah di bawah.

## 1. Masuk ke server dan ambil kode

Di komputer admin:

```bash
ssh -i "$HOME/.ssh/integrasi_ops" -o IdentitiesOnly=yes ops@<IP-SERVER>
```

Di server:

```bash
sudo git -C /opt/n8n-TE fetch origin
```

```bash
sudo git -C /opt/n8n-TE checkout --detach <COMMIT-YANG-DIAUDIT>
```

```bash
sudo git -C /opt/n8n-TE status --short
```

Perintah terakhir tidak boleh menampilkan apa pun. `<COMMIT-YANG-DIAUDIT>` adalah commit
yang dinyatakan layak di `docs/audit/AUDIT-F0-3.md`.

## 2. Buat rahasia

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh rahasia
```

Skrip membuat 14 berkas (tujuh per instance) dan tidak pernah menimpa berkas yang sudah
ada. Nilainya tidak ditampilkan.

## 3. Simpan rahasia ke password manager

Perintah ini menampilkan satu rahasia per layar. Simpan, lalu tekan Enter.

```bash
sudo bash -c 'for f in /etc/integrasi/{staging,prod}/*; do clear; echo "$f"; echo; cat "$f"; echo; echo; read -rp "Sudah disimpan? Tekan Enter. "; done; clear'
```

- Untuk `master.env`, yang disimpan adalah nilai sesudah `INTEGRATION_MASTER_KEY=`.
- `n8n_encryption_key` dan `master.env` (keduanya instance) juga disimpan satu salinan
  offline, misalnya di brankas kantor. Tanpa kunci enkripsi, kredensial yang tersimpan
  di n8n tidak bisa dibuka lagi.
- Jangan difoto, jangan ditempel ke chat, PR, atau email. Sesudah selesai, tutup jendela
  terminal ini dan buka yang baru.

## 4. Jalankan stack

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik
```

Pertama kali perlu beberapa menit: image diunduh (beberapa GB), database dibuat, dan
Caddy mengambil sertifikat. Urutannya staging, produksi, lalu Caddy. Di akhir, skrip
memeriksa sendiri dan harus menulis `HASIL: semua pemeriksaan lolos`.

Kalau ada yang `GAGAL`, lihat [Kalau bermasalah](#kalau-bermasalah). Perintah `naik`
aman diulang.

## 5. Buka editor lewat SSH tunnel

Di komputer admin, pada terminal baru:

```bash
ssh -i "$HOME/.ssh/integrasi_ops" -o IdentitiesOnly=yes -N -L 5678:127.0.0.1:5678 -L 5679:127.0.0.1:5679 ops@<IP-SERVER>
```

Terminal akan diam saja. Itu benar: biarkan terbuka selama memakai editor, tutup dengan
Ctrl-C.

| Instance | Alamat di browser |
| --- | --- |
| Produksi | `http://localhost:5678` |
| Staging | `http://127.0.0.1:5679` |

Pakai persis seperti di tabel, jangan ditukar. Kalau keduanya dibuka lewat `localhost`,
login di satu instance mengeluarkan Anda dari instance lain.

## 6. Buat akun owner, lalu aktifkan 2FA

Lakukan di kedua instance, dengan password yang berbeda.

1. Buka alamatnya, isi email, nama, dan password di halaman pembuatan owner. Simpan
   password di password manager.

Langkah 2 sampai 6 mengaktifkan 2FA. Boleh ditunda, tetapi wajib selesai saat UAT.
Disarankan lebih awal bila kredensial asli sudah akan dimasukkan ke n8n.

2. Buka `/settings/personal` (misalnya `http://localhost:5678/settings/personal`).
3. Di bagian **Security**, pada **Two-factor authentication (2FA)**, klik **Enable 2FA**.
4. Pindai kode QR dengan aplikasi authenticator, masukkan 6 angka, klik **Continue**.
5. Klik **Download**, simpan isi berkas kode pemulihan di password manager, hapus
   berkasnya dari komputer, lalu klik **Enable 2FA**.
6. Keluar, lalu masuk lagi. Harus diminta **Two-factor code**.

## 7. Catat bukti di PR

1. Jalankan pemeriksaan dan salin seluruh keluarannya ke bagian Bukti di PR F0-3:

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh periksa
```

2. Saat UAT, sesudah 2FA aktif: tangkapan layar halaman yang meminta **Two-factor code**
   (satu per instance). Tidak diperlukan untuk merge F0-3.

Keluaran `periksa` sudah menyamarkan alamat IP. Jangan menempel tangkapan layar yang
menampilkan nama, email, atau isi workflow.

## Operasional sehari-hari

Status dan log satu instance (ganti `prod` dengan `staging` bila perlu):

```bash
sudo docker compose --env-file /opt/n8n-TE/infra/instance/prod.conf -f /opt/n8n-TE/infra/docker-compose.yml ps
```

```bash
sudo docker compose --env-file /opt/n8n-TE/infra/instance/prod.conf -f /opt/n8n-TE/infra/docker-compose.yml logs --tail 100 n8n
```

Log Caddy:

```bash
sudo docker compose -f /opt/n8n-TE/infra/docker-compose.edge.yml logs --tail 100 caddy
```

Log bisa memuat data pribadi begitu workflow berjalan. Periksa dulu sebelum menyalinnya
ke mana pun.

Server yang reboot menyalakan semua container sendiri. Sesudahnya jalankan `periksa`.

**Jangan pernah** menjalankan `docker compose down -v` atau `docker volume rm`: seluruh
data instance ikut terhapus, dan belum ada backup sebelum paket F0-8 selesai.

### Memperbarui konfigurasi atau versi

Semua perubahan lewat PR yang sudah diaudit, tidak diedit langsung di server. Sesudah
merge, ambil commit-nya seperti di langkah 1, lalu jalankan bertahap:

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik staging
```

Uji di staging. Kalau baik:

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik prod
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik edge
```

Jangan berhenti lama di antara langkah-langkah itu. `Caddyfile` dan
`n8n-task-runners.json` dibaca langsung dari repo di server dan dipakai bersama, jadi
begitu commit baru di-checkout, produksi ikut memakainya pada restart berikutnya. Kalau
uji di staging gagal, kembalikan commit lama (lihat "Mematikan dan membatalkan").

Kenaikan versi n8n mengubah database dan tidak bisa dikembalikan tanpa backup. Sebelum
F0-8 selesai, jangan menaikkan versi produksi kecuali untuk perbaikan keamanan yang
mendesak.

Untuk developer, setiap kenaikan versi n8n:

- `N8N_IMAGE` dan `RUNNERS_IMAGE` naik bersamaan ke versi yang sama, staging lebih dulu.
- Bandingkan `infra/runners/n8n-task-runners.json` dengan `/etc/n8n-task-runners.json`
  di image runners yang baru. Beda yang disengaja hanya: `TZ` dan
  `INTEGRATION_MASTER_KEY` di `allowed-env`, tanpa `NODE_FUNCTION_ALLOW_EXTERNAL`, dan
  tanpa runner Python.
- Uji ulang `N8N_RUNNERS_AUTH_TOKEN_FILE` di container runners. Di 3.7.6 berjalan,
  tetapi dokumentasi n8n menyatakan tidak didukung.
- Uji ulang apa yang terbaca lewat `$env` di Code node dan di ekspresi.
- Pastikan node **Read/Write Files from Disk** masih ditolak membaca `/run/secrets/`, dan
  bandingkan `NODES_EXCLUDE` serta `N8N_RESTRICT_FILE_ACCESS_TO` dengan bawaan versi baru.

### Memutakhirkan Docker Engine

Docker tidak ikut pembaruan keamanan otomatis. Semua container dimulai ulang, jadi
webhook terputus sebentar.

```bash
sudo apt-get update
```

```bash
sudo apt-get install --only-upgrade docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh periksa
```

### Menguji webhook dari editor

Tombol uji di node Webhook menampilkan alamat publik `/webhook-test/...`, yang ditolak
Caddy. Selama F0-3, ganti bagian `https://n8n...` dengan `http://localhost:5678` (atau
`http://127.0.0.1:5679`) lalu panggil dari komputer yang tunnel-nya terbuka. F0-4 membuka
`/webhook-test/*` di staging untuk IP tertentu.

## Mematikan dan membatalkan

Menutup akses publik (semua webhook berhenti diterima, n8n tetap jalan):

```bash
sudo docker compose -f /opt/n8n-TE/infra/docker-compose.edge.yml stop
```

Menghentikan satu instance (ganti `prod` dengan `staging` bila perlu):

```bash
sudo docker compose --env-file /opt/n8n-TE/infra/instance/prod.conf -f /opt/n8n-TE/infra/docker-compose.yml stop
```

Menjalankan lagi semuanya:

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik
```

Membatalkan perubahan konfigurasi: kembali ke commit sebelumnya, lalu jalankan lagi.
`<COMMIT-SEBELUMNYA>` tercatat di baris pertama keluaran `periksa` yang lama.

```bash
sudo git -C /opt/n8n-TE checkout --detach <COMMIT-SEBELUMNYA>
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik
```

Pengecualian: versi n8n tidak boleh diturunkan tanpa backup database. Semua perintah di
atas tidak menghapus data. Jangan pernah menambahkan `-v`.

## Memulihkan rahasia

Dipakai kalau satu berkas rahasia hilang atau rusak. Ambil nilainya dari password manager,
**jangan membuat nilai baru**. Ganti `prod` dan `<nama-berkas>`:

```bash
sudo bash -c 'umask 077; read -rsp "Tempel nilainya lalu Enter: " v; echo; printf %s "$v" > /etc/integrasi/prod/<nama-berkas>'
```

Untuk `master.env`:

```bash
sudo bash -c 'umask 077; read -rsp "Tempel kuncinya lalu Enter: " v; echo; printf "INTEGRATION_MASTER_KEY=%s\n" "$v" > /etc/integrasi/prod/master.env'
```

Lalu perbaiki izinnya, buat ulang container instance itu supaya membaca berkas yang
baru, dan periksa:

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh rahasia
```

```bash
sudo docker compose --env-file /opt/n8n-TE/infra/instance/prod.conf -f /opt/n8n-TE/infra/docker-compose.yml up -d --force-recreate
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh periksa
```

Bagian 4 dan 5 pada `periksa` memastikan password dan kunci cocok dengan data. Kalau masih
ada yang `GAGAL`, nilai yang ditempel salah: ambil lagi dari password manager. Password
database tidak berubah hanya karena berkasnya diganti.

## Kalau bermasalah

| Gejala | Langkah |
| --- | --- |
| Hanya pemeriksaan HTTPS yang gagal | DNS belum menunjuk ke server, belum menyebar, atau ada record AAAA. Tunggu, jalankan `periksa` lagi. Kalau tetap, lihat log Caddy |
| `port is already allocated` atau `address already in use` saat `naik` | Ada program lain di port 80, 443, 5678, atau 5679. Cari dengan `sudo ss -tlnp`, laporkan ke pemilik |
| `Isi rahasia ... bukan 64 karakter heksa` | Salah tempel saat memulihkan. Ulangi "Memulihkan rahasia" |
| `Caddyfile tidak sah` | Ada salah ketik di commit itu. Kembali ke commit sebelumnya, laporkan ke developer |
| `password ... cocok` atau `kunci ... cocok` `GAGAL` | Berkas di server tidak sama dengan data. Ikuti "Memulihkan rahasia" |
| n8n tidak pernah sehat, log berisi `Mismatching encryption keys` | Berkas `n8n_encryption_key` tidak cocok dengan data. Pulihkan dari password manager |
| Log berisi `password authentication failed` | Berkas password tidak cocok dengan database. Pulihkan dari password manager |
| `Rahasia ... tidak lengkap, padahal volume ... sudah ada` | Ikuti "Memulihkan rahasia" |
| Tunnel: `bind: Address already in use` | Di komputer admin sudah ada yang memakai port 5678 atau 5679. Tutup dulu |
| Login berulang kembali ke halaman masuk | Pakai alamat persis di langkah 5, dan bukan Safari |
| HP authenticator hilang | Pakai kode pemulihan. Kalau tidak ada, lihat di bawah |

Mematikan MFA satu akun (lalu aktifkan lagi segera). Ganti `<EMAIL-OWNER>`:

```bash
sudo docker compose --env-file /opt/n8n-TE/infra/instance/prod.conf -f /opt/n8n-TE/infra/docker-compose.yml exec n8n n8n mfa:disable --email=<EMAIL-OWNER>
```
