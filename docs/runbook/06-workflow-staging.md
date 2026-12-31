# Runbook 06: Workflow dasar dan autentikasi di staging (paket F0-6)

Untuk pemilik atau admin. Workflow hanya dipasang di **staging** (D-50). Jangan jalankan
bagian 3 sampai 6 di produksi.

Urutannya penting: **kredensial dibuat dulu, baru workflow diimpor.** n8n mencocokkan
kredensial berdasarkan nama pada saat impor.

Yang tidak boleh ditempel ke PR, chat, atau repo: token bot, chat ID, password database,
dan key ID.

## Siapkan

- Server sudah di F0-5 dan akun owner sudah ada di kedua instance (runbook 02).
- Grup Telegram "Integrasi Trilogika" sudah berisi bot @TrilogikaAlert_bot, dan token bot
  ada di password manager.
- Komputer admin bisa membuka SSH tunnel ke editor (runbook 02 langkah 5).

## 1. Perbarui server

`<COMMIT-YANG-DIAUDIT>` adalah commit yang dinyatakan layak di `docs/audit/AUDIT-F0-6.md`.

```bash
sudo git -C /opt/n8n-TE fetch origin && sudo git -C /opt/n8n-TE checkout --detach <COMMIT-YANG-DIAUDIT>
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh periksa
```

`naik` menjalankan migrasi 0003 dan 0004 di kedua instance dan membuat ulang n8n, jadi
webhook terputus sekitar satu sampai dua menit. Keluaran `periksa` aman ditempel ke PR.

Sesudah `naik`, buka editor **produksi** (`http://localhost:5678`) dan **staging**
(`http://127.0.0.1:5679`) lewat tunnel, lalu pastikan di keduanya: daftar workflow tampil,
halaman **Credentials** tampil, dan **Create workflow** membuka kanvas kosong yang pencarian
node-nya jalan. Ini uji editor untuk `mcp-registry` yang dimatikan (D-46). Kanvas kosong itu
tidak perlu disimpan.

Lalu masuk ke sesi shell yang memakai singkatan `dc` untuk staging. Semua perintah di bawah
memakainya. Kalau terminalnya ditutup, jalankan lagi dua baris ini.

```bash
cd /opt/n8n-TE
```

```bash
dc() { sudo docker compose --env-file /opt/n8n-TE/infra/instance/staging.conf -f /opt/n8n-TE/infra/docker-compose.yml "$@"; }
```

## 2. Ambil chat ID grup

Kirim `/start@TrilogikaAlert_bot` di grup, lalu:

```bash
read -rsp 'Token bot: ' TOKEN; echo; printf 'url="https://api.telegram.org/bot%s/getUpdates"\n' "$TOKEN" | curl -s -K - | grep -o '"chat":{"id":-[0-9]*' | sort -u; unset TOKEN
```

Angka sesudah `"id":` (diawali tanda minus) adalah chat ID. Kalau keluarannya kosong, kirim
pesan `/start@TrilogikaAlert_bot` sekali lagi lalu ulangi.

## 3. Isi kredensial di n8n staging

Buka editor staging lewat tunnel (`http://127.0.0.1:5679`), menu **Credentials**, buat dua
kredensial. **Namanya harus persis sama.**

| Nama | Jenis | Isian |
| --- | --- | --- |
| `integ_app (Integration DB)` | Postgres | Host `postgres`, Port `5432`, Database `integration`, User `integ_app`, Password: isi berkas di bawah, SSL `Disable` |
| `Telegram Integrasi` | Telegram API | Access Token: token bot. Base URL biarkan |

Password `integ_app` staging (tampil di layar kamu saja, jangan disalin ke tempat lain):

```bash
sudo cat /etc/integrasi/staging/db_integ_app_password; echo
```

Simpan chat ID ke database:

```bash
read -rp 'Chat ID: ' CHAT; [ -n "$CHAT" ] && echo "insert into config (key, env, value, updated_by) values ('alert.telegram_chat_id', 'staging', to_jsonb(:'chat'::text), 'pemilik') on conflict (key, env) do update set value = excluded.value, updated_at = now(), updated_by = 'pemilik';" | dc exec -T postgres psql -U integ_app -d integration -X -q -v ON_ERROR_STOP=1 -v chat="$CHAT"; unset CHAT
```

Kalau tidak ada yang diketik, perintah itu tidak menyimpan apa pun.

## 4. Pasang workflow di staging

Skrip impor memeriksa kredensial, mengimpor, mengaktifkan sesuai `manifest.json`, lalu
membuktikan hasilnya (alurnya di [runbook 04](04-promosi-workflow.md)). Skrip ini ada sejak
F0-9: kalau server masih di commit yang lebih lama, ambil dulu commit `main` terbaru (runbook
04 bagian 2).

```bash
sudo bash /opt/n8n-TE/infra/scripts/import-workflows.sh staging
```

Baris terakhir harus `Selesai: staging sama dengan workflows/ ...`. Lalu periksa jumlahnya.
Hasil yang benar: `17` dan `6`.

```bash
dc exec -T postgres psql -U postgres -d n8n -X -At -c 'select count(*) from workflow_entity where active' -c 'select count(*) from webhook_entity'
```

**Mengimpor ulang** (setiap ada perubahan workflow): jalankan perintah yang sama. Hanya yang
berubah yang diimpor. Kalau `GAGAL`, lihat runbook 04 bagian 3.

## 5. Buat klien uji

Dua klien: `test` untuk router uji, `web` untuk skenario sumber salah.

```bash
echo "insert into api_clients (key_id, source, scopes) select 'intk_' || encode(substring(sha256(gen_random_uuid()::text::bytea) from 1 for 10), 'hex'), s, '{events:write}' from (values ('test'), ('web')) v(s) where not exists (select 1 from api_clients c where c.source = v.s and c.active);" | dc exec -T postgres psql -U integ_app -d integration -X -v ON_ERROR_STOP=1
```

## 6. Jalankan delapan skenario uji

Supaya skenario "gagal sampai dead" tidak menunggu berjam-jam, pendekkan jadwal retry
**staging** dulu (dikembalikan di akhir):

```bash
dc exec -T postgres psql -U integ_app -d integration -X -c "update config set value = '[0, 0, 0, 0]', updated_at = now(), updated_by = 'uji F0-6' where key = 'retry.schedule_minutes' and env = 'staging'"
```

Kirim dari dalam container n8n staging, lewat alamat publik. Rahasia klien diturunkan di
container dari kunci induk, jadi tidak ada rahasia yang disalin atau dicetak:

```bash
dc exec -T n8n mkdir -p /tmp/tests && tar -C /opt/n8n-TE/tests -cf - fms1.js send-event.mjs | dc exec -T n8n tar -xf - -C /tmp/tests
```

```bash
dc exec -T -e INTEG_KEY_ID="$(dc exec -T postgres psql -U integ_app -d integration -Atc "select key_id from api_clients where source = 'test' and active limit 1")" -e INTEG_KEY_ID_WEB="$(dc exec -T postgres psql -U integ_app -d integration -Atc "select key_id from api_clients where source = 'web' and active limit 1")" n8n node /tmp/tests/send-event.mjs https://n8n-staging.trilogikaedutama.id
```

Baris terakhir harus `HASIL: semua skenario sesuai`. Keluarannya aman ditempel ke PR.
Kalau yang muncul galat sambungan (server tidak bisa menghubungi alamatnya sendiri), ganti
alamat di ujung perintah dengan `http://127.0.0.1:5678`, dan sebutkan itu di PR.

Tiap putaran menghasilkan beberapa jawaban 401. Karena dikirim dari container di server
sendiri, Caddy mencatatnya sebagai alamat gateway Docker yang diabaikan fail2ban, jadi uji
ini tidak memblokir siapa pun. Blokir sesudah 20 jawaban 401 hanya berlaku untuk pengirim
dari luar server; cara melihat dan membukanya ada di runbook 02 ("Melihat dan membuka
blokir").

Sampai di sini di grup Telegram ada alert `[STAGING] GAGAL` dari `99-template-consumer`.

### Gagal berulang sampai `dead`

Di editor staging, buka workflow `00-retry-failed`, tunggu kanvas selesai dimuat, lalu klik
tombol **Execute** di bawah kanvas **empat kali** dengan jeda sekitar 5 detik. Lalu:

```bash
dc exec -T postgres psql -U integ_app -d integration -X -c "select id, consumer, status, attempts, left(error, 60) as error from failed_events order by id desc limit 3"
```

Hasil yang benar: `dead` dengan `attempts` 5, dan di grup ada `[STAGING] PERLU TINDAKAN`.
Kalau `attempts` masih di bawah 5 (ada klik yang tidak terdaftar), klik lagi sampai `dead`.

### Badan separuh (D-39)

Baris `D-39a`, `D-39b`, dan `D-39c` di keluaran skrip adalah buktinya. Pastikan event
`D-39a` memang tidak tersimpan (ganti `<ID>` dengan ID di baris `event D-39a`). Hasilnya `0`:

```bash
dc exec -T postgres psql -U integ_app -d integration -X -Atc "select count(*) from event_inbox where event_id = '<ID>'"
```

### Rapikan sesudah uji

Kembalikan jadwal retry:

```bash
dc exec -T postgres psql -U integ_app -d integration -X -c "update config set value = '[15, 60, 240, 720]', updated_at = now(), updated_by = 'uji F0-6' where key = 'retry.schedule_minutes' and env = 'staging'"
```

Tandai baris uji sudah ditangani (tidak dihapus), supaya tidak muncul terus di ringkasan:

```bash
dc exec -T postgres psql -U integ_app -d integration -X -c "update failed_events set status = 'resolved', resolved_at = now(), resolved_by = 'pemilik', note = 'uji F0-6' where status = 'dead' and consumer = '99-template-consumer'"
```

Terakhir, di editor staging jalankan `00-daily-summary` sekali (tombol **Execute**):
di grup harus muncul `[STAGING] RINGKASAN` berisi angka saja.

## Uji batas amplop dan angka besar (B0-1)

### Pasang di staging (di server)

`<COMMIT>` adalah commit yang diaudit. Caddy satu untuk staging dan produksi, jadi batas baru
di pintu masuk **langsung berlaku juga di produksi**, dan webhook terputus sebentar.

```bash
sudo git -C /opt/n8n-TE fetch origin && sudo git -C /opt/n8n-TE checkout --detach <COMMIT>
```

Perbarui Caddy dulu. Baris `GAGAL` soal **migrasi dan hak** (prod dan staging) wajar, karena
database belum dimigrasi:

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik edge
```

Lalu migrasi staging. Yang ini harus `HASIL: semua pemeriksaan lolos`:

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik staging
```

Terakhir pasang workflow-nya; baris terakhir harus `Selesai: staging sama dengan workflows/ ...`:

```bash
sudo bash /opt/n8n-TE/infra/scripts/import-workflows.sh staging
```

Produksi tetap memakai workflow lama sampai PR di-merge ([runbook 04](04-promosi-workflow.md)).

### Jalankan uji dari laptop

Dari **laptop**, jadi ikut melewati Caddy. Butuh Node 20 atau lebih baru
(`winget install OpenJS.NodeJS.LTS`).

Di server, ambil key id klien `test` dan turunkan rahasianya. Keduanya tampil di layar kamu
saja; jangan ditempel ke PR atau chat.

```bash
cd /opt/n8n-TE
```

```bash
dc() { sudo docker compose --env-file /opt/n8n-TE/infra/instance/staging.conf -f /opt/n8n-TE/infra/docker-compose.yml "$@"; }
```

```bash
KID=$(dc exec -T postgres psql -U integ_app -d integration -Atc "select key_id from api_clients where source = 'test' and active limit 1"); VER=$(dc exec -T postgres psql -U integ_app -d integration -Atc "select secret_version from api_clients where source = 'test' and active limit 1"); echo "$KID"; dc exec -T -e KID="$KID" -e VER="$VER" n8n node -e 'const c=require("crypto");console.log("ints_"+c.createHmac("sha256",process.env.INTEGRATION_MASTER_KEY).update("integ-api-secret:v1:"+process.env.KID+":"+process.env.VER).digest("base64url"))'
```

Di laptop (PowerShell), ganti `<COMMIT>` dengan commit yang diuji:

```powershell
mkdir uji-b0; cd uji-b0
curl.exe -fsSLO https://raw.githubusercontent.com/fawwazchaidir-bit/n8n-TE/<COMMIT>/tests/uji-b0-1.mjs
curl.exe -fsSLO https://raw.githubusercontent.com/fawwazchaidir-bit/n8n-TE/<COMMIT>/tests/fms1.js
```

```powershell
$env:INTEG_KEY_ID = Read-Host 'Key ID'
$s = Read-Host -AsSecureString 'Rahasia'; $env:INTEG_SECRET = [System.Net.NetworkCredential]::new('', $s).Password
node uji-b0-1.mjs https://n8n-staging.trilogikaedutama.id
Remove-Item Env:INTEG_KEY_ID, Env:INTEG_SECRET
```

Baris terakhir harus `HASIL: semua kasus sesuai`. Keluarannya tidak memuat rahasia atau IP,
jadi aman ditempel ke PR. Tiap putaran menghasilkan satu jawaban 401.

Lalu lihat hitungan penolakannya di server (harus `NUMBER_TOO_LARGE`, 3 per putaran):

```bash
dc exec -T postgres psql -U integ_app -d integration -X -c "select code, source, sum(jumlah) from rejection_counts group by 1, 2 order by 1, 2"
```

## Bukti untuk PR

1. Keluaran `periksa` (bagian 1).
2. Hasil `17` dan `6` (bagian 4).
3. Keluaran `send-event.mjs` dan tabel `failed_events` (bagian 6).
4. Isi alert di grup, disalin sebagai teks (tanpa nama anggota grup).
5. Satu kalimat: editor staging dan produksi terbuka normal (bagian 1, D-46).

## Mematikan dan membatalkan

Mematikan satu router (jawaban 503, tanpa restart):

```bash
dc exec -T postgres psql -U integ_app -d integration -X -c "update config set value = '\"off\"', updated_at = now(), updated_by = 'pemilik' where key = 'mode.00-router-test' and env = 'staging'"
```

Mematikan semua workflow staging (event berhenti diterima):

```bash
dc exec -T n8n n8n unpublish:workflow --all
```

n8n yang sedang berjalan baru menerapkannya sekitar 30 detik kemudian; sebelum itu event
masih diterima. Tunggu, lalu periksa. Hasil yang benar: `0` dan `0`.

```bash
dc exec -T postgres psql -U postgres -d n8n -X -At -c 'select count(*) from workflow_entity where active' -c 'select count(*) from webhook_entity'
```

Membatalkan F0-6: **matikan semua workflow dulu** (perintah di atas), baru kembali ke commit
sebelumnya (tercatat di baris pertama keluaran `periksa` F0-5) dan jalankan `naik`:

```bash
sudo git -C /opt/n8n-TE checkout --detach <COMMIT-SEBELUMNYA>
```

```bash
sudo bash /opt/n8n-TE/infra/scripts/deploy.sh naik
```

Migrasi 0003 dan 0004 dibiarkan: isinya menambah kolom dan fungsi, mempersempit hak
`UPDATE` di `event_inbox`, serta menghapus baris `mode` workflow sistem yang memang tidak
dipakai. Data tidak dihapus. Di commit lama, `naik` mencetak `PERHATIAN: tercatat di database
tetapi berkasnya tidak ada` untuk 0003 dan 0004; itu yang diharapkan.

## Kalau bermasalah

| Gejala | Periksa |
| --- | --- |
| Impor menolak: `Buat dulu di editor ...` | Nama kredensial harus persis. Buat, lalu jalankan impor lagi |
| Router menjawab 500 | Editor, tab **Executions** workflow router. Biasanya password `integ_app` salah. Galat router sebelum tanda tangan terbukti memang tidak memicu alert (D-14) |
| Alert `event gagal disimpan` | Integration DB menolak penyimpanan; sebabnya ada di alert. Pengirim dijawab 500 dan mengirim ulang |
| Alert tidak masuk | `alert.telegram_chat_id` terisi? Bot masih anggota grup? Lihat eksekusi `00-error-handler` |
| Alert yang sama tidak terkirim lagi | Memang begitu: kejadian sama dalam 15 menit hanya dihitung |
| Alert `alert gagal dikirim ke Telegram` | Telegram tidak bisa dihubungi atau token salah. Kejadian berikutnya tetap dikirim |
| Ringkasan menghitung `sistem: dead` | Galat workflow yang belum ditandai selesai. Sesudah diperbaiki, jalankan perintah di bawah |
| 403 di semua permintaan uji | Klien tanpa scope `events:write`, atau key ID tertukar |
| 503 | `mode.00-router-test` staging bukan `live` |

Menandai galat workflow sudah ditangani (tidak dihapus):

```bash
dc exec -T postgres psql -U integ_app -d integration -X -c "update failed_events set status = 'resolved', resolved_at = now(), resolved_by = 'pemilik', note = 'galat workflow ditangani' where status = 'dead' and event_id is null"
```

Memproses ulang event `dead` sesudah penyebabnya diperbaiki. Konsumennya harus `live`. Hitungan
percobaan tidak mulai dari nol: satu kegagalan lagi langsung `dead`. Mengubah baris di
`event_inbox` tidak berpengaruh; yang diubah baris `failed_events`. Lihat dulu nomor barisnya:

```bash
dc exec -T postgres psql -U integ_app -d integration -X -c "select id, event_id, consumer, attempts, error from failed_events where status = 'dead' and event_id is not null order by id"
```

Lalu kembalikan satu baris ke antrean. Retry mengambilnya paling lambat 15 menit kemudian:

```bash
read -rp 'ID baris failed_events: ' ID && echo "update failed_events set status = 'pending', next_attempt_at = now(), note = 'proses ulang' where id = :'id'::bigint and status = 'dead' returning id, event_id" | dc exec -T postgres psql -U integ_app -d integration -X -v ON_ERROR_STOP=1 -v id="$ID"
```
