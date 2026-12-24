# AUDIT F0-2: Provision dan pengerasan server

- PR: [fawwazchaidir-bit/n8n-TE#4](https://github.com/fawwazchaidir-bit/n8n-TE/pull/4)
- Commit yang diaudit: `72d8d3ce55b80009bd354a184bbc8c53aed17dae`
- Tanggal: 24 Des 2026
- Acuan: instruksi Fase 0, paket F0-2, termasuk revisi v1.1 (D-04) dan v1.2

## Kesimpulan

**Layak merge dengan catatan minor.** Tidak ada Blocker atau Mayor.

Urutannya mengikuti siklus paket di instruksi:

1. Commit `72d8d3c` **layak dijalankan di VPS** lewat runbook 01.
2. Merge dilakukan **setelah** keluaran `verify-host.sh` dari server asli ada di PR dengan
   `HASIL: semua pemeriksaan lolos`. Bukti ini diwajibkan instruksi dan belum ada.

Kesimpulan hanya berlaku untuk commit di atas. Commit baru di PR ini perlu diperiksa lagi.

## Fokus audit

| Fokus | Hasil |
| --- | --- |
| Risiko terkunci dari server | Terkendali. SSH baru dikunci setelah login `ops` memakai kunci terbukti di log, dan konfigurasi yang bentrok dikembalikan otomatis |
| Aturan firewall port 22 | Sesuai D-04: terbuka untuk semua IP, hanya menerima kunci, `MaxAuthTries 3`, dilindungi fail2ban |
| Skrip idempoten | Terbukti. Isi berkas, izin, paket, aturan ufw, dan waktu mulai Docker serta SSH tidak berubah saat diulang |

## Pengujian auditor

VPS tiruan dibuat sendiri: container Ubuntu 26.04 dengan systemd, OpenSSH, dan sudo bawaan, serta
klien dan penyerang di container terpisah. Paket diunduh dari repositori Ubuntu dan Docker
yang asli; ini belum bisa diuji developer.

| Uji | Hasil |
| --- | --- |
| Tahap 1 dari root + password | Selesai, SSH belum dikunci |
| Sidik jari kunci dan pemasangan Docker untuk 26.04 dari repositori resmi | Berhasil |
| `ops` masuk dengan password lalu menjalankan skrip | Tidak mengunci (benar) |
| Berkas SSH lain mendahului dan mengizinkan password | Dibatalkan dan dikembalikan, akses tetap ada |
| `ops` masuk dengan kunci lalu menjalankan skrip | SSH terkunci |
| Sesudah terkunci: root + password, `ops` + password | Ditolak |
| Sesudah terkunci: `ops` + kunci, SSH tunnel ke `127.0.0.1:5678` | Berhasil |
| Reboot | SSH tetap terkunci; Docker, fail2ban, dan ufw aktif |
| Kunci salah ke root berulang kali | Diblokir fail2ban, admin sah tetap bisa masuk |
| Ganti kunci admin sesuai runbook | Kunci baru masuk, kunci lama ditolak |
| Pembatalan SSH sesuai runbook, lalu dikunci ulang | Keduanya berhasil |
| `verify-host.sh` terhadap kerusakan yang disengaja | Menangkap port firewall tambahan, blok `Match`, timer pembaruan mati, dan port 8080 terbuka |
| Penyamaran IP di `verify-host.sh` | IPv4 dan IPv6 dalam berbagai bentuk tersamar |

`verify-host.sh` di VPS tiruan menyisakan dua `GAGAL`: jam belum tersinkron dan tugas apt
dimatikan. Yang kedua berasal dari berkas bawaan image Docker Ubuntu
(`docker-disable-periodic-update`). Bila salah satunya muncul di VPS asli, jangan di-merge.

## Minor (tidak menghalangi)

- **m-1. Tunnel SSH tidak diperiksa.** Dengan `AllowTcpForwarding no`, tunnel mati tetapi
  `verify-host.sh` tidak melaporkannya. D-04 bergantung pada tunnel. Tambahkan cek
  `allowtcpforwarding yes` paling lambat di F0-3.
- **m-2. `apt-get update` tidak menunggu lock.** `DPkg::Lock::Timeout`
  (`infra/scripts/harden.sh:42`) tidak berlaku untuk lock daftar paket: diuji, langsung gagal
  dalam 1 detik. Di VPS yang baru menyala, pembaruan otomatis bisa sedang berjalan. Aman
  diulang, tetapi runbook perlu menulis gejala `Could not get lock /var/lib/apt/lists/lock`.
- **m-3. Docker tidak ikut pembaruan keamanan otomatis.** Asal paket yang diizinkan hanya
  Ubuntu, dan skrip memakai `--no-upgrade`. Runbook belum punya prosedur memutakhirkan
  Docker. Tambahkan di F0-3, sesuai jawaban perencana untuk pertanyaan 2.
- **m-4. Ganti kunci tanpa peringatan sesi.** Langkah 5 dan 6 (`docs/runbook/01-provision-server.md:224`)
  belum menyuruh admin membiarkan sesi lama terbuka sampai kunci baru teruji ulang.
- **m-5. Berkas sementara tertinggal.** Saat penguncian dibatalkan, salinan cadangan di
  `/tmp` tidak dihapus (`infra/scripts/harden.sh:366`). Isinya tidak rahasia.

Catatan F0-1 yang ditutup di PR ini: m-8 (`.gitignore`) dan m-10 (status A-03 dan A-08).

## Pertanyaan developer: pendapat auditor

Keputusan tetap di perencana. Tidak ada yang menghalangi F0-2.

| No | Pendapat | Dibutuhkan sebelum |
| --- | --- | --- |
| 1 | Pakai `sudo`, jangan masukkan `ops` ke grup `docker`: keanggotaannya setara root tanpa password. D-16 perlu disesuaikan, karena `sudo` lewat pipa butuh cara mengisi password | F0-8 |
| 2 | Catat versi yang terpasang di `docs/KEPUTUSAN.md`, mutakhirkan terjadwal lewat runbook | F0-3 |
| 3 | Setuju. Port Docker melewati ufw, jadi bawaan `127.0.0.1` mengurangi risiko salah konfigurasi | F0-3 |
| 4 | Cukup, karena password sudah tidak diterima | — |
| 5 | Manual dulu, dengan pengingat. Tinjau setelah pemantau F0-7 aktif | F0-7 |
| 6 | Setuju, instruksi perlu diselaraskan | — |

## Checklist auditor

| Butir | Hasil |
| --- | --- |
| Isi PR sesuai instruksi, tidak lebih dan tidak kurang | Lulus |
| Tidak ada rahasia di diff, riwayat, log CI, bukti | Lulus |
| Semua versi dikunci | Tidak ada image baru; versi Docker menunggu pertanyaan 2 |
| Skrip idempoten dan gagal dengan jelas | Lulus |
| Bukti membuktikan klaim | Lulus untuk VPS tiruan; bukti server asli menyusul |
| Cara membatalkan tertulis di runbook | Lulus. Bagian SSH diuji, bagian lain dibaca saja |
| Alert dan log tanpa data pribadi | Lulus |

CI pada commit yang diaudit: keenam pemeriksaan `success`.

## Tidak diverifikasi

- VPS Hostinger asli, terutama **konsol darurat di hPanel**. Karena itu langkah 6 runbook
  tidak boleh dilewati: jangan tutup sesi A sebelum konsol terbukti bisa dipakai.
- Swap dan sinkron waktu. `swapon` ditirukan dan NTP tidak bisa tersinkron di container.
- Klien Windows dan firewall untuk koneksi IPv6 dari luar.
