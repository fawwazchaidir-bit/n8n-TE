# Log Keputusan

Sumber: "Instruksi Developer Fase 0 — Infrastruktur Integrasi n8n" (24 Des 2026), termasuk revisi v1.1 sampai v1.10,
dan "Instruksi Developer Fase B-0" revisi v1.1 sampai v1.8 (D-71 sampai D-88).
Hanya sesi perencana dan pemilik yang mengubah keputusan.

## Keputusan dan asumsi

| Kode | Keputusan | Status | Dibutuhkan sebelum |
| --- | --- | --- | --- |
| D-01 | n8n Community Edition self-host, bukan n8n Cloud | Dikunci (15 Des 2026) | — |
| D-02 | VPS di data center Malaysia (Hostinger). Diubah 27 Des 2026 dari “Indonesia” atas keputusan pemilik (D-65) | Dikunci (15 Des 2026) | — |
| D-03 | Staging dan produksi berada di **VPS yang sama** sebagai project Docker terpisah (database, volume, rahasia, dan subdomain sendiri). Dievaluasi ulang saat integrasi go-live Februari 2027. Menggantikan rencana dua VPS | Dikunci (24 Des 2026) | — |
| A-01 | Satu VPS Hostinger baru khusus integrasi: 2 vCPU, 8 GB RAM, 100 GB NVMe. Tidak dipakai bersama aplikasi lain | Dikunci (24 Des 2026) | — |
| A-02 | VPS kosong: Ubuntu 26.04 LTS polos tanpa template Hostinger (dukungan standar sampai April 2031). Docker dan seluruh stack dipasang dari repo | Dikunci (24 Des 2026) | — |
| A-03 | Domain `n8n.trilogikaedutama.id` (produksi) dan `n8n-staging.trilogikaedutama.id` (staging), keduanya mengarah ke IP VPS yang sama | Dikonfirmasi pemilik (24 Des 2026) | F0-2 |
| A-04 | Repo `n8n-TE` **tetap public atas keputusan pemilik (24 Des 2026); aturan tambahan ada di revisi v1.1** | Dikonfirmasi pemilik (27 Des 2026) | F0-1 |
| A-05 | Autentikasi event masuk memakai skema `FMS1-HMAC-SHA256` milik Finance, dengan header dan string kanonik yang sama, supaya Web utama bisa memakai ulang klien FMS-nya (sejalan dengan K3) | Dikonfirmasi pemilik (27 Des 2026) | F0-6 |
| A-06 | Alert dikirim ke grup Telegram “Integrasi Trilogika” | Dikonfirmasi pemilik (27 Des 2026) | F0-7 |
| A-07 | Backup terenkripsi disalin ke Google Drive kantor lewat `rclone`, sama seperti tujuan backup Finance (keputusan Finance #141) | Dikonfirmasi pemilik (27 Des 2026) | F0-8 |
| A-08 | Sesi AI tidak diberi akses SSH ke server. Semua langkah di server dijalankan pemilik/admin dari runbook yang disiapkan developer | Dikonfirmasi pemilik (24 Des 2026) | F0-2 |

## Keputusan revisi v1.1 (D-04 sampai D-20)

Kalau bertentangan dengan bagian lain instruksi, revisi v1.1 yang berlaku.

| Kode | Temuan | Keputusan | Paket |
| --- | --- | --- | --- |
| D-04 | VPN belum dipilih, firewall SSH bergantung padanya | **Tanpa VPN.** Editor tidak pernah lewat Caddy, hanya didengarkan di `127.0.0.1` server (produksi `5678`, staging `5679`) dan dibuka lewat SSH tunnel (`ssh -N -L 5678:127.0.0.1:5678 -L 5679:127.0.0.1:5679 ops@<IP>`). Port 22 dibuka untuk semua IP, tetapi hanya menerima kunci (tanpa password, tanpa root, `MaxAuthTries 3`) dan dilindungi fail2ban. Keputusan perencana, dapat dibatalkan pemilik | F0-2, F0-3 |
| D-05 | Allowlist rentang VPN tidak akan cocok dengan DNS publik | Tidak relevan lagi karena D-04. Tidak ada split DNS | — |
| D-06 | Akun owner dibuat sebelum pembatasan akses ada | Caddyfile default-tolak masuk ke F0-3: hanya `/webhook/*` dan `/healthz` diteruskan, semua path lain 403. F0-4 menjadi paket pengujian dan pengerasan aturan itu | F0-3, F0-4 |
| D-07 | n8n stabil sudah 3.x, mode task runner belum dihitung | Pakai versi stabil 3.x terbaru saat F0-3, dikunci persis. Mode runner mengikuti rekomendasi produksi di dokumentasi versi itu. Kalau runner eksternal, hanya `INTEGRATION_MASTER_KEY` yang diteruskan ke container runner, bukan seluruh environment. Karena `docs.n8n.io` tidak bisa dibuka, developer merujuk sumber dokumentasi di repo GitHub `n8n-io/n8n-docs` dan catatan rilis | F0-3 |
| D-08 | Dukungan Postgres 16 di n8n diperkirakan segera berakhir | **Postgres 17** untuk stack n8n dan image CI. Bukan 18, karena terlalu baru. Developer memverifikasi matriks dukungan untuk versi n8n yang dikunci | F0-1, F0-3 |
| D-09 | **Blocker:** string kanonik FMS1 tidak ada | Spesifikasi lengkap di bawah. Hipotesis developer **benar** dan sama persis dengan dokumentasi Finance | F0-6 |
| D-10 | Amplop v1 tanpa skema, nilai `source` tidak konsisten | Skema di bawah. Nilai `source` resmi: `web`, `lms`, `teone`, `finance`, `portal`, `n8n`, `test`. Contoh `web_utama` di blueprint tidak berlaku | F0-6 |
| D-11 | Isi event tidak disimpan | Tambah tabel `event_inbox` di `0001_init.sql` dan dispatcher yang meneruskan ulang event macet. DDL di bawah | F0-5, F0-6 |
| D-12 | Aturan klaim idempotensi belum ada | Klaim atomik dengan lease 10 menit. SQL di bawah | F0-5, F0-6 |
| D-13 | Bot Telegram dibutuhkan sejak F0-6 | Pembuatan bot dan grup dimajukan menjadi prasyarat F0-6 | F0-6 |
| D-14 | `/webhook/*` tanpa rate limit, `scopes` tidak dicek | Router wajib memeriksa scope `events:write` dan kecocokan `source`. Tidak ada penulisan database sebelum tanda tangan terbukti valid (kunci tidak dikenal atau tanda tangan salah → 401 tanpa menulis apa pun). Rate limit per IP di Caddy **ditunda** sampai go-live fase B, diganti jail fail2ban yang memblokir IP selama 1 jam setelah 20 jawaban 401 dalam 10 menit | F0-4, F0-6 |
| D-15 | Menonaktifkan workflow lewat SQL belum tentu membuat restore diam | Pengaman utama: project restore memakai jaringan Docker `internal: true` tanpa akses keluar. Nonaktivasi lewat SQL tetap dipakai sebagai lapis kedua | F0-8 |
| D-16 | Uji restore membawa kunci privat ke server | Dekripsi di komputer pemilik, hasilnya dialirkan lewat SSH: `age -d -i kunci.txt backup.age \| ssh ops@<IP> 'docker exec -i <restore-pg> pg_restore …'`. Kunci privat tidak pernah menyentuh server | F0-8 |
| D-17 | Token Drive di server bisa menghapus semua backup | Backup disimpan di Shared drive khusus. Akun yang dipakai `rclone` di server diberi peran **Contributor** (bisa menambah file, tidak bisa menghapus). Retensi dijalankan dari luar server oleh akun berperan Content manager, misalnya Apps Script terjadwal. Kalau paket Workspace tidak mendukung Shared drive: folder khusus, retensi tetap dari luar server, dan backup mingguan Hostinger menjadi lapis independen | F0-8 |
| D-18 | VPS mati atau backup tidak jalan tidak memicu alert | Pemantau eksternal **wajib**: cek `/healthz` kedua host tiap 5 menit, plus heartbeat backup (`backup.sh` memanggil URL heartbeat setelah sukses; tidak ada panggilan dalam 26 jam → alert ke email dan Telegram). Akunnya dibuat pemilik sebelum F0-7 | F0-7, F0-8 |
| D-19 | Hal yang ditangani developer sendiri | Disetujui semua: isolasi jaringan staging dari produksi, uji IP asli di Caddy, `GRANT USAGE` pada sequence, consumer menulis `failed_events` sendiri, semua sub-workflow dipublish, retry menandatangani ulang dengan timestamp dan nonce baru, ekspor workflow disaring (nama, email, `pinData`) | Paket terkait |
| D-20 | 35 temuan Minor | Tidak perlu keputusan perencana. Developer menanganinya di paket terkait dan mencantumkannya di laporan PR. Yang ternyata menyentuh keputusan, diangkat sebagai PERTANYAAN UNTUK PERENCANA | Paket terkait |

**Spesifikasi `FMS1-HMAC-SHA256` (D-09)**, sesuai `docs/INTEGRATION.md` di repo Finance:

| Header | Isi |
| --- | --- |
| `X-FMS-Key` | Key ID |
| `X-FMS-Timestamp` | Detik Unix saat ini, selisih dengan server maksimal 300 detik |
| `X-FMS-Nonce` | 16–64 karakter `[A-Za-z0-9_-]`, baru untuk setiap permintaan |
| `X-FMS-Signature` | `hex(HMAC-SHA256(rahasia, string_kanonik))`, memakai seluruh string rahasia |
| `Idempotency-Key` | Wajib untuk metode selain GET: 8–128 karakter `[A-Za-z0-9_.:-]`. Untuk router n8n, nilainya wajib sama dengan `event_id` |

String kanonik terdiri dari tujuh baris yang digabung dengan `\n`, tanpa baris baru di akhir:

```text
FMS1-HMAC-SHA256
<METHOD huruf besar>
<PATH tanpa host dan query>
<QUERY kanonik: pasangan nama=nilai dikodekan RFC 3986, diurutkan menurut nama lalu nilai, digabung "&"; kosong bila tidak ada query>
<TIMESTAMP>
<NONCE>
<sha256 heksa dari badan mentah; untuk GET = sha256 dari string kosong>
```

Aturan yang sering salah: tanda tangani byte badan persis seperti yang dikirim (jangan serialisasi ulang JSON), spasi dikodekan `%20` bukan `+`, dan PATH adalah path yang dilihat aplikasi. Untuk router n8n, PATH-nya `/webhook/in/<source>`. Caddy tidak boleh menulis ulang path.

**Skema amplop v1 (D-10).** Field di luar daftar ini ditolak dengan 422.

| Field | Wajib | Aturan |
| --- | --- | --- |
| `event_id` | Ya | ULID 26 karakter, sama dengan `Idempotency-Key` |
| `event_type` | Ya | Huruf kecil, format `kata.kata` (regex `^[a-z]+(\.[a-z_]+)+$`) |
| `event_version` | Ya | Bilangan bulat ≥ 1 |
| `source` | Ya | Salah satu nilai resmi D-10, dan harus sama dengan `source` milik klien serta path router |
| `occurred_at` | Ya | ISO 8601 dengan offset zona waktu |
| `correlation` | Tidak | Objek, misalnya berisi `lead_id`, `order_ref`, `global_contact_id` |
| `data` | Ya | Objek, boleh kosong `{}` |

**Tabel `event_inbox` (D-11)**, ditambahkan ke `0001_init.sql`:

```sql
create table event_inbox (
  event_id text primary key,
  key_id text not null references api_clients,
  source text not null, event_type text not null,
  event_version int not null, occurred_at timestamptz not null,
  payload jsonb,                      -- dikosongkan setelah 90 hari
  status text not null default 'received'
    check (status in ('received','dispatched','skipped')),
  received_at timestamptz not null default now(),
  dispatched_at timestamptz,
  payload_redacted_at timestamptz
);
```

Router menyimpan amplop ke `event_inbox` sebelum menjawab 202. Duplikat dideteksi lewat primary key tabel ini. Workflow `00-dispatcher` berjalan tiap 2 menit dan meneruskan ulang baris `received` yang berumur lebih dari 2 menit. `00-housekeeping` mengosongkan `payload` setelah 90 hari, sedangkan metadata tetap disimpan 12 bulan (pola yang sama dengan keputusan Finance #120).

**Klaim idempotensi per konsumen (D-12).** `processed_events` ditambah kolom `claimed_at timestamptz` dan `attempts int not null default 0`. Setiap konsumen mengawali kerjanya dengan:

```sql
insert into processed_events (event_id, consumer, status, claimed_at, attempts)
values ($1, $2, 'processing', now(), 1)
on conflict (event_id, consumer) do update
  set status = 'processing', claimed_at = now(),
      attempts = processed_events.attempts + 1
  where processed_events.status = 'failed'
     or (processed_events.status = 'processing'
         and processed_events.claimed_at < now() - interval '10 minutes')
returning attempts;
```

Kalau tidak ada baris yang dikembalikan, konsumen berhenti tanpa galat: event sudah selesai, sudah dilewati, atau sedang dikerjakan eksekusi lain.

**Pembagian resource (D-07, D-08) untuk VPS 8 GB.** Spesifikasi 8 GB dikonfirmasi pemilik (24 Des 2026). Tabel ini menggantikan tabel pembagian resource di F0-3.

| Container | CPU | RAM |
| --- | --- | --- |
| `prod` n8n | 1,25 | 2 GB |
| `prod` runner (bila eksternal) | 0,5 | 0,5 GB |
| `prod` Postgres 17 | 0,75 | 1,5 GB |
| `staging` n8n | 0,5 | 1 GB |
| `staging` runner (bila eksternal) | 0,25 | 0,25 GB |
| `staging` Postgres 17 | 0,25 | 0,75 GB |
| `edge` Caddy | 0,25 | 128 MB |

Sisa sekitar 1,9 GB untuk sistem dan Gotenberg di fase B2, ditambah swap 4 GB.

## Keputusan revisi v1.2 (D-21 dan D-22)

| Kode | Keputusan |
| --- | --- |
| D-21 | Angka CI disetujui: runner `ubuntu-24.04`, `actions/checkout` v7.0.1 dikunci ke commit, gitleaks 8.30.1 dengan checksum. Image Postgres CI **diganti ke `postgres:17.x` dengan digest** sesuai D-08 (menjawab M-4) |
| D-22 | Versi Node di CI dikunci lewat `actions/setup-node` (dikunci ke commit), memakai versi mayor Node yang sama dengan image n8n yang dikunci di F0-3. Sampai F0-3, pakai Node 24 LTS |

## Keputusan revisi v1.3 (D-23 sampai D-32)

Jawaban perencana (25 Des 2026) atas sembilan pertanyaan developer di PR F0-3.

| Kode | Pertanyaan | Keputusan |
| --- | --- | --- |
| D-23 | **No. 7: akses `/webhook-test/*`.** Teks F0-4 masih menyebut “dari IP yang diizinkan”, padahal D-04 menghapus allowlist IP | Tidak ada allowlist IP di mana pun. `/webhook-test/*` **ditutup (403) di kedua host** dan tidak pernah dibuka lewat Caddy. Uji URL test dilakukan dari komputer admin lewat SSH tunnel langsung ke port n8n (`http://localhost:5679/webhook-test/…` untuk staging). `tests/send-event.mjs` juga dijalankan lewat tunnel yang sama. Pengirim dari sistem lain di fase B selalu memakai `/webhook/*` di host staging dengan workflow aktif dan tanda tangan HMAC |
| D-24 | No. 1: kunci induk di runner (D-07) | Kunci induk hanya ada di container yang terbukti membutuhkannya. Cabut dari runner, lalu ulangi uji Code node. Kalau Code node tidak lagi bisa membacanya, kembalikan ke runner dan cabut dari container utama. Hasil uji dicatat di PR |
| D-25 | No. 2: angka healthcheck dan batas tunggu | Disetujui sesuai usulan developer |
| D-26 | No. 3: community packages, API publik, notifikasi, dan template dimatikan | Disetujui. Impor workflow di F0-9 memakai CLI, sehingga API publik tidak dibutuhkan |
| D-27 | No. 4: `/webhook-waiting/` tetap tertutup | Disetujui, sampai ada workflow yang membutuhkannya. Pembukaannya diajukan lewat PR |
| D-28 | No. 5: `/healthz` tetap 200 saat database mati | Disetujui. Caddy membuka `/healthz/readiness` secara publik juga (hanya berisi status), dan pemantau eksternal di F0-7 memakai endpoint readiness ini |
| D-29 | No. 6: versi Docker dan `daemon.json` | Disetujui: versi Docker dikunci dan dicatat, dan `daemon.json` mengikat port bawaan ke `127.0.0.1` sebagai lapis kedua |
| D-30 | No. 8: AppArmor untuk runner | Tidak di Fase 0. Ditinjau ulang di pengerasan sebelum go-live fase B |
| D-31 | No. 9: hak bawaan lain milik `integ_app` | Risiko diterima di Fase 0, dengan batas di role `integ_app`: `temp_file_limit = '1GB'`, `statement_timeout = '60s'`, `idle_in_transaction_session_timeout = '60s'`. Diterapkan lewat migrasi atau skrip init dan diuji |
| D-32 | 2FA owner ditunda sampai UAT (keputusan pemilik 25 Des 2026) | UAT Fase 0 adalah sesi uji akhir pemilik setelah F0-9 selesai, sebelum gate Fase 0 ditandatangani. 2FA wajib aktif paling lambat saat UAT Fase 0 (diperbarui keputusan pemilik 26 Des 2026; syarat “sebelum kredensial asli pertama” dicabut). Risiko yang diterima: kredensial Telegram staging (D-48) masuk ke n8n sebelum 2FA aktif, dengan pengurang editor hanya lewat SSH tunnel. Gate Fase 0 tetap mensyaratkan owner ber-2FA. Runbook 02 disesuaikan |

## Keputusan revisi v1.4 (D-33 sampai D-41)

Jawaban perencana (26 Des 2026) atas sembilan pertanyaan developer di PR F0-4.

| Kode | Pertanyaan | Keputusan |
| --- | --- | --- |
| D-33 | No. 1: arti “1 MB” | 1 MB = 1.000.000 byte |
| D-34 | No. 2: umur log akses bisa melewati 90 hari | Rotasi berbasis ukuran (10 MB × 5 per host, hapus setelah 90 hari) diterima untuk Fase 0. **Sebelum go-live fase B**, log yang memuat IP wajib punya batas umur tegas 90 hari, termasuk file yang sedang aktif. Cara teknisnya diajukan developer di paket pengerasan fase B |
| D-35 | No. 3: header keamanan | Disetujui: HSTS satu tahun tanpa `includeSubDomains` dan tanpa `preload`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`. Konsekuensinya, kedua host wajib selalu HTTPS selama setahun |
| D-36 | No. 4: aturan 411, 415, dan HTTP/1.1 saja | Disetujui. Semua pengirim yang direncanakan memakai JSON tanpa kompresi. Kalau kelak ada pengirim yang butuh tipe konten lain atau kompresi, diajukan lewat PR |
| D-37 | No. 5: server sendiri dikecualikan dari blokir? | **Tidak dikecualikan.** Blokir satu jam membuat rahasia yang salah cepat ketahuan. Runbook mencantumkan cara membuka blokir manual. F0-7 menambahkan alert Telegram setiap kali fail2ban memblokir IP |
| D-38 | No. 6: jadwal D-24, D-26, D-29, D-31 | **D-31 di F0-5**, sebagai langkah terpisah yang dijalankan dengan role admin database (skrip init tidak berjalan ulang di database yang sudah ada), lalu diverifikasi oleh `deploy.sh periksa`. **D-24 dan D-26 juga di PR F0-5**, sebagai commit terpisah, supaya selesai sebelum F0-6 dimulai. **D-29 bersama F0-7** |
| D-39 | No. 7: unggahan terputus | Opsi (a): diterima apa adanya, karena router F0-6 memverifikasi tanda tangan atas badan mentah. F0-6 wajib menyertakan uji badan separuh yang terbukti ditolak 401 |
| D-40 | No. 8: batas koneksi atau memori Caddy | Ditunda, dibahas bersama rate limit (D-14) sebelum go-live fase B |
| D-41 | No. 9: angka teknis lain (prioritas nftables -150, tunggu jail 30 × 1 detik, tunggu log dan aturan blokir 10 × 1 detik) | Disetujui |

## Keputusan revisi v1.5 (D-42 sampai D-47)

Jawaban perencana (26 Des 2026) atas lima pertanyaan developer di PR F0-5 dan temuan audit
F0-5 m-2.

| Kode | Pertanyaan | Keputusan |
| --- | --- | --- |
| D-42 | No. 1: `schema_migrations` hanya-baca bagi `integ_app` | Disetujui |
| D-43 | No. 2: penghapusan metadata `event_inbox` setelah 12 bulan | `integ_app` tidak diberi `DELETE`. Dibuat fungsi `SECURITY DEFINER` milik `integ_owner` yang hanya menghapus baris berumur lebih dari 12 bulan, lewat migrasi baru, dan `integ_app` hanya diberi hak `EXECUTE`. Dikerjakan di PR F0-6 bersama `00-housekeeping` |
| D-44 | **No. 3: mode workflow sistem** | `config.mode` **hanya untuk router (`00-router-*`) dan konsumen.** Workflow sistem (`00-error-handler`, `00-dispatcher`, `00-retry-failed`, `00-housekeeping`, `00-daily-summary`) dikendalikan lewat status aktif di n8n sesuai `workflows/manifest.json`, dan **selalu aktif** di kedua environment. Baris `mode` untuk workflow sistem dihapus lewat migrasi baru di PR F0-6. Alasannya: error handler yang ikut mati berarti event gagal tidak tercatat |
| D-45 | No. 4: batas waktu yang bisa dilepas sendiri oleh `integ_app` | Risiko diterima. Tujuannya menahan query macet, dan perubahan yang menetap tertangkap `periksa` |
| D-46 | No. 5: `/api/v1` dan `mcp-registry` | `/api/v1` diterima, karena hanya terjangkau lewat SSH tunnel dengan sesi login. `mcp-registry` dimatikan di F0-6 setelah diuji tidak mengganggu editor |
| D-47 | **Temuan m-2: data pribadi di `failed_events` tanpa batas umur** | `00-housekeeping` mengosongkan `payload` baris berstatus `resolved` yang berumur lebih dari 90 hari, dan mencatat waktunya di kolom baru `payload_redacted_at` (ditambahkan lewat migrasi di PR F0-6). Baris yang belum `resolved` tetap menyimpan payload karena masih dibutuhkan untuk proses ulang. Baris `dead` yang belum ditangani lebih dari 30 hari terus muncul di ringkasan harian sampai diselesaikan |

## Keputusan revisi v1.6 (D-48 sampai D-50)

Penegasan perencana sebelum F0-6 (26 Des 2026).

| Kode | Hal | Keputusan |
| --- | --- | --- |
| D-48 | Bukti F0-6 butuh alert Telegram, tetapi kredensial Telegram baru disiapkan di F0-7 | Kredensial Telegram **staging** dimajukan ke F0-6, memakai bot @TrilogikaAlert_bot dan grup “Integrasi Trilogika” yang sama. Setiap alert dari staging diawali label `[STAGING]`. Pemilik memasukkan token dan chat ID ke n8n staging. Kredensial produksi dan `monitor.sh` di host tetap di F0-7 |
| D-49 | D-44 memakai `workflows/manifest.json`, tetapi berkas itu baru dibuat di F0-9 | Manifest dibuat di F0-6 dan memuat semua workflow F0-6 beserta status aktifnya per environment. Skrip impor/ekspor dan pemeriksa drift tetap di F0-9 |
| D-50 | D-44 menyebut workflow sistem selalu aktif di kedua environment | Di F0-6, workflow hanya dipasang dan diaktifkan di **staging**. Produksi menyusul lewat siklus promosi F0-9. Aturan “selalu aktif di kedua environment” berlaku penuh sejak promosi pertama ke produksi. Sampai saat itu, n8n produksi belum berisi workflow dan tidak menerima event |

## Keputusan revisi v1.7 (D-51 sampai D-53)

Syarat resmi fase B dari audit F0-6 (26 Des 2026). Daftar gabungan "syarat masuk fase B"
ada di instruksi, revisi v1.7.

| Kode | Keputusan |
| --- | --- |
| D-51 | **Sebelum workflow pertama yang memproses data asli** (konsumen pertama fase B, baik mode `shadow` maupun `live`): (a) penyaring alert menyamarkan semua isi dalam tanda kutip yang bukan nama tabel atau kolom, atau hanya mengirim kode galat (m-1); (b) klaim basi yang sudah melewati `retry.max_attempts` langsung dicatat `dead` dan memicu alert, supaya event yang terus membuat n8n mati tidak diulang tanpa batas (m-2); (c) angka di atas 2^53 ditolak dengan 422 (PR #12 no. 7), dengan tenggat sendiri: **sebelum pengirim pertama**, sama dengan D-57 dan daftar syarat fase B |
| D-52 | **Sebelum go-live fase B:** pembatas permintaan (rate limit) terpasang, sekaligus menjawab D-14, D-40, dan m-3 (event sah sempat tertunda sekitar 100 detik saat banjir permintaan di staging) |
| D-53 | Pertanyaan PR #12 no. 1–10 disahkan sesuai pendapat auditor: awalan `intk_` dipertahankan (penyesuaian Web utama masuk rencana B1); angka baru Fase 0 disetujui; dedup tanpa ID referensi untuk alert `GAGAL`; retry tidak berjalan di mode `shadow`; hak `UPDATE` per kolom di `event_inbox`; perubahan klaim D-12 disetujui; batas amplop 256 KB; tiga pemantauan tambahan masuk `monitor.sh` di F0-7 |

## Keputusan revisi v1.8 (D-54 sampai D-63)

Jawaban pertanyaan developer di PR #14 (F0-7) dan PR #15 (F0-8), 27 Des 2026. Disalin dari
instruksi revisi v1.8, termasuk butir (c) D-51 di atas yang kini bertenggat sendiri.

**PR #14 — F0-7 Alert & monitoring**

| Kode | Pertanyaan | Keputusan |
| --- | --- | --- |
| D-54 | No. 1: angka baru | Disetujui semuanya |
| D-55 | No. 2: IP disamarkan di alert | Cukup. Alamat lengkap hanya tersedia di server |
| D-56 | No. 3: alert blokir SSH | Jalankan sesuai D-37 selama seminggu pertama. Kalau rata-rata alert blokir SSH lebih dari 10 per hari, blokir SSH dipindah ke ringkasan harian, sedangkan blokir di pintu web tetap dikirim langsung. Pemilik memutuskan berdasarkan hitungan minggu itu |
| D-57 | No. 4: batas amplop 256 KB | Dikerjakan bersama penolakan angka di atas 2^53, sebelum pengirim pertama fase B |
| D-58 | Temuan m-2: IP lengkap masuk journal | Masuk ke cakupan D-34: sebelum go-live fase B, journal yang memuat IP juga dibatasi umurnya 90 hari |

**PR #15 — F0-8 Backup & restore**

| Kode | Pertanyaan | Keputusan |
| --- | --- | --- |
| D-59 | No. 1: angka baru | Disetujui semuanya |
| D-60 | No. 2: `config` di arsip volume (temuan m-3) | **Dikecualikan.** File itu memuat kunci enkripsi n8n, padahal kunci tersebut hanya boleh ada di server aktif dan di password manager. Restore memakai `N8N_ENCRYPTION_KEY` dari password manager, sesuai alur D-16 |
| D-61 | No. 3: dump dua database tidak pada detik yang sama | Cukup untuk Fase 0. Ditinjau ulang sebelum konsumen pertama dengan data asli |
| D-62 | No. 4: tanpa Shared drive | Diterima sebagai cadangan, dengan syarat backup mingguan Hostinger aktif dan terbukti. Karena pemilik sudah menyiapkan Shared drive, **Shared drive tetap dipakai** sebagai tujuan utama |
| D-63 | No. 5: file menumpuk saat unggah gagal | Tidak diberi batas. Menghapus satu-satunya salinan lebih berbahaya, dan kondisi ini sudah dijaga dua alert |

**Tambahan ke daftar syarat masuk fase B**

| Kapan | Syarat | Asal |
| --- | --- | --- |
| Sebelum pengirim pertama | Batas amplop 256 KB ditegakkan | D-57 |
| Sebelum pengirim pertama dari Web utama | Klien FMS di Web utama menerima awalan key ID `intk_` (rencana B1) | D-53 |
| Sebelum konsumen pertama dengan data asli | Tinjau konsistensi waktu dump kedua database | D-61 |
| Sebelum konsumen pertama dengan data asli | Pemberitahuan privasi dan persetujuan di form pendaftaran menyebut bahwa data dapat diproses dan disimpan di luar Indonesia (VPS Malaysia, Google Drive). Teksnya diperiksa pihak yang paham UU PDP | D-65, D-67 |
| Sebelum go-live fase B | Journal yang memuat IP dibatasi umurnya 90 hari | D-58 |
| Sebelum go-live fase B | Evaluasi ulang staging dan produksi di satu VPS: tetap satu VPS dengan batas resource, atau staging dipindah ke VPS terpisah, berdasarkan pemakaian RAM dan CPU selama Fase 0 | D-03 |

Temuan audit F0-7 m-1 (alert saat disk penuh) ditangani sesuai D-20 di paket F0-9, atas
permintaan pemilik, supaya PR F0-8 tidak melebar.

## Keputusan revisi v1.9 (D-64)

Cara resmi server mengunggah backup, 27 Des 2026. Disalin dari instruksi revisi v1.9.

| Kode | Pertanyaan | Keputusan |
| --- | --- | --- |
| D-64 | PR #17: service account sebagai cara resmi server mengunggah backup? | **Disetujui**, sejalan dengan pendapat auditor. Service account Google di project khusus (hanya Google Drive API aktif) menjadi satu-satunya identitas server untuk `rclone`, dengan peran **Contributor** di Shared drive backup, tanpa peran lain. File kunci JSON disimpan di server dengan mode 600 milik root, dan salinannya di password manager kantor. Kunci dirotasi setahun sekali, atau segera saat ada staf teknis yang keluar. Retensi tetap dijalankan dari luar server oleh akun berperan Content manager (D-17). Tidak menambah biaya lisensi Workspace |

## Keputusan revisi v1.10 (D-65 sampai D-67)

Lokasi VPS, URL heartbeat, dan data lintas negara, 27 Des 2026. Disalin dari instruksi revisi v1.10.

| Kode | Hal | Keputusan |
| --- | --- | --- |
| D-65 | Temuan auditor: menurut hPanel, VPS berada di data center Malaysia, tidak sesuai D-02 | **Tetap di Malaysia** (opsi A), keputusan pemilik 27 Des 2026. D-02 diubah. Alasan: F0-1 sampai F0-8 sudah terpasang dan lolos audit di server ini, latensi regional rendah, dan pemindahan tidak memberi manfaat bisnis yang sepadan. Tidak ada pemindahan server. F0-9 tetap berjalan |
| D-66 | URL heartbeat backup sempat terlihat di tangkapan layar | Tidak diganti, keputusan pemilik 27 Des 2026. Risiko yang diterima: orang yang tahu URL itu bisa mengirim heartbeat palsu dan menutupi backup yang gagal. Alert kegagalan dari `backup.sh` sendiri tetap berjalan sebagai pengaman kedua |

**D-67 (27 Des 2026):** data peserta nantinya diproses di VPS Malaysia dan backup-nya disimpan di Google Drive. Karena itu, sebelum konsumen pertama dengan data asli, pemberitahuan privasi dan persetujuan di form pendaftaran wajib menyebut bahwa data dapat diproses dan disimpan di luar Indonesia, dan teksnya diperiksa pihak yang paham UU PDP. Butir ini masuk daftar syarat fase B.

## Keputusan revisi v1.11 (D-68 sampai D-70)

Jawaban PR #18 (F0-9), 28 Des 2026. Disalin dari instruksi Fase 0 revisi v1.11.

| Kode | Hal | Keputusan |
| --- | --- | --- |
| D-68 | PR #18 no. 1: angka baru F0-9 | Disetujui semuanya |
| D-69 | PR #18 no. 2: kunci age klasik | Diterima sampai age di server mendukung kunci pascakuantum. Ditinjau saat pengerasan sebelum go-live fase B |
| D-70 | PR #18 no. 3: jalur tanpa Shared drive dihapus | Disetujui. D-64 menetapkan service account sebagai satu-satunya identitas server, sehingga D-62 tidak berlaku lagi |

## Keputusan Fase B-0 revisi v1.1 (D-71 sampai D-76)

Disahkan pemilik, 1 Jan 2027. Jawaban audit PR #21 (B0-1) dan PR #22 (B0-6).

| Kode | Hal | Keputusan |
| --- | --- | --- |
| D-71 | PR #21 no. 1: kiriman tanpa Content-Length ditolak 411 | Disetujui. Kontrak autentikasi mewajibkan Content-Length untuk semua pengirim. Klien HTTP Web utama (Laravel), LMS (Laravel), FMS, dan TE One (Node fetch dengan badan string) mengirimnya secara bawaan. Tetap diuji di UAT tiap aplikasi sebelum router dinyalakan |
| D-72 | PR #21 no. 2: penolakan 413 dari Caddy tidak masuk ringkasan harian | Disetujui. Banjir 413 ditangani rate limit B0-3, dan jejaknya tetap ada di log akses |
| D-73 | PR #21 no. 3: peninjauan kunci age (D-69) | Disetujui masuk B0-5, sebagai dokumen tinjauan ketiga docs/tinjauan/B0-5-AGE.md |
| D-74 | PR #21 no. 4: rejection_counts tanpa retensi | Disetujui, dengan syarat tabel hanya memuat jam, sumber, kode, dan jumlah: tanpa IP, key ID, atau isi permintaan. Syarat ini dikunci uji |
| D-75 | PR #21 no. 5: uji staging dijalankan dari container n8n | Disetujui, dengan syarat skrip memanggil URL publik staging (lewat Caddy), bukan alamat internal, supaya 411 dan 413 di pintu masuk ikut teruji. Rahasia dibaca dari environment container, keluaran hanya kode jawaban per kasus |
| D-76 | PR #22: sisa kode ui-avatars.com di LMS | Temuan diterima. Hasil periksa kode: baris itu berada di dalam komentar HTML di layouts/classroom.blade.php, jadi browser tidak memanggil ui-avatars.com. Tetapi Blade tetap mencetak nama peserta di sumber halaman, dan baris itu bisa aktif lagi bila komentarnya dibuka. Dihapus lewat paket LMS L8-7 (dokumen instruksi LMS). Teks privasi tidak perlu menyebut ui-avatars.com |

## Keputusan pemilik di luar tabel

- 24 Des 2026: repo `n8n-TE` tetap **public** untuk fase awal, dikonfirmasi lagi oleh
  pemilik pada 24 Des 2026. Keputusan ini mengesampingkan A-04 dan bagian
  "Hal mendesak" di v1.1. Status A-04 diperbarui oleh perencana. Revisi v1.2 menyatakan
  instruksi sudah sejalan dengan keputusan ini (M-1 ditutup).
- 24 Des 2026: pemilik menyetujui A-03 dan A-08. Status di dokumen instruksi
  diperbarui oleh perencana.
- 25 Des 2026: 2FA (MFA) akun owner n8n baru **wajib saat UAT**, bukan di F0-3, sehingga
  bukti 2FA tidak menahan merge F0-3. Risiko selama ditunda dan saran auditor ada di
  `docs/audit/AUDIT-F0-3.md`. Waktu UAT dan batas wajib 2FA kemudian
  ditetapkan di D-32 (revisi v1.3).
- 26 Des 2026: 2FA akun owner wajib aktif **paling lambat saat UAT Fase 0**. Syarat
  "sebelum kredensial asli pertama dimasukkan ke n8n" di D-32 **tidak berlaku lagi**.
  Bagian lain D-32 tetap: gate Fase 0 mensyaratkan owner ber-2FA.
- 2 Jan 2027, PR #24 (B0-2): D-80 tetap apa adanya, kode tidak berubah. Jawaban tiga
  pertanyaan developer sesudah D-80 sampai D-82:
  1. Tambahan pada `bentuk_galat` di atas penyaring yang disetujui D-82 **diterima** (rinciannya
     di "Catatan developer B0-2").
  2. Pemberitahuan privasi menyebut apa adanya: catatan galat yang sudah disaring masih bisa
     memuat nama dan disimpan tanpa batas waktu.
  3. Galat berulang pada baris lama boleh utuh sampai putaran 03.00 berikutnya: **diterima**.

## Keputusan Fase B-0 (D-77 sampai D-79)

Disahkan pemilik 1 Jan 2027, dengan D-77 butir 4 diganti teks pemilik. Disalin dari "Instruksi
Developer Fase B-0" revisi v1.4. Teks privasi tetap diperiksa pemeriksa UU PDP sebelum dipasang.

### D-77: penyesuaian D-67 terhadap PP 33/2026

PP 33/2026 (peraturan pelaksana UU PDP) berlaku 16 Januari 2027, sebelum integrasi go-live. Teks
privasi disusun langsung mengikuti PP ini, bukan hanya UU PDP. D-67 diperluas menjadi:

1. **Persetujuan terpisah dan terbukti.** Kotak persetujuan tidak boleh digabung dengan syarat dan
   ketentuan, dan bukti persetujuan harus bisa ditunjukkan. Desain B1 (kotak terpisah, tidak
   tercentang, pilihan direkam dengan versi teks) sudah sesuai dan menjadi wajib.
2. **Isi pemberitahuan lengkap:** identitas pengendali dan narahubung pelindungan data, sumber data,
   dasar dan tujuan pemrosesan, kategori data, pihak ketiga, masa retensi per kategori (D-79),
   pengamanan, dan rincian transfer ke luar negeri.
3. **Transfer ke luar negeri** (VPS Malaysia, Google Drive, Meta, penyedia AI bila aktif). Lembaga
   PDP yang menilai kesetaraan negara tujuan belum terbentuk, jadi dasar pengiriman memakai
   pengaman: perjanjian pemrosesan data dengan setiap penyedia (Hostinger, Google, dan lainnya) dan
   satu catatan penilaian transfer per penyedia. Keduanya disimpan pemilik di luar repo. Tabel C1
   ditambah butir ini.
4. **Data anak (teks pemilik, 1 Jan 2027):** "Pendaftaran daring tidak dibatasi 18 tahun ke atas.
   Untuk peserta di bawah 18 tahun, form meminta nama, hubungan, dan nomor orang tua/wali. Admisi
   mengonfirmasi ke wali lewat WhatsApp, lalu mencatat tanggal dan petugasnya. Pendaftaran ditahan
   sampai wali setuju. Untuk rombongan sekolah, persetujuan wali dikumpulkan sekolah." Akibatnya di
   draf privasi: bagian 12 memakai opsi (b), kotak persetujuan wali di B1 dipakai, dan syarat C1
   no. 9 menjadi "verifikasi wali lewat WhatsApp berjalan dan tercatat".
5. **Narahubung pelindungan data** ditunjuk dan namanya atau jabatannya tercantum di pemberitahuan.
   Apakah Trilogika wajib menunjuk pejabat pelindungan data secara formal dinilai pemeriksa UU PDP.

**Tenggat (masukan auditor, revisi v1.3):** Web utama, LSP, LMS, dan layanan chat sudah
mengumpulkan data sekarang, jadi tenggat pemasangan teks privasi dan kotak persetujuan di
kanal-kanal itu adalah 16 Januari 2027, bukan go-live integrasi. Pemilik menjadwalkan pemeriksa
UU PDP dan mengisi `[ISI: …]` minggu ini. Teks tambahan yang baru benar setelah fiturnya menyala
(TE One, asisten AI, integrasi pembayaran) tetap mengikuti bagian C2 draf.

Paket aplikasi untuk butir 4: W-8 (Web utama), L8-8 (LMS), dan S-1 (LSP, di dokumen Paket Retensi &
Data Wali). Ketiganya meminta data wali untuk peserta di bawah 18 tahun dan menahan proses sampai
admisi mencatat konfirmasi wali. Target sebelum 16 Januari 2027.

### D-78: umur log website dan LMS

| Jenis log | Masa simpan | Alasan |
| --- | --- | --- |
| Log aplikasi dan server (termasuk IP pengunjung) | 14 hari (aplikasi), paling lama 90 hari (log akses server di hosting) | Sama dengan standar server integrasi (D-34) |
| Log autentikasi (login, IP, perangkat) | 180 hari | Menyelidiki akses tidak sah ke akun |
| Log aktivitas admin | 365 hari | Jejak perubahan data dan uang oleh admin |

Log akses bawaan cPanel (raw access log) tidak boleh diarsipkan tanpa batas: pemilik hosting
memastikan arsipnya mati atau terhapus paling lama 90 hari. Developer LMS memeriksa dan menyamakan
angka yang sama di repo LMS lewat paket terpisah.

### D-79: masa simpan data pendaftaran dan chat

| Kategori data | Masa simpan | Dihitung sejak |
| --- | --- | --- |
| Data inti peserta, riwayat pelatihan, nomor sertifikat | 10 tahun | Kelas atau sertifikasi terakhir |
| Berkas persyaratan sertifikasi (KTP, ijazah, foto, CV, portofolio, APL-01/02) | 5 tahun, atau lebih lama bila ketentuan LSP/BNSP mewajibkan | Asesmen. Dikonfirmasi manajer mutu LSP |
| Berkas persyaratan pelatihan non-sertifikasi | 1 tahun | Kelas selesai |
| Pendaftar batal atau tidak membayar | 12 bulan | Pendaftaran terakhir |
| Lead iklan yang tidak menjadi peserta | 12 bulan | Kontak terakhir |
| Isi chat WhatsApp peserta | 2 tahun | Pesan terakhir |
| Isi chat WhatsApp lead yang tidak menjadi peserta | 12 bulan | Pesan terakhir |
| Lampiran dokumen identitas yang dikirim lewat chat | 90 hari, setelah dipindah ke sistem pendaftaran | Diterima |
| Bukti persetujuan | Selama data yang disetujui masih disimpan | - |
| Data orang tua/wali (nama, hubungan, nomor) dan catatan konfirmasinya (tanggal, petugas) | Selama data peserta terkait masih disimpan | Ikut data peserta |
| Dokumen keuangan (invoice, kwitansi, jurnal) | 10 tahun, disimpan di Indonesia | Akhir tahun buku |

- UU KUP Pasal 28 ayat (11) mewajibkan dokumen dasar pembukuan disimpan 10 tahun di Indonesia.
  Lokasi server FMS perlu dipastikan. Bila FMS tidak di Indonesia, perlu salinan arsip resmi yang
  tersimpan di Indonesia. Salinan event di server integrasi Malaysia bukan dokumen pembukuan.
- Penegakan masa simpan (penghapusan otomatis) dikerjakan per aplikasi dalam paket terpisah.
- Angka 10 tahun untuk data inti peserta adalah keputusan bisnis (verifikasi sertifikat, penerbitan
  ulang, riwayat alumni), bukan kewajiban hukum, dan boleh dipersingkat.
- Syarat di tabel C1 draf privasi (masukan auditor, revisi v1.3): masa simpan sebuah kategori baru
  boleh ditayangkan di pemberitahuan privasi setelah penghapusannya benar-benar berjalan, baik
  otomatis maupun manual terjadwal dengan petugas dan catatan pelaksanaan. Kategori yang
  penghapusannya belum berjalan ditulis sesuai kenyataan saat itu, bukan angka target.

## Keputusan Fase B-0 revisi v1.5 (D-80 sampai D-82)

Jawaban perencana atas audit PR #24 (B0-2, commit `d38b2d8`), 2 Jan 2027. Disahkan pemilik.
Disalin dari "Instruksi Developer Fase B-0" revisi v1.5.

| Kode | Hal | Keputusan |
| --- | --- | --- |
| D-80 | Umur pesan galat mentah di `failed_events` | Disetujui, diperluas: kolom `error` di semua baris `failed_events`, dengan atau tanpa `event_id` dan apa pun statusnya, diganti dengan bentuk tersaring (`bentuk_galat`) 90 hari setelah dibuat. Kolomnya tidak dikosongkan total, supaya galat lama yang belum selesai tetap bisa didiagnosis tanpa data pribadi. Baris tetap ada. Aturan `payload` D-47 tidak berubah. Alasannya: sejak B0-2 pesan utuh disimpan di tabel ini, dan angka 90 hari sejalan dengan batas log teknis (D-34, D-78) yang akan ditulis di pemberitahuan privasi |
| D-81 | Batas 4.000 karakter untuk mencocokkan kode galat | Disetujui |
| D-82 | Angka lain di tabel "Angka dan pilihan B0-2 yang belum ditetapkan instruksi" | Disetujui seperti tertulis: daftar kode di `00-error-handler` dengan arti di runbook 05, redaman `[DEAD]` per `event_id`, redaman `UNKNOWN` per sidik pesan tersaring, dan penyaring `bentuk_galat` yang sama dengan sebelum B0-2 |

## Keputusan Fase B-0 revisi v1.7 dan v1.8 (D-83 sampai D-88)

Jawaban audit PR #26 (B0-3, commit `33f96cc`) dan hasil uji banjir staging, 2 Jan 2027. Disahkan
pemilik. Disalin dari "Instruksi Developer Fase B-0" revisi v1.7 dan v1.8. Tag `b0-v1` tidak dibuat
sebelum B0-3b terpasang di produksi (usul auditor, disahkan pemilik 2 Jan 2027).

| Kode | Hal | Keputusan |
| --- | --- | --- |
| D-83 | Batas sambungan serentak per IP | Disetujui sebagai paket kecil B0-3b, wajib selesai sebelum router pertama dinyalakan. Angka awal 200 sambungan per IP. Dasarnya bukti audit: 7.500 sambungan diam dari satu alamat memakai 325 MB, melewati batas memori Caddy 256 MB. Aturan dipasang di rantai yang benar-benar dilalui port yang dibuka Docker (misalnya `DOCKER-USER`), karena aturan `ufw` biasa bisa dilewati Docker. Uji wajib: dari luar server, sambungan ke-201 dari satu IP ditolak, IP lain tetap dilayani, dan pemantau uptime tidak terblokir. Angka final dicatat setelah uji |
| D-84 | `/healthz` 300 permintaan per menit per IP | Disetujui |
| D-85 | Batas 20 permintaan per 20 detik per IP (shared hosting), diubah menjadi 10 per 10 detik oleh D-87 | Disetujui, dengan syarat setiap pengirim ke router n8n (Web utama, LMS, FMS, TE One) menangani jawaban 429: menunggu sesuai header `Retry-After`, mengirim ulang event yang sama dengan `event_id` dan `Idempotency-Key` yang sama, dan tidak menghitung 429 sebagai percobaan gagal. Syarat ini dimasukkan ke aturan pengiriman Blueprint v0.2 dan ke paket outbox n8n tiap aplikasi |
| D-86 | Batas waktu tulis 60 detik | Disetujui |
| D-87 | Ubah D-85 dari 20 permintaan per 20 detik menjadi 10 per 10 detik per IP | Disetujui. Rata-rata tetap 60 per menit. Kiriman sah lebih dari 10 sekaligus dari satu IP dijawab 429 dan diulang pengirim sesuai D-85. Karena Web utama, LSP, dan LMS berbagi satu IP di shared hosting, worker outbox n8n di setiap aplikasi mengirim berurutan (tidak paralel) dan menghormati `Retry-After`, supaya antrean yang menumpuk setelah gangguan tidak saling berebut jatah. Dikerjakan di PR #26, lalu diaudit dan diuji banjir ulang |
| D-88 | `N8N_RUNNERS_AUTO_SHUTDOWN_TIMEOUT=0` di staging dan produksi, dan batas tunggu pengirim minimal 15 detik | Disetujui, lewat PR kecil terpisah yang selesai sebelum router pertama dinyalakan dan sebelum tag b0-v1. Pemakaian memori runner yang selalu menyala dicatat di tinjauan B0-7. Batas tunggu minimal 15 detik per permintaan ke router dimasukkan ke aturan pengiriman Blueprint v0.2 |

Uji banjir B0-3 di staging **belum lolos** (commit `33f96cc`, batas 20 per 20 detik): banjir
1.000 permintaan (20 × 401, 980 × 429), 30 dari 30 event sah diterima, tetapi satu butuh
**6,28 detik** (uji sebelumnya **5,63 detik**). Kesimpulan auditor: event sah antre di belakang
20 permintaan yang diloloskan sekaligus. Terpisah dari itu, runner n8n tidur setelah 15 detik
menganggur, sehingga event pertama setelah sepi butuh 6,0–6,5 detik walau tanpa banjir.

Syarat lulus uji banjir tetap: semua event sah tercatat dalam 5 detik. Bila setelah D-87 dan
D-88 masih meleset tipis, developer melaporkan angkanya dan pemilik memutuskan apakah syaratnya
diubah ke persentil (misalnya 95% dalam 5 detik, maksimum 10 detik). Event integrasi bersifat
asinkron, jadi selisih beberapa detik tidak berdampak ke peserta.

## Gate keluar Fase 0

**Disetujui pemilik pada 28 Des 2026.** Versi yang berjalan di produksi saat gate disetujui:
tag `f0-v1` (`dda3bdc`). Laporan audit F0-1 sampai F0-9 semuanya menyimpulkan layak merge.

| Syarat | Status | Bukti |
| --- | --- | --- |
| Asumsi A-01 sampai A-08 dikonfirmasi | Terpenuhi | Tabel di atas |
| Dua instance n8n dengan HTTPS sah, versi dikunci, owner ber-2FA | Terpenuhi | `periksa` di PR #18. 2FA aktif di kedua akun menurut pernyataan pemilik (D-32) |
| Editor tertutup dari luar, `/webhook/*` dan `/healthz` terbuka | Terpenuhi | `periksa` di PR #18 |
| Postgres tertutup dari luar, `integ_app` tidak bisa mengubah skema | Terpenuhi | `periksa` di PR #18 |
| Delapan skenario uji router lulus di staging | Terpenuhi | PR #18 |
| Vektor uji tanda tangan lulus di CI | Terpenuhi | CI PR #18 |
| Alert Telegram dari n8n dan `monitor.sh` | Terpenuhi | PR #12 dan PR #14 |
| Restore backup produksi ke lingkungan terisolasi, tanpa workflow aktif | Terpenuhi | PR #15. Saat itu produksi belum berisi workflow; penonaktifannya dibuktikan auditor di server tiruan (`docs/audit/AUDIT-F0-8.md`) |
| Satu siklus promosi workflow sampai produksi, pemeriksa drift bekerja | Terpenuhi | PR #18 |
| Runbook 01 sampai 05 ada dan sudah dipakai | Terpenuhi | PR #4, #6, #14, #15, dan #18 |

Catatan saat gate disetujui:

- Pemilik menyatakan jadwal pagi 28 Des 2026 normal. Saat catatan ini ditulis (06.37 WIB),
  ringkasan harian 07.00 belum waktunya terkirim, jadi baris backup di ringkasan itu belum
  dikonfirmasi. Ini bukan syarat gate.
- Persetujuan ini menutup Fase 0 saja. Router produksi tetap bermode `off`, dan daftar syarat
  fase B di atas tetap berlaku sebelum data asli diproses.

## Versi

Dikunci di F0-3 (24 Des 2026). Tag dan digest yang sama dipakai di `infra/`.

| Komponen | Versi | Digest |
| --- | --- | --- |
| `n8nio/n8n` | `3.7.6` (tag `stable`; 3.8.x masih beta) | `sha256:159f0a34add1ebc16dfc788997f2c2d7efafc505527ce735564245520df7d7b4` |
| `n8nio/runners` | `3.7.6-distroless` | `sha256:de67a6b46636e141841b85dda4417b457cf6eb52499a32d6437a8f86285e3833` |
| `postgres` (D-08) | `17.12` | `sha256:00bac32e99d4924150fa2a55aa5ae7ef0cea493b04f9484af55219ca20152a57` |
| `caddy` | `2.11.9` | `sha256:ba5419d52b77fc3e52d78418342ed27f009d9d36dbae790d12a5dfbbde1b4ab7` |

n8n 3.7.6 memakai Node 26.15.1, jadi Node di CI mengikuti (D-22). Image Postgres CI sama
dengan image stack.

Sumber yang dibaca (D-07, D-08): repo `n8n-io/n8n-docs` commit `10be55e` (24 Des 2026),
yaitu `deploy/host-n8n/configure-n8n/set-up-task-runners.md`,
`security/harden-task-runners.md`, `choose-n8ns-database.md`, dan
`changelog/v30-breaking-changes.md`, ditambah kode di dalam image 3.7.6. Matriks Postgres
di sana (per Juli 2026): **17 dan 18 didukung**, 16 hanya kompatibilitas sampai rilis
PostgreSQL 19.1.

Docker di server, dikunci di F0-7 (D-29). Daftarnya di `infra/docker-versi.txt`, dibaca
`harden.sh` dan `verify-host.sh`:

| Paket | Versi |
| --- | --- |
| `docker-ce`, `docker-ce-cli` | `5:29.10.2-1` |
| `containerd.io` | `2.4.3-1` |
| `docker-buildx-plugin` | `0.39.1-1` |
| `docker-compose-plugin` | `5.8.1-1` |

## Angka CI

Dipakai CI sejak F0-1. Image dan checksum dikunci supaya tidak berubah diam-diam.
Angka awal disetujui lewat D-21. Baris `actions/setup-node` dan Node.js adalah turunan
D-22 dan diajukan ke perencana di PR.

| Butir | Nilai | Dipakai di |
| --- | --- | --- |
| Runner CI | `ubuntu-24.04` (shellcheck 0.9.0 bawaan) | `.github/workflows/ci.yml` |
| `actions/checkout` | `v7.0.1`, commit `3d3c42e5aac5ba805825da76410c181273ba90b1` | `.github/workflows/ci.yml` |
| gitleaks | `8.30.1`, SHA-256 `551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb` (linux x64) | `.github/workflows/ci.yml` |
| `actions/setup-node` | `v7.2.0`, commit `8fccf151e3ba8038c300f83b40c8fd1e94f9c5ce` | `.github/workflows/ci.yml` |
| Node.js | `26.15.1` (mengikuti image n8n, D-22) | `.github/workflows/ci.yml` |
| Image Postgres untuk CI | `postgres:17.12`, digest `sha256:00bac32e99d4924150fa2a55aa5ae7ef0cea493b04f9484af55219ca20152a57` | `.github/workflows/ci.yml` |

## Catatan developer F0-3

Bukan keputusan. Isinya hal yang diwajibkan F0-3 untuk dicatat, plus temuan yang perlu
dilihat perencana.

### Risiko: environment terbaca dari workflow

Code node harus bisa membaca `INTEGRATION_MASTER_KEY`, jadi
`N8N_BLOCK_ENV_ACCESS_IN_NODE=false`. Akibatnya:

- Setiap orang yang bisa mengedit workflow di satu instance bisa membaca seluruh
  environment container n8n instance itu, lewat Code node maupun ekspresi `{{ $env.X }}`,
  termasuk `INTEGRATION_MASTER_KEY`. Rahasia API semua sistem konsumen diturunkan dari
  kunci itu (F0-6), jadi akun editor setara akses penuh ke autentikasi event.
- Diterima karena editor hanya terbuka lewat SSH tunnel (D-04), artinya hanya untuk
  pemegang kunci SSH server yang juga punya akun n8n.
- Pengurang: password database, kunci enkripsi, dan token runner diberikan sebagai berkas
  (variabel `_FILE`), sehingga tidak terbaca lewat `$env`. Diuji di 3.7.6.

Aturan turunannya: jangan menambah rahasia sebagai nilai environment di container n8n, dan
jangan memasukkan modul `process` ke allowlist Code node (bisa dipakai menembus allowlist).
`Object.keys($env)` selalu mengembalikan daftar kosong walau nilainya terbaca per nama,
jadi itu bukan bukti aman.

Kunci enkripsi juga tersimpan polos di volume n8n (`/home/node/.n8n/config`), sehingga
salinan volume ikut membawa kunci. Perlu diperhatikan di F0-8.

### Temuan soal D-07

Dengan runner mode external, `$env` di Code node membaca environment **proses n8n utama**,
bukan environment container runner (diuji di 3.7.6). Nilai yang dipakai Code node berasal
dari container n8n. Karena itu D-24 mencabut kunci induk dari container runner (F0-5), dan
Code node tetap bisa membacanya (diuji lagi di F0-5).

### Perbedaan nama variabel terhadap instruksi

| Instruksi | Dipakai | Alasan |
| --- | --- | --- |
| `WEBHOOK_URL` | `N8N_WEBHOOK_URL` | Nama lama usang di 3.7.6 |
| `N8N_ENCRYPTION_KEY` | `N8N_ENCRYPTION_KEY_FILE` | Supaya tidak terbaca lewat `$env` |
| Password Postgres | `DB_POSTGRESDB_PASSWORD_FILE` | Sama |
| `NODE_FUNCTION_ALLOW_BUILTIN=crypto` | Diset, dan berlaku lewat `infra/runners/n8n-task-runners.json` | Di mode external, runner membaca allowlist dari berkas itu |
| (tidak disebut) | `N8N_EDITOR_BASE_URL` | Alamat editor lewat tunnel, dipakai untuk tautan dan callback |
| (tidak disebut) | `N8N_RUNNERS_*`, `N8N_PYTHON_ENABLED=false` | Runner mode external (D-07), tanpa Python |

Healthcheck memakai `/healthz/readiness`, karena `/healthz` tetap 200 saat database mati.

### Pelaksanaan D-07 dan D-19

- Runner memakai image distroless (tanpa shell, user 65532), filesystem hanya-baca,
  tanpa capability, di jaringan tanpa jalan keluar. Profil AppArmor yang disarankan
  dokumentasi belum dipasang.
- Token runner diberikan lewat `N8N_RUNNERS_AUTH_TOKEN_FILE` di kedua sisi. Di container
  runners cara ini berjalan di 3.7.6 (diuji dengan token benar dan salah), tetapi
  dokumentasi n8n menyatakan tidak didukung. Harus diuji ulang setiap kenaikan versi.
- Jaringan ke Caddy dibuat dua, `edge_prod` dan `edge_staging`, bukan satu `edge_net`,
  supaya staging tidak bisa menjangkau produksi (D-19).
- Caddy juga dikeraskan: hanya-baca, tanpa capability selain membuka port, dan hanya
  mendengarkan di IPv4.

### Hak database dan pemulihan (untuk F0-8)

`integ_app` tidak bisa membuat large object: hak menjalankan `lo_creat`, `lo_create`, dan
`lo_from_bytea` dicabut di database `integration`, dan hak membuka `template1` dicabut
(audit F0-3, m-1). Pencabutan ini bisa hilang diam-diam saat restore: bila restore
dijalankan oleh `integ_owner`, atau bila tujuannya database baru tanpa `--create`. Jadi
restore dijalankan sebagai superuser `postgres`, lalu diperiksa dengan `deploy.sh periksa`.

### Angka yang dipakai F0-3 (disetujui lewat D-25)

| Butir | Nilai |
| --- | --- |
| Healthcheck Postgres (interval, timeout, percobaan, masa awal) | 10 detik, 5 detik, 10, 60 detik |
| Healthcheck n8n | 10 detik, 5 detik, 6, 180 detik |
| Healthcheck runner | 30 detik, 10 detik, 3, 60 detik |
| Healthcheck Caddy | 10 detik, 5 detik, 6, 30 detik |
| `deploy.sh`: batas tunggu container sehat | 600 detik |
| `deploy.sh`: tunggu HTTPS dan runner tersambung | 12 kali, jeda 5 detik |
| `deploy.sh`: tunggu container yang masih "starting" | 36 kali, jeda 5 detik |
| `deploy.sh`: batas satu permintaan HTTP dan baca sertifikat | 15 detik |
| `harden.sh`: ulangi `apt-get update` saat apt terkunci | 60 kali, jeda 10 detik |

## Catatan developer F0-4

Bukan keputusan. Isinya hal yang diwajibkan F0-4 untuk dicatat, plus temuan yang perlu
dilihat perencana.

### Data eksekusi sukses tidak langsung terhapus (temuan audit m-2)

`EXECUTIONS_DATA_SAVE_ON_SUCCESS=none` tidak berarti data tidak pernah ditulis. n8n 3.7.6
tetap menulis eksekusi yang sukses ke database, termasuk isi badan permintaan, lalu
menandainya terhapus. Barisnya baru dibuang pada putaran pembersihan berikutnya
(`EXECUTIONS_DATA_PRUNE_HARD_DELETE_INTERVAL`, bawaan 15 menit).

Diukur di 3.7.6 dengan pengaturan eksekusi yang sama seperti stack (25 Des 2026):

| Dibuat | Hilang dari `execution_data` | Lama |
| --- | --- | --- |
| Sekitar 1,5 menit sesudah n8n jalan | Putaran pembersihan pertama | 13 menit 51 detik |
| Tepat sesudah satu putaran (keadaan terburuk) | Putaran berikutnya | 14 menit 57 detik |

Artinya:

- Data pribadi di badan webhook bisa berada di database sampai sekitar 15 menit walau
  eksekusinya sukses. Backup (F0-8) yang berjalan di sela itu ikut membawanya.
- "Terhapus" di sini berarti barisnya dibuang (`DELETE`). Isi fisiknya masih bisa tersisa
  di berkas tabel dan WAL Postgres sampai `VACUUM` dan daur ulang WAL.
- Angka bawaan tidak diubah di F0-4.

### Kontrol akses: hasil uji yang perlu diketahui

Diuji di Caddy 2.11.9, n8n 3.7.6, dan fail2ban 1.1.0 (25 Des 2026).

- **Badan tanpa `Content-Length`.** `request_body` di Caddy baru tahu badannya kelebihan
  sesudah sebagian terkirim ke n8n. Pengirim mendapat 413, tetapi workflow tetap berjalan
  kalau n8n tidak menunggu sampai badan habis: `application/octet-stream` (badan terpotong)
  dan `multipart/form-data` yang penutupnya sudah lewat sebelum batas. Karena itu kiriman
  chunked hanya diterima untuk JSON, teks, XML, dan `x-www-form-urlencoded`; jenis lain
  dijawab 411. Untuk jenis yang diterima, workflow tidak pernah jalan kalau batas terlewati,
  termasuk dengan opsi `rawBody` dan `binaryData` di node Webhook. n8n menerima paling
  banyak 1.000.000 byte.
- **Badan terkompresi ditolak (415).** Kiriman gzip 14,6 KB dibuka n8n menjadi 15 MB
  (batasnya 16 MB), dan kelebihan di belakang aliran gzip tidak menghentikan workflow.
  Semua `Content-Encoding` selain `identity` ditolak.
- **Hanya HTTP/1.1.** Di HTTP/2, badan kosong tidak bisa dibedakan dari badan yang
  dialirkan, sehingga `POST` kosong yang sah ikut ditolak 411. HTTP/2 dimatikan di Caddy;
  klien otomatis memakai HTTP/1.1.
- **Header rahasia di log.** Caddy bawaan hanya menyensor `Authorization` dan `Cookie`.
  Saat n8n mati, `X-FMS-Key` dan `X-FMS-Signature` tercetak di `docker logs`. F0-4 membuang
  semua header permintaan publik dari log akses maupun log bawaan. Log API admin Caddy,
  yang hanya ada di dalam container, masih mencatat header healthcheck.
- **Log akses hilang berarti fail2ban mati.** fail2ban 1.1.0 gagal start seluruhnya kalau
  berkas log sebuah jail tidak ada, sehingga jail SSH ikut mati. Drop-in systemd membuat
  berkas kosong sebelum setiap start.
- **`fail2ban-client -t` tidak cukup.** Regex filter, `findtime`, `backend`, atau
  `logencoding` yang salah lolos uji itu, lalu seluruh fail2ban mati sesudah restart.
  `deploy.sh` menyimpan berkas lama dan mengembalikannya kalau jail tidak jalan.
- **Jendela 10 menit (D-14) tidak persis.** fail2ban memperkirakan dari laju, jadi pengirim
  sedikit di bawah 20 kali per 10 menit masih bisa terblokir. Hitungan di bawah 20 hilang
  saat fail2ban di-restart.
- **`/webhook/` tanpa nama menyajikan halaman editor** (sejak F0-3). `GET /webhook/`
  dijawab n8n dengan kerangka HTML editor. Aset dan `/rest/*` tetap 403, jadi tidak bisa
  dipakai masuk. Sekarang Caddy menolaknya.
- **Permintaan dari server sendiri** (termasuk container n8n yang memanggil domain publik)
  tercatat sebagai IP gateway Docker dan tidak pernah diblokir fail2ban.
- **Koneksi yang diputus pengirim** sebelum dijawab: permintaannya tidak sampai diproses,
  atau diproses dan tercatat dengan status 499. Keduanya tidak dihitung ke blokir, dan
  pengirim tidak menerima hasil apa pun, sehingga tidak bisa dipakai menebak rahasia.
  Menahan banjir semacam ini butuh rate limit, yang ditunda D-14.

### Keterbatasan sejak F0-3 yang belum ditutup

Ditemukan saat tinjauan F0-4, diajukan ke perencana di PR. Angka diukur di sandbox.

- **Unggahan yang terputus tetap bisa dijalankan.** Kalau koneksi pengirim putus di tengah
  unggahan, n8n menjalankan workflow berstatus sukses dengan badan separuh untuk jenis
  yang tidak ia urai (`application/octet-stream`, `application/pdf`). JSON, teks, form,
  XML, dan multipart tidak dijalankan. Untuk `octet-stream`, webhook dengan opsi `rawBody`
  berakhir galat. `request_buffers` di Caddy menutup celah ini, tetapi 300 unggahan 1 MB
  yang ditahan membuat Caddy mati kehabisan memori (batas 128 MB; tanpa opsi itu puncaknya
  58 MiB), jadi tidak dipakai. Untuk F0-6: router wajib memverifikasi tanda tangan atas
  badan mentah sebelum memproses, sehingga badan separuh tertolak.
- **Koneksi massal bisa menghabiskan memori Caddy.** Ribuan koneksi yang sengaja ditahan
  dapat membuat Caddy mati kehabisan memori (batas 128 MB) lalu dimulai ulang otomatis.
  Caddy sudah memutus header yang tak selesai sesudah 1 menit (bawaan). Batas jumlah
  koneksi termasuk rate limit, yang ditunda D-14.

### Status keputusan v1.3

D-28 (`/healthz/readiness` publik) diterapkan di F0-4 karena aturannya ada di Caddy. D-24,
D-26, dan D-31 diterapkan di F0-5. D-29 diterapkan di F0-7 (D-38).

### Angka dan pilihan F0-4 yang belum ditetapkan instruksi

Usulan developer, diajukan ke perencana di PR.

| Butir | Nilai | Dipakai di |
| --- | --- | --- |
| Batas badan "1 MB" | 1.000.000 byte | `Caddyfile` |
| Protokol HTTP di pintu publik | HTTP/1.1 saja | `Caddyfile` |
| Jenis konten yang boleh tanpa `Content-Length` | JSON, teks, XML, `x-www-form-urlencoded`; lainnya 411 | `Caddyfile` |
| Badan terkompresi (`Content-Encoding`) | ditolak 415 | `Caddyfile` |
| HSTS `max-age` | 31536000 detik (1 tahun) | `Caddyfile` |
| `X-Frame-Options`, `Referrer-Policy` | `DENY`, `no-referrer` | `Caddyfile` |
| Rotasi log akses | 10 MB per berkas, 5 cadangan per host di luar berkas aktif (rotasi Docker F0-2: 5 berkas termasuk yang aktif) | `Caddyfile` |
| Umur cadangan log akses | 90 hari (bawaan Caddy). Berkas yang sedang ditulis baru dirotasi saat 10 MB, jadi barisnya bisa lebih tua | `Caddyfile` |
| Prioritas aturan blokir nftables | prerouting, -150 (sebelum DNAT Docker) | jail `integrasi-web` |
| Tunggu jail fail2ban aktif | 30 kali, jeda 1 detik | `deploy.sh` |
| Tunggu baris log akses dan aturan blokir | 10 kali, jeda 1 detik | `deploy.sh` |

Butir-butir di tabel ini kemudian disetujui lewat D-33 sampai D-36 dan D-41.

## Catatan developer F0-5

Bukan keputusan. Isinya pilihan implementasi dan temuan yang perlu dilihat perencana.

### Integration DB

- `integ_app` hanya boleh **membaca** `schema_migrations`. Instruksi menyebut `SELECT`,
  `INSERT`, `UPDATE` di semua tabel; kalau workflow bisa menulis catatan migrasi, migrasi
  berikutnya bisa dibuat terlewat. Diajukan ke perencana di PR.
- `DELETE` hanya di `api_nonces`, `shadow_log`, dan `processed_events`, sesuai instruksi.
  D-11 menyimpan metadata `event_inbox` 12 bulan, tetapi `integ_app` tidak bisa menghapus
  barisnya. Housekeeping F0-6 baru bisa mengosongkan `payload`. Diajukan di PR.
- `mode.<kode>` di `config` diisi untuk router dan workflow sistem (`00-*`), semuanya `off`
  kecuali `mode.00-router-test` di staging. Pustaka (`lib-*`) dan templat (`99-*`) tidak
  diberi mode. Diajukan di PR.
- Nama kunci retensi: `retention.api_nonces_minutes`, `retention.shadow_log_days`,
  `retention.processed_events_done_months`, `retention.event_inbox_payload_days`,
  `retention.event_inbox_metadata_months`. Retry: `retry.schedule_minutes`,
  `retry.max_attempts`. Nilainya dari instruksi dan D-11.

### Batas role `integ_app` (D-31): apa yang benar-benar ditahan

Diuji di PostgreSQL 17.12.

| Batas | Bisakah `integ_app` melepasnya sendiri? |
| --- | --- |
| `temp_file_limit = 1GB` | Tidak. Hanya superuser yang bisa. Berlaku per proses, jadi satu query paralel bisa memakai beberapa kali 1 GB |
| `statement_timeout = 60s` | Ya: `SET`, atau `ALTER ROLE integ_app ... SET` atas dirinya sendiri |
| `idle_in_transaction_session_timeout = 60s` | Ya, dengan cara yang sama |

PostgreSQL tidak menyediakan cara mengunci dua batas waktu itu. Keduanya melindungi dari
query yang macet karena salah tulis, bukan dari orang yang sengaja melepasnya. `deploy.sh
naik` memasang ulang ketiganya, termasuk membuang setelan khusus database yang ditambahkan
`integ_app`. Batas baru berlaku untuk koneksi yang dibuka sesudahnya.


### Kunci induk dan fitur yang dimatikan (D-24, D-26): hasil uji

Diuji di n8n 3.7.6.

- D-24: sesudah kunci induk dicabut dari runner, Code node dan ekspresi tetap membacanya,
  karena nilai `$env` dikirim dari proses n8n utama. Kunci itu tidak perlu dikembalikan.
- D-26: `N8N_PUBLIC_API_DISABLED=true` mematikan akses lewat kunci API, **tidak** menutup
  rute `/api/v1`. Rute itu masih melayani sesi login editor, termasuk menulis. Dari
  internet rute itu ditolak Caddy (403), jadi hanya terjangkau lewat SSH tunnel.
- n8n tetap memanggil `api.n8n.io/api/mcp-servers` sesudah start. Modulnya
  (`mcp-registry`) bisa dimatikan lewat `N8N_DISABLED_MODULES`, tetapi itu di luar empat
  butir D-26. Diajukan ke perencana di PR.
- Saat membuat akun owner, editor bisa mengirim alamat email ke `api.n8n.io` kalau kotak
  persetujuan dicentang. Akun owner di server sudah dibuat sejak F0-3.

## Catatan developer F0-6

Bukan keputusan. Penafsiran dan pilihan teknis yang dipakai di F0-6. Yang perlu jawaban
perencana ada di PR.

### Router dan autentikasi

- Urutan pemeriksaan: mode (503) → bentuk header, timestamp, klien aktif, IP, tanda tangan,
  nonce (401) → sumber dan scope (403) → `Content-Type` (415) → amplop dan
  `Idempotency-Key` (422) → simpan (200 `duplicate` atau 202 `accepted`). Sampai tanda tangan
  cocok, database hanya dibaca.
- Nonce dicatat sesudah tanda tangan cocok, lewat `insert ... on conflict do nothing`. Dua
  permintaan kembar yang datang bersamaan: hanya satu yang lolos.
- Query yang terbaca n8n ditolak (401): query mentah tidak diteruskan ke workflow, jadi tidak
  bisa diverifikasi. Bentuk kosong (`?`, `?=1`) dibuang n8n dan tidak berpengaruh.
- "Raw Body aktif" (F0-6) dipenuhi dengan node Webhook **versi 1** beropsi **Binary File**:
  n8n tidak mengurai badan sama sekali, dan byte mentahnya sampai ke workflow. Di versi 2.3
  dengan `rawBody`, n8n mengurai JSON lebih dulu, sehingga badan bersarang dalam sekitar
  10 KB tanpa tanda tangan membuat router macet 60 detik, menulis `failed_events`, dan
  mengirim alert (bertentangan dengan D-14). CI mengunci versi dan opsinya.
- Amplop paling dalam 32 tingkat dan pangkat angka paling besar 30. Keduanya diperiksa pada
  teks mentah, karena teks itulah yang diurai Postgres: nilai milik nama ganda tidak ada di
  hasil `JSON.parse`, dan angka seperti `1e-16000` menjadi 0 di JavaScript tetapi
  dikembangkan `jsonb` menjadi 16 ribu karakter (dalam uji, satu event 540 KB berisi angka
  semacam itu membuat Postgres kehabisan memori setiap putaran dispatcher). Badan yang tidak
  bisa disimpan sebagai `jsonb` dijawab 422.
- `N8N_CONCURRENCY_PRODUCTION_LIMIT` = 10 per instance. Tanpa batas, 120 permintaan 1 MB
  atau 400 permintaan 2 KB serentak tanpa tanda tangan mematikan n8n staging (1 GB). Dengan
  batas, hanya eksekusinya yang antre (badannya sudah dibaca dan disimpan ke disk), semua
  dijawab 401, dan n8n tidak mati; event sah ikut antre (sekitar 100 detik dalam uji itu, dengan CPU staging 0,5). Ini bukan
  rate limit, yang tetap ditunda (D-14, D-40): banjir masih memperlambat event sah dan
  memakai disk sampai data eksekusinya dihapus n8n. Batas ini hanya berlaku untuk pemicu;
  sub-workflow tidak dibatasi. Uji 300 event sah 900 KB serentak di batas memori staging:
  tanpa restart, yang tersimpan dikerjakan tepat sekali, tetapi memori n8n sempat 908 MiB
  dari 1 GiB dan 34 pengirim melewati batas waktu 280 detik.
- Galat pada `00-router-*` tidak ditulis ke database dan tidak memicu alert, kecuali di node
  "Ke dispatcher" (hanya jalan sesudah 202). Galat lain bisa terjadi sebelum tanda tangan
  terbukti dan bisa dipicu siapa pun: unggahan terputus, n8n mati di tengah eksekusi,
  `lib-router` sedang diimpor ulang (D-14). Galat penyimpanan ke `event_inbox`, yang terjadi
  sesudah tanda tangan terbukti, dilaporkan `lib-router` sendiri dan dijawab 500. Akibatnya
  gangguan di tahap verifikasi (misalnya hak database dicabut) juga tidak memicu alert:
  pengirim mendapat 500, dan jejaknya hanya di **Executions** n8n. Matinya n8n baru ketahuan
  lewat `monitor.sh` (F0-7).
- Dispatcher dan retry tidak memegang badan event, hanya ID, sumber, dan jenisnya. Konsumen
  memuat badannya sendiri sesudah mengklaim, satu per eksekusi. Dalam uji, memuat banyak
  badan sekaligus mematikan task runner (120 event 250 KB) atau n8n sendiri (20 badan 860 KB
  berisi banyak objek kecil) di setiap putaran, sehingga semuanya macet.
- Dispatcher mengambil paling banyak 20 per jenis event per putaran, retry 20 baris. Kuota per
  jenis membuat satu konsumen yang mati tidak menahan jenis lain. Yang belum pernah diklaim
  didahulukan, supaya event yang selalu gagal tidak menahan event sejenis yang lebih baru.
  Event baru tetap diteruskan saat itu juga; angka ini hanya membatasi laju menguras tumpukan.
- Mode `shadow` pada router diperlakukan sama dengan `live` (terima dan simpan). Perbedaan
  shadow dan live ada di konsumen.
- Daftar IP klien (`allowed_ips`) memakai entri terakhir `X-Forwarded-For`, yaitu alamat yang
  dilihat Caddy. Pemanggil lewat SSH tunnel bisa memalsukannya, tetapi itu hanya admin.
- `event_id` wajib ULID huruf besar, supaya `duplicate` tidak bisa dilewati dengan mengubah
  huruf.

### Perilaku n8n 3.7.6 yang diuji dan memengaruhi rancangan

- Uji badan separuh (D-39) memakai dua bentuk: separuh yang masih JSON sah dan separuh yang
  JSON-nya rusak. Keduanya ditolak 401 oleh tanda tangan.
- `executeWorkflow` mode per item di bawah versi 1.3 membuang item gagal selain yang pertama.
  Dispatcher dan retry memakai 1.3, dan CI memeriksanya.
- Kegagalan mengirim ke Telegram dicoba ulang (3 kali, jeda 5 detik). Kalau tetap gagal,
  alert ditandai `delivery_failed_at` (tidak meredam kejadian berikutnya) dan eksekusinya
  tercatat gagal. Kalau Integration DB tidak bisa dihubungi, alert dari n8n tidak bisa
  dikirim; itu ditangani `monitor.sh` di F0-7.
- Konsumen yang gagal langsung diserahkan ke `00-retry-failed` (inbox `dispatched`), supaya
  dispatcher tidak mengulangnya sebelum jadwal. Baris gagal milik konsumen bermode `off`
  atau `shadow` tidak diambil retry; menunggu sampai `live`, karena jalur shadow tidak
  mengerjakan apa pun.
- **Klaim D-12 diperketat untuk baris `failed`.** SQL D-12 membolehkan baris `failed` diklaim
  siapa pun. Dua putaran dispatcher yang tumpang tindih (daftar basi) lalu mengulang event
  yang baru gagal di luar jadwal dan menghabiskan jatah percobaannya. Template konsumen
  menambah satu syarat: baris `failed` tidak bisa diklaim selama `failed_events`-nya
  `pending` atau `dead`. Sewa 10 menit tidak berubah. Diajukan di PR. Celah sisa: klaim yang
  tiba tepat saat kegagalan sedang disimpan (belum commit) masih bisa mengulang event itu
  sekali di luar jadwal.
- Waktu retry berikutnya dibulatkan ke menit, supaya tidak meleset satu putaran 15 menit.
- Unggahan terputus, apa pun jenis kontennya, membuat eksekusi galat di node Webhook. Ini
  salah satu sebab galat router tidak dicatat (lihat di atas).
- Keluaran galat (`continueErrorOutput`) menyalin item masukannya, termasuk badan event.
  Karena itu node sesudahnya yang menyusun laporan memakai node Set, bukan Code node.
- Referensi kredensial tanpa kunci `id` bisa terikat diam-diam ke kredensial lain yang
  sejenis. Semua workflow menulis `"id": null` dan CI memeriksanya.
- Impor ulang mematikan workflow yang diimpor. Setiap impor diikuti publish ulang sesuai
  urutan `manifest.json`.
- Galat dilaporkan satu kali: pustaka (`lib-*`) dan konsumen tidak memasang errorWorkflow;
  pemanggilnya yang melapor.

### Workflow tambahan di luar daftar instruksi

- `lib-router`: logika router di satu tempat; enam `00-router-*` hanya menerima, memanggil,
  dan menjawab.
- `00-dispatcher`: diminta D-11.

### Angka dan nilai baru

Disimpan di tabel `config` (migrasi 0004), bisa diubah tanpa mengubah workflow:

| Kunci | Nilai | Dasar |
| --- | --- | --- |
| `retention.failed_events_resolved_payload_days` | 90 | D-47 |
| `summary.dead_lama_days` | 30 | D-47 |
| `alert.dedupe_minutes` | 15 | Instruksi F0-6 |
| `mode.99-template-consumer` | staging `live`, produksi `off` | Diperlukan uji F0-6; diajukan di PR |

Di workflow dan migrasi (bukan di `config`):

| Nilai | Dipakai untuk | Dasar |
| --- | --- | --- |
| 10 menit | Sewa baris yang sedang diulang | Sama dengan klaim D-12 |
| 2 menit, 15 menit, 03.00, 07.00 WIB | Jadwal workflow sistem | Instruksi F0-6 |
| 32 tingkat | Kedalaman amplop paling banyak | Baru, diajukan di PR |
| pangkat 30 | Pangkat angka paling besar di amplop | Baru, diajukan di PR |
| 10 eksekusi | Webhook dan jadwal serentak per instance (`N8N_CONCURRENCY`) | Baru, diajukan di PR |
| 20 baris | Per jenis event per putaran dispatcher, dan per putaran retry | Baru, diajukan di PR |
| 300 karakter | Panjang pesan galat di alert | Baru, diajukan di PR |
| 100 dan 3500 karakter | Panjang jenis event dan seluruh alert (batas Telegram 4096) | Baru, diajukan di PR |
| teks berkutip ≥ 25 karakter, deret angka ≥ 9 karakter | Disamarkan di alert (penyaring data pribadi) | Baru, diajukan di PR |
| 3 percobaan, jeda 5 detik | Kirim ulang ke Telegram | Baru, diajukan di PR |

Uji editor untuk D-46 (26 Des 2026, stack uji n8n 3.7.6 dengan `mcp-registry` mati): daftar
workflow, halaman kredensial, kanvas router, dan pencarian node tampil normal; tidak ada
galat halaman selain 401 sebelum login, dan `/rest/mcp-registry/servers` menjawab 404.

## Catatan developer F0-7

### Port bawaan Docker (D-29)

`daemon.json` memakai `ip` (bridge bawaan) dan `default-network-opts` (jaringan yang dibuat
sesudahnya). Uji di Docker 29.10.2 menunjukkan salah satu saja tidak cukup. Jaringan yang
sudah ada tetap dengan bawaan lama, jadi `deploy.sh naik` membuat jaringan edge dengan opsi
itu secara eksplisit dan membuat ulang yang lama sekali. Port yang alamatnya ditulis
eksplisit (Caddy `0.0.0.0`, editor `127.0.0.1`) tidak berubah. Jadi ini lapis kedua untuk
port yang lupa diberi alamat, sesuai D-29.

### Perilaku yang diuji dan memengaruhi rancangan

- fail2ban menjalankan action semua jail bergantian. Action alert yang lambat menunda blokir
  lain, termasuk SSH. Karena itu action hanya melepas pengirim lewat `systemd-run` dan
  ditaruh sesudah `nftables`.
- Berkas action yang hilang membuat seluruh fail2ban gagal start. `deploy.sh` menguji dan
  mengembalikan berkas lama, dan runbook 05 menghapus jail bersama action-nya.
- Sesudah n8n mati mendadak, eksekusi yang terputus ditandai `crashed` dengan waktu selesai
  mundur ke sebelum mati. Karena itu galat router dihitung dari ID eksekusi.
- Galat router bisa dibuat siapa pun dari internet (unggahan yang diputus), jadi alertnya
  hanya jumlah per workflow dengan jeda, tidak per kejadian (sejalan dengan D-14).

### Angka dan pilihan F0-7 yang belum ditetapkan instruksi

Usulan developer, diajukan ke perencana di PR.

| Butir | Nilai | Dipakai di |
| --- | --- | --- |
| Pengingat selama gangguan masih ada | 6 jam | `monitor.sh` |
| "Restart berulang" | 2 restart otomatis dalam 30 menit | `monitor.sh` |
| Alert galat router | paling sering sekali per jam per instance | `monitor.sh` |
| Tunggu eksekusi router yang belum selesai | paling lama 7 hari; jeda 1 menit | `monitor.sh` |
| Kirim ulang alert n8n yang gagal terkirim | paling banyak 5 pesan, 500 karakter per pesan | `monitor.sh` |
| Disk dianggap pulih | 1 persen di bawah ambang (79% atau kurang) | `monitor.sh` |
| Pesan alert blokir | paling sering 1 per menit, paling banyak 15 baris, blokir web di atas | `alert-blokir.sh` |
| Penyamaran IP di alert blokir | IPv4 tanpa oktet terakhir, IPv6 /48 | `alert-blokir.sh` |
| Panjang pesan dari server | 4000 karakter | `kirim-telegram.sh` |
| Kirim ulang ke Telegram | 3 percobaan, jeda 5 detik (sama dengan F0-6) | `kirim-telegram.sh` |
| Monitor dianggap berjalan | putaran terakhir tidak lebih dari 15 menit | `deploy.sh periksa` |

## Catatan developer F0-8

### Cara D-15, D-16, D-17, D-18 dipakai

- Pemulihan uji memakai project `restore-test` dengan satu jaringan `internal`, tanpa port
  dan tanpa Caddy (D-15). Workflow juga dimatikan lewat SQL sebelum n8n dinyalakan.
- Kalimat F0-8 "`restore.sh` menerima kunci privat saat dijalankan" tidak diikuti: D-16
  menetapkan dekripsi di komputer pemilik. `restore.sh` tidak menerima kunci privat sama
  sekali.
- Dump yang sudah didekripsi dikirim dulu ke folder milik `ops`, bukan langsung ke
  `docker exec`, karena `sudo` meminta password dan tidak bisa dijawab di dalam pipa SSH.
  Berkasnya dihapus begitu selesai dipulihkan, atau oleh `restore.sh bersihkan`.
- Tanpa Shared drive, retensi dijalankan akun khusus server (tetap di luar server), karena
  di My Drive hanya pemilik berkas yang bisa membuangnya (menurut dokumentasi Google; belum
  diuji di Drive nyata).

### Perilaku yang memengaruhi rancangan

- Menonaktifkan workflow lewat kolom `active` saja tidak cukup di n8n 3.7.6: antrean dan
  eksekusi yang menunggu tetap dijalankan. Daftar SQL di
  `infra/postgres/restore-nonaktifkan.sql` harus diuji ulang tiap naik versi.
- n8n dengan kunci enkripsi salah sempat menulis "ready" lalu mati. Lulus dinilai dari
  container yang tetap hidup dan `export:credentials` yang berhasil.
- `age` tetap berhasil walau pembuat datanya gagal di tengah. Karena itu berkas ditulis ke
  disk dulu, dan diunggah hanya kalau semua perintah berhasil.
- Contributor tidak bisa menghapus, tetapi (menurut dokumentasi Google, belum diuji di
  Drive nyata) bisa menimpa isi berkas. Versi lama disimpan Drive sementara, dan backup
  mingguan Hostinger tetap lapis terpisah.
- Arsip volume n8n tidak memuat kunci enkripsi (D-60): `config*` di akar volume dan berkas apa
  pun yang memuat kunci itu secara polos dikecualikan, lalu nama dan isi arsip yang jadi diperiksa lagi
  sebelum boleh diunggah. Data lain di volume dan database tetap ikut, jadi kunci privat
  backup tetap membuka data tersebut; kredensial n8n masih butuh kunci dari password manager.

### Angka dan pilihan F0-8 yang belum ditetapkan instruksi

Usulan developer, disetujui perencana lewat D-59.

| Butir | Nilai | Dipakai di |
| --- | --- | --- |
| Retensi dihitung per tanggal backup, bukan umur | 7 tanggal di server | `backup.sh` |
| Set yang belum sampai ke Drive tidak dibuang dan disusulkan | tanpa batas (dijaga alert) | `backup.sh` |
| Di Drive, yang berumur 30 hari atau kurang tidak pernah dibuang | 30 hari | `retensi-backup.gs` |
| Jadwal retensi Drive | 04.00 WIB | `retensi-backup.gs` |
| Batas waktu satu perintah `rclone` | 1 jam | `backup.sh` |
| Batas tunggu container pemulihan; n8n harus tetap hidup | 600 detik; 30 detik | `restore.sh` |
| CPU dan RAM `restore-test` | Postgres 0,5 CPU dan 768 MB; n8n 0,75 CPU dan 1 GB | `docker-compose.restore.yml` |
| `age` dan `rclone` | Paket Ubuntu 26.04 (`age` 1.2.1, `rclone` 1.60.1) | `harden.sh` |

## Catatan developer F0-9

### Cara promosi dijalankan

- `import-workflows.sh prod` hanya jalan dari commit di garis utama `main` (commit merge,
  bukan commit di dalam cabang PR), dengan `workflows/` tanpa perubahan lokal. Staging tidak disyaratkan begitu, supaya commit yang
  sedang diaudit tetap bisa diuji di sana seperti paket-paket sebelumnya.
- Impor memeriksa dulu bahwa kredensial yang dibutuhkan ada (n8n mencocokkan berdasarkan
  nama), dan sesudahnya membuktikan hasilnya: isi di editor, versi yang di-Publish, versi yang
  sungguh dijalankan n8n (tanpa pemicu gagal atau antrean tertunda), ID kredensial, dan
  webhook terdaftar. n8n mencatat Publish sebelum menerapkannya, jadi catatan saja tidak
  cukup. Webhook tidak dipanggil: router
  bermode `off` menjawab 503, dan memanggil webhook produksi bisa menjalankan workflow.
- Hanya workflow yang berbeda yang diimpor. Di n8n 3.7.6 impor mematikan setiap workflow
  yang diimpor, juga yang isinya sama. Satu instance hanya menjalankan satu impor pada satu waktu. Kalau impor gagal, skrip menyalakan lagi **versi yang
  tadi berjalan**, bukan draf editor. Selama bagian itu `Ctrl+C` dan SSH putus diabaikan.
- `binaryMode: separate` yang ditambahkan editor saat menyimpan tidak dianggap perubahan.
  Data tersemat (`pinData`) di n8n dianggap drift.
- Commit yang diimpor dicatat di `/var/lib/integrasi/workflows/`. Pemeriksa drift
  menyebutnya, supaya "belum diimpor" terbedakan dari "diubah di produksi".
- Drift dan ekspor membaca database n8n (`workflow_entity` dan `workflow_history`), karena
  harus melihat isi editor **dan** versi yang berjalan sekaligus. Kalau versi n8n diganti,
  `deploy.sh periksa` di staging lebih dulu akan menunjukkan kalau bentuknya berubah.
- Pemeriksa drift hanya `git fetch` (repo public, tanpa deploy key). Server tidak pernah
  push.
- Impor tidak menghapus workflow. Workflow yang diarsipkan dan tidak ada di repo diabaikan
  pemeriksa drift.
- Ekspor menahan workflow yang isi editornya belum di-Publish (belum diuji), dan yang tampak
  memuat token, kunci (termasuk Google, GitHub, `sk-`, Meta), rahasia API, API key yang
  diketik langsung, password di URL, header Basic, URL heartbeat, NIK, key ID, chat ID dan
  user ID Telegram, email, nomor HP, atau alamat IP publik (IPv4 dan IPv6). Ia tidak
  mengenali nama orang: diff PR tetap dibaca.
- Temuan F0-7 m-1: isi pesan alert tidak lagi lewat berkas sementara. Selama disk tidak
  bisa ditulis, catatan monitor dan antrean blokir disimpan di `/run` (memori), lalu
  dikembalikan ke disk.

### Angka dan pilihan F0-9 yang belum ditetapkan instruksi

| Hal | Nilai |
| --- | --- |
| Jam pemeriksa drift | 06.30 WIB (sebelum ringkasan 07.00) |
| Batas tunggu pembuktian hasil impor | 180 detik |
| Batas waktu `git fetch` | 60 detik |
| Kode alert di grup | `[DRIFT]` |

## Catatan developer B0-1

Validasi amplop, menegakkan D-57 (batas 256 KB) dan syarat angka di atas 2^53 (D-51c).

- "256 KB" dipakai sebagai 262.144 byte (256 KiB), sesuai uji yang diminta instruksi B-0. Di
  Caddy ditulis `256KiB`, karena `256KB` berarti 256.000 byte. Batas "1 MB" (D-33) untuk
  `/webhook/*` tidak berlaku lagi.
- **Badan tanpa `Content-Length` sekarang ditolak 411**, apa pun jenisnya (dulu JSON, teks,
  form, dan XML diterima, catatan F0-4). Untuk badan chunked, Caddy baru tahu ukurannya
  sesudah 256 KiB pertama terkirim ke n8n, dan `request_buffers` tidak menahannya. Dengan
  `Content-Length`, kelebihan ditolak 413 tanpa tersambung ke n8n.
- Semua angka di atas 9007199254740991 ditolak, termasuk bentuk desimal dan berpangkat,
  jadi `1e16` sampai `1e30` yang dulu diterima sekarang ditolak.
- Caddy satu untuk kedua environment, jadi batas pintu masuk berlaku di staging dan produksi
  begitu edge diperbarui.
- Jumlah penolakan router disimpan per jam, sumber, dan kode di `rejection_counts`
  (migrasi 0006). Ringkasan 07.00 memuat 24 jam penuh sebelumnya. Penolakan 413 di Caddy
  tidak terhitung: hanya ada di log akses.

### Angka dan pilihan B0-1 yang belum ditetapkan instruksi

| Hal | Nilai |
| --- | --- |
| Badan jawaban router | `{"status":"too_large","code":"ENVELOPE_TOO_LARGE"}` dan `{"status":"invalid","code":"NUMBER_TOO_LARGE"}` |
| Badan chunked di pintu masuk | 411 |
| Satuan hitungan penolakan | Per jam; tanpa retensi (hanya angka, paling banyak beberapa baris per jam) |

Sudah diputuskan: 411 untuk badan chunked (D-71), 413 dari Caddy tidak masuk ringkasan (D-72),
dan hitungan penolakan tanpa retensi (D-74).


## Catatan developer B0-2

Penyaring alert dan status `dead`, menegakkan D-51(a) dan D-51(b). Migrasi 0007 (berkas instruksi
awal menyebut 0003, nomor yang sudah terpakai).

- Alert memakai daftar izin, bukan penyamaran: hanya kepala pesan, nama workflow, `event_type`,
  `event_id`, kode galat, dan jumlah kejadian, masing-masing diperiksa bentuknya. Ringkasan
  harian satu-satunya yang memuat teks, dan isinya angka saja.
- Karena alert tidak memuat isinya lagi, pesan galat **utuh** sekarang disimpan di
  `failed_events` (dulu disamarkan sebelum disimpan). Umurnya diatur D-80: `00-housekeeping`
  menyaringnya 90 hari sesudah baris dibuat (`retention.failed_events_error_days`).
- `bentuk_galat` **tidak lagi sama persis** dengan penyaring lama yang disetujui D-82. Tanpa
  tambahan ini uji D-80 gagal (hasil berubah bila disaring lagi, atau email, deretan angka, dan
  isi kutipan panjang tersisa): saringan diulang sampai hasilnya tetap; email tidak menelan
  kutip ganda di sekitarnya; `=(` tanpa penutup ikut disamarkan, begitu juga kutipan panjang
  tanpa penutup bila jumlah kutipnya ganjil atau kutip terakhirnya tampak sebagai pembuka;
  spasi tak-putus dihitung spasi; kata yang terpotong di batas 4.000 karakter dibuang. Yang
  disamarkan tetap hanya kutip ganda, dan nama orang serta kutipan pendek tetap terbaca.
- Akibat sampingnya pada hitungan satu baris: dua galat workflow yang hanya beda sesudah kutip
  yang tidak berpasangan dihitung sebagai satu, dan pesan yang tersimpan adalah yang terbaru.
- Tambahan dan akibat samping di atas diterima pemilik pada 2 Jan 2027.
- `dead` di `processed_events` hanya untuk klaim basi yang jatahnya habis atau yang kemudian
  gagal. Pemulihannya `proses_ulang_dead`, hanya untuk `integ_owner`, dengan catatan wajib.
- Aturan klaim D-12 dipindah dari SQL di node "Klaim" ke fungsi `klaim_event`. Aturannya sama,
  ditambah cabang `dead`.
- Alert Server (`monitor.sh`) tentang database juga hanya memuat kode; baris aslinya ada di
  journal server.

### Angka dan pilihan B0-2 yang belum ditetapkan instruksi

Disahkan lewat D-81 dan D-82.

| Hal | Nilai |
| --- | --- |
| Daftar kode galat | Di node "Susun alert" `00-error-handler`; arti tiap kode di runbook 05 |
| Redaman `[DEAD]` | Per `event_id`, jadi tiap event dikabarkan |
| Redaman `UNKNOWN` | Per pesan tanpa angka, email, dan kutipan, jadi galat tak dikenal yang berbeda dikabarkan sendiri-sendiri. Sidiknya saja yang memuat pesan itu |
| Galat workflow yang dihitung di satu baris | Penyaring lama (sebelum B0-2) dengan tambahan di atas, di fungsi `bentuk_galat`: email, deretan angka, `=(...)`, kutipan 25 karakter atau lebih (nama tabel atau constraint dikecualikan), 300 karakter pertama |
| Bagian pesan yang dicocokkan untuk kode galat dan pengelompokan | 4.000 karakter pertama, supaya pesan ratusan KB tidak membekukan task runner. Pesan yang disimpan tetap utuh |
| Jatah yang dipakai klaim basi | `retry.max_attempts` (5), termasuk percobaan pertama |
| Proses ulang | Hitungan percobaan tidak direset: satu kegagalan lagi langsung `dead` |
| Bentuk isi alert | Nama workflow paling panjang 80 karakter, jenis event 100, awalan nama node yang dibuang 100 |
| Baris galat database di journal | 300 karakter (dulu 150, dan dikirim ke Telegram) |

## Catatan developer B0-3

Rate limit dan batas koneksi Caddy, menjawab D-14, D-40, dan D-52 serta temuan m-3.

- Dipilih cara A (modul `github.com/mholt/caddy-ratelimit` v0.1.0). Cara B hanya bisa membatasi
  sambungan baru: satu sambungan HTTP/1.1 bisa membawa banyak permintaan, dan firewall tidak
  bisa menjawab 429 dengan `Retry-After`.
- Biner dibuat dengan `go build` atas `go.mod` dan `go.sum` yang ikut di repo, bukan lewat
  `xcaddy`, supaya semua versi modul terkunci dan hasilnya bisa dibandingkan per byte. Hasil
  build di CI dan di server harus sama dengan sha256 di `infra/caddy-build/Dockerfile`. Tag
  build sama dengan rilis resmi, jadi dependensinya sama ditambah modul rate limit.
- Modul tidak punya parameter "burst". Awalnya "60 per menit dengan burst 20" dipakai sebagai
  20 permintaan per jendela geser 20 detik. Sesudah uji staging, D-87 mengubahnya menjadi 10
  per 10 detik (rata-rata tetap 60 per menit), per IP dan per instance.
- Baris log modul per penolakan (memuat IP) tidak ditulis; penolakan tetap ada di log akses.
- Uji banjir developer (batas 20 per 20 detik), server tiruan dengan 1 CPU, 1.000 permintaan tak bertanda tangan
  berisi 2 KB, 300 serentak: tanpa batas laju event sah tertunda sampai 45,6 detik; dengan
  batas laju paling lama 2,3 sampai 2,5 detik (20 jawaban 401, 980 jawaban 429).
- Memori Caddy dalam uji terpisah (256 MB, 0,25 CPU): 1.000 sambungan tertahan 60 MB; sekitar
  2.700 sambungan 145 MB; pada 6.000 percobaan serentak (separuhnya gagal jabat tangan)
  220 MB.
- Ditambah batas `write` 60 detik, yang tidak ada di instruksi: tinjauan menemukan klien yang
  tidak membaca jawaban tanpa badan (403, 429) tidak pernah diputus. Jawaban n8n yang lebih
  lama dari 60 detik ikut terputus; pengirim mengulang dengan `event_id` yang sama.
- Jumlah sambungan serentak per IP belum dibatasi di B0-3 (sekitar 7.500 sambungan diam dari
  satu sumber menghabiskan 256 MB); ditutup B0-3b. Banjir dari banyak IP tidak dicakup.

### Angka dan pilihan B0-3 yang belum ditetapkan instruksi

| Hal | Nilai |
| --- | --- |
| Batas `/webhook/*` | 10 permintaan per 10 detik per IP per instance (D-87; awalnya 20 per 20 detik dari usulan 60 per menit, burst 20) |
| Batas `/healthz` dan `/healthz/readiness` | 300 per menit per IP per instance (D-84) |
| Batas koneksi | `read_header` 5 detik, `read_body` 10 detik, `idle` 60 detik, memori Caddy 256 MB (usulan instruksi, dipakai apa adanya) |
| Batas tulis jawaban | `write` 60 detik (tambahan developer, disetujui D-86) |
| Skrip uji | `send-event.mjs` dan `uji-b0-1.mjs` menunggu sesuai `Retry-After`, paling banyak dua kali ulang; `periksa` menunggu 11 detik lalu mengulang sekali |

## Catatan developer B0-3b

Batas sambungan serentak per IP (D-83). Angka final dicatat sesudah uji di server.

- Tabel nftables sendiri di prerouting, prioritas -150, sama tempatnya dengan blokir fail2ban.
  Instruksi memberi contoh `DOCKER-USER`; rantai itu milik Docker dan dibuat ulang olehnya,
  sedangkan tabel sendiri tidak bergantung pada urutan start Docker.
- Hanya paket pembuka sambungan (`ct state new`) ke alamat server sendiri
  (`fib daddr type local`, termasuk 127.0.0.1) yang dihitung, jadi sambungan keluar container
  ke port 443 tidak ikut.
- Sambungan berlebih dijawab TCP reset, supaya klien langsung tahu dan tidak menunggu.
- Port 80 dan 443 memakai satu hitungan. IPv6 tidak perlu aturan: kedua port hanya dibuka di
  IPv4. UDP 443 (HTTP/3) tidak dibuka.
- Uji developer di server tiruan, 7.500 sambungan TLS dari satu alamat yang masing-masing
  mengirim satu permintaan lalu diam: 200 diterima dan memori proses Caddy paling tinggi
  59 MB; tanpa aturan ke-7.500 diterima dan memorinya 364 MB.
- Tidak tertahan: penyerang yang sengaja merekayasa paketnya supaya sambungannya tidak
  terhitung. Ini sifat hitungan di pelacak koneksi, juga berlaku untuk `DOCKER-USER`.
- Uji banjir B0-3 di runbook diturunkan dari 300 menjadi 150 permintaan serentak, supaya tetap
  menguji batas laju.

| Hal | Nilai |
| --- | --- |
| Sambungan serentak per IP | 200 (D-83, angka awal), port 80 dan 443 digabung |
| Alamat yang dicatat sekaligus | 65.535; bila penuh, alamat baru tidak dibatasi |
