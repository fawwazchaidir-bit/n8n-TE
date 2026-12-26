# AUDIT F0-6: Workflow dasar dan autentikasi

- PR: [fawwazchaidir-bit/n8n-TE#12](https://github.com/fawwazchaidir-bit/n8n-TE/pull/12)
- Commit yang diaudit: `cfb71d853292fd44bed57768637fe8139e87803c`
- Tanggal: 26 Des 2026
- Acuan: instruksi Fase 0 revisi v1.6, paket F0-6, termasuk D-09 sampai D-12, D-39, dan
  D-42 sampai D-50

## Kesimpulan

**Layak merge dengan catatan minor.** 0 Blocker, 0 Mayor, 3 Minor.

1. Commit `cfb71d8` **layak dijalankan di VPS** lewat runbook 06.
2. Merge dilakukan **setelah** lima bukti di runbook 06, bagian "Bukti untuk PR", ada di PR.

Kesimpulan hanya berlaku untuk commit di atas.

## Fokus audit

| Fokus | Hasil |
| --- | --- |
| Pembanding waktu-konstan | Ya, `crypto.timingSafeEqual` atas dua nilai yang panjangnya sudah dipastikan sama |
| Yang ditandatangani benar-benar badan mentah | Ya. Menambah satu spasi di akhir badan sudah membuatnya ditolak 401 |
| Urutan cek nonce tidak bisa dilewati | Ya. Nonce dicatat sesudah tanda tangan cocok, dan tidak terbakar oleh permintaan palsu. Dari 20 permintaan kembar serentak, satu diterima dan 19 ditolak |
| Tidak ada data pribadi di alert | Ya untuk semua workflow di PR ini. Batas penyaringnya ada di m-1 |

## Pengujian auditor

VPS tiruan Ubuntu 26.04 dipasang dari `main` (`e45becc`), dinaikkan ke commit ini, lalu
runbook 06 dijalankan berurutan. Telegram diganti server tiruan, kredensial dibuat lewat API
n8n, dan sertifikat memakai CA lokal. Permintaan serangan ditandatangani kode Python yang
ditulis auditor dari teks kontrak, bukan `tests/fms1.js`, jadi kontraknya ikut teruji.

| Uji | Hasil |
| --- | --- |
| `naik` dari F0-5 | 119 OK, 0 GAGAL. Migrasi 0003 dan 0004 jalan di kedua instance |
| Impor dan publish 17 workflow | Berhasil, sekitar satu menit |
| `tests/send-event.mjs` lewat alamat publik | Semua skenario sesuai. Tidak memblokir siapa pun |
| Badan separuh (D-39) | 401, event tidak tersimpan |
| 20 event sama dengan nonce berbeda, serentak | Satu 202, 19 `duplicate` |
| Header hilang atau dobel, query, tanda tangan untuk alamat lain, timestamp di luar 300 detik | 401 |
| Klien tidak dikenal, nonaktif, dicabut, di luar daftar IP, atau memakai versi rahasia lama | 401 |
| Klien tanpa scope, atau kunci `web` ke router `test` | 403 |
| Isi berupa potongan SQL dan ekspresi n8n | Disimpan sebagai teks biasa |
| Lima router selain `test` | 503 |
| Event berisi nama, HP, dan email fiktif yang sengaja digagalkan | Tidak ditemukan di alert, log container, log Caddy, `alert_log`, atau eksekusi n8n |
| Kunci induk | Tidak ditemukan di log dan eksekusi n8n |
| Gagal sampai `dead` | 5 percobaan, `PERLU TINDAKAN` terkirim. Alert yang sama dihitung, tidak dikirim ulang |
| Telegram mati | Ditandai gagal kirim, tidak meredam kejadian berikutnya |
| Retensi (D-43, D-47) | Hanya baris yang melewati batas yang dihapus atau dikosongkan. Baris `dead` lama tetap utuh |
| `integ_app` menghapus, menuakan, atau mengganti fungsi | Ditolak |
| Pembatalan ke F0-5 sesuai runbook, lalu maju lagi | 109 OK, lalu 119 OK |

37 uji unit lolos, gitleaks dan enam pemeriksaan CI bersih. D-42 sampai D-50 cocok dengan
instruksi. Celah `migrate.sh` dari audit F0-5 (m-1) sudah ditutup dan dijaga CI.

## Minor

### m-1. Nama pendek masih bisa lolos dari penyaring alert

Penyaring menutup email, deret angka, dan kutipan panjang. Nama pendek tidak tertutup:
galat seperti `invalid input syntax for type date: "Budi Santoso"` atau
`"Budi Santoso" is not valid JSON` diteruskan utuh. Di PR ini tidak ada konsumen asli, jadi
belum ada jalurnya.

Saran: sebelum konsumen pertama di fase B, samarkan semua isi kutip yang bukan nama tabel
atau kolom, atau kirim hanya kode galat.

### m-2. Event yang mematikan n8n tidak pernah menjadi `dead`

Batas lima percobaan hanya dihitung kalau konsumen sempat melapor gagal. Kalau prosesnya mati
di tengah jalan, klaim lama diambil lagi sesudah 10 menit tanpa batas. Auditor membuat klaim
basi dengan 50 percobaan, dan klaim ke-51 tetap diberikan. Konsumen uji di PR ini terlalu
sederhana untuk memicunya.

Saran: sebelum konsumen asli pertama, klaim basi yang sudah melewati `retry.max_attempts`
langsung dicatat `dead` dan memicu alert.

### m-3. Banjir permintaan masih memperlambat event sah

Developer melaporkannya dengan terbuka: n8n tidak lagi mati, tetapi event sah bisa menunggu
sekitar 100 detik. Dapat diterima di staging. Rate limit perlu selesai sebelum go-live
fase B.

## Pertanyaan developer: pendapat auditor

Keputusan tetap di perencana.

1. **Awalan `intk_`.** Pertahankan. Penyesuaian Web utama masuk rencana B1.
2. **Rate limit.** Setuju, jadikan syarat go-live fase B (D-14, D-40).
3. **Angka baru.** Setuju semuanya untuk Fase 0.
4. **Dedup tanpa ID referensi.** Setuju untuk `GAGAL`. Untuk `PERLU TINDAKAN`, jumlah `dead`
   di ringkasan harian sudah cukup selama Fase 0.
5. **Retry tidak berjalan di mode `shadow`.** Setuju.
6. **Hak `UPDATE` per kolom di `event_inbox`.** Setuju. Tanpa itu, batas D-43 bisa diakali.
7. **Angka di atas 2^53.** Tolak dengan 422. Data yang berubah diam-diam lebih mahal daripada
   penolakan yang jelas. Kerjakan sebelum pengirim pertama di fase B.
8. **Perubahan klaim D-12.** Setuju, sekaligus catat m-2.
9. **Ukuran amplop 256 KB.** Setuju. Event hanya membawa data, bukan berkas.
10. **Pemantauan tambahan.** Setuju, masukkan ketiganya ke `monitor.sh` di F0-7.

## Checklist auditor

| Butir | Hasil |
| --- | --- |
| Isi PR sesuai instruksi | Ya. Tambahan di luar daftar dijelaskan dan diajukan |
| Tidak ada rahasia di diff, riwayat, dan bukti | Ya |
| Ekspor workflow disaring | Ya, tanpa pemilik, `pinData`, atau ID kredensial |
| Semua versi dikunci | Ya, tidak berubah |
| Skrip idempoten dan gagal dengan jelas | Ya |
| Bukti membuktikan klaim | Ya untuk sandbox. Bukti server asli belum ada |
| Cara mematikan dan membatalkan ada di runbook | Ya, pembatalan diuji |
| Alert dan log tanpa data pribadi | Ya, dengan batas di m-1 |

## Tidak diverifikasi

- VPS asli dan Telegram asli.
- Uji banjir dan batas memori. Mesin uji auditor tidak membuktikan batas memori container,
  jadi angka developer hanya dibaca.
- Tampilan editor dengan `mcp-registry` mati. Pemilik memeriksanya di runbook 06 bagian 1.
- Kesamaan dengan dokumen di repo Finance. Yang diperiksa adalah vektor uji dari instruksi.
- Pemicu jadwal otomatis untuk retry, housekeeping, dan ringkasan. Isinya dijalankan manual.
