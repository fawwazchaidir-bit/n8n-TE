# Audit B0-1: batas amplop 256 KiB dan angka di atas 2^53

| PR | Commit | Acuan | Tanggal |
| --- | --- | --- | --- |
| [PR 21](https://github.com/fawwazchaidir-bit/n8n-TE/pull/21) | `771039c9f1afc027dea7a56be3db4c05ee0a5900` | Instruksi Fase B-0, paket B0-1 | 1 Jan 2027 |

## Kesimpulan

**Layak dijalankan di staging.** 0 Blocker, 0 Mayor, 1 Minor. Perencana sudah menjawab semua
pertanyaan, dan perubahan yang diminta sudah selesai di commit `d1d70da` (termasuk m-1). Merge
tinggal menunggu bukti dari server staging asli.

## Fokus audit dari instruksi

| Fokus | Hasil |
| --- | --- |
| Pemindai angka tidak bisa dikelabui | Lolos. 300.000 badan JSON acak (spasi, baris baru, escape, susunan bersarang, desimal, pangkat) dibandingkan dengan pemindai pembanding yang ditulis terpisah: 0 selisih, 60.606 di antaranya ditolak |
| Tidak ada `JSON.parse` sebelum pemindaian | Benar. Badan yang bukan JSON sah pun ditolak pemindai lebih dulu |
| Batas Caddy berlaku untuk badan chunked | Berlaku. Semua badan chunked ditolak sebelum n8n |

## Yang diuji di server tiruan

Ubuntu 26.04, Docker, Caddy, dan n8n dengan versi yang dikunci. Mulai dari `main` (`7c89ca7`),
lalu mengikuti langkah di PR.

- **Urutan pemasangan:** `naik edge` memberi 4 GAGAL soal migrasi dan hak, sesuai peringatan di
  PR. Sesudah `naik staging` keempatnya hilang. Impor staging hanya mengganti `lib-router` dan
  `00-daily-summary`.
- **`uji-b0-1.mjs`:** 12 kasus sesuai, dari luar server maupun dari dalam container n8n.
- **Skenario router lama (F0-6):** semua tetap sesuai.
- **Langsung ke n8n, melewati Caddy:** badan di atas 262.144 byte dijawab 413
  `ENVELOPE_TOO_LARGE`, jadi lapis kedua bekerja.
- **Permintaan HTTP mentah:** 19 bentuk, antara lain `Transfer-Encoding` ganda atau berhuruf
  besar, digabung `Content-Length`, `Content-Length` ganda atau negatif, `Expect`, dan HTTP/1.0.
  Tidak ada yang melewati batas.
- **Hitungan:** 60 penolakan serentak tercatat tepat 60. Kalau pencatatan gagal, jawabannya
  tetap 422, bukan 500. Tidak ada baris di `event_inbox` dan tidak ada alert.
- **Ringkasan harian:** baris `ditolak <KODE>` muncul dengan jumlah per sumber.
- **Kecepatan:** delapan badan terburuk sepanjang batas diperiksa paling lama 103 ms.
- **Sesudah merge (ditirukan):** `naik`, impor staging, impor produksi, `periksa` lolos semua,
  tidak ada drift, router produksi tetap 503.
- 131 tes lolos, gitleaks bersih, CI 6 hijau. D-68 sampai D-70 sama dengan instruksi v1.11.

Dalam pengujian sempat muncul 2 GAGAL soal cron drift dan satu impor produksi yang gagal.
Penyebabnya auditor menjalankan dua langkah bersamaan, bukan kode PR. Sesudah diulang
berurutan, semuanya lolos.

## Temuan

**m-1 (Minor): runbook 06 menampilkan rahasia klien uji di layar server.** Langkah "Jalankan uji
dari laptop" mencetak key id dan rahasianya, lalu pemilik menyalinnya ke laptop. Keluaran
terminal biasa ditempel ke chat sebagai bukti, jadi rahasia mudah ikut tersalin. Laptop juga
perlu dipasangi Node.

Saran: jalankan skrip yang sama dari container n8n, seperti `send-event.mjs`. Permintaannya
tetap melewati alamat publik dan Caddy, tanpa rahasia yang tampil dan tanpa Node di laptop.
Cara ini sudah diuji dan 12 kasusnya sesuai. Instruksi menyebut "dari laptop", jadi perencana
perlu menyetujui penggantinya. Tidak menahan merge.

## Keputusan perencana (1 Jan 2027)

| Hal | Keputusan |
| --- | --- |
| Badan tanpa `Content-Length` ditolak 411 | Disetujui. Tiap aplikasi pengirim mengeceknya di UAT sebelum router dinyalakan |
| 413 dari Caddy tidak masuk ringkasan | Disetujui |
| Peninjauan kunci age (D-69) | Masuk B0-5 |
| `rejection_counts` tanpa retensi | Disetujui, **dengan syarat** kolomnya hanya jam, sumber, kode, dan jumlah, dan syarat itu dikunci lewat uji |
| Uji dari container n8n | Disetujui, **dengan syarat** memakai alamat publik staging |

Isi tabel sekarang sudah memenuhi syarat, tetapi belum ada uji yang menguncinya. Jadi sebelum
merge, developer perlu:

1. menambah uji yang gagal kalau kolom `rejection_counts` bertambah atau berubah;
2. mengganti langkah "Jalankan uji dari laptop" di runbook 06 (m-1);
3. mencatat keputusan di atas di `docs/KEPUTUSAN.md` dengan nomor dari perencana.

Ketiganya hanya menyentuh uji dan dokumen, jadi langkah staging bisa jalan dengan commit ini.

## Pemeriksaan commit `d1d70da` (1 Jan 2027)

Ketiga hal di atas sudah dikerjakan: kolom tabel dikunci di `tests/db-f06.sql` dan dijalankan CI,
runbook 06 memakai container n8n ke alamat publik tanpa menampilkan rahasia, dan D-71 sampai D-76
tercatat. Perubahannya hanya pada uji dan dokumen, enam pemeriksaan CI hijau. Skrip uji versi baru
dibaca dan lolos pemeriksaan sintaks, tetapi belum dijalankan auditor. Langkah staging sebaiknya
memakai commit ini. Merge tinggal menunggu bukti staging.
