# Runbook 03: Backup dan pemulihan

Paket F0-8. Semua langkah dikerjakan pemilik. Jangan menempel kunci, token, URL heartbeat,
atau password ke chat, PR, atau issue.

## Gambaran

| Hal | Isinya |
| --- | --- |
| Kapan | Tiap hari 02.00 WIB, kedua instance |
| Isi | Dump database `n8n` dan `integration`, arsip volume data n8n, dan manifest |
| Enkripsi | `age`. Server hanya punya kunci **publik**, jadi tidak bisa membuka backup-nya sendiri |
| Tujuan | Google Drive, folder `integrasi/<env>/YYYY/MM/` |
| Retensi | 7 hari di server; di Drive 30 harian dan 12 bulanan |
| Gagal | Alert Telegram `[BACKUP]` |
| Sukses | Disebut di ringkasan harian 07.00, dan memanggil heartbeat (D-18) |

Dump `n8n` dan `integration` diambil berurutan, bukan pada detik yang sama.

## 1. Kunci backup (sekali, di komputer kamu)

Pasang `age` di Windows (Command Prompt):

```bat
winget install --id FiloSottile.age -e
```

Tutup Command Prompt, buka lagi, lalu buat pasangan kunci:

```bat
age-keygen -o kunci-backup.txt
```

Layar menampilkan `Public key: age1...`. Itu yang nanti ditempel di server.

`kunci-backup.txt` adalah kunci **privat**:

- Simpan isinya di password manager kantor, dan satu salinan offline (brankas).
- Jangan disalin ke server, repo, Drive backup, email, atau chat.
- Kalau hilang, semua backup tidak bisa dibuka.

## 2. Google Drive (sekali)

1. Buat **Shared drive** "Backup Integrasi", di dalamnya folder `integrasi`.
2. Buat **satu akun Google khusus** untuk server (misalnya `backup-server@domain-kantor`).
   Beri akun itu peran **Contributor** di Shared drive tersebut, dan jangan beri akses ke
   berkas lain. Contributor bisa menambah, tidak bisa menghapus (D-17).
3. Akun lain yang mengelola retensi (akun kamu) berperan **Content manager**.
4. Di [console.cloud.google.com](https://console.cloud.google.com): buat project, aktifkan
   **Google Drive API**, isi layar persetujuan OAuth bertipe **Internal**, lalu buat
   **OAuth client ID** jenis **Desktop app**. Catat Client ID dan Client secret di password
   manager.

Kalau paket Workspace tidak punya Shared drive: pakai folder biasa milik akun kamu yang
dibagikan ke akun server sebagai Editor. Akun server lalu bisa menghapus berkas, jadi
aktifkan juga backup mingguan Hostinger sebagai lapis terpisah (D-17).

## 3. Server: rclone dan jadwal

Sesudah kode F0-8 ada di `/opt/n8n-TE` (ambil seperti
[runbook 05](05-insiden.md) langkah 1.1), pasang alat dan jalankan migrasi:

```bash
sudo apt-get update && sudo apt-get install -y age rclone
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik
```

Buat remote `rclone` bernama `backup`:

```bash
sudo rclone --config /etc/integrasi/rclone.conf config
```

Jawab: `n` (remote baru), nama `backup`, jenis `drive`, tempel Client ID dan Client secret,
scope `1` (akses penuh Drive; yang membatasi adalah peran Contributor), lewati opsi lain,
**Use auto config? `n`**.

rclone menampilkan perintah `rclone authorize "drive" "..."`. Jalankan perintah itu di
komputer kamu (pasang dulu: `winget install --id Rclone.Rclone -e`). Browser terbuka:
masuk sebagai **akun khusus server**, bukan akun kamu. Salin hasilnya, tempel di server.
Lalu jawab `y` untuk **Shared Drive** dan pilih "Backup Integrasi". Tutup dengan `q`.

Di pemantau uptime eksternal (runbook 05 langkah 1.6), buat **heartbeat** dengan batas
**26 jam**, alert ke email dan Telegram. Salin URL-nya, lalu:

```bash
sudo bash /opt/n8n-TE/infra/scripts/backup.sh pasang
```

Isian: kunci publik `age1...`, tujuan (tekan Enter untuk `backup:integrasi`), URL heartbeat.
Harus berakhir `Jadwal backup terpasang`. Jalankan backup pertama sekarang:

```bash
sudo bash /opt/n8n-TE/infra/scripts/backup.sh
```

Harus berakhir `Semua backup selesai dan heartbeat terkirim`. Periksa di Drive: folder
`integrasi/production/<tahun>/<bulan>/` dan `integrasi/staging/...`, masing-masing empat
berkas.

Uji sekali bahwa akun server memang tidak bisa menghapus (harus gagal):

```bash
sudo rclone --config /etc/integrasi/rclone.conf deletefile "backup:integrasi/staging/$(date +%Y/%m)/$(sudo ls /var/backups/integrasi/staging | grep manifest | tail -n 1)"
```

## 4. Retensi di Drive (sekali, akun Content manager)

1. Buka [script.google.com](https://script.google.com) dengan akun kamu, **New project**.
2. Tempel seluruh isi `infra/apps-script/retensi-backup.gs`.
3. Ganti `ISI_ID_FOLDER_INTEGRASI` dengan ID folder `integrasi` (bagian akhir alamatnya di
   browser).
4. Menu **Services** (tanda +), tambahkan **Drive API** (v3).
5. Jalankan `jalankanRetensi` (izinkan aksesnya). `UJI_COBA` masih `true`, jadi hanya
   mencatat. Log harus menyebut jumlah berkas yang diperiksa sesuai isi Drive.
6. Ubah `UJI_COBA` menjadi `false`, simpan, lalu jalankan `pasangPemicu` sekali. Retensi
   berjalan tiap hari sekitar 04.00 WIB.

Berkas yang dibuang masuk sampah Shared drive dan terhapus permanen 30 hari kemudian.

## 5. Ringkasan harian

Baris backup muncul di ringkasan 07.00 sesudah workflow diimpor ulang
([runbook 06](06-workflow-staging.md) langkah 4). Di produksi mulai berlaku saat workflow
dipasang di F0-9.

## 6. Uji pemulihan

Lakukan sesudah pemasangan, lalu tiap kali versi n8n atau Postgres naik. Server cukup
kuat hanya bila staging dihentikan; skripnya melakukan itu sendiri.

**Di komputer kamu** (Command Prompt, **bukan** PowerShell: PowerShell lama merusak data
biner). Unduh dari Drive satu set produksi dengan cap waktu yang sama: `..._n8n.dump.age`,
`..._integration.dump.age`, dan `..._manifest.txt`. Ganti `<cap>` dengan cap waktunya.

Pastikan berkasnya utuh dan kuncinya benar (tidak menulis apa pun):

```bat
age -d -i kunci-backup.txt production_<cap>_n8n.dump.age > NUL && age -d -i kunci-backup.txt production_<cap>_integration.dump.age > NUL && echo UTUH
```

Kalau muncul `UTUH`, kirim ke server. Dekripsi terjadi di komputer kamu, isinya mengalir
lewat SSH:

```bat
ssh -i "%USERPROFILE%\.ssh\integrasi_ops" ops@<IP-SERVER> "umask 077; mkdir -p pulih"
```

```bat
age -d -i kunci-backup.txt production_<cap>_n8n.dump.age | ssh -i "%USERPROFILE%\.ssh\integrasi_ops" ops@<IP-SERVER> "umask 077; cat > pulih/n8n.dump"
```

```bat
age -d -i kunci-backup.txt production_<cap>_integration.dump.age | ssh -i "%USERPROFILE%\.ssh\integrasi_ops" ops@<IP-SERVER> "umask 077; cat > pulih/integration.dump"
```

```bat
scp -i "%USERPROFILE%\.ssh\integrasi_ops" production_<cap>_manifest.txt ops@<IP-SERVER>:pulih/manifest.txt
```

**Di server:**

```bash
sudo bash /opt/n8n-TE/infra/scripts/restore.sh uji /home/ops/pulih
```

Saat diminta, tempel **kunci enkripsi n8n produksi** dari password manager. Skrip lalu:
menghentikan staging, memulihkan ke project `restore-test` di jaringan tanpa jalan keluar,
menghapus dump yang tidak terenkripsi, mematikan semua workflow lewat SQL, menyalakan n8n,
dan mencetak perbandingan jumlah baris.

Harus berakhir `HASIL: pemulihan lolos`. Salin keluarannya untuk bukti, lalu:

```bash
sudo bash /opt/n8n-TE/infra/scripts/restore.sh bersihkan
```

`bersihkan` juga menghapus dump yang belum terenkripsi kalau pemulihan putus di tengah, jadi
untuk mengulang, kirim lagi dump-nya. Selalu jalankan, juga sesudah uji yang gagal.

Alert `[STAGING]` selama uji itu wajar, diikuti `PULIH` sesudah dibersihkan.

## 7. Pemulihan sungguhan (server rusak)

1. Bangun server baru: [runbook 01](01-provision-server.md) dan
   [runbook 02](02-deploy-stack.md), tetapi **jangan** buat rahasia baru untuk
   `n8n_encryption_key` dan `master.env`: isi dari password manager.
2. Kirim dump seperti di bagian 6 (tanpa `restore.sh`).
3. Hentikan n8n dan runner instance itu, pulihkan, lalu nyalakan lagi:

```bash
cd /opt/n8n-TE
```

```bash
dc() { sudo docker compose --env-file /opt/n8n-TE/infra/instance/prod.conf -f /opt/n8n-TE/infra/docker-compose.yml "$@"; }
```

```bash
dc stop n8n runners
```

```bash
for db in n8n integration; do dc exec -T postgres pg_restore -U postgres --clean --if-exists --create --exit-on-error -d postgres < "/home/ops/pulih/$db.dump" || { echo "GAGAL di $db"; break; }; done
```

```bash
rm -f /home/ops/pulih/*.dump && sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik prod
```

Workflow produksi **langsung aktif** sesudah dinyalakan, termasuk jadwal dan antrean yang
ikut dalam backup. Itu yang diinginkan saat memulihkan produksi, tetapi periksa menu
**Executions** sesudahnya untuk kiriman yang terulang.

Arsip volume (`..._volume.tar.gz.age`) hanya perlu kalau kamu butuh berkas lampiran
eksekusi lama. Ekstrak ke volume `prod_n8n_data` saat n8n berhenti.

## 8. Alert [BACKUP]

| Pesan | Langkah pertama |
| --- | --- |
| `tidak bisa dimulai` | `sudo bash /opt/n8n-TE/infra/scripts/backup.sh periksa` |
| `gagal di langkah: unggah...` | Sama. `invalid_grant` berarti izin Drive dicabut: ulangi `rclone config` |
| `gagal di langkah: dump...` | Periksa disk (`df -h /`) dan container (runbook 05) |
| `heartbeat gagal` | Backup aman. Periksa URL dan layanan pemantau |
| Pemantau eksternal: heartbeat hilang 26 jam | `journalctl -t integrasi-backup -n 50` |

Sesudah diperbaiki, jalankan `sudo bash /opt/n8n-TE/infra/scripts/backup.sh`.

## 9. Bukti

- Daftar berkas di Drive (nama dan ukuran) untuk `integrasi/production` dan `staging`.
- Keluaran `restore.sh uji` (jumlah baris cocok, tidak ada workflow aktif, `HASIL` lolos).
- Keluaran perintah hapus di bagian 3 yang ditolak.
- Log Apps Script dari `jalankanRetensi`.
- Tangkapan layar heartbeat di pemantau, tanpa URL-nya.

## 10. Mematikan

```bash
sudo rm /etc/cron.d/integrasi-backup
```

Matikan juga heartbeat di pemantau, supaya tidak terus mengirim alert. Menyalakan lagi:
`sudo bash /opt/n8n-TE/infra/scripts/backup.sh pasang`.
