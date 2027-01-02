# Workflow

Satu berkas JSON per workflow, nama berkas = kode workflow = ID workflow di n8n.
Status aktif per environment ada di [`manifest.json`](manifest.json) (D-44, D-49).

- Repo ini satu-satunya sumber workflow. Produksi tidak pernah diedit langsung: ubah di
  editor staging, tarik dengan `export-workflows.sh`, lewat PR, lalu impor dengan
  `import-workflows.sh` ([runbook 04](../docs/runbook/04-promosi-workflow.md)).
- Produksi diperiksa tiap hari terhadap `main`; kalau berbeda, muncul alert drift.
- `config.mode` hanya untuk router dan konsumen. Workflow sistem selalu aktif (D-44).
- Pustaka (`lib-*`) tidak punya pemicu sendiri dan tidak punya mode: dimatikan bersama
  pemanggilnya.
- Mematikan workflow di n8n: buka workflow di editor, klik **Unpublish**.

## Kredensial (nama persis, dibuat di n8n, tidak pernah di repo)

| Nama kredensial | Jenis | Dipakai oleh |
| --- | --- | --- |
| `integ_app (Integration DB)` | Postgres | Semua workflow yang menyentuh Integration DB |
| `Telegram Integrasi` | Telegram API | `00-error-handler` |

### Kredensial per workflow

Yang tidak memakai kredensial sendiri (router) tetap butuh kredensial milik pustaka yang
dipanggilnya.

| Workflow | Kredensial yang dibutuhkan |
| --- | --- |
| `00-daily-summary` | `integ_app (Integration DB)` |
| `00-dispatcher` | `integ_app (Integration DB)` |
| `00-error-handler` | `integ_app (Integration DB)`, `Telegram Integrasi` |
| `00-housekeeping` | `integ_app (Integration DB)` |
| `00-retry-failed` | `integ_app (Integration DB)` |
| `00-router-finance` | Tidak ada |
| `00-router-lms` | Tidak ada |
| `00-router-portal` | Tidak ada |
| `00-router-teone` | Tidak ada |
| `00-router-test` | Tidak ada |
| `00-router-web` | Tidak ada |
| `99-template-consumer` | `integ_app (Integration DB)` |
| `lib-build-envelope` | Tidak ada |
| `lib-fms1-sign` | Tidak ada |
| `lib-fms1-verify` | `integ_app (Integration DB)` |
| `lib-normalize-phone` | Tidak ada |
| `lib-router` | `integ_app (Integration DB)` |

Chat ID grup Telegram disimpan di tabel `config` (`alert.telegram_chat_id`), bukan di
workflow.

`Telegram Integrasi` dibuat di kedua instance (D-48: staging sejak F0-6, produksi di
F0-7). Produksi memakainya setelah
workflow diimpor di F0-9.

Alert dari server (container, disk, RAM, sertifikat, database, fail2ban) **tidak** lewat
n8n dan tidak memakai kredensial ini: lihat [runbook 05](../docs/runbook/05-insiden.md).

## Daftar

Cara mengubah mode (ganti `staging`, kode, dan nilainya):

```sql
update config set value = '"off"', updated_at = now(), updated_by = 'nama Anda'
where key = 'mode.00-router-test' and env = 'staging';
```

### Router event masuk

| Workflow | Pemicu | Sistem yang dipanggil | Mode di F0-6 | Cara mematikan |
| --- | --- | --- | --- | --- |
| `00-router-test` | `POST /webhook/in/test` | Integration DB | `live` di staging, `off` di produksi | `mode.00-router-test` = `off` (jawaban 503), atau Unpublish |
| `00-router-web` | `POST /webhook/in/web` | Integration DB | `off` | Sama, dengan `mode.00-router-web` |
| `00-router-lms` | `POST /webhook/in/lms` | Integration DB | `off` | Sama, dengan `mode.00-router-lms` |
| `00-router-teone` | `POST /webhook/in/teone` | Integration DB | `off` | Sama, dengan `mode.00-router-teone` |
| `00-router-finance` | `POST /webhook/in/finance` | Integration DB | `off` | Sama, dengan `mode.00-router-finance` |
| `00-router-portal` | `POST /webhook/in/portal` | Integration DB | `off` | Sama, dengan `mode.00-router-portal` |

Keenamnya identik selain nama sumbernya. Logikanya ada di `lib-router`, dan CI memeriksa
keseragaman itu.

### Konsumen

| Workflow | Pemicu | Sistem yang dipanggil | Mode di F0-6 | Cara mematikan |
| --- | --- | --- | --- | --- |
| `99-template-consumer` | Dipanggil `00-dispatcher` (event `test.ping`) dan `00-retry-failed` | Integration DB | `live` di staging, `off` di produksi | `mode.99-template-consumer` = `off` (event dicatat `skipped`) |

`99-template-consumer` adalah pola baku untuk konsumen baru. Ia dipanggil hanya dengan
`event_id`, `source`, dan `event_type`; badannya dimuat node "Muat". Salin, ganti node "Pekerjaan",
tambahkan barisnya di peta `event_type` pada `00-dispatcher`, dan isi baris
`mode.<kode konsumen>` untuk kedua environment lewat migrasi baru. Tanpa baris itu (atau
nilainya bukan `off`, `shadow`, `live`) konsumen berhenti dengan galat, supaya event tidak
diam-diam dilewati. Node pekerjaan harus melempar galat dengan pesan tanpa data pribadi.

Klaim dilakukan fungsi database `klaim_event` (D-12 dan D-51b): klaim yang basi lebih dari 10
menit diambil lagi, dan bila jatah `retry.max_attempts` sudah habis event ditandai `dead` lalu
dilaporkan `[DEAD]` sekali. Saat menyalin templat, hapus node "Simulasi mati (uji)?" dan "Mati
(uji)" (hanya untuk event uji di staging), dan sambungkan keluaran kedua "Shadow?" langsung ke
"Pekerjaan".

### Isi alert (D-51a)

Hanya `00-error-handler` yang mengirim ke Telegram. Pesannya memuat kode alert, nama workflow,
`event_id`, `event_type`, kode galat, dan jumlah kejadian. Pesan galat mentah disimpan di
`failed_events` saja. Daftar kode galat ada di node "Susun alert"; menambah kode dilakukan di
sana, dan tabel di runbook 05 mengikutinya.

### Workflow sistem (selalu aktif, D-44)

| Workflow | Pemicu | Sistem yang dipanggil | Cara mematikan (darurat) |
| --- | --- | --- | --- |
| `00-error-handler` | Galat workflow lain (Error Trigger), atau dipanggil untuk melapor. Galat router sebelum 202 sengaja tidak dicatat (D-14) | Integration DB, Telegram | Unpublish. Sesudah itu galat tidak tercatat dan tidak ada alert |
| `00-dispatcher` | Tiap 2 menit (paling banyak 20 per jenis event), dan dipanggil router sesudah menjawab 202 | Integration DB, konsumen | Unpublish. Event tetap tersimpan `received` dan diteruskan saat diaktifkan lagi |
| `00-retry-failed` | Tiap 15 menit, paling banyak 20 baris. Konsumen `off` atau `shadow` dilewati | Integration DB, konsumen | Unpublish. Baris gagal menunggu di `failed_events` |
| `00-housekeeping` | Harian 03.00 WIB | Integration DB | Unpublish. Retensi berhenti berjalan |
| `00-daily-summary` | Harian 07.00 WIB | Integration DB (ringkasan event, jumlah amplop ditolak per kode, dan status backup dari `backup_log`), Telegram (lewat `00-error-handler`) | Unpublish |

### Pustaka

Pustaka tidak punya mode. Mematikannya dilakukan dengan mematikan pemanggilnya.

| Workflow | Pemicu | Sistem yang dipanggil | Cara mematikan | Isi |
| --- | --- | --- | --- | --- |
| `lib-router` | Dipanggil keenam `00-router-*` | Integration DB, `lib-fms1-verify`, `00-error-handler` (galat simpan) | Matikan router pemanggilnya | Urutan lengkap router: mode, tanda tangan, sumber, amplop, simpan. Amplop di atas 256 KiB (413) dan angka di atas 2^53 (422) dihitung per kode, tanpa alert |
| `lib-fms1-verify` | Dipanggil `lib-router` | Integration DB | Matikan router | Timestamp, klien aktif, IP, tanda tangan, nonce sekali pakai |
| `lib-fms1-sign` | Belum dipanggil (fase B) | Tidak ada | Tidak perlu | Menandatangani permintaan keluar |
| `lib-normalize-phone` | Belum dipanggil | Tidak ada | Tidak perlu | `08xx` dan `+62` menjadi `62...`, 10–15 digit, selain itu `null` |
| `lib-build-envelope` | Belum dipanggil | Tidak ada | Tidak perlu | Membentuk amplop event v1 dengan `event_id` ULID |
