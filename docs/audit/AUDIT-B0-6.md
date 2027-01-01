# Audit B0-6: draf pemberitahuan privasi

| PR | Commit | Acuan | Tanggal |
| --- | --- | --- | --- |
| [PR 22](https://github.com/fawwazchaidir-bit/n8n-TE/pull/22) | `5b7bf828983ee37dde66aa96e5763a71720a1f23` | Instruksi Fase B-0, paket B0-6 | 1 Jan 2027 |

## Kesimpulan

**Audit ulang commit `78154e8` (1 Jan 2027): m-1 selesai, tidak ada temuan baru.** 0 Blocker,
0 Mayor, 0 Minor terbuka. Merge menunggu keputusan D-77 sampai D-79 masuk ke draf, lihat bagian
"Audit ulang". Bagian lain laporan ini ditulis untuk commit `5b7bf82`.

**Koreksi:** versi awal laporan ini memuat temuan Mayor (M-1) soal `ui-avatars.com`. Temuan itu
keliru dan sudah ditarik, lihat bagian Temuan.

Auditor memeriksa kecocokan dengan kode, bukan keabsahan hukumnya. Itu tetap tugas pemeriksa
UU PDP.

## Yang diperiksa

Draf dibandingkan dengan repo ini dan kode website utama, LMS, LSP, dan TE One (hanya dibaca).
Setelan di server produksi tidak diperiksa.

| Hal | Hasil |
| --- | --- |
| Data di form pendaftaran website utama | Sesuai |
| Retensi log website (365 dan 180 hari) | Sesuai |
| Pencarian sertifikat lewat nomor atau NIK, dengan NIK disamarkan | Sesuai |
| Data ke Meta dari LMS, dengan dan tanpa persetujuan cookie | Sesuai |
| Retensi event, log kegagalan, dan cadangan server integrasi | Sesuai |
| Halo AI dan payload TE One 30 hari | Sesuai |
| Daftar pihak ketiga | **Kurang, lihat m-1** |
| Rahasia dan data pribadi di draf | Tidak ada |

## Temuan

**M-1: ditarik.** Auditor semula menulis bahwa halaman kelas LMS mengirim nama peserta ke
`ui-avatars.com`. Perencana menunjukkan barisnya berada di dalam komentar HTML, dan auditor sudah
memastikannya di kode: browser tidak meminta gambar itu, jadi tidak ada data yang terkirim.
Pernyataan di draf bagian 5 tidak salah. Nama peserta masih tercetak di sumber halamannya
sendiri, dan baris itu dihapus lewat paket L8-7 di repo LMS.

**m-1 (Minor): Meta Pixel di LSP tidak disebut.** Draf menulis Pixel dipakai "di website dan
LMS". LSP juga memuatnya di halaman iklan `/meta/{link}`
(`resources/views/layouts/meta.blade.php`). Tambahkan LSP di bagian 5 dan 10 serta di C3, atau
tandai `[BILA AKTIF]` kalau halaman itu tidak dipakai lagi. Kode ini sudah dipastikan aktif, bukan
komentar.

## Catatan untuk pemilik dan pemeriksa

- **PP 33/2026 dilaporkan berlaku 16 Januari 2027** oleh beberapa sumber sekunder. Naskah
  resminya belum bisa dicocokkan dari sesi ini. Draf sebaiknya segera diserahkan ke pemeriksa.
- Sumber yang sama menyebut persetujuan sebagai jalan terakhir untuk transfer ke luar negeri,
  sesudah kesetaraan negara tujuan dan pengaman yang mengikat. Jadi kotak centang saja mungkin
  tidak cukup. Ini sejalan dengan pertanyaan developer no. 1.
- Draf masih memuat 34 penanda `[ISI: …]` (termasuk contoh penandanya) yang hanya bisa diisi
  pemilik atau pemeriksa.
- Merge PR ini tidak menyelesaikan D-67. Syarat itu baru selesai setelah teksnya disetujui dan
  terpasang di aplikasi.

## Keputusan perencana (1 Jan 2027)

Kotak persetujuan dipasang developer tiap aplikasi, bukan sesi n8n: website utama dan LSP oleh
developer website utama, LMS oleh developer LMS, teks pembuka WhatsApp oleh tim TE One. Urutannya:
pemilik mengisi `[ISI: …]`, pemeriksa menyetujui teks, perencana membuat paket instruksi, lalu
dipasang dan diuji. Tenggatnya paling lambat bersamaan dengan go-live integrasi setelah tutup buku
Januari 2027.

## Audit ulang commit `78154e8`

| Hal | Hasil |
| --- | --- |
| m-1: Meta Pixel di halaman iklan LSP (bagian 5, 10, C3) | **Selesai**, bertanda BILA AKTIF |
| Website mengirim nilai dan nomor pesanan ke Meta | Sesuai kode |
| Masuk dengan akun Google | Tombolnya aktif di website. Di LSP tombolnya dikomentari, rutenya masih ada. Tanda BILA AKTIF di draf sudah tepat |
| CI dan gitleaks | 6 pemeriksaan hijau, tidak ada temuan |

**Catatan, bukan temuan:** rute LSP juga menerima login GitHub, tetapi tombolnya berada di dalam
komentar Blade, jadi tidak tampil. Draf tidak perlu menyebutnya selama tombol itu tidak dibuka.
Versi laporan sebelumnya (`m-2`) keliru menyebut tombol itu aktif.

**Keputusan pemilik (1 Jan 2027) yang belum masuk draf:**

- D-77, D-78, dan D-79 disahkan, dengan butir 4 D-77 diganti seperti di bawah.
- Pendaftaran daring tidak dibatasi 18 tahun ke atas. Peserta di bawah 18 tahun memakai
  persetujuan orang tua atau wali yang dipastikan: opsi (b) bagian 12. Form meminta nama, hubungan,
  dan nomor wali. Admisi mengonfirmasi ke wali lewat WhatsApp serta mencatat tanggal dan
  petugasnya. Pendaftaran ditahan sampai wali setuju. Untuk rombongan sekolah, sekolah yang
  mengumpulkan persetujuannya.
- Masa simpan di bagian 7 masih `[ISI: …]`. Angkanya baru boleh ditayangkan setelah penghapusannya
  berjalan, dan syarat itu perlu ditambahkan di C1.
- Tenggat pemasangan teks menurut instruksi revisi v1.3 adalah 16 Januari 2027, menggantikan
  tenggat di bagian sebelumnya.
