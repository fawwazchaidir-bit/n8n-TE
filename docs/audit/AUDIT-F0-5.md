# AUDIT F0-5: Integration DB

- PR: [fawwazchaidir-bit/n8n-TE#10](https://github.com/fawwazchaidir-bit/n8n-TE/pull/10)
- Commit yang diaudit: `ca9e80a64aff886965da3d2480e9542e1526f654`
- Tanggal: 26 Des 2026
- Acuan: instruksi Fase 0, paket F0-5, termasuk D-11, D-12, dan revisi v1.4 (D-24, D-26,
  D-31, D-38)

## Kesimpulan

**Layak merge dengan catatan minor.** 0 Blocker, 0 Mayor, 3 Minor.

1. Commit `ca9e80a` **layak dijalankan di VPS** lewat runbook 02, bagian "Integration DB".
2. Merge dilakukan **setelah** keluaran `periksa` dari server asli ada di PR, dengan
   `HASIL: semua pemeriksaan lolos`.

Kesimpulan hanya berlaku untuk commit di atas.

## Kesesuaian dengan instruksi

| Butir | Hasil |
| --- | --- |
| Struktur 12 tabel | Sama dengan DDL instruksi, ditambah dua kolom klaim D-12 di `processed_events` |
| Hak `integ_app` | Sesuai, kecuali `schema_migrations` yang dibuat hanya-baca (lebih ketat, diajukan) |
| Nilai awal `config` | Jadwal retry, batas percobaan, dan retensi sesuai. Hanya `00-router-test` di staging yang `live` |
| D-31 dijalankan role admin dan dicek `periksa` | Ya |
| D-24 dan D-26 dalam commit terpisah | Ya |
| D-33 sampai D-41 di `docs/KEPUTUSAN.md` | Cocok dengan instruksi |

## Pengujian auditor

VPS tiruan Ubuntu 26.04 dipasang dari `main` (`a766bea`) lengkap dengan akun dan workflow,
lalu dinaikkan dengan `naik` seperti runbook. Yang diubah di salinan uji hanya CA lokal dan
batas CPU. Uji merusak migrasi dijalankan di database terpisah.

| Uji | Hasil |
| --- | --- |
| `naik` dari database F0-4 yang masih kosong | 109 OK, 0 GAGAL, selesai dalam 85 detik |
| Data lama | Container Postgres sama dan tidak dimulai ulang, workflow lama tetap menjawab |
| Migrasi dijalankan lagi | `sudah ada`, tidak ada perubahan |
| Dua penjalan bersamaan di database kosong | Satu berhasil, satu gagal dengan pesan jelas |
| 23 perintah sebagai `integ_app` | Hapus, ubah skema, ganti peran, trigger, dan tulis catatan migrasi ditolak. Tambah data dan hapus di `shadow_log` berhasil |
| Kunci induk (D-24) | Tidak ada di proses runner. Code node tetap membacanya, sidiknya cocok dengan `master.env` |
| Fitur dimatikan (D-26) | Pengaturan n8n melaporkan semuanya mati. Pemasangan community package ditolak |
| Batas waktu dilepas, hak `DELETE` ditambah, catatan migrasi dihapus | Ketiganya membuat `periksa` GAGAL |
| `naik` sesudah sabotase | Batas dan catatan migrasi pulih. Hak tambahan tetap dilaporkan. Nilai `config` yang sudah diubah tidak ditimpa |
| Migrasi galat di staging | `naik` berhenti, tidak ada yang tersimpan, produksi tidak disentuh, staging tetap hidup |
| Pembatalan ke `91e2f4c` (versi di server), lalu maju lagi | 93 OK, lalu 109 OK. Isi tabel tetap ada |
| Keluaran `periksa` | Tidak memuat rahasia atau IP publik |

gitleaks bersih, enam pemeriksaan CI lolos, nama job CI tidak berubah.

## Minor

### m-1. Penjaga berkas migrasi masih punya celah

Tidak berlaku untuk dua migrasi di PR ini. Pada berkas uji auditor:

- `\q` di akhir berkas: perubahan tersimpan, tidak tercatat, dan `migrate.sh` tetap keluar
  dengan status 0. `periksa` menangkapnya, tetapi `naik` berikutnya akan gagal.
- `COMMIT` sesudah komentar bersarang, string `E'..\'..'`, atau nama kolom yang memuat tanda
  petik lolos dari penjaga. Skrip gagal, tetapi sebagian perubahan sudah tersimpan.
- Fungsi SQL dengan `begin atomic` yang sah ikut ditolak.

Saran: tolak baris yang diawali garis miring terbalik, dan sesudah tiap berkas pastikan
versinya benar-benar tercatat. Cukup dikerjakan sebelum migrasi ketiga ditulis.

### m-2. Data pribadi di `failed_events` belum punya batas umur

`failed_events.payload` bisa memuat nama, HP, dan email. Payload `event_inbox` dikosongkan
sesudah 90 hari, tetapi untuk `failed_events` tidak ada aturan, termasuk yang sudah
`resolved`. Ini celah di instruksi, bukan kesalahan developer.

Saran untuk perencana: kosongkan `payload` pada baris `resolved` sesudah 90 hari. `integ_app`
sudah punya hak `UPDATE`, jadi cukup dikerjakan housekeeping F0-6.

### m-3. Mode `off` untuk workflow sistem perlu diputuskan sebelum F0-6

Kalau F0-6 membaca mode untuk semua workflow, error handler, dispatcher, dan housekeeping
akan mati sejak awal, dan event yang gagal tidak tercatat. Lihat jawaban pertanyaan 3.

## Pertanyaan developer: pendapat auditor

Keputusan tetap di perencana.

1. **`schema_migrations` hanya-baca.** Setuju. Lebih aman dan tidak mengurangi fungsi.
2. **Penghapusan metadata `event_inbox`.** Jangan beri `DELETE` ke `integ_app`. Lebih aman
   fungsi milik `integ_owner` yang hanya menghapus baris berumur lebih dari 12 bulan, lewat
   migrasi baru. Tidak mendesak, karena belum ada baris setua itu.
3. **Mode workflow sistem.** Sebaiknya mode hanya untuk router dan konsumen. Workflow sistem
   dihidupkan atau dimatikan lewat status aktif di n8n. Barisnya dihapus lewat migrasi baru.
4. **Batas waktu yang bisa dilepas `integ_app`.** Terima. Tujuannya menahan query yang macet,
   dan `periksa` menangkap perubahan yang menetap.
5. **`/api/v1` dan `mcp-registry`.** Terima `/api/v1`, karena hanya terjangkau lewat SSH
   tunnel dengan sesi login. Matikan `mcp-registry` di F0-6, karena tidak dipakai, sesudah
   diuji tidak mengganggu editor.

## Checklist auditor

| Butir | Hasil |
| --- | --- |
| Isi PR sesuai instruksi | Ya, satu penyimpangan yang lebih ketat dan diajukan |
| Tidak ada rahasia di diff, riwayat, dan bukti | Ya |
| Semua versi dikunci | Ya, tidak berubah |
| Skrip idempoten dan gagal dengan jelas | Ya, dengan celah m-1 |
| Bukti membuktikan klaim | Ya untuk sandbox. Bukti server asli belum ada |
| Cara mematikan dan membatalkan ada di runbook | Ya, pembatalan diuji |
| Alert dan log tanpa data pribadi | Ya |

## Tidak diverifikasi

- VPS asli.
- Pemutusan query pada nilai asli 60 detik dan 1 GB. Yang diperiksa hanya nilainya terpasang.
- Pemasangan dari volume kosong lewat `deploy.sh`. Skrip init dan migrasinya diuji di
  database kosong yang terpisah.
- Panggilan n8n ke `api.n8n.io`.
