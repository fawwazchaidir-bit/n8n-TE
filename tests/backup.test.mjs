// Logika backup.sh, restore.sh, retensi Drive, dan baris backup di ringkasan harian (F0-8)
// diuji dengan perintah tiruan: docker, age, rclone, dan curl diganti skrip yang membaca
// keadaan dari folder uji. Jalankan: node --test tests/*.test.mjs
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { spawn, spawnSync } from 'node:child_process';
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { test } from 'node:test';
import vm from 'node:vm';
import { gunzipSync } from 'node:zlib';

const AKAR = resolve(import.meta.dirname, '..');
const SKRIP = join(AKAR, 'infra/scripts');
const TOKEN = '123456789:UJI_bukan_token_asli_000000000000000';
const PUBLIK = `age1${'q'.repeat(58)}`;

const DOCKER = `#!/usr/bin/env bash
D=\${TIRUAN:?}
printf '%s\\n' "$*" >>"$D/docker-panggilan"
semua="$*"
if [[ $1 == compose ]]; then
  [[ $semua == *"ps -q postgres"* ]] && { [[ $semua == */staging.conf* ]] && echo pg-staging || echo pg-prod; }
  exit 0
fi
if [[ $1 == volume ]]; then echo "$D/volume/\${@: -1}"; exit 0; fi
[[ $1 == exec ]] || exit 0
shift
[[ $1 == -i ]] && shift
id=$1 program=$2
db=""
while (($#)); do [[ $1 == -d ]] && db=$2; shift; done
if [[ $program == pg_dump ]]; then
  echo "DUMP $id $db"
  [[ ! -e $D/dump-gagal-$id-$db ]] || { echo 'pg_dump: koneksi putus (tiruan)' >&2; exit 1; }
  exit 0
fi
while IFS= read -r baris; do
  case $baris in
    'select pg_export_snapshot();') echo 00000003-0000001B-1 ;;
    'select count(*) from public.'*) echo 5 ;;
    'insert into backup_log'*) echo "$id $semua" >>"$D/backup_log" ;;
    '\\q') exit 0 ;;
  esac
done
`;

const AGE = `#!/usr/bin/env bash
[[ $1 == -r && $2 == age1* ]] || exit 2
echo AGE-TIRUAN
cat
`;

const RCLONE = `#!/usr/bin/env bash
D=\${TIRUAN:?}
printf '%s\\n' "$*" >>"$D/rclone-panggilan"
shift 2 # --config <berkas>
perintah=$1
shift
pola="" sisa=()
while (($#)); do
  case $1 in
    --include) pola=\${2#/}; shift ;;
    --ignore-existing | --one-way) ;;
    --max-depth) shift ;;
    *) sisa+=("$1") ;;
  esac
  shift
done
ke() { echo "$D/drive/\${1#*:}"; }
[[ ! -e $D/rclone-gagal ]] || { echo 'rclone: invalid_grant (tiruan)' >&2; exit 1; }
[[ ! -e $D/rclone-macet || $perintah != copy ]] || exit 124
case $perintah in
  mkdir) mkdir -p "$(ke "\${sisa[0]}")" ;;
  lsf) ls "$(ke "\${sisa[0]}")" ;;
  copy)
    tujuan=$(ke "\${sisa[1]}")
    mkdir -p "$tujuan"
    for f in "\${sisa[0]}"/$pola; do [[ -e $tujuan/\${f##*/} ]] || cp "$f" "$tujuan/"; done ;;
  check)
    tujuan=$(ke "\${sisa[1]}")
    for f in "\${sisa[0]}"/$pola; do cmp -s "$f" "$tujuan/\${f##*/}" || exit 1; done ;;
esac
`;

const CURL = `#!/usr/bin/env bash
D=\${TIRUAN:?}
konfigurasi= teks=
while (($#)); do
  case $1 in
    --config) konfigurasi=$(cat "$2"); shift ;;
    -o) keluaran=$2; shift ;;
    --data-urlencode) [[ $2 == text@- ]] && teks=$(cat); shift ;;
  esac
  shift
done
if [[ $konfigurasi == *api.telegram.org* ]]; then
  printf '%s' "$teks" >"$D/terkirim/$(printf '%03d' "$(ls "$D/terkirim" | wc -l)")"
  printf '{"ok":true}\\n200'
  exit 0
fi
[[ ! -e $D/detak-gagal ]] || exit 22
printf '%s\\n' "$konfigurasi" >>"$D/detak"
`;

const KUNCI_N8N = 'ab'.repeat(32); // fiktif

// Isi arsip volume yang benar-benar dibuat (stub age hanya menambah satu baris di depan).
function bacaArsip(berkas) {
  const tar = gunzipSync(readFileSync(berkas).subarray('AGE-TIRUAN\n'.length));
  const daftar = spawnSync('tar', ['--quoting-style=literal', '-tf', '-'], { input: tar, encoding: 'utf8' });
  assert.equal(daftar.status, 0, daftar.stderr);
  return { tar, nama: daftar.stdout.split('\n').filter((n) => n && !n.endsWith('/')).sort() };
}

// tar tiruan yang membuang satu pengecualian, seolah-olah penyaringnya rusak.
const tarTanpa = (pola) => `#!/usr/bin/env bash
sisa=()
for a; do [[ $a == ${pola} ]] || sisa+=("$a"); done
exec /usr/bin/tar "\${sisa[@]}"
`;

function lingkungan(t) {
  const d = mkdtempSync(join(tmpdir(), 'backup-'));
  t.after(() => rmSync(d, { recursive: true, force: true }));
  for (const s of ['bin', 'rahasia/staging', 'rahasia/prod', 'volume/staging_n8n_data', 'volume/prod_n8n_data', 'terkirim']) {
    mkdirSync(join(d, s), { recursive: true });
  }
  for (const [nama, isi] of Object.entries({ docker: DOCKER, age: AGE, rclone: RCLONE, curl: CURL })) {
    writeFileSync(join(d, 'bin', nama), isi);
    chmodSync(join(d, 'bin', nama), 0o755);
  }
  const tulis = (jalur, isi = '', mode = 0o600) => {
    writeFileSync(join(d, jalur), isi);
    chmodSync(join(d, jalur), mode);
  };
  tulis('rahasia/telegram.env', `TELEGRAM_BOT_TOKEN=${TOKEN}\nTELEGRAM_CHAT_ID=-100123\n`);
  tulis('rahasia/rclone.conf', '[backup]\ntype = drive\n');
  tulis('rahasia/backup.env', `BACKUP_AGE_PUBLIK=${PUBLIK}\nBACKUP_TUJUAN=backup:integrasi\nBACKUP_HEARTBEAT_URL=https://pemantau.example/detak/uji\n`);
  for (const [instance, nomor] of [['staging', 1], ['prod', 2]]) {
    tulis(`rahasia/${instance}/n8n_encryption_key`, KUNCI_N8N);
    tulis(`volume/${instance}_n8n_data/config`, `{"encryptionKey":"${KUNCI_N8N}","uji":${nomor}}`);
  }

  const env = {
    PATH: `${join(d, 'bin')}:${process.env.PATH}`,
    TIRUAN: d,
    INTEGRASI_SECRETS: join(d, 'rahasia'),
    INTEGRASI_BACKUP: join(d, 'backup'),
    INTEGRASI_LOCK_BACKUP: join(d, 'kunci'),
    INTEGRASI_RESTORE: join(d, 'restore'),
    INTEGRASI_RESTORE_CATATAN: join(d, 'catatan'),
    INTEGRASI_PULIH: join(d, 'pulih-baku'),
    INTEGRASI_TELEGRAM_ENV: join(d, 'rahasia/telegram.env'),
    INTEGRASI_JEDA_KIRIM: '0',
  };
  const jalan = (skrip, ...args) => {
    const hasil = spawnSync('bash', [join(SKRIP, skrip), ...args], { env, encoding: 'utf8', input: '', timeout: 60000 });
    const pesan = readdirSync(join(d, 'terkirim')).sort().map((f) => readFileSync(join(d, 'terkirim', f), 'utf8'));
    return { kode: hasil.status, keluar: hasil.stdout + hasil.stderr, pesan, semua: pesan.join('\n') };
  };
  const baca = (jalur) => (existsSync(join(d, jalur)) ? readFileSync(join(d, jalur), 'utf8') : '');
  const daftar = (jalur) => (existsSync(join(d, jalur)) ? readdirSync(join(d, jalur)).sort() : []);
  const unggahan = (envNama) => {
    const akar = join(d, 'drive/integrasi', envNama);
    if (!existsSync(akar)) return [];
    return readdirSync(akar, { recursive: true }).filter((f) => statSync(join(akar, f)).isFile()).sort();
  };
  return { d, env, tulis, jalan, baca, daftar, unggahan, backup: () => jalan('backup.sh') };
}

const sha = (isi) => createHash('sha256').update(isi).digest('hex');

test('backup sukses: terenkripsi, manifest cocok, diunggah, dicatat, lalu heartbeat', (t) => {
  const u = lingkungan(t);
  const h = u.backup();
  assert.equal(h.kode, 0, h.keluar);
  assert.deepEqual(h.pesan, [], 'sukses tidak mengirim alert');
  for (const envNama of ['staging', 'production']) {
    const semua = u.daftar(`backup/${envNama}`);
    assert.equal(semua.filter((f) => f.endsWith('.terunggah')).length, 1, 'penanda sudah di Drive');
    const lokal = semua.filter((f) => !f.startsWith('.'));
    assert.equal(lokal.length, 4, lokal.join());
    assert.ok(lokal.every((f) => new RegExp(`^${envNama}_\\d{4}-\\d{2}-\\d{2}T\\d{6}_(n8n\\.dump\\.age|integration\\.dump\\.age|volume\\.tar\\.gz\\.age|manifest\\.txt)$`).test(f)), lokal.join());
    const naik = u.unggahan(envNama);
    assert.equal(naik.length, 4);
    assert.match(naik[0], /^\d{4}\/\d{2}\//, 'folder env/YYYY/MM');
    const manifest = u.baca(`backup/${envNama}/${lokal.find((f) => f.endsWith('manifest.txt'))}`);
    assert.match(manifest, new RegExp(`^env ${envNama}$`, 'm'));
    assert.match(manifest, /^baris n8n\.workflow_entity 5$/m);
    assert.match(manifest, /^baris integration\.alert_log 5$/m);
    const id = envNama === 'production' ? 'pg-prod' : 'pg-staging';
    const terenkripsi = readFileSync(join(u.d, 'backup', envNama, lokal.find((f) => f.endsWith('_n8n.dump.age'))));
    assert.equal(terenkripsi.toString(), `AGE-TIRUAN\nDUMP ${id} n8n\n`, 'isi lewat age');
    const [, ukuran, shaAge, shaAsli] = manifest.match(/^berkas n8n\.dump (\d+) ([0-9a-f]{64}) ([0-9a-f]{64})$/m);
    assert.equal(Number(ukuran), terenkripsi.length);
    assert.equal(shaAge, sha(terenkripsi));
    assert.equal(shaAsli, sha(`DUMP ${id} n8n\n`));
  }
  assert.equal(u.baca('backup_log').trim().split('\n').length, 2);
  assert.match(u.baca('detak'), /^url = "https:\/\/pemantau\.example\/detak\/uji"\n$/);
  assert.match(u.baca('rclone-panggilan'), /copy --ignore-existing/);
  assert.doesNotMatch(u.baca('docker-panggilan'), /pg_dumpall|AGE-SECRET/);
});

test('arsip volume: config, salinannya, dan berkas berisi kunci enkripsi tidak ikut (D-60)', (t) => {
  const u = lingkungan(t);
  const volume = 'volume/staging_n8n_data';
  mkdirSync(join(u.d, volume, 'storage/data biner'), { recursive: true });
  // Yang tidak boleh ikut: salinan config, dan berkas apa pun yang memuat kunci.
  u.tulis(`${volume}/config.bak`, `{"encryptionKey":"${KUNCI_N8N}"}`);
  u.tulis(`${volume}/config.lama`, '{"encryptionKey":"kunci-lama-tiruan"}');
  u.tulis(`${volume}/storage/salinan [1] *.txt`, `catatan\n${KUNCI_N8N}\n`);
  u.tulis(`${volume}/storage/data biner/kunci.bin`, `\0\0${KUNCI_N8N}\0\0`);
  u.tulis(`${volume}/storage/copy `, KUNCI_N8N); // spasi di ujung nama
  u.tulis(`${volume}/storage/dua\nbaris`, KUNCI_N8N);
  u.tulis(`${volume}/storage/copy`, 'tanpa kunci');
  // Yang harus tetap ikut.
  u.tulis(`${volume}/n8nEventLog.log`, 'kejadian\n');
  u.tulis(`${volume}/storage/data biner/lampiran-1`, 'isi lampiran');
  u.tulis(`${volume}/storage/config-laporan.json`, '{}');
  const h = u.backup();
  assert.equal(h.kode, 0, h.keluar);
  const arsip = (envNama) => {
    const akar = join(u.d, 'drive/integrasi', envNama);
    const [berkas] = readdirSync(akar, { recursive: true }).filter((f) => f.endsWith('_volume.tar.gz.age'));
    return bacaArsip(join(akar, berkas));
  };
  const staging = arsip('staging');
  assert.deepEqual(staging.nama, [
    './n8nEventLog.log', './storage/config-laporan.json', './storage/copy',
    './storage/data biner/lampiran-1',
  ]);
  assert.ok(!staging.tar.includes(KUNCI_N8N), 'kunci tidak ada di isi arsip');
  assert.deepEqual(arsip('production').nama, []);
  assert.match(h.keluar, /PERHATIAN: \.\/config\.bak di volume staging memuat kunci enkripsi/);
  assert.doesNotMatch(h.keluar, /PERHATIAN: \.\/config di volume/);
  assert.ok(!h.keluar.includes(KUNCI_N8N), 'kunci tidak dicetak');
});

test('arsip volume yang masih memuat config atau kunci ditahan: alert dan tidak diunggah', (t) => {
  const salinan = (u, isi = KUNCI_N8N) => {
    u.tulis('volume/staging_n8n_data/salinan.txt', isi);
    u.tulis('bin/tar', tarTanpa('--exclude=./salinan*'), 0o755);
  };
  const stub = (u, nama, syarat, aksi) => u.tulis(`bin/${nama}`,
    `#!/usr/bin/env bash\n[[ $1 == ${syarat} ]] && { ${aksi}; }\nexec /usr/bin/${nama} "$@"\n`, 0o755);
  for (const [rusak, siapkan] of [
    // Pengecualian isi tidak jalan, ada salinan kunci dengan nama lain: tertangkap dari isi.
    ['saring isi', (u) => salinan(u)],
    // Sama, berkasnya besar dan kuncinya di awal: pemeriksaan harus membaca sampai habis.
    ['berkas besar', (u) => salinan(u, `${KUNCI_N8N}\n${'isi lampiran\n'.repeat(500000)}`)],
    // Pengecualian nama tidak jalan dan config tidak memuat kunci: tertangkap dari daftar nama.
    ['saring nama', (u) => {
      u.tulis('volume/staging_n8n_data/config', '{"uji":1}');
      u.tulis('bin/tar', tarTanpa('--exclude=./config*'), 0o755);
    }],
    // Pemeriksaan isinya sendiri gagal: tidak boleh dianggap bersih.
    ['grep galat', (u) => stub(u, 'grep', '-cF', 'cat >/dev/null; exit 2')],
    ['tr galat', (u) => stub(u, 'tr', "'\\0'", 'cat >/dev/null; exit 1')],
  ]) {
    const u = lingkungan(t);
    siapkan(u);
    const h = u.backup();
    assert.equal(h.kode, 1, `${rusak}: ${h.keluar}`);
    assert.match(h.semua, /\[STAGING\][\s\S]*Backup gagal di langkah: arsip volume n8n \[BACKUP\]/);
    assert.match(h.keluar, /arsip volume staging memuat config atau kunci enkripsi/);
    assert.ok(!existsSync(join(u.d, 'drive/integrasi/staging')), `${rusak}: tidak ada yang diunggah`);
    assert.ok(!u.daftar('backup/staging').some((f) => f.endsWith('.age')), 'arsipnya dibuang');
  }
});

test('arsip volume tidak dibuat bila kunci enkripsi tidak bisa dibaca', (t) => {
  const u = lingkungan(t);
  rmSync(join(u.d, 'rahasia/staging/n8n_encryption_key'));
  const h = u.backup();
  assert.equal(h.kode, 1);
  assert.match(h.semua, /\[STAGING\][\s\S]*arsip volume n8n \[BACKUP\]/);
  assert.ok(!existsSync(join(u.d, 'drive/integrasi/staging')));
});

test('tanpa Shared drive: tujuan "backup:" menaruh env/YYYY/MM langsung di akar remote', (t) => {
  const u = lingkungan(t);
  u.tulis('rahasia/backup.env', `BACKUP_AGE_PUBLIK=${PUBLIK}\nBACKUP_TUJUAN=backup:\nBACKUP_HEARTBEAT_URL=https://pemantau.example/detak/uji\n`);
  const h = u.backup();
  assert.equal(h.kode, 0, h.keluar);
  assert.equal(readdirSync(join(u.d, 'drive/production'), { recursive: true }).filter((f) => f.endsWith('manifest.txt')).length, 1);
});

test('pg_dump gagal: alert, tidak ada yang diunggah untuk env itu, tanpa heartbeat, env lain tetap jalan', (t) => {
  const u = lingkungan(t);
  u.tulis('dump-gagal-pg-staging-n8n');
  const h = u.backup();
  assert.equal(h.kode, 1);
  assert.equal(h.pesan.length, 1, h.semua);
  assert.match(h.pesan[0], /^\[STAGING\] ALERT server integrasi\n- Backup gagal di langkah: dump database n8n \[BACKUP\]/);
  assert.deepEqual(u.unggahan('staging'), []);
  assert.deepEqual(u.daftar('backup/staging'), [], 'sisa terpotong tidak disimpan');
  assert.equal(u.unggahan('production').length, 4);
  assert.equal(u.baca('detak'), '');
  assert.equal(u.baca('backup_log').trim().split('\n').length, 1);
});

test('unggah gagal: alert, berkas lokal disimpan, tidak dicatat sebagai berhasil', (t) => {
  const u = lingkungan(t);
  u.tulis('rclone-gagal');
  const h = u.backup();
  assert.equal(h.kode, 1);
  assert.match(h.semua, /\[PRODUKSI\] ALERT server integrasi\n- Backup gagal di langkah: unggah/);
  assert.equal(u.daftar('backup/production').length, 4);
  assert.equal(u.baca('backup_log'), '');
  assert.equal(u.baca('detak'), '');
});

test('heartbeat gagal dipanggil: alert dan kode gagal', (t) => {
  const u = lingkungan(t);
  u.tulis('detak-gagal');
  const h = u.backup();
  assert.equal(h.kode, 1);
  assert.match(h.semua, /heartbeat gagal dipanggil \[BACKUP\]/);
});

test('retensi server: 7 tanggal terbaru; set yang belum sampai ke Drive tidak pernah dibuang', (t) => {
  const u = lingkungan(t);
  mkdirSync(join(u.d, 'backup/production'), { recursive: true });
  const hari = (i) => `2026-01-${String(i).padStart(2, '0')}`;
  for (let i = 1; i <= 10; i++) u.tulis(`backup/production/production_${hari(i)}T020000_manifest.txt`, `set ${i}`);
  u.tulis('backup/production/catatan.txt', 'bukan backup');
  const tanggal = () => [...new Set(u.daftar('backup/production').filter((f) => f.startsWith('production_')).map((f) => f.slice(11, 21)))].sort();

  u.tulis('rclone-gagal');
  u.backup();
  assert.equal(tanggal().length, 11, 'unggah gagal: semua disimpan');

  rmSync(join(u.d, 'rclone-gagal'));
  const h = u.backup();
  assert.equal(h.kode, 0, h.keluar);
  const diDrive = u.unggahan('production').join('\n');
  for (let i = 1; i <= 10; i++) assert.match(diDrive, new RegExp(`2026/01/production_${hari(i)}T020000_manifest\\.txt`), 'disusulkan');
  assert.equal(tanggal().length, 7, tanggal().join());
  assert.ok(!tanggal().includes(hari(1)));
  assert.ok(u.daftar('backup/production').includes('catatan.txt'), 'nama lain tidak disentuh');
  const penanda = u.daftar('backup/production').filter((f) => f.endsWith('.terunggah'));
  assert.ok(!penanda.some((f) => f.includes(hari(1))), 'penanda ikut dibuang');
});

test('susulan yang gagal: alert dan tanpa heartbeat, backup malam ini tetap tercatat', (t) => {
  const u = lingkungan(t);
  mkdirSync(join(u.d, 'backup/production'), { recursive: true });
  mkdirSync(join(u.d, 'drive/integrasi/production/2026/01'), { recursive: true });
  u.tulis('backup/production/production_2026-01-01T020000_manifest.txt', 'asli');
  u.tulis('drive/integrasi/production/2026/01/production_2026-01-01T020000_manifest.txt', 'diubah orang');
  const h = u.backup();
  assert.equal(h.kode, 1);
  assert.match(h.semua, /\[PRODUKSI\][\s\S]*unggah susulan backup yang dulu gagal \[BACKUP\]/);
  assert.equal(u.baca('detak'), '');
  assert.equal(u.baca('backup_log').trim().split('\n').length, 2);
});

test('backup lama tetap disusulkan walau dump malam ini gagal', (t) => {
  const u = lingkungan(t);
  mkdirSync(join(u.d, 'backup/production'), { recursive: true });
  for (let i = 1; i <= 10; i++) u.tulis(`backup/production/production_2026-01-${String(i).padStart(2, '0')}T020000_manifest.txt`, `set ${i}`);
  u.tulis('dump-gagal-pg-prod-n8n');
  const h = u.backup();
  assert.equal(h.kode, 1);
  assert.match(h.semua, /\[PRODUKSI\][\s\S]*gagal di langkah: dump database n8n \[BACKUP\]/);
  assert.equal(u.unggahan('production').length, 10, 'semua set lama sampai di Drive');
  assert.equal(u.daftar('backup/production').filter((f) => !f.startsWith('.')).length, 7, 'ruang dibebaskan');
});

test('unggah yang kehabisan waktu menghentikan susulan, dump malam ini tetap dibuat', (t) => {
  const u = lingkungan(t);
  mkdirSync(join(u.d, 'backup/production'), { recursive: true });
  for (let i = 1; i <= 3; i++) u.tulis(`backup/production/production_2026-01-0${i}T020000_manifest.txt`, `set ${i}`);
  u.tulis('rclone-macet');
  const h = u.backup();
  assert.equal(h.kode, 1);
  const salinProduksi = u.baca('rclone-panggilan').split('\n').filter((b) => b.includes(' copy ') && b.includes('/production/'));
  assert.equal(salinProduksi.length, 2, 'satu susulan lalu berhenti, ditambah set malam ini');
  assert.match(h.semua, /backup lama juga belum terunggah/);
  assert.equal(u.daftar('backup/production').filter((f) => f.endsWith('_n8n.dump.age')).length, 1);
});

test('putaran sebelumnya masih berjalan: tidak ada dump, ada alert', (t) => {
  const u = lingkungan(t);
  const pemegang = spawn('flock', [join(u.d, 'kunci'), 'sleep', '30']);
  t.after(() => pemegang.kill('SIGKILL'));
  spawnSync('bash', ['-c', `for i in $(seq 100); do flock -n "$1" true || exit 0; sleep 0.05; done; exit 1`, '-', join(u.d, 'kunci')]);
  const h = u.backup();
  assert.equal(h.kode, 1);
  assert.match(h.semua, /\[SERVER\][\s\S]*putaran sebelumnya masih berjalan/);
  assert.doesNotMatch(u.baca('docker-panggilan'), /pg_dump/);
});

test('tanpa konfigurasi atau dengan kunci privat: tidak ada dump, ada alert', (t) => {
  const u = lingkungan(t);
  rmSync(join(u.d, 'rahasia/backup.env'));
  let h = u.backup();
  assert.equal(h.kode, 1);
  assert.match(h.semua, /\[SERVER\][\s\S]*Backup tidak bisa dimulai/);
  assert.doesNotMatch(u.baca('docker-panggilan'), /pg_dump/);

  u.tulis('rahasia/backup.env', `BACKUP_AGE_PUBLIK=AGE-SECRET-KEY-1${'Q'.repeat(58)}\nBACKUP_TUJUAN=backup:x\nBACKUP_HEARTBEAT_URL=https://a.example/b\n`);
  h = u.jalan('backup.sh', 'periksa');
  assert.equal(h.kode, 1);
  assert.match(h.keluar, /kunci PRIVAT/);
});

test('izin backup.env yang longgar ditolak', (t) => {
  const u = lingkungan(t);
  chmodSync(join(u.d, 'rahasia/backup.env'), 0o644);
  const h = u.jalan('backup.sh', 'periksa');
  assert.equal(h.kode, 1);
  assert.match(h.keluar, /mode 600/);
});

test('restore.sh menolak berkas terenkripsi dan berkas yang tidak cocok, sebelum menyentuh Docker', (t) => {
  const u = lingkungan(t);
  const folder = join(u.d, 'pulih');
  mkdirSync(folder);
  u.tulis('pulih/x.dump.age', 'x');
  let h = u.jalan('restore.sh', 'uji', folder);
  assert.equal(h.kode, 1);
  assert.match(h.keluar, /masih terenkripsi/);

  rmSync(join(folder, 'x.dump.age'));
  u.tulis('pulih/n8n.dump', 'DUMP');
  u.tulis('pulih/integration.dump', 'DUMP');
  u.tulis('pulih/manifest.txt', `versi 1\nenv production\nberkas n8n.dump 1 ${'0'.repeat(64)} ${sha('DUMP lain')}\nberkas integration.dump 1 ${'0'.repeat(64)} ${sha('DUMP')}\n`);
  h = u.jalan('restore.sh', 'uji', folder);
  assert.equal(h.kode, 1);
  assert.match(h.keluar, /n8n\.dump tidak cocok dengan manifest/);
  assert.equal(u.baca('docker-panggilan'), '');
});

test('uji yang berhenti di tengah lalu bersihkan: tidak ada dump polos yang tertinggal', (t) => {
  const u = lingkungan(t);
  const folder = join(u.d, 'lain');
  mkdirSync(folder);
  mkdirSync(join(u.d, 'pulih-baku'));
  u.tulis('pulih-baku/n8n.dump', 'x');
  u.tulis('lain/n8n.dump', 'DUMP');
  u.tulis('lain/integration.dump', 'DUMP');
  u.tulis('lain/manifest.txt', `versi 1\nenv production\nberkas n8n.dump 1 ${'0'.repeat(64)} ${sha('DUMP')}\nberkas integration.dump 1 ${'0'.repeat(64)} ${sha('DUMP')}\n`);
  // Kunci enkripsi kosong: uji berhenti sebelum menyentuh apa pun.
  let h = u.jalan('restore.sh', 'uji', folder);
  assert.equal(h.kode, 1);
  assert.match(h.keluar, /64 karakter heksa/);
  assert.match(h.keluar, /CATATAN dump yang belum terenkripsi masih ada di .*lain/);

  h = u.jalan('restore.sh', 'bersihkan');
  assert.equal(h.kode, 0, h.keluar);
  assert.deepEqual(u.daftar('lain'), ['manifest.txt']);
  assert.deepEqual(u.daftar('pulih-baku'), []);
  assert.ok(!existsSync(join(u.d, 'catatan')));
  assert.match(u.baca('docker-panggilan'), /down -v --remove-orphans/);
});

test('bersihkan sesudah reboot: /run kosong, tetapi staging tetap dinyalakan lagi', (t) => {
  const u = lingkungan(t);
  mkdirSync(join(u.d, 'catatan'));
  u.tulis('catatan/staging-dihentikan');
  const h = u.jalan('restore.sh', 'bersihkan');
  assert.equal(h.kode, 0, h.keluar);
  assert.match(u.baca('docker-panggilan'), /staging\.conf .* start$/m);
});

test('restore: satu jaringan tertutup, tanpa port, dan workflow dimatikan sebelum n8n', () => {
  const compose = readFileSync(join(AKAR, 'infra/docker-compose.restore.yml'), 'utf8');
  assert.doesNotMatch(compose, /^\s*ports:/m);
  assert.doesNotMatch(compose, /external:|edge/);
  assert.match(compose, /^networks:\n {2}tertutup:\n {4}internal: true\n$/m);
  assert.equal((compose.match(/networks: \[/g) || []).length, 2);
  assert.equal((compose.match(/networks: \[tertutup\]/g) || []).length, 2);
  const skrip = readFileSync(join(SKRIP, 'restore.sh'), 'utf8');
  const matikan = skrip.indexOf('restore-nonaktifkan.sql');
  assert.ok(matikan > 0 && matikan < skrip.indexOf('"$BATAS_TUNGGU" n8n'), 'SQL dulu, baru n8n');
  assert.doesNotMatch(skrip, /AGE-SECRET|age -d -i [^ ]* "\$/);
});

test('cron backup 02.00 lewat bash, dan skripnya bisa dieksekusi', () => {
  assert.match(readFileSync(join(AKAR, 'infra/cron/integrasi-backup'), 'utf8'), /^0 2 \* \* \* root bash \/usr\/local\/sbin\/integrasi-backup /m);
  for (const s of ['backup.sh', 'restore.sh']) assert.ok(statSync(join(SKRIP, s)).mode & 0o100, s);
});

// --- Retensi Google Drive (Apps Script) ------------------------------------------------

function appsScript(ujiCoba = true, berkas = []) {
  const dibuang = [];
  const konteks = {
    Logger: { log: () => {} },
    Utilities: { formatDate: () => '2026-12-26' },
    Drive: {
      Files: {
        list: ({ q }) => (q.startsWith("'ISI_ID_FOLDER_INTEGRASI'")
          ? { files: [{ id: 'sub', name: 'production', mimeType: 'application/vnd.google-apps.folder' }] }
          : { files: berkas }),
        update: (isi, id) => dibuang.push([id, isi.trashed]),
      },
    },
  };
  let sumber = readFileSync(join(AKAR, 'infra/apps-script/retensi-backup.gs'), 'utf8');
  if (!ujiCoba) sumber = sumber.replace('const UJI_COBA = true;', 'const UJI_COBA = false;');
  vm.createContext(konteks);
  vm.runInContext(sumber, konteks);
  return { konteks, dibuang };
}

const JENIS = ['n8n.dump.age', 'integration.dump.age', 'volume.tar.gz.age', 'manifest.txt'];
const hariKe = (mundur) => new Date(Date.UTC(2026, 11, 26 - mundur)).toISOString().slice(0, 10);
const satuSet = (env, tanggal, jenis = JENIS) => jenis.map((j) => ({ id: `${env}-${tanggal}-${j}`, name: `${env}_${tanggal}T020000_${j}` }));
const tanggalDari = (daftar, env) => [...new Set(daftar.filter((f) => f.name.startsWith(`${env}_`)).map((f) => f.name.split('_')[1].slice(0, 10)))].sort();

test('retensi Drive: 30 hari terakhir dan awal 12 bulan disimpan, sisanya dibuang', () => {
  const { konteks } = appsScript();
  const semua = [];
  for (let i = 0; i < 500; i++) for (const env of ['staging', 'production']) semua.push(...satuSet(env, hariKe(i)));
  const lain = [{ id: 'a', name: 'catatan penting.txt' }, ...satuSet('production', '2027-05-01')];
  const buang = konteks.pilihYangDibuang([...semua, ...lain], hariKe(0));
  const ids = new Set(buang.map((f) => f.id));
  assert.ok(!ids.has('a'));
  assert.ok(![...ids].some((i) => i.includes('2027-05-01')), 'tanggal masa depan tidak disentuh');
  const sisa = semua.filter((f) => !ids.has(f.id));
  for (const env of ['staging', 'production']) {
    const tanggal = tanggalDari(sisa, env);
    for (let i = 0; i <= 30; i++) assert.ok(tanggal.includes(hariKe(i)), `${env} ${hariKe(i)}`);
    const awal = tanggal.filter((t) => t < hariKe(30));
    assert.deepEqual(awal, ['2026-01-01', '2026-02-01', '2026-03-01', '2026-04-01', '2026-05-01', '2026-06-01',
      '2026-07-01', '2026-08-01', '2026-09-01', '2026-10-01', '2026-11-01'], env);
    assert.equal(sisa.filter((f) => f.name.startsWith(`${env}_`)).length, tanggal.length * 4, 'satu set disimpan utuh');
  }
});

test('retensi Drive: backup berhenti lama tidak menghabiskan cadangan; set tidak lengkap tidak menggeser yang utuh', () => {
  const { konteks } = appsScript();
  const lama = [];
  for (let i = 200; i < 260; i++) lama.push(...satuSet('production', hariKe(i)));
  let ids = new Set(konteks.pilihYangDibuang(lama, hariKe(0)).map((f) => f.id));
  assert.ok(tanggalDari(lama.filter((f) => !ids.has(f.id)), 'production').length >= 30);

  const separuh = [];
  for (let i = 31; i < 100; i++) separuh.push(...satuSet('production', hariKe(i), ['manifest.txt']));
  const utuh = [];
  for (let i = 100; i < 130; i++) utuh.push(...satuSet('production', hariKe(i)));
  ids = new Set(konteks.pilihYangDibuang([...separuh, ...utuh], hariKe(0)).map((f) => f.id));
  assert.ok(utuh.every((f) => !ids.has(f.id)), '30 set utuh terbaru tetap ada');
  assert.ok(separuh.every((f) => ids.has(f.id)));
});

test('retensi Drive: uji coba hanya mencatat; mode sungguhan memindah ke sampah', () => {
  const berkas = [];
  for (let i = 0; i < 90; i++) berkas.push(...satuSet('production', hariKe(i)));
  let s = appsScript(true, berkas);
  s.konteks.jalankanRetensi();
  assert.deepEqual(s.dibuang, []);
  s = appsScript(false, berkas);
  s.konteks.jalankanRetensi();
  assert.ok(s.dibuang.length > 100);
  assert.ok(s.dibuang.every(([, sampah]) => sampah === true));
});

// --- Ringkasan harian ------------------------------------------------------------------

test('ringkasan harian menyebut backup terakhir, atau bahwa tidak ada', () => {
  const wf = JSON.parse(readFileSync(join(AKAR, 'workflows/00-daily-summary.json'), 'utf8'));
  const kode = wf.nodes.find((n) => n.name === 'Susun').parameters.jsCode;
  const susun = (baris) => vm.runInNewContext(`(() => {${kode}})()`, {
    $input: { all: () => baris.map((json) => ({ json })) },
    $workflow: { name: '00-daily-summary' },
  })[0].json.pesan;
  assert.match(susun([{ backup_at: null, backup_byte: null, sumber: null }]), /tidak ada event dan tidak ada kegagalan\nbackup: belum ada yang berhasil$/);
  const baru = new Date(Date.now() - 5 * 3600000).toISOString();
  assert.match(susun([{ backup_at: baru, backup_byte: '12345678', sumber: 'web', diterima: 1, gagal: 0, dead: 0, dead_lama: 0 }]),
    /web: diterima 1, gagal 0, dead 0\nbackup terakhir \d{4}-\d{2}-\d{2} \d{2}:\d{2} WIB \(12\.3 MB\)$/);
  assert.match(susun([{ backup_at: '2026-01-01T19:00:00.000Z', backup_byte: 1, sumber: null }]), /backup: TIDAK ADA yang berhasil sejak 2026-01-02 02:00 WIB$/);
});
