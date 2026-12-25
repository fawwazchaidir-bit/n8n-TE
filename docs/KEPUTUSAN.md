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
- 25 Des 2026: 2FA (MFA) akun owner n8n baru **wajib saat UAT**, bukan di F0-3, sehingga
  bukti 2FA tidak menahan merge F0-3. Risiko selama ditunda dan saran auditor ada di
  `docs/audit/AUDIT-F0-3.md`. Belum ditetapkan: kapan UAT berlangsung. Gate keluar Fase 0
  di instruksi masih mensyaratkan akun owner ber-MFA.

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
bukan environment container runner (diuji di 3.7.6). `INTEGRATION_MASTER_KEY` tetap
diteruskan ke runner sesuai D-07, tetapi nilai yang dipakai Code node berasal dari
container n8n. Pilihan untuk perencana diajukan di PR F0-3.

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

### Angka yang dipakai F0-3 dan belum disetujui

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
