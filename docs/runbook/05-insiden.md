# Runbook 05: Alert dan insiden (paket F0-7)

Untuk pemilik atau admin. Bagian 1 dikerjakan sekali; bagian 2 dan seterusnya dibuka
setiap ada alert.

Yang tidak boleh ditempel ke PR, chat, atau repo: token bot, chat ID, password, dan alamat
IP (server, admin, atau yang diblokir).

## Dari mana alert datang

| Sumber | Berjalan di | Memberi tahu |
| --- | --- | --- |
| `00-error-handler`, `00-daily-summary` | n8n | Galat workflow, event yang gagal, ringkasan harian |
| `infra/scripts/monitor.sh` | cron server, tiap 5 menit | Disk, RAM, container, sertifikat, database, alert n8n yang gagal terkirim, galat router |
| `infra/scripts/alert-blokir.sh` | fail2ban | Setiap alamat IP yang diblokir |
| `infra/scripts/cek-drift.sh` | cron server, 06.30 WIB | Workflow produksi berbeda dari `main` |
| Pemantau uptime eksternal | layanan di luar server | Server atau n8n tidak bisa dijangkau sama sekali (D-18) |

Empat yang pertama mengirim ke grup Telegram "Integrasi Trilogika". `monitor.sh` berjalan di
luar n8n, jadi tetap memberi tahu saat n8n mati. Kalau seluruh server mati, hanya pemantau
eksternal yang bisa memberi tahu.

## 1. Pemasangan (sekali)

Masuk ke server sebagai `ops` (runbook 02 langkah 1). `<COMMIT-YANG-DIAUDIT>` adalah commit
yang dinyatakan layak di `docs/audit/AUDIT-F0-7.md`.

### 1.1 Ambil kode

```bash
sudo git -C /opt/n8n-TE fetch origin && sudo git -C /opt/n8n-TE checkout --detach <COMMIT-YANG-DIAUDIT>
```

### 1.2 Kunci versi Docker (D-29)

Menjalankan ulang `harden.sh` aman. Langkah ini juga memasang `cron`, mengunci versi Docker,
dan mengikat port bawaan Docker ke `127.0.0.1`. Docker dimulai ulang, jadi kedua instance
terputus sekitar satu menit.

```bash
sudo bash /opt/n8n-TE/infra/scripts/harden.sh
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/verify-host.sh
```

Harus berakhir `HASIL: semua pemeriksaan lolos`. Kalau yang gagal baris "terkunci di ...",
versi terpasang di server berbeda dari yang dikunci: tempel baris versinya (tanpa data lain)
di PR, jangan diubah sendiri.

### 1.3 Simpan token Telegram di server

Token diketik atau ditempel ke pertanyaan skrip (tidak tampil, tidak masuk riwayat shell).
Cara mengambil chat ID: runbook 06 langkah 2.

```bash
sudo bash /opt/n8n-TE/infra/scripts/kirim-telegram.sh pasang
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/kirim-telegram.sh uji
```

Grup harus menerima pesan `[SERVER] UJI alert dari server`.

### 1.4 Pasang pemantauan

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik
```

`naik` memasang jadwal cron, menambahkan alert blokir ke fail2ban (SSH dan web), menjalankan
satu putaran pemantauan, lalu memeriksa semuanya. Harus berakhir
`HASIL: semua pemeriksaan lolos`.

Pertama kali sejak F0-7, `naik` juga membuat ulang jaringan edge (D-29), satu per satu:
staging dulu, produksi hanya kalau staging berhasil. Tiap n8n terputus sekitar satu menit,
dan Caddy sebentar pada tiap giliran. Pakai `naik` tanpa argumen. Kalau berhenti dengan
`GAGAL` atau sambungan SSH putus di tengah jalan, masuk lagi dan jalankan `naik` sekali
lagi; datanya aman di volume.

### 1.5 Telegram di n8n produksi (D-48)

Buka editor produksi lewat tunnel (`http://localhost:5678`), menu **Credentials**, buat
`Telegram Integrasi` (jenis Telegram API, isi token bot). Lalu simpan chat ID:

```bash
cd /opt/n8n-TE && read -rp 'Chat ID: ' CHAT && [ -n "$CHAT" ] && echo "insert into config (key, env, value, updated_by) values ('alert.telegram_chat_id', 'production', to_jsonb(:'chat'::text), 'pemilik') on conflict (key, env) do update set value = excluded.value, updated_at = now(), updated_by = 'pemilik';" | sudo docker compose --env-file infra/instance/prod.conf -f infra/docker-compose.yml exec -T postgres psql -U integ_app -d integration -X -q -v ON_ERROR_STOP=1 -v chat="$CHAT"; unset CHAT
```

Workflow di produksi baru dipasang di F0-9 (D-50), jadi belum ada alert dari n8n produksi.

### 1.6 Pemantau uptime eksternal (wajib, D-18)

Di layanan pemantau pilihan, buat dua pemeriksaan HTTP(S), jeda 5 menit, harus menjawab
200, dengan pemberitahuan ke email dan Telegram:

- `https://n8n.trilogikaedutama.id/healthz/readiness`
- `https://n8n-staging.trilogikaedutama.id/healthz/readiness`

`/healthz/readiness` sengaja publik dan hanya berisi status (D-28). Endpoint ini ikut merah
saat database n8n mati.

## 2. Membaca alert server

Contoh:

```text
[STAGING] ALERT server integrasi
- Container staging/n8n berhenti (status exited, kode keluar 137) [CONTAINER], sejak 26-12 14:05
Panduan: docs/runbook/05-insiden.md
```

| Bagian | Arti |
| --- | --- |
| `[SERVER]`, `[PRODUKSI]`, `[STAGING]` | Yang terdampak. `SERVER` = keduanya |
| `[UJI]` | Pemakaian manual dengan ambang sementara; tidak perlu tindakan |
| `ALERT` | Gangguan baru, atau pengingat (`MASIH:`) tiap 6 jam selama belum selesai |
| `PULIH` | Gangguan sudah hilang |
| Kode di kurung siku | Cari di bagian 3 |

Waktu selalu WIB.

## 3. Arti tiap kode dan langkah pertama

Semua perintah di server, sebagai `ops`. Singkatan untuk satu instance (ganti `staging`
dengan `prod` bila perlu):

```bash
dc() { sudo docker compose --env-file /opt/n8n-TE/infra/instance/staging.conf -f /opt/n8n-TE/infra/docker-compose.yml "$@"; }
```

### [DISK] Disk di atas 80%

Disk dipakai bersama oleh produksi, staging, dan sistem. Kalau penuh, database berhenti
menerima tulisan.

```bash
df -h / && sudo docker system df && sudo du -xh --max-depth=1 /var 2>/dev/null | sort -h | tail -n 8
```

Yang aman dibersihkan: image lama (`sudo docker image prune -a`) dan log sistem lama
(`sudo journalctl --vacuum-size=500M`). **Jangan** menjalankan `docker system prune
--volumes` atau menghapus isi `/var/lib/docker/volumes`: di sana database kedua instance.

`/var/backups/integrasi` yang membesar berarti unggahan ke Drive gagal (alert `[BACKUP]`).
Perbaiki unggahannya dan jalankan `backup.sh`; berkas lama lalu dibersihkan sendiri. Jangan
menghapusnya dengan tangan sebelum sampai ke Drive.

### [RAM] RAM di atas 85% selama 10 menit

```bash
free -h && sudo docker stats --no-stream
```

Cari container yang jauh di atas biasanya. Di editor, tab **Executions** menunjukkan
workflow yang sedang atau baru berjalan. Kalau satu instance macet, muat ulang n8n-nya
(webhook instance itu terputus sebentar): `dc restart n8n`.

### [CONTAINER] Container berhenti, tidak sehat, hilang, atau restart berulang

```bash
sudo docker ps -a --format 'table {{.Names}}\t{{.Status}}'
```

```bash
dc logs --tail 100 n8n
```

Menjalankan lagi (juga memeriksa), sesuai label di pesan.

Staging:

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik staging
```

Produksi:

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik prod
```

Caddy (`edge/caddy`):

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik edge
```

- `kehabisan memori`: container melewati batas RAM-nya. Lihat bagian [RAM].
- Kalau yang kehabisan memori atau restart berulang `edge-caddy-1`: kemungkinan banjir
  sambungan. Cara mencari dan memblokir sumbernya ada di
  [runbook 02](02-deploy-stack.md#kalau-bermasalah).
- Staging yang sengaja dihentikan (misalnya saat uji restore) memang memicu alert ini.
- Alert singkat yang langsung diikuti `PULIH` saat sedang `naik` itu wajar.

### [SERTIFIKAT] Sertifikat HTTPS hampir habis atau tidak terbaca

Caddy memperbarui sertifikat sendiri sekitar 30 hari sebelum habis, jadi sisa di bawah 14
hari berarti pembaruan gagal.

```bash
sudo docker compose -f /opt/n8n-TE/infra/docker-compose.edge.yml logs --tail 100 caddy
```

Periksa: record DNS A masih menunjuk ke server, port 80 dan 443 terbuka (`sudo ufw
status`), dan jam server benar (`date`).

### [DB] Database tidak bisa diperiksa

Kalau Integration DB mati atau hak `integ_app` hilang, router menjawab 500 dan n8n tidak
bisa mengirim alert.

```bash
dc logs --tail 100 postgres
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh periksa
```

`periksa` menunjukkan hak atau tabel mana yang berubah. Cek juga bagian [DISK].

Alert hanya memuat kode. Teks galat aslinya ada di journal server (bisa memuat data pribadi:
**jangan** disalin ke grup atau PR):

```bash
sudo journalctl -t integrasi-monitor -n 100 --no-pager | grep 'galat database'
```

### [ALERT-GAGAL] Alert dari n8n gagal terkirim

Isi pesannya adalah alert yang tadinya tidak sampai. **Tangani menurut isinya** (bagian 4).
Kalau terus berulang: token bot atau chat ID di n8n salah, atau bot dikeluarkan dari grup.
Lihat eksekusi `00-error-handler` di editor.

### [ROUTER] Eksekusi router galat

Galat router sebelum tanda tangan terbukti tidak dikirim satu per satu (D-14); yang dikirim
hanya jumlahnya, paling sering sekali per jam. Di editor instance itu, buka **Executions**,
saring status galat.

| Yang terlihat | Artinya |
| --- | --- |
| Sesekali, di node `Webhook` | Pengirim memutus unggahan. Abaikan |
| Banyak, di node `Webhook` | Ada yang membanjiri dengan unggahan terputus. Lihat log akses Caddy. Sejak B0-3, satu IP paling banyak 10 permintaan per 10 detik per instance (D-87); kelebihannya dijawab 429 ([runbook 02](02-deploy-stack.md)) |
| Di `lib-fms1-verify` atau node database | Pemeriksaan tanda tangan gagal, pengirim sah ikut ditolak 500. Periksa [DB] |
| Sekali, sesudah impor workflow | `lib-router` sedang diganti saat permintaan datang |

### [FAIL2BAN] Alamat IP diblokir

SSH: blokir bawaan fail2ban. Web (`integrasi-web`): 20 jawaban 401 dalam 10 menit, diblokir 1
jam (D-14). Blokir SSH datang sering dari pemindai internet; tidak perlu tindakan.

Alert hanya menulis sebagian alamat, dan blokir web ditulis di atas blokir SSH. Daftar lengkap (jangan disalin keluar server):

```bash
sudo fail2ban-client status integrasi-web
```

```bash
sudo fail2ban-client status sshd
```

Kalau yang diblokir adalah sistem sendiri (misalnya Web utama dengan rahasia atau jam yang
salah), perbaiki sebabnya dulu, lalu buka blokirnya (D-37):

```bash
read -rp 'Alamat IP: ' IP && sudo fail2ban-client set integrasi-web unbanip "$IP"
```

### [BACKUP] Backup gagal

Arti tiap pesan dan langkahnya ada di [runbook 03](03-backup-restore.md) bagian 8. Selama
belum berhasil lagi, ringkasan harian menyebut kapan backup terakhir.

### [DRIFT] Workflow produksi berbeda dari main

Langkahnya ada di [runbook 04](04-promosi-workflow.md), bagian "Alert drift". Ini pengingat
harian: berhenti sendiri begitu produksi sama lagi dengan `main`.

### [DOCKER] Docker tidak menjawab

Kedua instance dan Caddy kemungkinan ikut mati.

```bash
sudo systemctl status docker --no-pager; sudo journalctl -u docker -n 50 --no-pager
```

```bash
sudo systemctl restart docker
```

### Pemantau eksternal merah (D-18)

Ini satu-satunya alert yang sampai saat seluruh server mati.

1. Lihat apakah satu alamat yang merah atau keduanya.
2. Coba masuk lewat SSH sebagai `ops`. Kalau tidak bisa, periksa status VPS di panel
   penyedia; pakai konsol atau reboot dari sana, dan hubungi penyedia bila perlu.
3. Kalau bisa masuk:

```bash
sudo docker ps -a --format 'table {{.Names}}\t{{.Status}}'
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh periksa
```

4. Ikuti [DOCKER], [CONTAINER], atau [DB] sesuai yang gagal. Kalau semua lolos, periksa
   record DNS, `sudo ufw status`, dan log Caddy (lihat [SERTIFIKAT]).

## 4. Alert dari n8n

Bentuk pesan (D-51a). Alert tidak memuat pesan galat mentah, potongan isi event, atau data
pribadi:

```
[STAGING] GAGAL
Workflow: 99-template-consumer
Jenis event: test.ping
Event: 01J8Z3K5M2N4P6Q8R0S2T4V6W8
Kode galat: UJI_SIMULASI
Kejadian: 3
```

`Event` hanya muncul bila galatnya terikat pada satu event. `Kejadian` adalah alert sejenis
sejak pesan sebelumnya, termasuk yang diredam (paling banyak satu pesan per 15 menit). Alert
dari staging diawali `[STAGING]`.

| Kepala pesan | Arti | Langkah pertama |
| --- | --- | --- |
| `GAGAL` | Satu workflow atau konsumen gagal. Event masih akan dicoba ulang | Lihat kode galatnya di bawah, lalu pesan lengkapnya ("Melihat pesan lengkap") |
| `PERLU TINDAKAN` | Konsumen gagal sampai jatah percobaan habis (`dead`) | Perbaiki sebabnya, lalu proses ulang |
| `[DEAD]` | Eksekusi konsumen berhenti tanpa hasil (n8n mati, kehabisan memori, atau dihentikan) sampai jatah percobaan habis. Event tidak diambil lagi dengan sendirinya. Satu pesan per event | Cari sebabnya dulu (memori, isi event yang tidak biasa), baru proses ulang |
| `INFO` | Jenis event tidak dikenal, ditandai `skipped` | Pastikan pengirim memang boleh mengirim jenis itu |
| `RINGKASAN` | Ringkasan harian 07.00 WIB | Tindak lanjuti kalau ada `dead` |

### Kode galat

Daftarnya ada di satu tempat: node "Susun alert" di `workflows/00-error-handler.json`. Alert
server `[DB]` memakai sebagian kode yang sama, ditambah `KONTAINER`.

| Kode | Arti |
| --- | --- |
| `KLAIM_BASI` | Eksekusi konsumen berhenti tanpa hasil sampai jatah habis |
| `KONSUMEN_TIDAK_JALAN` | Dispatcher atau retry tidak bisa menjalankan konsumen, atau konsumennya galat di luar node pekerjaan |
| `SIMPAN_GAGAL` | Router gagal menyimpan event (pengirim dijawab 500 dan akan mengulang) |
| `JENIS_TIDAK_DIKENAL` | Tidak ada konsumen untuk jenis event itu |
| `ISI_HILANG` | Badan event sudah tidak tersimpan |
| `UJI_SIMULASI` | Kegagalan buatan dari skrip uji |
| `KONFIG_SALAH` | Baris `config` yang dibutuhkan tidak ada atau salah |
| `ALERT_GAGAL_KIRIM` | Telegram menolak atau tidak menjawab saat `00-error-handler` mengirim alert. Alert yang tidak sampai menyusul lewat `[ALERT-GAGAL]`: isinya paling banyak 5 yang tertua, sisanya hanya terhitung dan tercatat di `alert_log` |
| `TIMEOUT`, `SAMBUNGAN` | Tujuan tidak menjawab tepat waktu, atau tidak bisa dihubungi |
| `HTTP_nnn` | Tujuan menjawab dengan kode HTTP itu |
| `AKSES_DITOLAK` | Password, token, atau hak ditolak |
| `DB_GANDA`, `DB_BATASAN`, `DB_FORMAT` | Database menolak data: ganda, melanggar batasan, atau format salah |
| `TIDAK_DITEMUKAN` | Tabel, workflow, atau data yang dicari tidak ada |
| `MEMORI` | Kehabisan memori, atau n8n mati di tengah eksekusi (n8n menyebut semua crash "possible out-of-memory") |
| `KONTAINER` | Container database tidak jalan (hanya `[DB]`) |
| `UNKNOWN` | Belum ada di daftar. Baca pesan lengkapnya (untuk alert `[DB]`: journal server, bagian [DB]) |

### Melihat pesan lengkap

Di server (lewat SSH). Pesan mentah bisa memuat data pribadi: **jangan** disalin ke grup,
chat, atau PR.

```bash
cd /opt/n8n-TE
```

Pilih instance: `staging` atau `prod`.

```bash
read -rp 'Instance (staging/prod): ' INSTANCE && dc() { sudo docker compose --env-file "/opt/n8n-TE/infra/instance/$INSTANCE.conf" -f /opt/n8n-TE/infra/docker-compose.yml "$@"; }
```

```bash
dc exec -T postgres psql -U integ_app -d integration -X -x -c "select id, consumer, event_id, status, attempts, created_at, error as pesan from failed_events order by id desc limit 10"
```

Baris `resolved` (pulih lewat retry) ikut tampil, karena alertnya sudah terkirim.

Sesudah barisnya berumur 90 hari, `00-housekeeping` (03.00 WIB) mengganti pesan utuh dengan
bentuk tersaring (D-80): email, deretan angka, isi `=(...)`, dan kutipan panjang berkutip ganda
disamarkan, dipotong 300 karakter. Galat yang berulang pada baris lama menulis pesan utuh lagi,
dan disaring pada putaran 03.00 berikutnya.

Bentuk tersaring **bukan data anonim**: nama orang, kutipan pendek, dan teks berkutip tunggal
atau kutip lengkung masih terbaca. Perlakukan tetap sebagai data pribadi.

### Memproses ulang event `dead`

Satu-satunya cara event `dead` diproses lagi. Dijalankan pemilik atau admin, dan tercatat di
kolom `note`. Perbaiki sebabnya lebih dulu; konsumennya harus `live`. Hitungan percobaan tidak
mulai dari nol: satu kegagalan atau satu eksekusi mati lagi langsung `dead` lagi.

Siapkan `dc` seperti di atas, lalu lihat barisnya. Kalau event dari alert `[DEAD]` tidak ada di
daftar ini, eksekusinya yang lambat ternyata selesai dan menutupnya sendiri: jangan diproses
ulang.

```bash
dc exec -T postgres psql -U integ_app -d integration -X -c "select id, event_id, consumer, attempts, left(error, 300) as pesan, note from failed_events where status = 'dead' and event_id is not null order by id"
```

Kembalikan satu baris ke antrean. Catatannya wajib: siapa, dan apa yang diperbaiki, tanpa data
pribadi.

```bash
read -rp 'ID baris failed_events: ' ID && read -rp 'Catatan: ' CATATAN && echo "select * from proses_ulang_dead(:'id'::bigint, :'catatan')" | dc exec -T postgres psql -U integ_owner -d integration -X -v ON_ERROR_STOP=1 -v id="$ID" -v catatan="$CATATAN"
```

Retry mengambilnya paling lambat 15 menit kemudian. Baris galat workflow (tanpa `event_id`)
tidak bisa diproses ulang; tidak ada event yang menunggu.

## 5. Kalau tidak ada alert sama sekali

Diam bisa berarti sehat, bisa juga pemantauan mati. `deploy.sh periksa` memastikan cron
jalan dan berkas Telegram terbaca, tetapi **tidak mengirim apa pun**. Untuk membuktikan
pesannya sampai:

```bash
sudo bash /opt/n8n-TE/infra/scripts/kirim-telegram.sh uji
```

Grup harus menerima pesan `[SERVER] UJI alert dari server`.
Pemeriksaan cepat:

Kapan cron terakhir menjalankannya (harus kurang dari 15 menit yang lalu):

```bash
sudo journalctl -u cron -n 5 --no-pager | grep integrasi-monitor
```

Galat dari monitor (kosong berarti tidak ada):

```bash
sudo journalctl -t integrasi-monitor -n 20 --no-pager
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/monitor.sh --cetak
```

`--cetak` menampilkan apa yang akan dikirim tanpa mengirim.

Menguji alur alert tanpa merusak apa pun (ambang sementara, berlabel `[UJI]`):

```bash
sudo bash /opt/n8n-TE/infra/scripts/monitor.sh --disk 1
```

Gangguan lain yang sedang ada ikut terkirim di pesan uji itu.

## 6. Bukti untuk PR

1. Tangkapan layar Telegram: alert uji dari n8n staging (runbook 06 langkah 6, skenario
   sub-workflow yang digagalkan).
2. Tangkapan layar alert disk dari `sudo bash /opt/n8n-TE/infra/scripts/monitor.sh --disk 1`.
3. Matikan n8n staging, tunggu paling lama 5 menit sampai alert `[CONTAINER]` masuk,
   tangkap layar, lalu nyalakan lagi (menyusul pesan `PULIH`):

```bash
sudo docker compose --env-file /opt/n8n-TE/infra/instance/staging.conf -f /opt/n8n-TE/infra/docker-compose.yml stop n8n
```

```bash
sudo docker compose --env-file /opt/n8n-TE/infra/instance/staging.conf -f /opt/n8n-TE/infra/docker-compose.yml start n8n
```

4. Alert blokir fail2ban, memakai alamat contoh yang bukan milik siapa pun:

```bash
sudo fail2ban-client set integrasi-web banip 192.0.2.2 && sleep 20 && sudo fail2ban-client set integrasi-web unbanip 192.0.2.2
```

5. Keluaran `deploy.sh periksa`.
6. Satu kalimat: dua pemeriksaan di pemantau eksternal sudah aktif.

Tutup nama anggota grup di tangkapan layar.

## 7. Mematikan dan membatalkan

Mematikan pemantauan server (cron):

```bash
sudo rm /etc/cron.d/integrasi-monitor
```

Menyalakannya lagi: `sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik`.

Mematikan alert blokir, SSH dan web sekaligus (blokirnya sendiri tetap berjalan), misalnya
saat pemindai membanjiri grup:

```bash
sudo touch /etc/integrasi/alert-blokir.mati
```

Menyalakannya lagi:

```bash
sudo rm /etc/integrasi/alert-blokir.mati
```

Sebelum server dikembalikan ke commit sebelum F0-7, cabut dulu semuanya, karena skripnya
tidak ada di commit lama. Berkas jail dihapus bersama berkas action-nya: jail yang menunjuk
action yang hilang membuat seluruh fail2ban gagal start, jail SSH ikut.

```bash
sudo rm -f /etc/cron.d/integrasi-monitor /usr/local/sbin/integrasi-monitor /usr/local/sbin/integrasi-alert-blokir /etc/fail2ban/jail.d/zz-integrasi-alert.local /etc/fail2ban/action.d/integrasi-alert.conf && sudo systemctl restart fail2ban
```
