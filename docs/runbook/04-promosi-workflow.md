# Runbook 04: Promosi workflow (paket F0-9)

Untuk pemilik atau admin. Aturannya:

- **Repo adalah satu-satunya sumber workflow.** Produksi tidak pernah diedit langsung.
- Perubahan diurut: PR → CI → audit → merge → impor ke staging → uji → impor ke produksi →
  tag rilis.
- Kredensial tidak pernah masuk repo. Server tidak pernah push ke Git.

Yang tidak boleh ditempel ke PR, chat, atau repo: token, password, chat ID, key ID, dan IP
server.

## 1. Sekali saja: kredensial di n8n produksi

`Telegram Integrasi` dan chat ID produksi sudah diisi di F0-7 (runbook 05 langkah 1.5).
Tambahkan satu kredensial di editor **produksi** (`http://localhost:5678`), menu
**Credentials**. Namanya harus persis:

| Nama | Jenis | Isian |
| --- | --- | --- |
| `integ_app (Integration DB)` | Postgres | Host `postgres`, Port `5432`, Database `integration`, User `integ_app`, Password: isi berkas di bawah, SSL `Disable` |

Password `integ_app` **produksi** (beda dari staging; tampil di layar kamu saja):

```bash
sudo cat /etc/integrasi/prod/db_integ_app_password; echo
```

## 2. Ambil kode di server

`<COMMIT>` adalah **commit merge** di `main` dari PR yang sudah diaudit: di halaman PR, baris
"merged commit ... into main". Commit lain yang tercantum di dalam PR ditolak untuk produksi.

```bash
sudo git -C /opt/n8n-TE fetch origin && sudo git -C /opt/n8n-TE checkout --detach <COMMIT>
```

Kalau rilis itu mengubah `infra/` atau `db/`, jalankan juga
`sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik` (webhook terputus sekitar satu sampai dua
menit).

## 3. Impor ke staging, lalu uji

```bash
sudo bash /opt/n8n-TE/infra/scripts/import-workflows.sh staging
```

Hanya workflow yang **berbeda** yang diimpor. Baris terakhir harus
`Selesai: staging sama dengan workflows/ ...`. Workflow yang berbeda di editor staging akan
ditimpa, jadi tarik dulu perubahan yang masih dibutuhkan (bagian 6).

Kalau `GAGAL`:

| Pesan | Tindakan |
| --- | --- |
| `Buat dulu di editor ...` | Buat kredensial dengan nama persis itu (bagian 1), ulangi |
| `Diarsipkan di editor ...` | Di daftar workflow pakai filter **Show archived**, lalu **Unarchive**, ulangi |
| `sebelumnya masih berjalan` | Impor yang lain (misalnya sebelum SSH putus) belum selesai. Tunggu beberapa menit, ulangi |
| `Impor gagal` | Versi yang tadi berjalan sudah dinyalakan lagi. Kirim pesan galatnya ke sesi developer |
| `belum sama dengan repo` atau `n8n gagal menjalankan` | Ulangi sekali. Kalau tetap, ambil log (perintah di bawah), lalu kirim bagian yang berisi galat |

Log n8n staging (untuk produksi, ganti `staging.conf` dengan `prod.conf`):

```bash
sudo docker compose --env-file /opt/n8n-TE/infra/instance/staging.conf -f /opt/n8n-TE/infra/docker-compose.yml logs --tail 100 n8n
```

Selama impor, `Ctrl+C` dan koneksi yang putus diabaikan supaya workflow tidak tertinggal mati.
Kalau SSH tetap putus, sambung lagi lalu **jalankan perintah yang sama**; hasil yang sah hanya
baris `Selesai`.

Lalu uji router di staging dengan [runbook 06](06-workflow-staging.md) bagian 6, sampai
selesai termasuk "Rapikan sesudah uji". Bagian itu memakai singkatan `dc`, jadi jalankan dulu:

```bash
cd /opt/n8n-TE
```

```bash
dc() { sudo docker compose --env-file /opt/n8n-TE/infra/instance/staging.conf -f /opt/n8n-TE/infra/docker-compose.yml "$@"; }
```

Ujinya harus berakhir `HASIL: semua skenario sesuai`.

## 4. Impor ke produksi

Hanya bisa dari commit yang sudah ada di `main`. Webhook milik workflow yang diimpor terputus
selama impor. Impor **pertama** memuat semua workflow (sekitar dua sampai lima menit), jadi
pilih jam sepi. Sesudahnya hanya yang berubah, biasanya kurang dari setengah menit.

```bash
sudo bash /opt/n8n-TE/infra/scripts/import-workflows.sh prod
```

Baris terakhir harus `Selesai: prod sama dengan workflows/ ...`. Impor produksi juga memasang
pemeriksa drift harian. Lalu periksa:

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh periksa
```

Dari komputer kamu, router produksi harus menjawab `503`. Itu artinya router terpasang tetapi
bermode `off`, yang memang bawaan produksi (`404` berarti belum terdaftar):

```bat
curl.exe -s -w " %{http_code}" -X POST https://n8n.trilogikaedutama.id/webhook/in/test
```

## 5. Tag rilis

Di GitHub: **Releases → Draft a new release → Choose a tag**, ketik `f0-v1` (berikutnya
`f0-v2`, dan seterusnya), **Target** = commit yang barusan diimpor, lalu **Publish release**.
Commit yang diimpor:

```bash
sudo git -C /opt/n8n-TE rev-parse HEAD
```

## 6. Mengubah workflow

1. Ubah di editor **staging** (`http://127.0.0.1:5679`), klik **Publish**, lalu uji.
   Saat menyimpan, editor juga merapikan posisi node dan membuang isian yang masih bawaan.
   Selisih seperti itu di diff PR wajar. Keenam `00-router-*` harus tetap sama (CI
   memeriksa), jadi ubah keenamnya dengan cara yang sama.
2. Tarik perubahannya ke berkas:

```bash
sudo bash /opt/n8n-TE/infra/scripts/export-workflows.sh staging
```

   Hanya workflow yang berubah yang ditulis, tanpa data pemilik, `pinData`, dan ID
   kredensial. Workflow yang ditandai `DITAHAN` tidak ditulis:

   - `belum di-Publish`: **Publish** dan uji dulu, atau batalkan perubahannya.
   - `tampak memuat rahasia atau data pribadi`: hapus isinya di editor, **Publish**, lalu
     ekspor lagi.

   Penyaring itu tidak mengenali nama orang, jadi tetap baca diff di PR sebelum merge.

3. Salin ke komputer kamu (Command Prompt; `<NAMA-FOLDER>` ada di keluaran perintah tadi):

```bat
scp -i "%USERPROFILE%\.ssh\integrasi_ops" -r ops@<IP-SERVER>:<NAMA-FOLDER> "%USERPROFILE%\Downloads"
```

4. Di GitHub: buka folder `workflows/`, **Add file → Upload files**, seret berkasnya, pilih
   **Create a new branch and start a pull request**. Kalau muncul
   `PERHATIAN: ... juga berubah di main`, jangan unggah berkas itu begitu saja: minta sesi
   developer menggabungkannya.

   Untuk workflow **baru** (`BARU`), CI akan merah sampai sesi developer melengkapinya di PR
   yang sama: ID disamakan dengan nama berkas, lalu ditambahkan ke `manifest.json` dan
   `workflows/README.md`. Sebelum mengimpornya ke staging, **Unpublish** lalu **Archive**
   workflow aslinya di editor, supaya tidak ada dua salinan.
5. CI hijau → audit → merge. Lalu ulangi bagian 2 sampai 5.
6. Hapus folder ekspor di server:

```bash
rm -r ~/ekspor-workflows-staging-*
```

## 7. Alert drift

Tiap hari pukul 06.30 server membandingkan workflow **produksi** dengan `main`. Kalau berbeda,
grup Telegram menerima:

```
[PRODUKSI] ALERT drift production: workflow di n8n tidak sama dengan main.
main: 1a2b3c4 | terakhir diimpor: 1a2b3c4
00-router-test: isi di editor berbeda
Tindakan: runbook 04, bagian alert drift. [DRIFT]
```

| Yang tertulis | Artinya | Tindakan |
| --- | --- | --- |
| `main` dan `terakhir diimpor` berbeda | Ada perubahan di `main` yang belum diimpor | Bagian 2 sampai 5 |
| `isi di editor berbeda` | Workflow diubah di editor produksi | Impor ulang (bagian 4) |
| `versi yang berjalan berbeda` | Perubahan di editor sudah di-Publish | Impor ulang, **segera**, lalu cari tahu siapa dan kenapa |
| `gagal dijalankan n8n`, `belum` atau `sedang diterapkan n8n`, `masih dijalankan n8n` | n8n mencatat Publish atau Unpublish tetapi belum atau gagal menerapkannya | Impor ulang (bagian 4). Kalau tetap, lihat log n8n (bagian 3) |
| `kredensial tidak cocok` | Kredensial dihapus, dibuat ulang, atau namanya ganda | Pastikan tepat satu kredensial bernama itu (bagian 1), lalu impor ulang |
| `seharusnya aktif` atau `mati` | Status Publish tidak sesuai `manifest.json` | Impor ulang |
| `diarsipkan` atau `tidak ada di n8n` | Workflow diarsipkan atau dihapus di produksi | Buka arsipnya (**Unarchive**) kalau perlu, lalu impor ulang |
| `ID ...: ada di n8n tetapi tidak di repo` | Workflow dibuat langsung di produksi | Lihat isinya, **Unpublish**, lalu **Archive** |
| `pemeriksa drift gagal` | Tidak bisa diperiksa (GitHub, database, atau disk) | `sudo journalctl -t integrasi-drift -n 30`, lalu periksa manual |

Editor n8n menyimpan otomatis: menggeser satu node di editor **produksi** pun terhitung
berubah. Buka produksi hanya untuk melihat eksekusi.

Kalau perubahan di produksi itu memang dibutuhkan, buat ulang di staging dan lewati alur di
bagian 6. Jangan biarkan hanya ada di produksi.

Memeriksa kapan saja, tanpa mengirim alert:

```bash
sudo bash /opt/n8n-TE/infra/scripts/cek-drift.sh --cetak
```

## 8. Menghapus atau mengganti nama workflow

Lewat PR: hapus berkasnya, barisnya di `manifest.json`, dan di `workflows/README.md`. Impor
**tidak menghapus** apa pun. Sesudah impor, di editor tiap instance **Unpublish** lalu
**Archive** workflow lama. Workflow yang diarsipkan diabaikan pemeriksa drift.

## 9. Mundur dan mematikan

- **Mundur ke versi workflow sebelumnya:** utamakan lewat PR yang membatalkan perubahannya.
  Kalau mendesak, **hapus dulu jadwal drift** (`sudo rm /etc/cron.d/integrasi-drift`), baru
  `checkout` commit `main` sebelumnya lalu impor. Impor produksi memasang jadwal itu lagi
  kalau commit tersebut sudah memuat pemeriksa drift, dan alertnya muncul sampai `main` ikut
  dimundurkan.
- **Mematikan satu workflow:** **Unpublish** di editor (lalu samakan `manifest.json` lewat PR).
- **Mematikan pemeriksa drift:** `sudo rm /etc/cron.d/integrasi-drift`. Impor produksi
  berikutnya memasangnya lagi, dan `deploy.sh periksa` menandainya `GAGAL` selama hilang.

## 10. Bukti untuk PR F0-9

PR F0-9 mengubah satu hal di workflow: catatan node `Webhook` di keenam router. Itu yang
dibawa dari PR sampai produksi sebagai satu siklus penuh `00-router-test` (bagian 2 sampai 5).

Tempel tanpa data rahasia:

1. Baris terakhir impor staging, hasil uji router, lalu ringkasan 07.00 yang sudah memuat
   baris backup. Tidak perlu menunggu pagi: di editor staging buka `00-daily-summary`, lalu
   **Execute workflow**.
2. Baris terakhir impor produksi, jawaban `503` dari router produksi, dan bagian
   `12. Paket F0-9` dari `periksa`. Di editor produksi, catatan node `Webhook` di
   `00-router-test` berbunyi "Dikelola dari repo ...".
3. Uji drift: di editor **produksi**, buka `00-router-test`, ubah sedikit catatan node
   `Webhook` (tab **Settings → Notes**), simpan, **jangan Publish**. Jalankan `cek-drift.sh`
   (tanpa `--cetak`), tempel alert yang masuk ke grup.
4. Impor ulang produksi (bagian 4), lalu `cek-drift.sh --cetak` harus menjawab
   `Tidak ada drift`.
5. Tautan tag `f0-v1`.

Uji nomor 3 sengaja mengubah produksi. Itu satu-satunya pengecualian, dan langsung
dikembalikan di nomor 4.

Untuk nomor 3:

```bash
sudo bash /opt/n8n-TE/infra/scripts/cek-drift.sh
```
