# Runbook 02: Menjalankan stack n8n (paket F0-3 sampai F0-5)

Untuk pemilik atau admin. Hasil akhirnya: dua instance n8n (produksi dan staging)
berjalan di belakang Caddy, editor hanya bisa dibuka lewat SSH tunnel, dan akun owner
keduanya sudah dibuat. 2FA (MFA) untuk akun owner wajib aktif paling lambat saat UAT
Fase 0 (keputusan pemilik 26 Des 2026, `docs/KEPUTUSAN.md`).

## Susunan

| Project | Isi | Yang bisa dijangkau dari luar |
| --- | --- | --- |
| `edge` | Caddy | Port 80 dan 443: hanya `/webhook/*`, `/healthz`, dan `/healthz/readiness`, sisanya 403 (lihat "Kontrol akses") |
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
- [ ] Aplikasi authenticator di HP (untuk 2FA; boleh menyusul, paling lambat saat UAT Fase 0).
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
yang dinyatakan layak di laporan audit paket terbaru di `docs/audit/` (untuk F0-4:
`AUDIT-F0-4.md`).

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

Sejak F0-7, token Telegram untuk alert server harus sudah disimpan sebelum `naik`
([runbook 05](05-insiden.md) langkah 1.3), kalau tidak pemeriksaannya gagal di bagian
pemantauan.

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik
```

Pertama kali perlu beberapa menit: image diunduh (beberapa GB), database dibuat, dan
Caddy mengambil sertifikat. Urutannya staging, produksi, lalu Caddy. Di akhir, skrip
memeriksa sendiri dan harus menulis `HASIL: semua pemeriksaan lolos`.

Kalau ada yang `GAGAL`, lihat [Kalau bermasalah](#kalau-bermasalah). Perintah `naik`
aman diulang. `naik` juga menjalankan migrasi database (lihat "Integration DB").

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

Langkah 2 sampai 6 mengaktifkan 2FA. Boleh ditunda, tetapi wajib selesai paling lambat
saat UAT Fase 0 (keputusan pemilik 26 Des 2026). Memasukkan kredensial sebelum itu boleh,
termasuk kredensial Telegram staging di paket F0-6.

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

## Kontrol akses (paket F0-4)

| Aturan di Caddy | Isi |
| --- | --- |
| Terbuka ke publik | `/webhook/*`, `/healthz`, `/healthz/readiness`. Sisanya 403, nama host lain diputus |
| Batas badan | 1 MB (1.000.000 byte), jawaban 413. Tanpa `Content-Length` (chunked), hanya JSON, teks, XML, atau `x-www-form-urlencoded`; selain itu 411. Badan terkompresi (`Content-Encoding`) ditolak 415 |
| Header | HSTS, `nosniff`, `X-Frame-Options`, `Referrer-Policy` |
| Log akses | `/var/log/integrasi/caddy/n8n.log` dan `n8n-staging.log`, JSON, tanpa isi badan dan tanpa header permintaan selain User-Agent |
| Blokir | fail2ban jail `integrasi-web`: 20 jawaban 401 dalam 10 menit, IP diblokir 1 jam dari port 80 dan 443. SSH tidak ikut |

### Menerapkan di server yang sudah jalan

`<COMMIT-YANG-DIAUDIT>` di sini adalah commit yang dinyatakan layak di
`docs/audit/AUDIT-F0-4.md`. Catat dulu commit yang sedang dipakai, untuk kalau perlu
dibatalkan (`<COMMIT-SEBELUMNYA>`):

```bash
sudo git -C /opt/n8n-TE rev-parse --short HEAD
```

Lalu jalankan dua perintah ini berurutan tanpa jeda. `Caddyfile` baru butuh folder log
yang dipasang oleh perintah kedua; kalau Caddy dimulai ulang di antaranya, ia gagal start.

```bash
sudo git -C /opt/n8n-TE fetch origin && sudo git -C /opt/n8n-TE checkout --detach <COMMIT-YANG-DIAUDIT>
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik edge
```

Instance n8n dan volume datanya tidak disentuh. Webhook terputus beberapa detik selama
Caddy dibuat ulang. Perintah kedua juga memasang jail fail2ban dan me-restart fail2ban
(blokir yang masih berlaku dipasang lagi). `periksa` di akhirnya memblokir sebentar
`192.0.2.1`, alamat khusus dokumentasi, lalu membukanya lagi.

### Memastikan dari luar server

Dari komputer admin (PowerShell; di macOS atau Linux ganti `curl.exe` dengan `curl` dan
`NUL` dengan `/dev/null`). Hasil yang benar berturut-turut `403`, `200`, dan `404` (404
berarti permintaan sampai ke n8n; router baru dibuat di F0-6):

```bash
curl.exe -s -o NUL -w "%{http_code}" https://n8n.trilogikaedutama.id/rest/login
```

```bash
curl.exe -s -o NUL -w "%{http_code}" https://n8n.trilogikaedutama.id/healthz
```

```bash
curl.exe -s -o NUL -w "%{http_code}" https://n8n.trilogikaedutama.id/webhook/in/uji
```

Lalu di server, lihat baris log permintaan uji tadi. `remote_ip` harus sama dengan IPv4
publik komputer admin (cari "what is my IP" di browser komputer itu), bukan alamat `172.x`
(kalau `172.x`, blokir fail2ban tidak akan bekerja):

```bash
sudo grep '/webhook/in/uji' /var/log/integrasi/caddy/n8n.log | tail -n 1
```

Jangan menempel baris log ke PR, issue, atau chat: berisi alamat IP.

Terakhir, salin seluruh keluaran `periksa` (alamat IP sudah disamarkan) ke bagian Bukti di
PR F0-4.

### Melihat log akses

Log dirotasi Caddy: 10 MB per berkas dan 5 cadangan terkompresi per host. Cadangan dibuang
sesudah 90 hari; berkas yang sedang ditulis baru dirotasi saat 10 MB, jadi barisnya bisa
lebih tua. Jawaban 401 terakhir:

```bash
sudo grep '"status":401' /var/log/integrasi/caddy/n8n.log | tail -n 20
```

Galat dari Caddy ke n8n (misalnya 502) ada di field `galat` pada log ini, bukan di
`docker logs`:

```bash
sudo grep '"galat"' /var/log/integrasi/caddy/n8n.log | tail -n 5
```

### Melihat dan membuka blokir

Siapa yang sedang diblokir dan sejak kapan:

```bash
sudo fail2ban-client status integrasi-web
```

```bash
sudo fail2ban-client get integrasi-web banip --with-time
```

Membuka satu alamat. Ganti `<IP>`:

```bash
sudo fail2ban-client set integrasi-web unbanip <IP>
```

Riwayat blokir:

```bash
sudo grep -E '\[integrasi-web\] (Ban|Unban|Restore)' /var/log/fail2ban.log
```

Yang perlu diketahui:

- IP yang diblokir juga tidak bisa membuka `/healthz`. Editor lewat SSH tunnel tidak
  terpengaruh.
- Sistem pengirim yang rahasianya salah akan terblokir sesudah 20 kali coba. Buka
  blokirnya sesudah rahasianya diperbaiki.
- Hitungan 401 yang belum mencapai 20 hilang kalau fail2ban di-restart.
- Jendela 10 menit fail2ban adalah perkiraan dari laju, jadi pengirim yang sedikit di
  bawah 20 per 10 menit masih bisa terblokir.

## Integration DB (paket F0-5)

Setiap instance punya database `integration` sendiri. `deploy.sh naik` menjalankan
`migrate.sh` untuk berkas di `db/migrations/` yang belum tercatat, lalu memasang batas sesi
`integ_app` (D-31: query 60 detik, transaksi menganggur 60 detik, berkas sementara 1 GB).

| Peran database | Dipakai untuk | Hak |
| --- | --- | --- |
| `integ_owner` | Migrasi saja | Pemilik tabel |
| `integ_app` | Kredensial di workflow (mulai F0-6) | Baca, tambah, ubah. Hapus hanya di `api_nonces`, `shadow_log`, `processed_events`. `schema_migrations` hanya dibaca. Tidak bisa mengubah skema |

### Menerapkan di server yang sudah jalan (F0-5)

Tiga perintah. `<COMMIT-YANG-DIAUDIT>` adalah commit yang dinyatakan layak di
`docs/audit/AUDIT-F0-5.md`.

```bash
sudo git -C /opt/n8n-TE fetch origin && sudo git -C /opt/n8n-TE checkout --detach <COMMIT-YANG-DIAUDIT>
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh periksa
```

- n8n dan task runner kedua instance dibuat ulang, jadi webhook terputus sekitar satu
  sampai dua menit. Postgres tidak dimulai ulang. Tidak ada data atau volume yang dihapus.
- Urutannya staging, lalu produksi. Kalau menjalankan container, migrasi, atau pemasangan
  batas di staging gagal, skrip berhenti dan produksi tidak disentuh. Pemeriksaan berjalan
  di akhir, sesudah keduanya diperbarui: kalau muncul `GAGAL`, produksi sudah berubah.
- `naik staging` atau `naik prod` menilai bagian 8 hanya untuk instance itu. `periksa`
  menilai keduanya.
- Salin **hanya keluaran perintah ketiga** ke bagian Bukti di PR F0-5. Isinya tidak memuat
  rahasia, dan alamat IP sudah disamarkan.

### Kalau migrasi gagal

Satu berkas migrasi adalah satu transaksi: kalau gagal, berkas itu tidak tersimpan dan
berkas sesudahnya tidak dijalankan. Jangan memperbaiki database dengan tangan. Salin pesan
`GAGAL` dan baris `ERROR` ke PR, lalu tunggu perbaikan.

Kalau pesannya `kunci migrasi dipegang sesi lain` dan tetap begitu sesudah diulang, lihat
sesi pemegangnya (ganti `staging` dengan `prod` bila perlu), lalu salin keluarannya ke PR:

```bash
sudo docker compose --env-file /opt/n8n-TE/infra/instance/staging.conf -f /opt/n8n-TE/infra/docker-compose.yml exec -T postgres psql -U postgres -d integration -c "select a.pid, a.usename, a.state, a.backend_start from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'advisory'"
```

Menjalankan migrasi saja, tanpa menyentuh container (aman diulang):

```bash
sudo bash /opt/n8n-TE/infra/scripts/migrate.sh staging
```

Aturan menulis migrasi (developer): berkas baru `NNNN_nama.sql` berisi SQL biasa, tanpa
perintah transaksi (`BEGIN`, `COMMIT`, `ROLLBACK`, `END`) dan tanpa perintah psql (`\...`).
Keduanya membuat migrasi gagal tanpa menyimpan apa pun. Tabel atau fungsi baru ditambahkan
ke `infra/postgres/hak-integ-app.sql`. Berkas yang sudah pernah dijalankan tidak diubah.

### Mematikan atau membatalkan F0-5

Kembali ke commit yang dipakai sebelumnya (tercatat di baris pertama keluaran `periksa`
F0-4), lalu jalankan `naik`:

```bash
sudo git -C /opt/n8n-TE checkout --detach <COMMIT-SEBELUMNYA>
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik
```

Tabel dan isinya sengaja dibiarkan: tidak ada yang memakainya sebelum F0-6, dan menghapusnya
berarti kehilangan data tanpa backup. Batas sesi `integ_app` juga tetap terpasang. Kalau
batas itu yang bermasalah, cabut per instance (ganti `prod` dengan `staging` bila perlu):

```bash
sudo docker compose --env-file /opt/n8n-TE/infra/instance/prod.conf -f /opt/n8n-TE/infra/docker-compose.yml exec -T postgres psql -U postgres -c 'ALTER ROLE integ_app RESET ALL'
```

## Workflow dasar dan autentikasi (paket F0-6)

Langkah memasang di staging, mengisi kredensial, menguji, dan mematikannya ada di
[runbook 06](06-workflow-staging.md). Migrasi F0-6 ikut berjalan lewat `deploy.sh naik`
seperti migrasi sebelumnya.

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
  di image runners yang baru. Beda yang disengaja hanya: `TZ` di `allowed-env`, tanpa
  `NODE_FUNCTION_ALLOW_EXTERNAL`, dan tanpa runner Python.
- Uji ulang `N8N_RUNNERS_AUTH_TOKEN_FILE` di container runners. Di 3.7.6 berjalan,
  tetapi dokumentasi n8n menyatakan tidak didukung.
- Uji ulang apa yang terbaca lewat `$env` di Code node dan di ekspresi. Runner tidak
  memegang `INTEGRATION_MASTER_KEY` (D-24): Code node bergantung pada proses n8n utama yang
  mengirim nilainya.
- Pastikan node **Read/Write Files from Disk** masih ditolak membaca `/run/secrets/`, dan
  bandingkan `NODES_EXCLUDE` serta `N8N_RESTRICT_FILE_ACCESS_TO` dengan bawaan versi baru.

### Memutakhirkan Docker Engine

Versi Docker dikunci (D-29): tercatat di `infra/docker-versi.txt` dan di-`hold`, jadi tidak
ikut pembaruan apa pun. Versi baru masuk lewat PR yang mengubah berkas itu. Sesudah
di-merge dan server memakai commit-nya, jalankan di jendela pemeliharaan (semua container
dimulai ulang, webhook terputus sebentar):

```bash
sudo apt-get update
```

```bash
sudo apt-get install --allow-change-held-packages $(. /etc/os-release && sed -n "s/^[a-z].*=.*/&~ubuntu.$VERSION_ID~$VERSION_CODENAME/p" /opt/n8n-TE/infra/docker-versi.txt)
```

```bash
sudo apt-mark hold docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/verify-host.sh && sudo bash /opt/n8n-TE/infra/scripts/deploy.sh periksa
```

### Menguji webhook dari editor

Tombol uji di node Webhook menampilkan alamat publik `/webhook-test/...`, yang ditolak
Caddy di kedua host dan tidak pernah dibuka lewat Caddy (D-23). Ganti bagian
`https://n8n...` dengan `http://localhost:5678` (produksi) atau `http://127.0.0.1:5679`
(staging), lalu panggil dari komputer yang tunnel-nya terbuka.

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

### Mematikan atau membatalkan kontrol akses (F0-4)

Mematikan blokir fail2ban saja, sampai fail2ban di-restart, server di-reboot, atau
`harden.sh` atau `deploy.sh naik` dijalankan lagi. Jail SSH tetap jalan:

```bash
sudo fail2ban-client stop integrasi-web
```

Membatalkan seluruh F0-4: kembali ke commit yang dipakai sebelumnya (tercatat di baris
pertama keluaran `periksa` yang lama), hapus jail-nya, lalu jalankan ulang Caddy. Skrip
lama tidak mengenal jail ini, jadi penghapusannya harus manual:

```bash
sudo git -C /opt/n8n-TE checkout --detach <COMMIT-SEBELUMNYA>
```

```bash
sudo rm -f /etc/fail2ban/jail.d/integrasi-web.local /etc/fail2ban/filter.d/integrasi-web.conf /etc/systemd/system/fail2ban.service.d/integrasi.conf
```

```bash
sudo systemctl daemon-reload && sudo systemctl restart fail2ban
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik edge
```

Log akses tetap ada di `/var/log/integrasi/caddy/`. Berisi alamat IP, jadi hapus kalau
tidak diperlukan lagi.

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
| Caddy tidak sehat dengan pesan `opening log writer` | Folder atau berkas log hilang atau bukan milik root. Jalankan `sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik edge`; skrip memperbaikinya |
| fail2ban gagal start (jail SSH ikut mati) | Penyebabnya ada di `sudo tail -n 50 /var/log/fail2ban.log` (`fail2ban-client -t` bisa tetap menjawab OK). Darurat: `sudo rm /etc/fail2ban/jail.d/integrasi-web.local`, lalu `sudo systemctl restart fail2ban` |

Mematikan MFA satu akun (lalu aktifkan lagi segera). Ganti `<EMAIL-OWNER>`:

```bash
sudo docker compose --env-file /opt/n8n-TE/infra/instance/prod.conf -f /opt/n8n-TE/infra/docker-compose.yml exec n8n n8n mfa:disable --email=<EMAIL-OWNER>
```
