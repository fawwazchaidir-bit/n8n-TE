# AUDIT F0-7: Alert dan monitoring

- PR: [fawwazchaidir-bit/n8n-TE#14](https://github.com/fawwazchaidir-bit/n8n-TE/pull/14)
- Commit yang diaudit: `5a54e11dab6d9f789e9f6f03edf3f409c9d07ccd`
- Tanggal: 27 Des 2026 (WIB)
- Acuan: instruksi Fase 0 revisi v1.7, paket F0-7, termasuk D-18, D-28, D-29, D-37, D-48,
  dan D-53

## Kesimpulan

**Layak merge dengan catatan minor.** 0 Blocker, 0 Mayor, 2 Minor.

1. Commit `5a54e11` **layak dijalankan di VPS** lewat runbook 05 bagian 1.
2. Merge dilakukan **setelah** bukti di runbook 05 bagian 6 ada di PR.

Kesimpulan hanya berlaku untuk commit di atas.

Pembaruan 27 Des 2026: bukti dari VPS asli sudah ditempel di PR, lalu PR di-merge
(`16479c1`). Pesan `PULIH` dari VPS asli belum dilampirkan.

## Pengujian auditor

VPS tiruan Ubuntu 26.04 dipasang dari `main` (`0d8e7a8`, F0-6), lalu runbook 05 dijalankan
berurutan. `api.telegram.org` diarahkan ke server HTTPS tiruan, dan sertifikat Caddy memakai
CA lokal yang dipercaya mesin uji.

| Uji | Hasil |
| --- | --- |
| `harden.sh` diulang | Berhasil. Kelima paket Docker terkunci di versi yang dicatat (D-29) |
| `naik` sebelum token disimpan | Tepat satu GAGAL, dengan petunjuk langkah 1.3 |
| `periksa` sesudah token disimpan | 131 OK, 0 GAGAL |
| Pembuatan ulang jaringan edge | Staging lalu produksi. Produksi tidak menjawab sekitar 10 detik di mesin uji |
| Keadaan sehat | Tidak ada alert gangguan |
| `--disk 1`, `--ram 1`, `--hari-sertifikat 400` | Alert berlabel `[UJI]`. Catatan asli tidak berubah |
| `--cetak` | Tidak mengirim |
| n8n staging dihentikan, putaran diulang, lalu dinyalakan | Satu alert, tidak dobel, lalu `PULIH` |
| Runner di-`kill` dua kali | Alert restart berulang |
| Hak baca `integ_app` dicabut lalu dikembalikan | `[DB]`, lalu `PULIH` |
| Baris `delivery_failed_at` | Isi alert dikirim ulang sekali sebagai teks biasa |
| Tiga unggahan diputus ke router | Satu alert `[ROUTER]` dengan jumlah 3, tidak dobel |
| 24 jawaban 401 dari satu alamat | Alamat diblokir, alert masuk dengan alamat tersamar |
| 21 blokir beruntun | Digabung dalam satu pesan. Blokir web di urutan teratas |
| Token bot | Tidak terlihat di daftar proses dan tidak ada di journal. Berkas mode 600 |
| Kembali ke F0-6 sesuai runbook bagian 7 | fail2ban tetap jalan dengan kedua jail |

62 uji otomatis lolos, gitleaks bersih, dan enam pemeriksaan CI hijau. D-51 sampai D-53 dan
D-32 disalin sesuai instruksi v1.7.

Kegagalan `verify-host.sh` di mesin uji berasal dari cara auditor menjalankannya: penguncian
SSH hanya berjalan dari sesi `ops`, dan mesin uji tidak punya NTP. Semua butir D-29 lolos.

## Minor

### m-1. Saat disk benar-benar penuh, alert tidak lagi tertib

Alert `[DISK]` muncul sejak 80%, jadi biasanya sudah ada peringatan. Kalau disk tetap sampai
penuh, `monitor.sh` tidak bisa menyimpan catatan. Akibatnya alert yang sama terkirim tiap 5
menit, bukan tiap 6 jam, dan tiap putaran meninggalkan 18 berkas sementara kosong.

Kalau `/tmp` juga penuh, isi pesan menjadi kosong dan Telegram asli akan menolaknya. Di
Ubuntu 26.04 `/tmp` bawaannya ada di memori, jadi kasus kedua hanya terjadi kalau pengaturan
itu diubah penyedia VPS.

Saran: hapus berkas sementara kalau penulisan gagal, dan kirim isi pesan ke `curl` tanpa
berkas di disk. Boleh dikerjakan di F0-9.

### m-2. Alamat IP penuh masuk journal

Pesan Telegram sudah menyamarkan IP, tetapi `systemd-run` mencatat perintahnya di journal
lengkap dengan alamat yang diblokir. Batas umur 90 hari di D-34 belum mencakup journal.

Saran: masukkan journal ke pekerjaan D-34 sebelum go-live fase B.

## Pertanyaan developer: pendapat auditor

Keputusan tetap di perencana.

1. **Angka baru.** Setuju semuanya.
2. **IP tersamar di alert.** Cukup. Alamat lengkap tersedia di server.
3. **Alert blokir SSH.** Jalankan dulu sesuai D-37. Kalau dalam seminggu ternyata ramai,
   pertahankan alert langsung untuk web dan rangkum SSH harian. Alert yang terlalu sering
   akan diabaikan, termasuk yang penting.
4. **Batas amplop 256 KB.** Kerjakan bersama penolakan angka di atas 2^53, sebelum pengirim
   pertama di fase B.

## Checklist auditor

| Butir | Hasil |
| --- | --- |
| Isi PR sesuai instruksi | Ya |
| Tidak ada rahasia di diff, riwayat, dan bukti | Ya |
| Semua versi dikunci | Ya, Docker sekarang ikut dikunci |
| Skrip idempoten dan gagal dengan jelas | Ya |
| Bukti membuktikan klaim | Ya, termasuk bukti dari server asli |
| Cara mematikan dan membatalkan ada di runbook | Ya, diuji |
| Alert tanpa data pribadi | Ya. Untuk journal lihat m-2 |

## Tidak diverifikasi

- Pemantau uptime eksternal. Statusnya hanya dari konfirmasi pemilik.
- Alert sertifikat dengan sertifikat Let's Encrypt asli.
- Pengingat 6 jam dan RAM tinggi selama 10 menit. Keduanya hanya diperiksa lewat uji otomatis
  developer.
