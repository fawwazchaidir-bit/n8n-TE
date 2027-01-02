# Runbook 02: Menjalankan stack n8n (paket F0-3 sampai F0-5)

Untuk pemilik atau admin. Hasil akhirnya: dua instance n8n (produksi dan staging)
berjalan di belakang Caddy, editor hanya bisa dibuka lewat SSH tunnel, dan akun owner
keduanya sudah dibuat. 2FA (MFA) untuk akun owner wajib aktif paling lambat saat UAT
Fase 0 (keputusan pemilik 26 Des 2026, `docs/KEPUTUSAN.md`).

## Susunan

| Project | Isi | Yang bisa dijangkau dari luar |
| --- | --- | --- |
| `edge` | Caddy (dibangun dari `infra/caddy-build/`) | Port 80 dan 443: hanya `/webhook/*`, `/healthz`, dan `/healthz/readiness`, sisanya 403 (lihat "Kontrol akses"). Paling banyak 200 sambungan serentak per IP |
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
| Batas badan | 256 KiB (262.144 byte), jawaban 413. Badan tanpa `Content-Length` (chunked) ditolak 411 (B0-1). Badan terkompresi (`Content-Encoding`) ditolak 415 |
| Header | HSTS, `nosniff`, `X-Frame-Options`, `Referrer-Policy` |
| Log akses | `/var/log/integrasi/caddy/n8n.log` dan `n8n-staging.log`, JSON, tanpa isi badan dan tanpa header permintaan selain User-Agent |
| Blokir | fail2ban jail `integrasi-web`: 20 jawaban 401 dalam 10 menit, IP diblokir 1 jam dari port 80 dan 443. SSH tidak ikut |
| Batas laju dan koneksi | Lihat "Batas laju dan batas koneksi (paket B0-3)" |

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

## Batas sambungan serentak per IP (paket B0-3b)

Satu alamat IP paling banyak memegang **200 sambungan** sekaligus ke port 80 dan 443
(dihitung bersama). Sambungan ke-201 ditolak di firewall, sebelum sampai ke Caddy. Alamat lain
tidak terpengaruh. Tanpa batas ini, ribuan sambungan diam dari satu alamat bisa menghabiskan
memori Caddy (D-83).

- Aturannya tabel nftables sendiri (`ip integrasi_batas`, berkas
  `infra/nftables/batas-sambungan.nft`) di rantai prerouting. Aturan ufw biasa tidak dilalui
  port yang dibuka Docker.
- `naik` memasangnya; `integrasi-batas-sambungan.service` memuatnya lagi sesudah reboot.
  `periksa` memastikan keduanya.
- Yang dihitung sambungan ke alamat server ini, per alamat asal, termasuk dari server sendiri
  lewat 127.0.0.1 (`periksa` dan `monitor.sh` hanya memakai beberapa). Sambungan keluar n8n ke
  internet tidak dihitung.
- Semua perangkat di balik satu IP publik berbagi jatah, misalnya satu kantor atau satu
  shared hosting.
- Sambungan yang sudah diputus Caddy masih dihitung sekitar satu menit kalau klien belum
  menutupnya.
- **Yang belum dibatasi:** serangan dari banyak alamat sekaligus, dan penyerang yang sengaja
  merekayasa paketnya supaya sambungannya tidak terhitung (sifat hitungan di pelacak koneksi).
  Batas ini menahan penyalahgunaan biasa, bukan serangan sengaja seperti itu.

### Memasang di server

Catat dulu commit yang sedang jalan, untuk jalan kembali:

```bash
sudo git -C /opt/n8n-TE rev-parse --short HEAD
```

```bash
sudo git -C /opt/n8n-TE fetch origin
```

```bash
sudo git -C /opt/n8n-TE checkout --detach <COMMIT-PAKET>
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik edge
```

Yang harus muncul: `OK batas 200 sambungan serentak per IP ...`,
`OK batas sambungan dimuat lagi sesudah reboot`, dan `HASIL: semua pemeriksaan lolos`.

Kalau commit ini juga membawa paket lain yang butuh `naik staging` atau `naik prod`, jalankan
`naik edge` lebih dulu. Selama belum, `periksa` menandai batas sambungan `GAGAL`.

### Uji dari luar server (wajib)

Batas ini berlaku untuk seluruh server, jadi cukup diuji lewat alamat staging. Sambungan uji
lepas sendiri sekitar dua menit sesudah dibuat, jadi **siapkan langkah 1 dan 2 dulu**.

1. **Di server**, jalankan pengambil angka memori Caddy di latar belakang (sekitar 3 menit):

```bash
sudo -v && (for i in $(seq 1 60); do sudo docker stats --no-stream --format '{{.MemUsage}}' edge-caddy-1; sleep 1; done > /tmp/b03b-stats.txt) &
```

2. **Di HP dengan data seluler** (bukan Wi-Fi yang sama), buka
   `https://n8n-staging.trilogikaedutama.id/healthz`. Biarkan halamannya terbuka.
3. **Di laptop** (PowerShell), jalankan satu baris ini. Ia membuka 205 sambungan, masing-masing
   mengirim satu permintaan lalu diam, kemudian mencoba satu sambungan lagi:

```powershell
$h = "n8n-staging.trilogikaedutama.id"; $mulai = Get-Date; $t = 1..205 | ForEach-Object { try { $c = New-Object Net.Sockets.TcpClient($h, 443); $s = New-Object Net.Security.SslStream($c.GetStream()); $s.AuthenticateAsClient($h, $null, [Security.Authentication.SslProtocols]::Tls12, $false); $b = [Text.Encoding]::ASCII.GetBytes("GET /healthz HTTP/1.1`r`nHost: $h`r`n`r`n"); $s.Write($b); $c } catch { } }; "tersambung: $(@($t).Count) dari 205, $([int]((Get-Date) - $mulai).TotalSeconds) detik"; curl.exe -s -m 10 "https://$h/healthz"; "sambungan berikutnya, kode keluar: $LASTEXITCODE"
```

   Hasil yang benar:

   - `tersambung: 200 dari 205`, atau kurang beberapa kalau laptop atau perangkat lain di
     jaringan yang sama sedang membuka situs ini. Kalau jauh di bawah 200, kirim keluarannya.
   - `sambungan berikutnya, kode keluar: 7`, tanpa jawaban apa pun sebelumnya: sambungan
     ke-201 ditolak.
   - Kalau waktunya lebih dari 100 detik, sambungan pertama sudah lepas dan hasilnya tidak sah.

4. **Dalam 1 menit sesudah hasil muncul**, muat ulang halaman di HP: harus tetap
   `{"status":"ok"}`.
5. **Pemantau uptime eksternal** tetap hijau (runbook 05 bagian 1.6).
6. **Di server**, sekitar 3 menit sesudah langkah 1, ambil memori Caddy tertinggi (harus jauh
   di bawah 256 MiB) dan hitungan penolakan (`counter packets` lebih dari nol):

```bash
sort -hr /tmp/b03b-stats.txt | head -n 3
```

```bash
sudo nft list table ip integrasi_batas | grep counter
```

Sesudah selesai, tutup sambungannya **di laptop**:

```powershell
$t | ForEach-Object { $_.Close() }
```

### Membatalkan B0-3b

Matikan aturannya (unit ini menghapus tabelnya saat berhenti), lalu hapus kedua berkasnya:

```bash
sudo systemctl disable --now integrasi-batas-sambungan
```

```bash
sudo rm /etc/systemd/system/integrasi-batas-sambungan.service /etc/nftables.d/integrasi-batas-sambungan.nft && sudo systemctl daemon-reload
```

Lalu kembali ke commit sebelumnya, supaya `naik` berikutnya tidak memasangnya lagi:

```bash
sudo git -C /opt/n8n-TE checkout --detach <COMMIT-SEBELUMNYA>
```

## Batas laju dan batas koneksi (paket B0-3)

| Batas di Caddy | Nilai | Yang terjadi bila lewat |
| --- | --- | --- |
| `/webhook/*`, per IP dan per instance | 10 permintaan per 10 detik, jendela geser (rata-rata 60 per menit; D-87) | 429 dengan `Retry-After` (detik) |
| `/healthz` dan `/healthz/readiness`, per IP dan per instance | 300 per menit | 429 dengan `Retry-After` |
| Jabat tangan TLS belum selesai, lalu header belum selesai | masing-masing 5 detik | Sambungan diputus |
| Permintaan beserta badannya belum selesai | 10 detik | Dijawab 499, atau sambungan diputus |
| Jawaban belum selesai terkirim (klien tidak membaca, atau n8n terlalu lama) | 60 detik | Sambungan diputus |
| Sambungan diam | 60 detik | Sambungan ditutup |
| Memori container Caddy | 256 MB | Caddy dimatikan lalu dijalankan lagi oleh Docker |

Yang perlu diketahui:

- Yang dihitung adalah alamat sambungan TCP. `X-Forwarded-For` kiriman tidak berpengaruh.
- Semua permintaan yang diteruskan ikut dihitung, termasuk yang kemudian ditolak 401, 413, atau
  411. Yang ditolak 429 tidak memakan jatah dan tidak pernah sampai ke n8n.
- Semua pengirim di satu IP berbagi jatah, misalnya aplikasi di satu shared hosting. Pengirim
  harus mengulang sesudah `Retry-After` ([kontrak](../KONTRAK-AUTENTIKASI.md)).
- Permintaan dari server sendiri (`periksa`, uji dari container n8n) tercatat sebagai satu
  alamat, jadi juga berbagi jatah. `periksa`, `send-event.mjs`, dan `uji-b0-1.mjs` menunggu
  sendiri bila kena 429; `uji-b0-2.mjs` yang kena 429 cukup dijalankan lagi sesudah 10 detik.
- 429 tidak dihitung ke blokir fail2ban. Blokirnya tetap hanya untuk 401.
- Penolakan 429 tercatat di log akses (`"status":429`), bukan di `docker logs`.
- Jumlah sambungan serentak per IP dibatasi terpisah (lihat "Batas sambungan serentak per IP").
- **Yang belum dibatasi:** serangan dari banyak IP sekaligus. Sambungan yang tidak membaca
  jawaban memakan memori lebih banyak, tetapi diputus sesudah 60 detik. Kalau Caddy kehabisan
  memori, lihat "Kalau bermasalah".

### Memasang di server

Caddy sekarang dibangun di server dari `infra/caddy-build/`: Caddy resmi yang sama ditambah
modul `github.com/mholt/caddy-ratelimit`. Pembangunan pertama mengunduh modul Go dan
mengompilasi selama beberapa menit; butuh sekitar 1 GB RAM bebas dan 3 GB disk kosong, serta
akses ke Docker Hub dan `proxy.golang.org`. Hasilnya diperiksa dengan sha256 yang tercatat di
`Dockerfile`, jadi biner di server sama persis dengan yang dibangun CI.

**Caddy satu untuk staging dan produksi**, jadi perintah di bawah juga berlaku di produksi,
dan webhook terputus sebentar. Catat dulu commit yang sedang dipakai:

```bash
sudo git -C /opt/n8n-TE rev-parse --short HEAD
```

Bangun image **sebelum** memindahkan checkout. Caddy membaca `Caddyfile` langsung dari
`/opt/n8n-TE`, dan Caddy lama tidak mengenal `rate_limit`: kalau checkout sudah pindah tetapi
Caddy belum diganti, restart atau reboot membuat semua webhook mati. `<COMMIT>` adalah commit
yang diaudit:

```bash
sudo git -C /opt/n8n-TE fetch origin && sudo git -C /opt/n8n-TE worktree add --detach /root/b03 <COMMIT>
```

```bash
sudo docker compose -f /root/b03/infra/docker-compose.edge.yml build caddy
```

Di akhir keluarannya harus ada `Built`. Kalau gagal, berhenti di sini: belum ada yang
berubah (kalau `worktree add` menolak karena `/root/b03` sudah ada, jalankan dulu
`worktree remove` di bawah). Lalu bersihkan folder sementaranya, pindahkan checkout, dan
pasang (pembangunan dipakai ulang dari cache):

```bash
sudo git -C /opt/n8n-TE worktree remove --force /root/b03
```

```bash
sudo git -C /opt/n8n-TE checkout --detach <COMMIT> && sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik edge
```

Di akhir harus `HASIL: semua pemeriksaan lolos`, termasuk baris `sha256 biner Caddy: ...`.
Kalau `naik edge` berhenti dengan `GAGAL` sebelum Caddy diganti, kembalikan commit lama
("Membatalkan B0-3") sebelum restart atau reboot apa pun.

### Uji banjir di staging

Dua hal berjalan bersamaan: server mengirim event sah tiap 2 detik, dan laptop mengirim 1.000
permintaan tidak sah. Server mengirim dua putaran: **10 event pemanasan** (tidak dinilai),
lalu langsung **30 event yang dinilai**. Banjir dikirim saat event ke-5 putaran kedua muncul.
Klien uji dari [runbook 06](06-workflow-staging.md) bagian 5 harus sudah ada. Kalau alamat
laptop masih diblokir dari uji sebelumnya, buka dulu ("Melihat dan membuka blokir" di atas).

**Di server**, siapkan dulu:

```bash
cd /opt/n8n-TE
```

```bash
dc() { sudo docker compose --env-file /opt/n8n-TE/infra/instance/staging.conf -f /opt/n8n-TE/infra/docker-compose.yml "$@"; }
```

```bash
dc exec -T n8n mkdir -p /tmp/tests && tar -C /opt/n8n-TE/tests -cf - fms1.js uji-b0-3.mjs | dc exec -T n8n tar -xf - -C /tmp/tests
```

```bash
uji() { dc exec -T -e INTEG_KEY_ID="$(dc exec -T postgres psql -U integ_app -d integration -Atc "select key_id from api_clients where source = 'test' and active order by key_id limit 1")" -e INTEG_SECRET_VERSION="$(dc exec -T postgres psql -U integ_app -d integration -Atc "select secret_version from api_clients where source = 'test' and active order by key_id limit 1")" n8n node /tmp/tests/uji-b0-3.mjs https://n8n-staging.trilogikaedutama.id "$1"; }
```

Lalu jalankan pengambil angka memori Caddy di latar belakang, dan kedua putaran pengirim sah:

```bash
sudo -v && (for i in $(seq 1 60); do sudo docker stats --no-stream --format '{{.MemUsage}}  CPU {{.CPUPerc}}' edge-caddy-1; sleep 1; done > /tmp/b03-stats.txt) &
```

```bash
uji 10; uji 30
```

Putaran pertama selesai sesudah sekitar 20 detik. Hasilnya tidak dinilai: event pertama
sesudah sepi boleh lebih dari 5 detik karena task runner baru bangun. Putaran kedua diawali
baris yang memuat `| 30 event |`. Begitu baris bernomor `5` di bawahnya muncul, **di laptop**
(PowerShell) jalankan banjirnya:

```powershell
curl.exe --parallel --parallel-max 150 -s --connect-timeout 5 -m 10 -o NUL -w "%{http_code}\n" -X POST -H "Content-Type: application/json" -d "{}" "https://n8n-staging.trilogikaedutama.id/webhook/in/test?n=[1-1000]" | Group-Object -NoElement | Format-Table Count, Name
```

Angka 150 sengaja di bawah batas 200 sambungan per IP (B0-3b), supaya yang diuji tetap batas
laju. Di atas 200, sebagian permintaan gagal tersambung dan tercatat `000`.

Hasil yang benar:

- Di laptop: **401 paling banyak 20**, dan **harus ada 429** (biasanya ratusan). Kalau banjirnya
  selesai dalam 10 detik, 401 hanya sekitar 10 dan laptop tidak diblokir. Kalau lebih lama,
  jatah terbuka lagi, dan sesudah 20 jawaban 401 laptop diblokir fail2ban sehingga sisanya
  `000`. Hitungan 401 fail2ban berlaku 10 menit, jadi uji yang diulang dalam waktu itu bisa
  diblokir lebih cepat. Kalau 429 tidak ada atau 401 lebih dari 20, batas laju tidak bekerja:
  anggap tidak lulus, walau hasil di server lulus.
- Di server: baris terakhir putaran kedua `HASIL: 30 event sah diterima, semuanya dalam 5 detik`.

Bukti tambahan, **di server**:

```bash
sort -hr /tmp/b03-stats.txt | head -n 3
```

```bash
sudo grep -c '"status":429' /var/log/integrasi/caddy/n8n-staging.log
```

```bash
sudo docker image inspect localhost/integrasi-caddy:2.11.9-ratelimit0.1.0 --format '{{.Id}}'
```

Kalau alamat laptop diblokir, buka blokirnya sesudahnya ("Melihat dan membuka blokir" di
atas). Alert Telegram `[FAIL2BAN]` untuk blokir itu memang muncul.

### Membatalkan B0-3

Kembali ke commit sebelumnya, lalu jalankan ulang Caddy. Compose lama memakai image Caddy
resmi, jadi tidak ada yang perlu dihapus:

```bash
sudo git -C /opt/n8n-TE checkout --detach <COMMIT-SEBELUMNYA>
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik edge
```

### Memutakhirkan Caddy (developer)

Versi Caddy, modul, dan image dasar hanya berubah lewat PR:

1. Di `infra/caddy-build/Dockerfile`, ganti tag dan digest kedua baris `FROM` bersamaan.
2. Di `infra/caddy-build/`, dengan versi Go yang sama dengan image builder:
   `go get github.com/caddyserver/caddy/v2@vX.Y.Z` lalu `go mod tidy`.
3. Hitung sha256 biner baru dengan image builder, lalu tulis di `Dockerfile`:

```bash
docker run --rm -v "$PWD/infra/caddy-build:/src:ro" -w /src -e CGO_ENABLED=0 -e GOOS=linux -e GOARCH=amd64 -e GOTOOLCHAIN=local -e GOFLAGS=-mod=readonly <IMAGE-BUILDER-DENGAN-DIGEST> sh -c "go build -tags=nobadger,nomysql,nopgx -trimpath -buildvcs=false -ldflags='-s -w -buildid=' -o /tmp/caddy . && sha256sum /tmp/caddy"
```

4. Ganti tag image di `infra/docker-compose.edge.yml` dan komentar di `infra/docker-versi.txt`.
   CI membangun ulang dan gagal kalau hasilnya berbeda.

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

Kalau commit itu mengubah Caddy, `naik staging` dan `naik prod` berakhir dengan `GAGAL` pada
pemeriksaan `edge caddy`; pemeriksaan itu baru lolos sesudah `naik edge`.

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
| `Image Caddy gagal dibangun` | Periksa disk (`df -h /`), lalu akses server ke Docker Hub dan `proxy.golang.org`, dan jalankan lagi. Kalau checkout sudah pindah ke commit baru, kembalikan dulu commit lama sebelum restart atau reboot apa pun |
| Pembangunan berhenti di `sha256sum ... FAILED` | Biner hasil build berbeda dari yang diaudit. Jangan dipaksa; laporkan ke developer |
| Pengirim atau pemantau dijawab 429 | Lebih dari jatah per IP (lihat "Batas laju dan batas koneksi"). Pengirim yang benar menunggu sesuai `Retry-After` |
| Satu alamat tidak bisa tersambung sama sekali, alamat lain bisa | Alamat itu memegang 200 sambungan (B0-3b), atau diblokir fail2ban. Hitungan `sudo nft list table ip integrasi_batas` yang naik menandakan batas sambungan |
| Caddy berulang kali mati dan menyala (alert `[CONTAINER]`) | Kemungkinan dibanjiri sambungan. Cari alamatnya: `sudo docker exec edge-caddy-1 netstat -tn 2>/dev/null \| awk '$4 ~ /:443$/ {sub(/^::ffff:/, "", $5); sub(/:[0-9]+$/, "", $5); print $5}' \| sort \| uniq -c \| sort -rn \| head`, lalu blokir: `sudo fail2ban-client set integrasi-web banip <IP>` |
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
