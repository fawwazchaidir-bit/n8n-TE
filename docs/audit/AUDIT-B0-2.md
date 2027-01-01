# Audit B0-2: penyaring alert dan status `dead`

| PR | Commit | Acuan | Tanggal |
| --- | --- | --- | --- |
| [PR 24](https://github.com/fawwazchaidir-bit/n8n-TE/pull/24) | `d38b2d809287a8301e16122bb8afdaa762af352c` | Instruksi Fase B-0, paket B0-2 | 1 Jan 2027 |

## Kesimpulan

**Layak dijalankan di staging.** 0 Blocker, 0 Mayor, 1 Minor. Merge menunggu bukti dari server
staging asli, perbaikan m-1, dan jawaban perencana atas pertanyaan no. 1.

## Fokus audit dari instruksi

| Fokus | Hasil |
| --- | --- |
| Tidak ada jalur alert lain yang mengirim isi mentah | Lolos. Workflow hanya punya satu pintu ke Telegram, yaitu `00-error-handler`. Ringkasan harian berisi angka. Alert `[DB]` dari `monitor.sh` kini hanya kode. Alert `[ALERT-GAGAL]` meneruskan isi `alert_log`, yang sudah disaring |
| Klaim `dead` tidak bisa kembali ke antrean secara otomatis | Lolos. Dispatcher dan retry tidak mengambilnya lagi. `integ_app` ditolak saat memanggil `proses_ulang_dead` |
| Migrasi aman dijalankan ulang | Lolos |

## Yang diuji di server tiruan

Versi n8n, runner, Postgres, dan Caddy sama dengan yang dikunci, dengan Telegram tiruan. Mulai dari
`main` (`edafaa7`), lalu mengikuti runbook.

| Uji | Hasil |
| --- | --- |
| Pemasangan staging | Migrasi 0007 jalan, semua pemeriksaan lolos, 2 dari 17 workflow diimpor |
| Event uji yang mengutip nama, email, dan HP fiktif, sampai `dead` | `dead`, 5 percobaan, `dispatched`, tepat satu `[DEAD]` |
| Data fiktif di pesan Telegram dan `alert_log` | 0. Pesan utuhnya ada di `failed_events` |
| n8n dimatikan di tengah pekerjaan, percobaan habis | Satu `[DEAD]`, dan tidak berubah setelah putaran dispatcher berikutnya |
| n8n dimatikan, tetapi pekerjaannya ternyata tersimpan | `done`, tidak diproses ulang |
| 720 kombinasi isi alert dengan data pribadi di tiap bidang | Tidak ada yang lolos lewat pesan, jenis event, ID, atau tingkat. Nama workflow hanya diperiksa bentuknya, tetapi isinya dari n8n sendiri, bukan dari event |
| Pesan galat sampai 400.000 karakter | Diproses paling lama 1 ms |
| Proses ulang dengan perintah runbook 05 | Jalan. Catatan berisi tanda kutip dan titik koma tersimpan apa adanya |
| Regresi B0-1 dan skenario F0-6 | Semua sesuai |
| Jalur sesudah merge sampai produksi | Semua pemeriksaan lolos, tanpa drift, router tetap 503 |
| 144 tes, CI, gitleaks | Lolos |

Supaya tidak menunggu sejam, `claimed_at` dimundurkan. Waktu tunggu asli dibuktikan oleh
developer di PR, dan akan terulang di staging asli.

## Temuan

**m-1 (Minor): kegagalan kirim Telegram muncul sebagai `UNKNOWN`.** Kalau Telegram gagal,
`00-error-handler` berhenti dengan galat tetap "alert gagal dikirim ke Telegram". Kalimat itu tidak
ada di daftar kode, jadi alertnya `00-error-handler / UNKNOWN`. Runbook 06 juga masih menyuruh
mencari alert dengan bunyi lama. Tambahkan kode sendiri, misalnya `ALERT_GAGAL_KIRIM`, lalu
perbarui tabel runbook 05 dan baris itu di runbook 06.

## Pendapat atas pertanyaan developer

1. **Umur pesan mentah di galat workflow: perlu dibatasi.** Sebelum PR ini pesannya disamarkan
   dulu. Sekarang disimpan utuh, dan baris tanpa `event_id` tidak pernah dikosongkan selama belum
   ditandai selesai. Usul: kolom `error` baris seperti itu dikosongkan 90 hari setelah dibuat, apa
   pun statusnya. Barisnya tetap ada. Harus selesai sebelum data asli pertama.
2. **Batas 4.000 karakter: setuju.** Pesan yang disimpan tetap utuh.
3. **Angka lain di tabel `docs/KEPUTUSAN.md`: setuju.**

Lima penyimpangan yang dilaporkan di PR dapat diterima. Batasan "`[DEAD]` paling banyak sekali"
juga dapat diterima, karena event itu tetap terlihat di ringkasan harian.

## Tanggapan atas jawaban perencana (Instruksi B-0 revisi v1.5)

D-81 dan D-82 sesuai pendapat di atas. **D-80 perlu diubah sebelum dikerjakan.** Cakupannya (semua
baris, 90 hari) tepat, tetapi cara menyaringnya tidak mencapai tujuannya. `bentuk_galat` dari
`d38b2d8` diuji di Postgres 16:

| Yang diuji | Hasil |
| --- | --- |
| Nama fiktif dalam kutipan pendek, kutip tunggal, atau tanpa kutip | Tetap terbaca |
| Email, deretan angka, kutipan panjang | Tersaring |
| Disaring dua kali, 50.000 teks acak | 8.879 berubah lagi di putaran kedua. Syarat uji D-80 "penyaringan kedua tidak mengubah apa pun" tidak terpenuhi |
| Baris `resolved` | Sekarang `error` dikosongkan setelah 90 hari. Dengan D-80 justru disimpan dalam bentuk yang masih bisa memuat nama |

Fungsi itu dibuat untuk mengelompokkan galat yang sama, bukan untuk membuang data pribadi.

Usul: setelah 90 hari, isi `error` di semua baris diganti satu kalimat tetap, misalnya
`[pesan dihapus setelah 90 hari]`. Baris, workflow, konsumen, `event_id`, jumlah percobaan, dan
waktunya tetap ada, dan kode galat yang pernah dikirim sebagai alert tetap ada di `alert_log`.
Baris yang sudah berisi kalimat itu tidak diubah lagi.
