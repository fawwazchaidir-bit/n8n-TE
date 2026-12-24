# Log Keputusan

Sumber: "Instruksi Developer Fase 0 — Infrastruktur Integrasi n8n" (24 Des 2026), termasuk revisi v1.1 dan v1.2.
Hanya sesi perencana dan pemilik yang mengubah keputusan.

## Keputusan dan asumsi

| Kode | Keputusan | Status | Dibutuhkan sebelum |
| --- | --- | --- | --- |
| D-01 | n8n Community Edition self-host, bukan n8n Cloud | Dikunci (15 Des 2026) | — |
| D-02 | VPS di data center Indonesia | Dikunci (15 Des 2026) | — |
| D-03 | Staging dan produksi berada di **VPS yang sama** sebagai project Docker terpisah (database, volume, rahasia, dan subdomain sendiri). Dievaluasi ulang saat integrasi go-live Februari 2027. Menggantikan rencana dua VPS | Dikunci (24 Des 2026) | — |
| A-01 | Satu VPS Hostinger baru khusus integrasi: 2 vCPU, 8 GB RAM, 100 GB NVMe. Tidak dipakai bersama aplikasi lain | Dikunci (24 Des 2026) | — |
| A-02 | VPS kosong: Ubuntu 26.04 LTS polos tanpa template Hostinger (dukungan standar sampai April 2031). Docker dan seluruh stack dipasang dari repo | Dikunci (24 Des 2026) | — |
| A-03 | Domain `n8n.trilogikaedutama.id` (produksi) dan `n8n-staging.trilogikaedutama.id` (staging), keduanya mengarah ke IP VPS yang sama | Dikonfirmasi pemilik (24 Des 2026) | F0-2 |
| A-04 | Repo `n8n-TE` **tetap public atas keputusan pemilik (24 Des 2026); aturan tambahan ada di revisi v1.1** | Asumsi | F0-1 |
| A-05 | Autentikasi event masuk memakai skema `FMS1-HMAC-SHA256` milik Finance, dengan header dan string kanonik yang sama, supaya Web utama bisa memakai ulang klien FMS-nya (sejalan dengan K3) | Asumsi | F0-6 |
| A-06 | Alert dikirim ke grup Telegram “Integrasi Trilogika” | Asumsi | F0-7 |
| A-07 | Backup terenkripsi disalin ke Google Drive kantor lewat `rclone`, sama seperti tujuan backup Finance (keputusan Finance #141) | Asumsi | F0-8 |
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

## Keputusan pemilik di luar tabel

- 24 Des 2026: repo `n8n-TE` tetap **public** untuk fase awal, dikonfirmasi lagi oleh
  pemilik pada 24 Des 2026. Keputusan ini mengesampingkan A-04 dan bagian
  "Hal mendesak" di v1.1. Status A-04 diperbarui oleh perencana. Revisi v1.2 menyatakan
  instruksi sudah sejalan dengan keputusan ini (M-1 ditutup).
- 24 Des 2026: pemilik menyetujui A-03 dan A-08. Status di dokumen instruksi
  diperbarui oleh perencana.

## Versi

Postgres 17 (D-08), Caddy 2, dan n8n dikunci ke versi
stabil terbaru saat F0-3 dikerjakan. Nomor versi n8n persisnya dicatat di sini.

Node.js di CI: `24.24.0` (lini 24 LTS, D-22), sampai versi mayornya mengikuti image n8n di F0-3.

Image Postgres untuk CI: `postgres:17.12` (rilis minor 17 terbaru per 24 Des 2026), digest
`sha256:00bac32e99d4924150fa2a55aa5ae7ef0cea493b04f9484af55219ca20152a57`.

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
| Node.js | `24.24.0` | `.github/workflows/ci.yml` |
| Image Postgres untuk CI | `postgres:17.12`, digest `sha256:00bac32e99d4924150fa2a55aa5ae7ef0cea493b04f9484af55219ca20152a57` | `.github/workflows/ci.yml` |
