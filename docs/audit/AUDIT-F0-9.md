# AUDIT F0-9: Versi dan promosi workflow

- PR: [fawwazchaidir-bit/n8n-TE#18](https://github.com/fawwazchaidir-bit/n8n-TE/pull/18)
- Commit yang diaudit: `b2daa40db25a767d6a2915424e8ad8a24590d19d`, diaudit ulang di
  `589a533c928b5f38cb1dd85c8948321c5af18885`
- Tanggal: 27 Des 2026 (WIB)
- Acuan: instruksi Fase 0 revisi v1.10, paket F0-9, termasuk D-26, D-44, D-49, D-50, dan
  D-64 sampai D-67

## Kesimpulan

**Layak merge.** 0 Blocker, 0 Mayor. Keempat Minor dari audit pertama selesai di `589a533`.

Urutan paket ini berbeda dari paket sebelumnya. `import-workflows.sh prod` hanya menerima
commit yang sudah ada di `main`, jadi bukti produksi baru bisa dibuat **sesudah** merge:

1. Sebelum merge: jalankan `589a533` di VPS (`naik`), impor ke staging, lalu uji router.
2. Merge PR.
3. Sesudah merge: pakai commit merge, impor ke produksi, uji alert drift, lalu beri tag
   `f0-v1`. Buktinya ditempel di PR yang sama.

Paket F0-9 baru dianggap selesai sesudah langkah 3. Kesimpulan hanya berlaku untuk commit di
atas.

## Audit ulang `589a533`

Selisih terhadap `b2daa40` hanya penyaring ekspor, dokumen, dan `.gitignore`. Skrip impor,
drift, `deploy.sh`, dan isi workflow tidak berubah, jadi hasil uji server tiruan di bawah tetap
berlaku dan tidak diulang.

| Temuan | Hasil |
| --- | --- |
| m-1 penyaring ekspor | Selesai. Semua contoh yang tadinya lolos kini ditahan, termasuk `X-Api-Key` di isian header. Workflow repo sendiri tidak ikut tertahan |
| m-2 runbook 04, 05, 06 | Selesai |
| m-3 status A-04 sampai A-07 | Selesai |
| m-4 berkas biner | Selesai. Berkas dihapus dan `__pycache__/` diabaikan Git |

125 uji otomatis lolos, `shellcheck` dan gitleaks bersih, enam pemeriksaan CI hijau. Teks
panjang yang sengaja dibuat rumit tetap disaring dalam waktu kurang dari satu detik.

Batas yang tersisa dan dapat diterima: penyaring tidak mengenali NIK yang ditulis berspasi,
kode acak 32 karakter tanpa nama isian, dan nama orang. Berkas ekspor tetap dibaca sebelum
diunggah.

### Bukti staging dari VPS asli

Dijalankan pemilik pada 27 Des 2026 di `589a533`, sebelum merge:

- `naik` dan `periksa`: semua pemeriksaan lolos.
- Impor staging: 7 dari 17 workflow diimpor, `Selesai: staging sama dengan workflows/`.
- Uji router lewat alamat publik: `HASIL: semua skenario sesuai`.

Impor produksi, uji alert drift, baris backup di ringkasan harian, dan tag `f0-v1` belum ada.
Semuanya menyusul sesudah merge.

## Pengujian auditor

VPS tiruan Ubuntu 26.04 dipasang dari `main` (F0-8) dengan workflow F0-6 di staging, lalu
dinaikkan ke commit PR ini. GitHub diganti repo lokal yang `main`-nya berisi hasil merge PR
ini, dan Telegram diganti server tiruan.

Audit dimulai di `e929b1a`, lalu developer menambah `b2daa40` (kunci impor dan pembacaan
status gagal). Selisihnya dibaca seluruhnya. Di `b2daa40` diulang: uji otomatis, `naik`, impor
kedua instance, dua impor serentak, publish yang gagal, drift, skenario router, penyaring
ekspor, dan `periksa`. Baris lain di tabel berasal dari `e929b1a`, dan kodenya tidak berubah
atau hanya tersentuh oleh pembacaan status tadi.

| Uji | Hasil |
| --- | --- |
| Uji otomatis, `shellcheck`, gitleaks | 125 lolos, bersih, bersih. Enam pemeriksaan CI hijau |
| `naik` dari F0-8 ke PR ini | Lolos, 0 GAGAL |
| Impor saat kredensial belum ada | Ditolak, tidak ada yang diubah |
| Impor pertama staging dan produksi | 14 dan 17 workflow diimpor. Produksi kurang dari dua menit, dijalankan serentak dengan staging |
| Router produksi sesudah impor | `503` (mode `off`), sesuai rancangan |
| Skenario uji router di staging | `HASIL: semua skenario sesuai` |
| Impor ulang tanpa perubahan | 0 diimpor, 2 detik |
| Draf diubah di editor produksi | Satu alert `[DRIFT]`, tanpa isi draf. Nomor HP uji di dalamnya tidak ikut terkirim |
| Perubahan yang di-Publish di produksi | Dibedakan: "versi yang berjalan berbeda" |
| Impor ulang sesudah drift | Produksi kembali sama dengan `main` |
| `HUP`, `INT`, dan `TERM` di tengah impor | Impor tetap selesai |
| Impor gagal karena berkas rusak | Versi lama dinyalakan lagi: 17 workflow dan 6 webhook tetap aktif |
| Dua impor serentak | Yang kedua ditolak, yang pertama selesai |
| Jadwal workflow sengaja dirusak | Dilaporkan "gagal dijalankan n8n", tidak pernah `Selesai`. Impor versi benar memulihkannya |
| Commit di cabang PR, perubahan lokal, GitHub mati | Ketiganya ditolak untuk produksi |
| Pemeriksa drift saat GitHub mati | Mengirim alert, tidak diam |
| Ekspor staging | Hanya yang berubah, tanpa data pemilik dan ID kredensial. Isi bernomor HP ditahan |
| `periksa` sesudah impor produksi | 134 OK, 0 GAGAL |
| `naik` ulang saat workflow aktif | Lolos, tanpa drift |
| Kembali ke commit F0-8 | `periksa` lolos dan router produksi tetap `503`. Cron drift perlu dihapus manual (m-2) |
| F0-7 m-1, disk yang benar-benar penuh | Alert blokir dan monitor terkirim, terisi, dan masing-masing sekali |

Salinan D-02 dan D-64 sampai D-67 sama dengan instruksi. Titipan runbook 03 (`-pq=false`,
service account, penggantian kunci) sudah dikerjakan.

## Temuan audit pertama

### m-1. Penyaring ekspor meloloskan token layanan lain dan NIK

Penyaring mengenali rahasia proyek ini, email, nomor HP, chat ID, dan IP. Yang diuji dan
**lolos** ke berkas ekspor: kunci API Google (`AIza...`), token GitHub (`ghp_...`), kunci
`sk-...`, token Meta (`EAA...`), nilai `X-Api-Key` yang diketik langsung, URL heartbeat, NIK
16 digit, dan alamat IPv6.

Gitleaks di CI mengenali sebagian, tetapi baru berjalan sesudah berkasnya terunggah ke repo
public. Di Fase 0 risikonya kecil, karena workflow hanya memakai Postgres dan Telegram.

Saran: tambahkan pola-pola itu, dan tahan juga header otorisasi yang diisi langsung tanpa
kredensial. Tenggatnya sebelum workflow pertama fase B diekspor. Sampai itu selesai, baca isi
berkas ekspor **sebelum** mengunggahnya, bukan sesudah PR dibuka.

### m-2. Runbook lain belum mengikuti cara impor yang baru

- Runbook 06 bagian 4 masih menyuruh impor manual lewat `n8n import:workflow`. Cara itu
  melewati pemeriksaan kredensial, tidak mencatat commit, dan mematikan semua workflow.
- Runbook 05 menulis "Tiga yang pertama mengirim ke grup", padahal kini empat.

- Runbook 04 bagian 9 belum menjelaskan pembatalan F0-9. Sesudah kembali ke commit
  sebelumnya, `/etc/cron.d/integrasi-drift` masih ada tetapi skripnya hilang, jadi pemeriksa
  drift gagal setiap hari tanpa alert.

Saran: arahkan runbook 06 bagian 4 ke `import-workflows.sh`, betulkan kalimat di runbook 05,
dan tulis bahwa cron drift dihapus sebelum kembali ke commit lama.

### m-3. Status A-04 sampai A-07 masih "Asumsi"

Gate Fase 0 mensyaratkan semua asumsi berstatus dikonfirmasi. Keempatnya sudah dijalankan di
server, tetapi `docs/KEPUTUSAN.md` belum diperbarui. Tidak menahan merge, tetapi menahan
penandatanganan gate.

### m-4. Berkas biner hasil kompilasi ikut ter-commit

`infra/scripts/__pycache__/workflow-alat.cpython-313.pyc` masuk di `b2daa40`. Isinya
diperiksa: tidak ada rahasia atau data pribadi, dan skrip tidak memakainya. Tetapi berkas
biner tidak terbaca di diff, sehingga tidak bisa diaudit seperti kode biasa.

Saran: hapus berkasnya dan tambahkan `__pycache__/` ke `.gitignore`.

## Pertanyaan developer: pendapat auditor

Keputusan tetap di perencana.

1. **Angka baru.** Setuju semuanya.
2. **Kunci `age` klasik.** Terima sampai `age` di server mendukung kunci pascakuantum.
3. **Jalur tanpa Shared drive dihapus.** Setuju. D-64 menetapkan service account sebagai
   satu-satunya identitas server, jadi D-62 tidak berlaku lagi.

Penyimpangan yang disebut di PR dapat diterima. Membaca database memang diperlukan untuk
membedakan draf dari versi yang berjalan, dan mengimpor hanya yang berbeda mengurangi waktu
webhook terputus.

## Checklist auditor

| Butir | Hasil |
| --- | --- |
| Isi PR sesuai instruksi | Ya |
| Tidak ada rahasia di diff dan riwayat | Ya |
| Semua versi dikunci | Ya, tidak ada perubahan image |
| Skrip idempoten dan gagal dengan jelas | Ya |
| Bukti membuktikan klaim | Ya untuk server tiruan dan staging asli. Bukti produksi asli belum ada |
| Cara mematikan dan membatalkan ada di runbook | Ya |
| Alert tanpa data pribadi | Ya |

## Tidak diverifikasi

- Pengiriman Telegram dari n8n produksi. Yang diuji adalah alert dari server.
- Jadwal cron pukul 06.30. Yang diuji adalah perintah yang dipanggilnya.
- Mengunggah berkas ekspor lewat situs GitHub, dan perintah Windows di runbook 04.
- Langkah Google Cloud di runbook 03.
