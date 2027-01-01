# Audit B0-6: draf pemberitahuan privasi

| PR | Commit | Acuan | Tanggal |
| --- | --- | --- | --- |
| [PR 22](https://github.com/fawwazchaidir-bit/n8n-TE/pull/22) | `5b7bf828983ee37dde66aa96e5763a71720a1f23` | Instruksi Fase B-0, paket B0-6 | 1 Jan 2027 |

## Kesimpulan

**Perlu satu perbaikan sebelum merge.** 0 Blocker, 1 Mayor, 1 Minor. Isi lainnya sesuai
instruksi, dan drafnya jujur soal hal yang belum pasti.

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
| Daftar pihak ketiga | **Kurang, lihat M-1 dan m-1** |
| Rahasia dan data pribadi di draf | Tidak ada |

## Temuan

**M-1 (Mayor): nama peserta LMS dikirim ke pihak ketiga yang tidak disebut.** Halaman kelas LMS
mengambil gambar avatar dari `ui-avatars.com` dengan nama peserta di alamatnya
(`resources/views/layouts/classroom.blade.php`, baris 69). Draf bagian 5 menyebut penyedia
komponen halaman hanya menerima alamat IP dan data peramban, jadi pernyataan itu tidak benar.

Pilihan perbaikan:

- **Disarankan:** LMS membuat avatar inisial sendiri, sehingga nama tidak keluar. Dikerjakan di
  repo LMS. Di draf, tambahkan syarat ini ke Bagian C1.
- Atau tambahkan `ui-avatars.com` ke tabel pihak ketiga, dengan data "nama".

**m-1 (Minor): Meta Pixel di LSP tidak disebut.** Draf menulis Pixel dipakai "di website dan
LMS". LSP juga memuatnya di halaman iklan `/meta/{link}`
(`resources/views/layouts/meta.blade.php`). Tambahkan LSP di bagian 5 dan 10 serta di C3, atau
tandai `[BILA AKTIF]` kalau halaman itu tidak dipakai lagi.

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

## Pendapat atas pertanyaan developer

1. **D-67 disesuaikan sesudah pemeriksa menilai: setuju.**
2. **Log website disamakan ke 90 hari: diputuskan pemilik.** Lebih singkat lebih aman, tetapi
   jejak audit admin ikut lebih pendek.
3. **Masa simpan data pendaftaran dan chat: perlu paket tersendiri**, di repo aplikasinya.
4. **Pemasangan kotak persetujuan: perlu penanggung jawab dan tenggat** di website utama, LSP,
   dan LMS, sebelum data asli mengalir ke server integrasi.
