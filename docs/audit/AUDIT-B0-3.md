# Audit B0-3: rate limit dan batas koneksi Caddy

| PR | Commit | Acuan | Tanggal |
| --- | --- | --- | --- |
| [PR 26](https://github.com/fawwazchaidir-bit/n8n-TE/pull/26) | `33f96cc5321892104fcff4b27bd33cf847fdcb8f` | Instruksi Fase B-0 v1.5, paket B0-3 | 2 Jan 2027 |

## Kesimpulan

**Layak dijalankan di server.** 0 Blocker, 0 Mayor, 0 Minor. Merge menunggu bukti uji banjir dari
server asli dan jawaban perencana. Satu risiko tersisa, yaitu banjir sambungan (pertanyaan 1), tidak
berasal dari PR ini, tetapi harus ditutup sebelum router pertama dinyalakan.

Caddy dipakai bersama. Memasang B0-3 untuk uji staging berarti juga memasangnya di produksi. Ini
dapat diterima selama semua router masih `off`.

## Fokus audit dari instruksi

| Fokus | Hasil |
| --- | --- |
| Rate limit tidak bisa dilewati lewat `X-Forwarded-For` palsu | Lolos. Kuncinya alamat sambungan TCP. `X-Real-IP` dan `Forwarded` palsu juga tidak berpengaruh |
| Pengirim sah yang berbagi IP tidak terblokir pada laju normal | Lolos untuk laju sampai 60 per menit. Yang melewatinya dijawab 429, bukan diblokir |
| Image Caddy bisa dibangun ulang secara deterministik | Lolos. Auditor membangun dua kali, di komputer uji dan di server tiruan. sha256 binernya sama dengan yang dikunci. Satu-satunya modul tambahan adalah `rate_limit` |

## Yang diuji

Di server tiruan dari `main` (`c283ef0`), mengikuti runbook 02. Batas CPU dilepas dan batas memori
tidak bisa ditegakkan di sana, jadi angkanya bukan perkiraan untuk server asli.

| Uji | Hasil |
| --- | --- |
| `tests/uji-caddy.mjs` | 14 dari 14 sesuai |
| Bangun image lebih dulu, lalu `naik edge` | 53 detik, lalu semua pemeriksaan lolos |
| Banjir 1.000 permintaan, 300 serentak, **tanpa** B0-3 | 9 dari 15 event sah lewat 5 detik, paling lama 19,84 detik |
| Banjir yang sama **dengan** B0-3, fail2ban dikecualikan untuk penyerang | 20 jawaban 401 dan 980 jawaban 429. 15 dari 15 event sah diterima, paling lama 0,16 detik |
| Penolakan 429 | Tercatat di log akses, tidak ada di `docker logs` |
| Regresi B0-1 dan skenario F0-6 | Semua sesuai |
| "Membatalkan B0-3" di runbook | Lolos, kembali ke image Caddy resmi |
| Jalur sesudah merge, `naik` untuk semua | Semua pemeriksaan lolos, tanpa drift, router tetap 503 |
| CI, gitleaks | 6/6 hijau, bersih |

## Pendapat atas pertanyaan developer

1. **Batas sambungan serentak per IP: perlu.** Klaim developer terbukti. Dalam uji, 7.500 sambungan
   diam dari satu alamat terbuka dalam 6 detik dan membuat Caddy memakai 325 MB, di atas batas
   256 MB. fail2ban tidak menangkapnya, karena tidak ada jawaban 401. Risiko ini sudah ada sebelum
   PR ini. Kerjakan sebagai paket kecil sebelum router pertama dinyalakan. Angka awal 200 wajar.
   Aturannya harus diuji terhadap port yang dibuka Docker, karena lalu lintas itu tidak melewati
   rantai firewall biasa.
2. **`/healthz` 300 per menit: setuju.**
3. **20 per 20 detik untuk shared hosting: setuju sebagai angka awal.** Syaratnya, pengirim
   menangani 429 dan mengulang sesudah `Retry-After` dengan `event_id` yang sama. Masukkan ke
   paket Web utama, LMS, FMS, dan TE One, lalu uji di UAT sebelum routernya dinyalakan.
4. **`write` 60 detik: setuju.** Router menjawab jauh lebih cepat dari itu.

Semua penyimpangan yang dilaporkan di PR dapat diterima.

## Catatan untuk B0-4

Log akses dibatasi 50 MB per host. Tiap penolakan menulis sekitar 600 byte, jadi puluhan ribu
permintaan sudah cukup untuk mendorong catatan lama keluar di tengah insiden. Pertimbangkan saat
merancang rotasi berbasis waktu.
