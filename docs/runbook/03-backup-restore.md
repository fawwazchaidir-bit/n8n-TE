# Runbook 03: Backup dan pemulihan

Paket F0-8. Semua langkah dikerjakan pemilik. Jangan menempel kunci, token, URL heartbeat,
atau password ke chat, PR, atau issue.

## Gambaran

| Hal | Isinya |
| --- | --- |
| Kapan | Tiap hari 02.00 WIB, kedua instance |
| Isi | Dump database `n8n` dan `integration`, arsip volume data n8n **tanpa kunci enkripsinya**, dan manifest |
| Enkripsi | `age`. Server hanya punya kunci **publik**, jadi tidak bisa membuka backup-nya sendiri |
| Tujuan | Google Drive, folder `integrasi/<env>/YYYY/MM/` |
| Retensi | 7 hari di server; di Drive 30 harian dan 12 bulanan |
| Gagal | Alert Telegram `[BACKUP]` |
| Sukses | Disebut di ringkasan harian 07.00, dan memanggil heartbeat (D-18) |

Dump `n8n` dan `integration` diambil berurutan, bukan pada detik yang sama.

Kunci enkripsi n8n **tidak ikut** backup (D-60): `config` dan `config*` lain di akar volume,
serta berkas apa pun yang memuat kunci itu secara polos, tidak diarsipkan. Satu-satunya
cadangannya ada di password manager; tanpa kunci itu, kredensial di backup tidak bisa dibuka.
Salinan yang dikompres atau di-encode tidak terdeteksi, jadi jangan menyimpan salinan
`config` di dalam volume.

## 1. Kunci backup (sekali, di komputer kamu)

Pasang `age` di Windows (Command Prompt):

```bat
winget install --id FiloSottile.age -e
```

Tutup Command Prompt, buka lagi, lalu buat pasangan kunci di folder pengguna kamu:

```bat
cd /d "%USERPROFILE%" && age-keygen -o kunci-backup.txt
```

Layar menampilkan `Public key: age1...`. Itu yang nanti ditempel di server.

`kunci-backup.txt` adalah kunci **privat**:

- Simpan isinya di password manager kantor, dan satu salinan offline (brankas).
- Jangan disalin ke server, repo, Drive backup, email, atau chat.
- Kalau hilang, semua backup tidak bisa dibuka.
- Sesudah uji pemulihan pertama (bagian 6), hapus berkasnya dari komputer:
  `del "%USERPROFILE%\kunci-backup.txt"`.

## 2. Google Drive (sekali)

1. Buat **Shared drive** "Backup Integrasi", di dalamnya folder `integrasi`.
2. Buat **satu akun Google khusus** untuk server (misalnya `backup-server@domain-kantor`).
   Beri akun itu peran **Contributor** di Shared drive tersebut, dan jangan beri akses ke
   berkas lain. Contributor bisa menambah, tidak bisa menghapus (D-17).
3. Akun lain yang mengelola retensi (akun kamu) berperan **Content manager**.
4. Di [console.cloud.google.com](https://console.cloud.google.com): buat project, aktifkan
   **Google Drive API**, isi layar persetujuan OAuth bertipe **Internal**, lalu buat
   **OAuth client ID** jenis **Desktop app**. Catat Client ID dan Client secret di password
   manager. Project Google Cloud ini harus dibuat dengan akun Google Workspace kantor, bukan
   Gmail pribadi.

**Kalau paket Workspace tidak punya Shared drive** (jalur cadangan D-17):

- Buat folder biasa `integrasi` di Drive kamu, bagikan ke akun khusus server sebagai
  **Editor**. Catat ID foldernya (bagian akhir alamatnya di browser).
- Akun server lalu bisa menghapus backup. Jalur ini hanya boleh dipakai bila backup mingguan
  Hostinger aktif dan sudah terbukti bisa dipakai (D-62).
- Perbedaan langkahnya ditandai **[Tanpa Shared drive]** di bawah.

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

**[Tanpa Shared drive]** Jawab `n` untuk Shared Drive, lalu arahkan remote ke folder yang
dibagikan (tanpa baris ini, backup masuk ke Drive milik akun server, bukan folder kamu):

```bash
sudo sed -i '/^root_folder_id/d; /^\[backup\]/a root_folder_id = <ID-FOLDER>' /etc/integrasi/rclone.conf
```

Di pemantau uptime eksternal (runbook 05 langkah 1.6), buat **heartbeat** dengan batas
**26 jam**, alert ke email dan Telegram. Salin URL-nya, lalu:

```bash
sudo bash /opt/n8n-TE/infra/scripts/backup.sh pasang
```

Isian: kunci publik `age1...`, tujuan (tekan Enter untuk `backup:integrasi`;
**[Tanpa Shared drive]** ketik `backup:`), URL heartbeat.
Harus berakhir `Jadwal backup terpasang`. Jalankan backup pertama sekarang:

```bash
sudo bash /opt/n8n-TE/infra/scripts/backup.sh
```

Harus berakhir `Semua backup selesai dan heartbeat terkirim`. Periksa di Drive: folder
`integrasi/production/<tahun>/<bulan>/` dan `integrasi/staging/...`, masing-masing empat
berkas.

Uji sekali bahwa akun server memang tidak bisa menghapus (harus gagal; **[Tanpa Shared
drive]** lewati uji ini):

```bash
sudo rclone --config /etc/integrasi/rclone.conf deletefile "backup:integrasi/staging/$(date +%Y/%m)/$(sudo ls /var/backups/integrasi/staging | grep manifest | tail -n 1)"
```

## 4. Retensi di Drive (sekali)

1. Buka [script.google.com](https://script.google.com) dengan akun kamu (Content manager),
   **New project**. **[Tanpa Shared drive]** Masuk sebagai **akun khusus server**: berkas
   backup milik akun itu, jadi hanya akun itu yang bisa membuangnya.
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

Kalau `kunci-backup.txt` sudah tidak ada di komputer: buka Notepad, tempel isinya dari
password manager, simpan sebagai `%USERPROFILE%\kunci-backup.txt` (pilih **All files**
supaya tidak menjadi `.txt.txt`).

Pindah ke folder unduhan:

```bat
cd /d "%USERPROFILE%\Downloads"
```

Pastikan berkasnya utuh dan kuncinya benar (tidak menulis apa pun):

```bat
age -d -i "%USERPROFILE%\kunci-backup.txt" production_<cap>_n8n.dump.age > NUL && age -d -i "%USERPROFILE%\kunci-backup.txt" production_<cap>_integration.dump.age > NUL && echo UTUH
```

Kalau muncul `UTUH`, kirim ke server. Dekripsi terjadi di komputer kamu, isinya mengalir
lewat SSH:

```bat
ssh -i "%USERPROFILE%\.ssh\integrasi_ops" ops@<IP-SERVER> "umask 077; mkdir -p pulih"
```

```bat
age -d -i "%USERPROFILE%\kunci-backup.txt" production_<cap>_n8n.dump.age | ssh -i "%USERPROFILE%\.ssh\integrasi_ops" ops@<IP-SERVER> "umask 077; cat > pulih/n8n.dump"
```

```bat
age -d -i "%USERPROFILE%\kunci-backup.txt" production_<cap>_integration.dump.age | ssh -i "%USERPROFILE%\.ssh\integrasi_ops" ops@<IP-SERVER> "umask 077; cat > pulih/integration.dump"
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

**Selalu jalankan `bersihkan`**, juga sesudah uji yang gagal atau terputus. Ia menghapus
project uji, menyalakan staging lagi, dan menghapus dump yang belum terenkripsi di
`/home/ops/pulih` dan folder yang pernah dipakai `uji`. Untuk mengulang, kirim lagi
dump-nya.

Terakhir, di komputer kamu, hapus `kunci-backup.txt` dan berkas backup yang diunduh.

Alert `[STAGING]` selama uji itu wajar, diikuti `PULIH` sesudah dibersihkan.

## 7. Pemulihan sungguhan (server rusak)

1. Bangun server baru dengan [runbook 01](01-provision-server.md), lalu ambil kode seperti
   [runbook 02](02-deploy-stack.md) langkah 1.
2. **Sebelum** `deploy.sh rahasia`, isi rahasia produksi yang **lama** dari password manager.
   Jangan lewati: database yang dipulihkan hanya cocok dengan kunci enkripsi, kunci induk,
   dan password `integ_app` yang lama.

```bash
sudo install -d -m 700 /etc/integrasi /etc/integrasi/prod
```

```bash
sudo bash -c 'umask 077; cd /etc/integrasi/prod || exit 1
minta() { v=; until [[ $v =~ ^[0-9a-f]{64}$ ]]; do read -rsp "Tempel $1 (64 karakter) lalu Enter: " v || exit 1; echo; done; }
for f in db_admin_password db_n8n_password db_integ_owner_password db_integ_app_password n8n_encryption_key runners_auth_token; do minta "$f"; printf %s "$v" > "$f"; done
minta "kunci induk (master.env, sesudah tanda =)"; printf "INTEGRATION_MASTER_KEY=%s\n" "$v" > master.env'
```

   Perintah itu mengulang pertanyaan sampai isinya berbentuk benar.
3. Lanjutkan runbook 02 dari langkah 2 (`deploy.sh rahasia` hanya membuat yang belum ada,
   yaitu rahasia staging), termasuk token Telegram dan `deploy.sh naik`. Keluaran `rahasia`
   **tidak boleh** memuat `Dibuat: /etc/integrasi/prod/`. **Jangan** simpan ulang rahasia
   produksi ke password manager.
4. Kirim dump dan manifest seperti di bagian 6 (tanpa `restore.sh`), lalu pastikan utuh:

```bash
cd /home/ops/pulih && awk '$1=="berkas" && $2 ~ /\.dump$/ {print $5"  "$2}' manifest.txt | sha256sum -c
```

Harus muncul `n8n.dump: OK` dan `integration.dump: OK`. Kalau tidak, kirim ulang.

5. Hentikan n8n produksi, pulihkan, lalu nyalakan lagi:

```bash
dc() { sudo docker compose --env-file /opt/n8n-TE/infra/instance/prod.conf -f /opt/n8n-TE/infra/docker-compose.yml "$@"; }
```

```bash
pulihkan() { for db in n8n integration; do dc exec -T postgres pg_restore -U postgres --clean --if-exists --create --exit-on-error -d postgres < "/home/ops/pulih/$db.dump" || return 1; done; }
```

```bash
dc stop n8n runners && pulihkan && rm -f /home/ops/pulih/*.dump && sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik prod
```

Harus berakhir `HASIL: semua pemeriksaan lolos`. Kalau berhenti dengan galat di
`pg_restore`, n8n sengaja dibiarkan mati: **jangan nyalakan**, kirim ulang dump lalu
ulangi.

6. Pasang lagi backup (bagian 3).

Workflow produksi **langsung aktif** sesudah dinyalakan, termasuk jadwal dan antrean yang
ikut dalam backup. Itu yang diinginkan saat memulihkan produksi, tetapi periksa menu
**Executions** sesudahnya untuk kiriman yang terulang.

Arsip volume (`..._volume.tar.gz.age`) hanya perlu kalau kamu butuh berkas lampiran
eksekusi lama. Ekstrak ke volume `prod_n8n_data` saat n8n berhenti. Arsip itu tidak memuat
`config`: n8n memakai kunci enkripsi yang kamu isi dari password manager di langkah 2, lalu
membuat `config` sendiri. Jangan menulis atau menyalin `config` secara manual.

## 8. Alert [BACKUP]

| Pesan | Langkah pertama |
| --- | --- |
| `tidak bisa dimulai` | `sudo bash /opt/n8n-TE/infra/scripts/backup.sh periksa` |
| `gagal di langkah: unggah...` | Sama. Kalau pesannya `invalid_grant`, sambungkan ulang (di bawah tabel) |
| `gagal di langkah: unggah susulan...` | Backup malam ini aman; ada set lama yang belum masuk Drive. Lihat log (baris terakhir tabel) |
| `...; backup lama juga belum terunggah` | Bereskan langkah yang disebut lebih dulu, lalu jalankan `backup.sh` lagi |
| `gagal di langkah: dump...` | Periksa disk (`df -h /`) dan container (runbook 05) |
| `gagal di langkah: arsip volume n8n` | Lihat log (baris terakhir tabel). Kalau tertulis `memuat config atau kunci enkripsi`, arsipnya ditahan: jalankan `backup.sh` sekali lagi, dan bila terulang laporkan ke developer |
| `putaran sebelumnya masih berjalan` | `sudo pgrep -af backup`; kalau macet lebih dari sehari, restart server |
| `heartbeat gagal` | Backup aman. Periksa URL dan layanan pemantau |
| Pemantau eksternal: heartbeat hilang 26 jam | `sudo journalctl -t integrasi-backup -n 50 --no-pager` |

Menyambungkan ulang Drive: jawab `y` (refresh), lalu `n` (auto config), jalankan perintah
`rclone authorize` di komputer kamu dengan akun khusus server, tempel hasilnya. Kalau
ditanya mengganti Shared Drive, jawab `n`.

```bash
sudo rclone --config /etc/integrasi/rclone.conf config reconnect backup:
```

Selama unggah gagal, berkas menumpuk di `/var/backups/integrasi`: set yang belum sampai ke
Drive sengaja tidak dibuang.

Sesudah diperbaiki, jalankan `sudo bash /opt/n8n-TE/infra/scripts/backup.sh`.

Baris `PERHATIAN: ... memuat kunci enkripsi n8n` di log berarti ada salinan kunci di volume
selain `config`. Berkas itu tidak ikut backup; hapus dari server.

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

### Mundur ke commit sebelum F0-8

1. Kalau pernah menjalankan uji pemulihan (bagian 6), jalankan `restore.sh bersihkan` lebih
   dulu. Skrip itu tidak ada di commit lama.
2. **Hapus jadwal backup lebih dulu** dengan perintah di atas, lalu matikan heartbeat. Jadwal
   yang tertinggal akan memanggil skrip yang sudah tidak ada.
3. Ambil commit lama seperti [runbook 05](05-insiden.md) langkah 1.1 (`16479c1`, gabungan
   F0-7, belum memuat F0-8), lalu:

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik
```

Hasilnya berakhir `HASIL: 2 pemeriksaan GAGAL`, dan itu **wajar** bila keduanya ini:

```text
       backup_log: S, seharusnya tidak ada di daftar
GAGAL  staging: hak tabel dan fungsi integ_app persis sesuai daftar
       backup_log: S, seharusnya tidak ada di daftar
GAGAL  prod: hak tabel dan fungsi integ_app persis sesuai daftar
```

Tabel `backup_log` dari migrasi 0005 tetap ada (migrasi tidak dibatalkan), sedangkan commit
lama tidak mengenalnya. Tidak ada data yang rusak. Baris `PERHATIAN: tercatat di database
tetapi berkasnya tidak ada: 0005_backup_log` juga wajar. GAGAL selain dua itu harus
diperiksa.
