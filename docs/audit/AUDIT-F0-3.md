# AUDIT F0-3: Stack n8n, Postgres, dan Caddy

- PR: [fawwazchaidir-bit/n8n-TE#6](https://github.com/fawwazchaidir-bit/n8n-TE/pull/6)
- Commit yang diaudit:
  - Putaran 1: `5c416d379404be36441b6320aa7f6323a1ae97cf` (24 Des 2026)
  - Putaran 2: `bb835c975724a8859211c2cbadb813e7ff4ed3e6` (25 Des 2026)
- Acuan: instruksi Fase 0, paket F0-3, termasuk revisi v1.1 (D-04, D-06, D-07, D-08) dan
  v1.2 (D-19, D-21, D-22)

## Kesimpulan

**Layak merge dengan catatan minor**, untuk commit `bb835c9`. 0 Blocker, 0 Mayor, 3 Minor
terbuka (m-2, m-3, m-4).

Urutannya mengikuti siklus paket di instruksi:

1. Commit `bb835c9` **layak dijalankan di VPS** lewat runbook 02.
2. Merge dilakukan **setelah** keluaran `deploy.sh periksa` dari server asli ada di PR
   dengan `HASIL: semua pemeriksaan lolos`.
3. Bukti 2FA **tidak lagi menahan merge F0-3**, sesuai keputusan pemilik di bawah.

Kesimpulan hanya berlaku untuk commit di atas. Commit baru di PR ini perlu diperiksa lagi.

## Keputusan pemilik: 2FA ditunda sampai UAT

Pada 25 Des 2026 pemilik memutuskan 2FA akun owner baru wajib saat UAT. Instruksi F0-3
semula memintanya di paket ini, jadi butir itu berstatus **ditunda**, bukan lolos.

- **Risiko selama ditunda:** siapa pun yang memegang kunci SSH server dan password owner
  bisa membuka n8n, memakai kredensial di dalamnya, dan membaca `INTEGRATION_MASTER_KEY`.
- **Pengurang:** editor hanya terbuka lewat SSH tunnel, dan n8n masih kosong.
- **Saran auditor:** aktifkan sebelum kredensial asli pertama masuk ke n8n, bila itu terjadi
  lebih dulu daripada UAT.
- **Belum selesai:** keputusan ini perlu dicatat di `docs/KEPUTUSAN.md`, runbook 02 perlu
  disesuaikan, dan perencana perlu menetapkan kapan UAT berlangsung. Gate Fase 0 di
  instruksi masih mensyaratkan akun owner ber-MFA.

## Putaran 2

Perubahan sejak putaran 1 hanya di empat berkas dan sesuai temuan, tanpa tambahan scope.

| Temuan | Status | Bukti |
| --- | --- | --- |
| M-1, nama job CI | Selesai | Keenam nama job sama dengan ruleset, semua hijau, dan status PR berubah dari `blocked` ke `clean` |
| m-1, large object | Selesai | `lo_creat`, `lo_create`, `lo_from_bytea`, dan `lo_import` ditolak untuk `integ_app` di kedua instance |
| m-2, m-3, m-4 | Terbuka | Tidak menahan merge. m-3 dan m-4 cocok dikerjakan di F0-4 |

Developer juga menutup `template1`, yang terlewat di saran auditor: di sana `integ_app`
masih bisa membuat large object. Sekarang `integ_app` hanya bisa membuka `integration`.

Uji ulang dari deploy baru:

- `periksa`: 56 OK. Satu-satunya yang gagal adalah port 2024 milik mesin uji.
- Hak sengaja dibuka lagi (`lo_from_bytea` di prod, `template1` di staging): `periksa`
  menangkap keduanya. Perintah pencabutan di PR memulihkannya.
- `integ_owner` tetap bisa membuat tabel, dan `integ_app` tetap bisa INSERT dan UPDATE.
- Uji Code node, node berkas, dan sebagian uji pintu publik diulang di prod, hasilnya sama.
- gitleaks dan shellcheck bersih.
- Klaim developer terbukti: saat Postgres mati, `/healthz` tetap 200 dan readiness 503.

Pertanyaan baru developer nomor 9 (hak bawaan lain milik `integ_app`): pendapat auditor,
terima sebagai risiko di Fase 0. Pemakaian disk dipantau di F0-7, dan perubahan password
sudah tertangkap `periksa`. `temp_file_limit` boleh ditambahkan bila perencana menetapkan
angkanya.

Bagian di bawah ini adalah laporan putaran 1 dan dibiarkan sebagai catatan.

## Mayor

### M-1. Nama job CI berubah, sehingga PR tidak bisa di-merge

`.github/workflows/ci.yml` mengganti nama job `Validasi JSON workflows dan samples` menjadi
`Validasi JSON workflows, samples, dan infra`. Ruleset `main-protection` mewajibkan nama
yang lama. Pemeriksaan itu tidak pernah dilaporkan, jadi status PR `blocked` walaupun
keenam job hijau. Ruleset tidak punya bypass.

Perbaikan: kembalikan nama job ke `Validasi JSON workflows dan samples`. Isi langkahnya
boleh tetap memeriksa `infra/*.json`. Mengubah ruleset tidak disarankan, karena PR lain
yang masih memakai nama lama akan ikut tertahan.

## Fokus audit

| Fokus | Hasil |
| --- | --- |
| Tidak ada `latest` | Lolos. Keempat image dikunci versi dan digest, dan digest-nya sama dengan yang ada di registry. CI menolak saat Caddy diganti ke `caddy:latest` |
| Tidak ada rahasia di compose | Lolos. Password, kunci enkripsi, dan token masuk sebagai berkas dan tidak ada di environment container. gitleaks bersih untuk riwayat dan berkas |
| `integ_app` tidak bisa CREATE atau DROP | Lolos untuk tabel, tabel sementara, skema, fungsi, tipe, extension, ALTER, dan TRUNCATE. Satu celah kecil: large object (m-1) |

## Pengujian auditor

Stack dijalankan dari nol dengan `deploy.sh rahasia` lalu `naik`, memakai image asli.
Satu-satunya perubahan adalah sertifikat dari CA lokal, karena Let's Encrypt tidak bisa
dipakai di lingkungan uji.

| Uji | Hasil |
| --- | --- |
| `periksa` sesudah deploy dan sesudah semua container di-restart | Semua OK, kecuali port 2024 yang milik mesin uji, bukan stack |
| `rahasia` dijalankan dua kali | Kali kedua tidak membuat berkas baru |
| Satu berkas rahasia hilang padahal volume sudah ada | `rahasia` dan `naik` berhenti dengan pesan jelas |
| Rahasia prod dan staging disamakan | `naik` menolak |
| Pintu publik, sekitar 40 bentuk permintaan (`..`, `%2e`, `%2f`, `//`, `\`, URL absolut, header `X-Original-URL`, WebSocket, request smuggling) | Tidak ada yang mencapai `/rest/*` atau editor |
| `/webhook-test/`, `/webhook-waiting/`, `/form/`, `/mcp/`, `/api/`, `/metrics` | 403 |
| `integ_app`: SET ROLE, baca berkas server, `COPY TO PROGRAM`, buka database `n8n` dan `postgres` | Semua ditolak |
| `integ_app` pada tabel milik `integ_owner` | INSERT bisa. DELETE, TRUNCATE, dan ALTER ditolak |
| Container n8n staging ke n8n dan Postgres prod, lewat nama dan IP | Tidak terjangkau (D-19) |
| Runner ke internet | Ditolak |
| Code node | Membaca `INTEGRATION_MASTER_KEY` dan `crypto`. Password, kunci enkripsi, token, `fs`, `child_process`, dan `process` tidak terjangkau |
| Node berkas membaca `/run/secrets`, `.n8n/config`, dan `/proc/self/environ`; node Git ke `/run/secrets` | Ditolak |
| Node Execute Command | Tidak tersedia |
| Setup owner dan sesi login lewat `localhost:5678` dan `127.0.0.1:5679` di Chromium | Berjalan |
| Webhook aktif sesudah restart | 200 |
| Batas CPU dan RAM | Sesuai tabel D-07 dan D-08 |
| `n8n-task-runners.json` dibandingkan dengan bawaan image | Bedanya hanya yang ditulis di runbook |

## Minor

### m-1. `integ_app` masih bisa membuat large object

`select lo_create(0)` sebagai `integ_app` berhasil dan objeknya tersimpan. Hak ini bawaan
Postgres untuk semua peran. Dampaknya kecil: tidak mengubah skema, tetapi bisa mengisi disk
dan lolos dari pemeriksaan "tidak memiliki objek", yang hanya melihat `pg_class`.

Saran: di database `integration`, cabut EXECUTE dari PUBLIC untuk fungsi pembuat large
object (`lo_create`, `lo_creat`, `lo_from_bytea`), lalu tambahkan ujinya ke `periksa`.
Paling mudah sekarang, sebab skrip init hanya jalan saat volume masih kosong.

### m-2. Data eksekusi sukses tidak langsung hilang

Dengan `EXECUTIONS_DATA_SAVE_ON_SUCCESS=none`, eksekusi sukses hanya ditandai terhapus.
Isinya masih ada di tabel `execution_data` saat diperiksa dua menit kemudian. Lama sampai
benar-benar terhapus tidak diukur.

Saran: catat di `docs/KEPUTUSAN.md`, karena payload bisa memuat data pribadi dan bisa ikut
terbawa backup F0-8.

### m-3. Host tidak dikenal dijawab 200 kosong

Lewat HTTPS, permintaan dengan header `Host` di luar kedua domain dijawab 200 tanpa isi oleh
Caddy. Permintaan itu tidak sampai ke n8n, jadi tidak ada kebocoran, tetapi tidak sesuai
prinsip default tolak (D-06).

Saran: tambahkan penolakan untuk host lain, di paket ini atau di F0-4.

### m-4. Byte nol di alamat webhook menghasilkan 500

`/webhook/%00` diteruskan ke n8n dan dijawab 500 berisi pesan galat Postgres. Tidak ada data
yang bocor, tetapi pihak luar bisa memicu galat 500 kapan saja dan mengotori alert F0-7.

Saran: tolak `%00` di Caddyfile, boleh di F0-4.

## Catatan audit sebelumnya

| Catatan | Status |
| --- | --- |
| F0-2 m-1, penerusan port SSH di `verify-host.sh` | Selesai. Nilai yang dicari cocok dengan keluaran sshd Ubuntu 26.04, dan `AllowTcpForwarding no` tertangkap |
| F0-2 m-2, lock `apt-get update` | Selesai. Diuji dengan lock yang ditahan 13 detik: menunggu, lalu lanjut |
| F0-2 m-3, memutakhirkan Docker | Selesai, ada di runbook 02 |
| F0-2 m-4, sesi tetap terbuka saat ganti kunci | Selesai |
| F0-2 m-5, berkas cadangan di `/tmp` | Selesai, diperiksa dengan membaca kode |
| F0-1 m-5, CI menolak image tidak terkunci | Selesai, diuji |
| F0-1 m-9, password di skrip init Postgres | Bersih. Dibaca dari berkas rahasia |

## Pertanyaan developer: pendapat auditor

Keputusan tetap di perencana.

1. **Kunci induk di runner (D-07).** Setuju berhenti meneruskannya, dengan syarat uji Code
   node diulang sesudah dicabut. Uji auditor dilakukan saat kunci ada di kedua container,
   jadi belum membuktikan runner tidak membutuhkannya.
2. **Angka healthcheck dan batas tunggu.** Wajar. Di mesin uji, stack penuh sehat dalam
   beberapa menit, jauh di bawah batas 600 detik per langkah.
3. **Community packages, API publik, notifikasi, dan template dimatikan.** Setuju. Semuanya
   mengurangi permukaan serangan dan tidak dibutuhkan Fase 0.
4. **`/webhook-waiting/` tetap tertutup.** Setuju, sampai ada workflow yang membutuhkannya.
5. **`/healthz` tetap 200 saat database mati.** Setuju memakai readiness untuk pemantauan
   di F0-7.
6. **Versi Docker dan `daemon.json`.** Pengikatan bawaan ke `127.0.0.1` layak dipasang
   sebagai lapis kedua, sebab port Docker melewati ufw. Caddy sudah menulis `0.0.0.0`
   secara eksplisit, jadi seharusnya tidak terpengaruh.
7. **Teks F0-4 soal IP yang diizinkan.** Perlu diperjelas perencana sebelum F0-4 dimulai.
   Sampai saat itu `/webhook-test/` tetap tertutup.
8. **AppArmor untuk runner.** Tidak perlu menahan F0-3. Runner sudah tanpa capability,
   hanya-baca, dan tanpa internet.

## Checklist auditor

| Butir | Hasil |
| --- | --- |
| Isi PR sesuai instruksi | Ya. Penyimpangan (dua jaringan edge, variabel `_FILE`, `N8N_WEBHOOK_URL`) dicatat dengan alasan dan dapat diterima |
| Tidak ada rahasia di diff dan riwayat | Ya |
| Semua versi dikunci | Ya |
| Skrip idempoten dan gagal dengan jelas | Ya |
| Bukti membuktikan klaim | Sebagian. Bukti dari server asli belum ada |
| Cara mematikan dan membatalkan ada di runbook | Ya |
| Alert dan log tanpa data pribadi | Belum ada alert. Runbook mengingatkan soal isi log |
| Fokus audit khusus paket | Diperiksa semua |

## Tidak diverifikasi

- VPS asli: sertifikat Let's Encrypt, tunnel dari komputer admin, dan login dengan MFA (ditunda sampai UAT).
- Beban nyata terhadap batas RAM, dan perilaku saat disk penuh.
- Perintah pemulihan rahasia, pembatalan ke commit lama, pemutakhiran Docker, dan
  `mfa:disable` di runbook 02. Dibaca, tidak dijalankan.
- Catatan restore untuk F0-8 di `docs/KEPUTUSAN.md`. Diuji di paket F0-8.
- Klaim soal isi dokumentasi n8n, karena repo itu di luar akses sesi audit.
