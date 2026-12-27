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
cd /d "%USERPROFILE%" && age-keygen -pq=false -o kunci-backup.txt
```

Tulis `-pq=false` persis begitu. `age` 1.4.0 ke atas tanpa pilihan itu membuat kunci
pascakuantum (diawali `age1pq1`, sangat panjang) yang **ditolak** `backup.sh`, dan `age` di
server belum bisa memakainya. Kalau muncul `flag provided but not defined: -pq`, `age` di
komputer masih lama: jalankan `winget upgrade --id FiloSottile.age -e`, lalu ulangi.

Layar menampilkan `Public key: age1...`, total 62 karakter dalam satu baris pendek. Itu yang
nanti ditempel di server. Kalau berkas `kunci-backup.txt` yang lama sudah pernah dipakai
untuk backup, jangan dihapus atau ditimpa.

`kunci-backup.txt` adalah kunci **privat**:

- Simpan isinya di password manager kantor, dan satu salinan offline (brankas).
- Jangan disalin ke server, repo, Drive backup, email, atau chat.
- Kalau hilang, semua backup tidak bisa dibuka.
- Sesudah uji pemulihan pertama (bagian 6), hapus berkasnya dari komputer:
  `del "%USERPROFILE%\kunci-backup.txt"`.

## 2. Google Drive dan service account (sekali)

Server mengunggah sebagai **service account** Google, satu-satunya identitas server untuk
`rclone` (D-64). Tidak perlu lisensi Workspace tambahan.

1. Buat **Shared drive** "Backup Integrasi", di dalamnya folder `integrasi`.
2. Akun yang mengelola retensi (akun kamu) berperan **Content manager** (D-17).
3. Di [console.cloud.google.com](https://console.cloud.google.com), masuk dengan akun
   Workspace kantor, buat **project khusus** untuk backup, lalu aktifkan **hanya**
   **Google Drive API**.
4. Longgarkan kebijakan pembuatan kunci, **di project itu saja** dan hanya sementara.
   Organisasi Google Cloud yang baru melarangnya lewat
   `iam.disableServiceAccountKeyCreation`. Buka **IAM & Admin → Organization Policies**,
   pastikan yang terpilih project backup (bukan organisasi), cari **Disable service account
   key creation**, **Manage policy → Override parent's policy**, matikan enforcement, lalu
   **Set policy**. Butuh peran Organization Policy Administrator. Kalau pembuatan kunci masih
   ditolak, lakukan hal yang sama untuk `iam.managed.disableServiceAccountKeyCreation`.
5. **IAM & Admin → Service Accounts → Create service account**, misalnya `backup-server`.
   **Jangan beri peran IAM apa pun** (lewati langkah peran) dan jangan nyalakan domain-wide
   delegation.
6. Buka akun itu, tab **Keys → Add key → Create new key → JSON**. Berkas kuncinya terunduh
   ke komputer. Isinya rahasia: jangan ditempel ke chat, PR, atau issue.
7. **Kembalikan kebijakan** di langkah 4: **Manage policy → Inherit parent's policy**, lalu
   **Set policy**. Jangan ditunda.
8. Di Shared drive "Backup Integrasi", tambahkan alamat service account
   (`...@...iam.gserviceaccount.com`) sebagai **Contributor**, dan jangan beri akses ke drive
   atau folder lain. Contributor bisa menambah, tidak bisa menghapus (D-17). Kalau alamatnya
   ditolak, periksa setelan berbagi ke luar organisasi di Admin console dan pembatasan Shared
   drive itu.
9. Simpan **salinan berkas JSON** di password manager kantor (D-64).
10. Catat **ID Shared drive**: bagian akhir alamat di browser saat membuka Shared drive itu.

Jalur cadangan "tanpa Shared drive" (D-62) **tidak bisa memakai service account**, karena
service account tidak punya kuota penyimpanan Drive. Jangan dipakai tanpa keputusan
perencana yang baru.

## 3. Server: rclone dan jadwal

Sesudah kode F0-8 ada di `/opt/n8n-TE` (ambil seperti
[runbook 05](05-insiden.md) langkah 1.1), pasang alat dan jalankan migrasi:

```bash
sudo apt-get update && sudo apt-get install -y age rclone
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik
```

Kirim berkas JSON dari komputer kamu (Command Prompt; ganti `<BERKAS>` dengan nama berkas
yang terunduh). Isinya lewat SSH, tidak pernah ditempel:

```bat
ssh -i "%USERPROFILE%\.ssh\integrasi_ops" ops@<IP-SERVER> "umask 077; cat > kunci-drive.json" < "%USERPROFILE%\Downloads\<BERKAS>.json"
```

Di server, pasang sebagai milik root dengan mode 600, lalu hapus salinan di folder `ops`:

```bash
sudo install -d -m 700 /etc/integrasi && sudo install -m 600 -o root -g root /home/ops/kunci-drive.json /etc/integrasi/rclone-sa.json && rm -f /home/ops/kunci-drive.json
```

Buat remote `rclone` bernama `backup` (perintah ini menimpa remote `backup` yang sudah ada):

```bash
read -rp 'ID Shared drive: ' DRIVE && sudo rclone --config /etc/integrasi/rclone.conf config create backup drive scope=drive service_account_file=/etc/integrasi/rclone-sa.json team_drive="$DRIVE"; unset DRIVE
```

`rclone.conf` kemudian hanya berisi `type`, `scope`, `service_account_file`, dan
`team_drive`: tidak ada token. Perintah itu **tidak** menguji kuncinya, jadi uji sekarang.
Harus muncul `integrasi/`, dan berkas kuncinya `root 600`:

```bash
sudo rclone --config /etc/integrasi/rclone.conf lsf backup:
```

```bash
sudo stat -c '%U %a %n' "$(sudo sed -n 's/^service_account_file *= *//p' /etc/integrasi/rclone.conf)"
```

Sesudah berhasil, hapus berkas JSON dari komputer kamu (salinannya sudah ada di password
manager):

```bat
del "%USERPROFILE%\Downloads\<BERKAS>.json"
```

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

### Mengganti kunci service account

Setahun sekali, atau **segera** saat ada staf teknis yang keluar (D-64). Saat staf keluar,
cabut juga aksesnya ke project Google Cloud, Shared drive, dan password manager.

1. Di console: longgarkan kebijakan (bagian 2 langkah 4), buat kunci JSON **baru** di service
   account yang sama, lalu kembalikan kebijakannya (langkah 7).
2. Lihat letak berkas kunci di server:

```bash
sudo sed -n 's/^service_account_file *= *//p' /etc/integrasi/rclone.conf
```

3. Kirim berkas baru seperti di atas, lalu timpa berkas lama di letak itu (contoh di bawah
   memakai `/etc/integrasi/rclone-sa.json`). `rclone.conf` tidak diubah:

```bash
sudo install -m 600 -o root -g root /home/ops/kunci-drive.json /etc/integrasi/rclone-sa.json && rm -f /home/ops/kunci-drive.json
```

4. Buktikan kunci baru jalan. Harus berakhir `Semua backup selesai dan heartbeat terkirim`:

```bash
sudo bash /opt/n8n-TE/infra/scripts/backup.sh
```

5. Baru sesudah itu: di console, tab **Keys**, hapus kunci **lama**. ID kunci yang sedang
   dipakai server bisa dilihat dengan perintah di bawah (ID ini bukan rahasia):

```bash
sudo grep -o '"private_key_id": *"[0-9a-f]*"' /etc/integrasi/rclone-sa.json
```

6. Ganti salinan di password manager, hapus berkas JSON dari komputer, dan catat tanggal
   penggantian berikutnya.

**Kalau server diduga dibobol:** di console, **Disable** service account itu (token yang
sudah terbit ikut ditolak), keluarkan dari Shared drive, lalu hapus semua kuncinya. Periksa
isi Shared drive (waktu ubah dan versi berkas): Contributor tidak bisa menghapus, tetapi bisa
menimpa, dan Drive menyimpan versi lama hanya sementara. Untuk server baru, buat service
account baru.

## 4. Retensi di Drive (sekali)

1. Buka [script.google.com](https://script.google.com) dengan akun kamu (Content manager),
   **New project**.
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

`age` 1.4.0 ke atas menulis `warning: the encrypted file could be decrypted by a future
quantum computer`. Itu wajar untuk jenis kunci yang dipakai di sini dan tidak mengubah hasil.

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

6. Pasang lagi backup (bagian 3). Kunci service account di server lama jangan dipakai lagi:
   buat yang baru (bagian 3, "Mengganti kunci"), lalu hapus yang lama di console.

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
| `gagal di langkah: unggah...` | Sama. Kalau pesannya `invalid_grant`, `401`, atau `403`, periksa service account (di bawah tabel) |
| `gagal di langkah: unggah susulan...` | Backup malam ini aman; ada set lama yang belum masuk Drive. Lihat log (baris terakhir tabel) |
| `...; backup lama juga belum terunggah` | Bereskan langkah yang disebut lebih dulu, lalu jalankan `backup.sh` lagi |
| `gagal di langkah: dump...` | Periksa disk (`df -h /`) dan container (runbook 05) |
| `gagal di langkah: arsip volume n8n` | Lihat log (baris terakhir tabel). Kalau tertulis `memuat config atau kunci enkripsi`, arsipnya ditahan: jalankan `backup.sh` sekali lagi, dan bila terulang laporkan ke developer |
| `putaran sebelumnya masih berjalan` | `sudo pgrep -af backup`; kalau macet lebih dari sehari, restart server |
| `heartbeat gagal` | Backup aman. Periksa URL dan layanan pemantau |
| Pemantau eksternal: heartbeat hilang 26 jam | `sudo journalctl -t integrasi-backup -n 50 --no-pager` |

Memeriksa service account (tidak ada "sambungkan ulang": tidak ada token yang disimpan):

- di console, service account-nya **Enabled** dan kunci yang dipakai server masih ada;
- di Shared drive, alamatnya masih anggota dengan peran **Contributor**;
- jam server benar (`timedatectl`).

Kalau kuncinya sudah dihapus atau berkasnya rusak, pasang kunci baru (bagian 3, "Mengganti
kunci").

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
