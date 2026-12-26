# AUDIT F0-8: Backup dan restore

- PR: [fawwazchaidir-bit/n8n-TE#15](https://github.com/fawwazchaidir-bit/n8n-TE/pull/15),
  bertumpuk di atas PR F0-7
- Commit yang diaudit: `f931d7cda9843822ce74c53680ad4bccea237cea`
- Tanggal: 27 Des 2026 (WIB)
- Acuan: instruksi Fase 0 revisi v1.7, paket F0-8, termasuk D-15 sampai D-18

## Kesimpulan

**Layak merge dengan catatan minor.** 0 Blocker, 0 Mayor, 3 Minor.

1. Urutannya: PR F0-7 dipasang, dibuktikan, dan di-merge lebih dulu. Sesudah itu base PR ini
   dipindah ke `main`.
2. Commit `f931d7c` **layak dijalankan di VPS** lewat runbook 03. Baca m-1 sebelum membuat
   proyek Google Cloud.
3. Merge dilakukan **setelah** bukti di runbook 03 bagian 9 ada di PR.

Kesimpulan hanya berlaku untuk commit di atas.

## Fokus audit

| Fokus | Hasil |
| --- | --- |
| Kunci privat tidak menyentuh server atau repo | Ya. Dekripsi dilakukan di mesin lain. Pencarian di folder rahasia, home, catatan, dan backup server tidak menemukannya. Konfigurasi yang memuat kunci privat ditolak |
| Pemulihan uji tidak bisa mengirim webhook atau alert | Ya. Jaringan tertutup, tanpa port, dan permintaan dari dalam n8n pemulihan ke Telegram gagal. Semua workflow mati sebelum n8n dinyalakan |
| Retensi benar-benar menghapus berkas lama | Ya di server. Untuk Drive baru logikanya yang diuji |

## Pengujian auditor

Lanjutan VPS tiruan dari audit F0-7. Google Drive diganti folder lokal lewat `rclone`.
Komputer pemilik diganti container terpisah yang memegang kunci privat.

| Uji | Hasil |
| --- | --- |
| `naik` dari F0-7 | 131 OK, 0 GAGAL. Migrasi 0005 jalan di kedua instance |
| `backup.sh pasang`, lalu backup | Kedua instance selesai, empat berkas per instance, heartbeat terpanggil |
| URL heartbeat | Tidak ditemukan di daftar proses atau journal |
| `integ_app` menulis catatan backup palsu | Ditolak |
| Pemulihan backup staging | Sepuluh tabel cocok, dua kredensial terbuka, `HASIL: pemulihan lolos` |
| Pemulihan backup produksi dengan kunci enkripsi yang salah | Dua GAGAL, kode keluar 1 |
| `bersihkan` | Project, volume, rahasia, dan dump sementara hilang. Staging menyala lagi |
| Drive tidak terjangkau, lalu pulih | Alert per instance tanpa heartbeat. Set yang tertinggal disusulkan |
| Retensi server | Tersisa 7 tanggal terbaru |
| Database produksi mati | Backup staging tetap jalan, alert produksi masuk, tanpa heartbeat |
| **Server rusak** (data produksi dimusnahkan, lalu runbook bagian 7) | Data, akun owner, dan kredensial kembali. 120 OK, 0 GAGAL |
| Logika retensi Drive dengan data 500 hari | Tersisa backup sampai umur 30 hari dan awal 12 bulan terakhir. Berkas bernama lain tidak disentuh |

83 uji otomatis lolos, gitleaks bersih, dan enam pemeriksaan CI hijau.

## Minor

### m-1. Runbook belum mencakup akun Google tanpa Workspace

Runbook meminta layar persetujuan OAuth bertipe **Internal**. Pilihan itu hanya ada di Google
Workspace. Akun Gmail biasa harus memakai **External**, dan selama statusnya **Testing**,
izin akses kedaluwarsa setelah 7 hari. Backup akan gagal tiap minggu dengan `invalid_grant`.

Alert dan heartbeat akan memberi tahu, jadi kegagalannya tidak diam-diam.

Pembaruan 27 Des 2026: pemilik mengonfirmasi email kantor memakai Google Workspace, jadi jalur
**Internal** di runbook bisa dipakai dan butir ini tidak menahan pemasangan.

Saran: runbook cukup menambahkan satu kalimat bahwa proyek Google Cloud harus dibuat dengan akun
Workspace kantor, bukan Gmail pribadi, supaya pilihan Internal muncul.

### m-2. Cara kembali ke commit sebelum F0-8 belum ditulis

Sesudah migrasi 0005, kembali ke commit lama membuat `periksa` menampilkan dua GAGAL pada
"hak tabel dan fungsi integ_app", karena commit lama tidak mengenal `backup_log`. Tidak ada
data yang rusak, tetapi pemilik bisa mengira pembatalannya gagal.

Saran: tambahkan ke runbook 03 bagian 10 bahwa dua baris itu wajar, dan bahwa cron backup
dihapus lebih dulu.

### m-3. Arsip volume memuat kunci enkripsi n8n

Orang yang memegang kunci privat backup dan berkas di Drive bisa membuka semua kredensial
n8n, karena berkas `config` di arsip volume memuat kunci enkripsinya. Tanpa berkas itu,
dibutuhkan dua rahasia yang berbeda.

Saran: kecualikan `config` dari arsip. Kuncinya sudah ada di password manager, dan pemulihan
di runbook tidak memakainya. Lebih baik dikerjakan sebelum backup produksi pertama.

## Pertanyaan developer: pendapat auditor

Keputusan tetap di perencana.

1. **Angka baru.** Setuju semuanya.
2. **`config` di arsip volume.** Kecualikan (m-3).
3. **Dump dua database tidak pada detik yang sama.** Cukup untuk Fase 0. Tinjau lagi saat
   event asli mulai mengalir.
4. **Tanpa Shared drive.** Dapat diterima asalkan backup mingguan Hostinger aktif dan
   terbukti. Shared drive tetap pilihan utama.
5. **Berkas menumpuk saat unggah gagal.** Tidak perlu batas. Menghapus satu-satunya salinan
   lebih berbahaya, dan ada dua alert yang menjaganya.

Memindahkan dekripsi ke komputer pemilik, berbeda dari teks F0-8, sudah benar menurut D-16.

## Checklist auditor

| Butir | Hasil |
| --- | --- |
| Isi PR sesuai instruksi | Ya |
| Tidak ada rahasia di diff, riwayat, dan bukti | Ya |
| Semua versi dikunci | Image ya. `age` dan `rclone` mengikuti paket Ubuntu dan versinya dicatat |
| Skrip idempoten dan gagal dengan jelas | Ya |
| Bukti membuktikan klaim | Ya untuk sandbox. Bukti server asli belum ada |
| Cara mematikan ada di runbook | Ya. Cara membatalkan belum lengkap (m-2) |
| Alert tanpa data pribadi | Ya |

## Tidak diverifikasi

- Google Drive, OAuth, peran Contributor, dan Apps Script yang sebenarnya.
- Perintah Windows di runbook 03.
- Batas CPU dan memori `restore-test`. Mesin uji tidak menerapkannya.
- Pemulihan di server yang benar-benar baru. Yang diuji adalah penghapusan data produksi di
  server yang sama.
