# Kontrak Autentikasi Event Masuk

Untuk developer sistem yang akan mengirim event ke n8n (mulai fase B). Di Fase 0 belum ada
sistem yang tersambung: hanya router uji di staging yang menerima event.

Skemanya `FMS1-HMAC-SHA256`, **sama persis** dengan `docs/INTEGRATION.md` di repo Finance:
header yang sama, string kanonik yang sama, vektor uji yang sama. Yang berbeda hanya
kredensialnya.

## Alamat

`POST https://<domain>/webhook/in/<source>`

| Environment | `<domain>` |
| --- | --- |
| Staging | `n8n-staging.trilogikaedutama.id` |
| Produksi | `n8n.trilogikaedutama.id` |

`<source>` adalah salah satu `web`, `lms`, `teone`, `finance`, `portal`, `test`, dan harus
sama dengan `source` yang terdaftar pada kunci pengirim.

**Tanpa query.** Jangan menambahkan query. n8n tidak meneruskan query mentah ke workflow,
jadi query tidak bisa diverifikasi: query yang terbaca n8n dijawab 401. Bentuk kosong
(misalnya `?` atau `?=1`) dan sebagian nama (misalnya `__proto__`) sudah dibuang n8n sebelum
sampai ke workflow.

## Kredensial

| | Bentuk |
| --- | --- |
| Key ID | `intk_` + 20 heksa |
| Rahasia | `ints_` + base64url(HMAC-SHA256(`INTEGRATION_MASTER_KEY`, `integ-api-secret:v1:<key_id>:<secret_version>`)) |

Rahasia tidak disimpan di database. Rotasi dilakukan dengan menaikkan `secret_version`, jadi
rahasia lama langsung tidak berlaku. Key ID dan rahasia dibuat oleh admin n8n; simpan di
`.env` server pengirim, jangan di repo. Staging dan produksi punya kunci induk berbeda, jadi
rahasianya juga berbeda.

## Header

| Header | Isi |
| --- | --- |
| `X-FMS-Key` | Key ID |
| `X-FMS-Timestamp` | Detik Unix saat ini, selisih dengan server paling banyak 300 detik |
| `X-FMS-Nonce` | 16–64 karakter `[A-Za-z0-9_-]`, **baru untuk setiap permintaan** |
| `X-FMS-Signature` | `hex(HMAC-SHA256(rahasia, string_kanonik))` huruf kecil, memakai seluruh string rahasia |
| `Idempotency-Key` | Sama dengan `event_id` |
| `Content-Type` | `application/json` (boleh dengan `; charset=utf-8`) |

Setiap header dikirim sekali saja. Header `X-FMS-*` atau `Idempotency-Key` yang terkirim dua
kali dianggap tidak ada: `X-FMS-*` dijawab 401, `Idempotency-Key` dijawab 422.

String kanonik (tujuh baris digabung `\n`, tanpa baris baru di akhir):

```text
FMS1-HMAC-SHA256
POST
/webhook/in/<source>
<QUERY kanonik, kosong bila tidak ada>
<TIMESTAMP>
<NONCE>
<sha256 heksa dari badan mentah>
```

Yang sering salah:

- Tanda tangani **byte badan yang persis sama** dengan yang dikirim. Jangan menyusun ulang
  JSON sesudah ditandatangani.
- `PATH` adalah `/webhook/in/<source>`, tanpa nama host.

Vektor uji (sama dengan Finance, diperiksa di CI lewat `tests/fms1.js`):

```text
rahasia      : fmss_test-secret
POST /api/integration/v1/demo?b=2&a=1&a=%C3%A9%20%21
timestamp    : 1790000000
nonce        : abcdefghijklmnop0123456789
badan        : {"nama":"Budi","jumlah":150000}
tanda tangan : a70c7bfcd6ecd57efd951934949329c4b5e1c770411ddb127afe47ac2be06501
```

Klien Finance yang sudah ada bisa dipakai ulang untuk menandatangani (misalnya
`FmsSigner` di Web utama). Pemeriksa konfigurasinya yang mewajibkan awalan `fmsk_` tidak
boleh dipakai untuk kunci `intk_`.

## Badan: amplop event v1

JSON UTF-8, paling besar **262.144 byte (256 KiB)**. Field di luar daftar ini ditolak (422).

| Field | Wajib | Aturan |
| --- | --- | --- |
| `event_id` | Ya | ULID 26 karakter **huruf besar**, sama dengan `Idempotency-Key` |
| `event_type` | Ya | Huruf kecil, `^[a-z]+(\.[a-z_]+)+$` |
| `event_version` | Ya | Bilangan bulat 1 sampai 2147483647 |
| `source` | Ya | Sama dengan `<source>` di alamat |
| `occurred_at` | Ya | `YYYY-MM-DDTHH:MM:SS`, boleh dengan pecahan detik, diakhiri `Z` atau `+HH:MM`/`-HH:MM`. Contoh `2027-01-15T09:30:00+07:00` |
| `correlation` | Tidak | Objek |
| `data` | Ya | Objek, boleh `{}` |

Teks tidak boleh memuat karakter nol (`\u0000`) atau surrogate tunggal. Objek dan array
paling dalam 32 tingkat, dihitung dari amplop sebagai tingkat 1, termasuk nilai milik nama
yang ditulis ganda. Angka harus bisa disimpan Postgres (`jsonb`), dan angka berpangkat
(misalnya `1e5`) pangkatnya paling besar 30, ke atas maupun ke bawah.

**Angka yang nilai mutlaknya di atas 9007199254740991 (2^53 - 1) ditolak** (422
`NUMBER_TOO_LARGE`), di mana pun letaknya di dalam badan dan bagaimana pun ditulis (bulat,
desimal, atau berpangkat seperti `1e20`). **ID dan bilangan sebesar itu dikirim sebagai
string.** Desimal dengan lebih dari 15 angka penting juga sebaiknya string: sebagai angka JSON
nilainya bisa dibulatkan diam-diam di konsumen dan retry.

Contoh ada di [`samples/`](../samples/). Semua data contoh fiktif.

## Jawaban

| Status | Arti | Yang dilakukan pengirim |
| --- | --- | --- |
| 202 `{"status":"accepted"}` | Diterima dan disimpan | Selesai |
| 200 `{"status":"duplicate"}` | `event_id` itu sudah pernah diterima | Selesai, jangan kirim lagi |
| 401 | Kunci tidak dikenal atau tidak aktif, IP tidak diizinkan, tanda tangan salah, timestamp kedaluwarsa, nonce dipakai ulang, atau ada query | **Jangan diulang tanpa perbaikan.** 20 kali 401 dalam 10 menit memblokir IP pengirim 1 jam (D-14) |
| 403 | `source` kunci tidak sama dengan alamat, atau kunci tanpa scope `events:write` | Perbaiki konfigurasi |
| 413 `{"status":"too_large","code":"ENVELOPE_TOO_LARGE"}` | Badan lebih dari 262.144 byte. Dari pintu masuk jawabannya 413 tanpa badan | Perkecil isi. Jangan diulang apa adanya |
| 415 | `Content-Type` bukan `application/json` | Perbaiki cara kirim |
| 422 `{"status":"invalid","code":"NUMBER_TOO_LARGE"}` | Ada angka di atas 9007199254740991 | Kirim sebagai string. Jangan diulang apa adanya |
| 422 | Amplop tidak sah, atau `Idempotency-Key` berbeda dengan `event_id` | Perbaiki isi. Jangan diulang apa adanya |
| 404 | Router `source` itu belum dipasang, atau workflownya dimatikan di n8n | Kirim lagi nanti dengan `event_id` yang sama |
| 503 | Router `source` itu sedang dimatikan lewat `config` | Kirim lagi nanti |
| 411, 413, 415 | Aturan pintu masuk (lihat di bawah) | Perbaiki cara kirim |
| 429 dengan header `Retry-After` | Terlalu banyak permintaan dari alamat IP pengirim (lihat di bawah). Badan jawaban kosong | Tunggu sebanyak detik di `Retry-After`, lalu kirim lagi event yang sama dengan `event_id` dan `Idempotency-Key` yang sama. Jangan dihitung sebagai percobaan gagal (D-85) |
| 499, 500, 502, 504, atau putus | Galat di sisi n8n atau jaringan. 499: badan tidak selesai dikirim dalam 10 detik | Kirim lagi nanti dengan `event_id` yang sama |

Semua alasan 401 sengaja dijawab sama. **Anggap terkirim hanya bila jawabannya 202 `accepted`
atau 200 `duplicate`**, lengkap dengan badannya.

n8n tidak mengurai badan sebelum tanda tangan diperiksa. Badan yang bukan JSON dan tanda
tangannya salah dijawab 401; yang tanda tangannya benar dijawab 422.

**Batas tunggu pengirim paling sedikit 15 detik** per permintaan (D-88). Saat ramai permintaan
diantre di n8n, dan sesudah n8n dijalankan ulang task runner perlu beberapa detik untuk bangun,
jadi jawaban bisa lambat. Kalau batas itu terlampaui, kirim ulang; `event_id` yang sama
membuatnya aman.

**Mengirim ulang:** pakai `event_id` dan badan yang sama, tetapi `timestamp`, `nonce`, dan
tanda tangan **baru**. Jeda antarpercobaan dibuat bertambah. Kalau jawaban pertama hilang di
jalan, percobaan berikutnya dijawab 200 `duplicate`, dan itu aman.

## Aturan pintu masuk (Caddy)

- Hanya HTTP/1.1.
- **Batas laju** (B0-3, D-87): paling banyak 10 permintaan per 10 detik (rata-rata 60 per
  menit) per alamat IP untuk tiap instance, dihitung bersama untuk semua alamat `/webhook/`.
  Pengirim di satu alamat IP (misalnya satu shared hosting) berbagi jatah. Pengirim yang punya
  antrean mengirim satu per satu (tidak paralel) dan mematuhi `Retry-After`.
- Header harus selesai dikirim dalam 5 detik dan seluruh permintaan dalam 10 detik.
- Badan terkompresi ditolak (415).
- Badan paling besar 262.144 byte (413). **Sebagian klien tidak melihat jawaban 413**:
  sambungan diputus selagi badan masih dikirim. Perlakukan sambungan yang putus saat
  mengirim badan besar sebagai 413, jangan diulang terus.
- **Wajib `Content-Length`.** Badan tanpa itu (`Transfer-Encoding: chunked`) dijawab 411.
- Penolakan `ENVELOPE_TOO_LARGE` dan `NUMBER_TOO_LARGE` dari router tidak disimpan dan tidak
  memicu alert; jumlahnya muncul di ringkasan harian. Tanda tangan tetap diperiksa lebih dulu,
  kecuali batas ukuran di pintu masuk yang berlaku sebelum n8n.
