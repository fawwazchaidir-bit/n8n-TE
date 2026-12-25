# AUDIT F0-4: Kontrol akses

- PR: [fawwazchaidir-bit/n8n-TE#8](https://github.com/fawwazchaidir-bit/n8n-TE/pull/8)
- Commit yang diaudit: `91e2f4c0a7e14172b04175b303dc1c744c3d7dec`
- Tanggal: 25 Des 2026
- Acuan: instruksi Fase 0, paket F0-4, termasuk revisi v1.1 (D-04, D-06, D-14, D-19) dan
  v1.3 (D-23, D-28)

## Kesimpulan

**Layak merge dengan catatan minor.** 0 Blocker, 0 Mayor, 4 Minor.

Urutannya mengikuti siklus paket di instruksi:

1. Commit `91e2f4c` **layak dijalankan di VPS** lewat runbook 02, bagian "Kontrol akses".
2. Merge dilakukan **setelah** bukti dari server asli ada di PR: keluaran `periksa` dengan
   `HASIL: semua pemeriksaan lolos`, serta konfirmasi pemilik bahwa `remote_ip` di log sama
   dengan IP publiknya. IP-nya sendiri tidak ditempel.

Deskripsi PR menulis langkah pemilik "sesudah audit dan merge". Urutan di atas yang dipakai.
Kesimpulan hanya berlaku untuk commit di atas.

### Bukti server asli

Pemilik menjalankan `naik edge` di VPS pada 26 Des 2026 dengan commit `91e2f4c`.
Keluarannya diperiksa auditor: semua pemeriksaan lolos, dan n8n tidak ikut dimulai ulang.
Kunjungan uji dari browser tercatat dengan IP publik, bukan alamat internal Docker.
Keluaran itu (93 OK, 0 GAGAL) sudah ditempel di PR F0-4 tanpa baris log, lalu PR di-merge
(`7a9415e`).

## Fokus audit

| Fokus | Hasil |
| --- | --- |
| Celah pencocokan path (huruf besar-kecil, slash ter-encode, `/webhook/../rest`) | Lolos. 40 bentuk alamat dicoba, tidak ada yang mencapai editor atau `/rest/*` |
| Koneksi push editor tertutup dari luar | Lolos. Upgrade WebSocket ke `/rest/push` dijawab 403 |

## Pengujian auditor

VPS tiruan Ubuntu 26.04 dengan systemd, dikeraskan dengan `harden.sh`, dipasang stack dari
`main` (`c3b3c49`), lalu dinaikkan ke `91e2f4c` dengan `naik edge` seperti runbook. Serangan
dikirim dari dua mesin klien terpisah. Yang diubah di salinan uji hanya CA lokal sebagai
pengganti Let's Encrypt dan batas CPU yang tidak didukung mesin uji.

| Uji | Hasil |
| --- | --- |
| `periksa` sesudah naik, dan lagi sesudah reboot | 93 OK, semua lolos |
| Badan tepat 1.000.000 byte, dengan dan tanpa `Content-Length` | Diterima, workflow jalan |
| Badan 1.000.001 dan 3.000.000 byte | Ditolak |
| Badan terkompresi, termasuk `Content-Encoding` ganda dan huruf besar | 415 |
| Chunked untuk jenis lain, jenis konten ganda, atau tanpa jenis konten | 411 |
| `Content-Length` bersama `Transfer-Encoding`, dan permintaan yang diselundupkan | Permintaan kedua tidak dijawab |
| Host asing, IP sebagai host, SNI asing | Diputus |
| `X-Forwarded-For`, `X-Real-IP`, dan `Forwarded` palsu | n8n menerima IP klien asli |
| 19 kali 401 dibagi ke dua host, lalu satu lagi | Belum diblokir, lalu port 80 dan 443 diblokir. SSH dan klien lain tetap bisa |
| 50 upaya memalsukan baris 401 lewat User-Agent dan alamat | Tidak ada yang terblokir |
| Header tanda tangan, query, dan badan di log akses dan `docker logs` | Tidak ditemukan |
| Rotasi log dipicu dengan log lebih dari 10 MB | Cadangan mode 600, blokir tetap bekerja sesudahnya |
| `ufw reload`, restart Docker, reboot | Blokir bertahan |
| Filter jail sengaja dirusak | `naik edge` gagal, berkas lama kembali, kedua jail aktif, blokir dipasang lagi |
| Pembatalan ke `c3b3c49` sesuai runbook | `periksa` lama lolos, jail dan tabel nftables bersih |
| Sertifikat baru diambil dari server ACME uji, lewat HTTP-01 dan TLS-ALPN-01 terpisah | Keduanya berhasil, jadi aturan baru tidak menghalangi perpanjangan |

Isi D-23 sampai D-32 di `docs/KEPUTUSAN.md` cocok dengan instruksi. gitleaks dan shellcheck
bersih. Versi image, `docker-compose.yml`, dan nama job CI tidak berubah.

## Koreksi atas audit F0-3

`GET /webhook/` tanpa nama ternyata menyajikan kerangka halaman editor sejak F0-3. Audit
F0-3 tidak menguji bentuk itu. Developer menemukannya dan sudah menutupnya di PR ini
(sekarang 403).

## Minor

### m-1. Dua batasan Caddy perlu ditutup sebelum go-live

Developer melaporkannya dengan terbuka: unggahan yang terputus bisa tetap menjalankan
workflow untuk jenis tertentu, dan ribuan koneksi yang ditahan bisa membuat Caddy kehabisan
memori lalu dimulai ulang. Dapat diterima selama belum ada integrasi nyata.

Saran: jadikan verifikasi tanda tangan atas badan mentah sebagai syarat uji F0-6, dan
masukkan batas koneksi ke pekerjaan rate limit sebelum go-live fase B (D-14).

### m-2. Empat keputusan v1.3 belum punya paket

D-24, D-26, D-29, dan D-31 disetujui tetapi belum dikerjakan. Developer benar tidak
menambah scope tanpa penetapan. Saran penempatan ada di jawaban pertanyaan 6.

### m-3. Sebagian klien tidak melihat jawaban 413

Untuk badan kelebihan dengan `Content-Length`, Caddy menutup koneksi selagi klien masih
mengirim. Klien uji auditor menerima koneksi terputus, sedangkan curl menerima 413. Badannya
tetap ditolak.

Saran: catat di dokumentasi pengirim di F0-6, supaya koneksi terputus pada kiriman besar
tidak dicoba ulang terus.

### m-4. Komentar salah tempat di `deploy.sh`

Komentar "Berkas diuji dulu di salinan /etc/fail2ban" berada di atas `jail_belum_dimuat`,
padahal menjelaskan `pasang_jail`. Pindahkan saat berkas itu disentuh lagi.

## Pertanyaan developer: pendapat auditor

Keputusan tetap di perencana.

1. **1 MB = 1.000.000 byte.** Setuju.
2. **Rotasi log.** Setuju untuk Fase 0. Log memuat IP, jadi batas umur yang tegas sebaiknya
   ditetapkan sebelum go-live.
3. **Header keamanan.** Setuju. Perlu disadari HSTS satu tahun membuat browser menolak kedua
   host tanpa HTTPS selama masa itu.
4. **Aturan 411, 415, dan HTTP/1.1 saja.** Setuju. Pengirim yang direncanakan memakai JSON.
5. **Pengecualian server sendiri dari blokir.** Jangan dikecualikan dulu. Blokir satu jam
   justru membuat rahasia yang salah cepat ketahuan, dan bisa dibuka manual.
6. **Paket untuk keputusan yang tersisa.** Saran: D-31 di F0-5 lewat migrasi atau langkah
   terpisah, sebab skrip init tidak jalan lagi di database yang sudah ada. D-24 dan D-26
   sebelum F0-6. D-29 bersama F0-7.
7. **Unggahan terputus.** Setuju opsi (a), dengan uji badan separuh di F0-6.
8. **Batas koneksi.** Setuju ditunda bersama rate limit.
9. **Angka teknis lain.** Wajar, dan berjalan di semua uji.

## Checklist auditor

| Butir | Hasil |
| --- | --- |
| Isi PR sesuai instruksi | Ya. Tiga aturan tambahan dijelaskan alasannya dan diajukan ke perencana |
| Tidak ada rahasia di diff, riwayat, dan bukti | Ya |
| Semua versi dikunci | Ya, tidak berubah |
| Skrip idempoten dan gagal dengan jelas | Ya |
| Bukti membuktikan klaim | Ya, di sandbox dan di server asli |
| Cara mematikan dan membatalkan ada di runbook | Ya, pembatalan diuji |
| Alert dan log tanpa data pribadi | Log memuat IP dan User-Agent, tanpa header lain, query, atau badan |
| Fokus audit khusus paket | Diperiksa semua |

## Tidak diverifikasi

- Blokir oleh 401 sungguhan di VPS asli. Baru bisa diuji sesudah router F0-6 ada.
- Angka lama penghapusan data eksekusi (sekitar 15 menit), klaim unggahan terputus, dan
  klaim kehabisan memori. Dibaca, tidak diulang.
- Editor lewat SSH tunnel di versi ini. Konfigurasi n8n dan tunnel tidak berubah sejak F0-3.
