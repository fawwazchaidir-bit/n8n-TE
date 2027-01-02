// Logika monitor.sh, alert-blokir.sh, dan kirim-telegram.sh (F0-7) diuji dengan perintah
// tiruan: docker, df, openssl, dan curl diganti skrip yang membaca keadaan dari folder uji.
// Jalankan: node --test tests/*.test.mjs
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { test } from 'node:test';

const AKAR = resolve(import.meta.dirname, '..');
const SKRIP = join(AKAR, 'infra/scripts');
const TOKEN = '123456789:UJI_bukan_token_asli_000000000000000';

const DOCKER = `#!/usr/bin/env bash
D=\${TIRUAN:?}
ulimit -S -f unlimited
case "$1" in
  info) echo / ;;
  version) [[ ! -e $D/docker-mati ]] || exit 1; echo 29.10.2 ;;
  ps)
    [[ ! -e $D/ps-gagal ]] || exit 1
    for a in "$@"; do
      case $a in
        label=com.docker.compose.project=*) p=\${a##*=} ;;
        label=com.docker.compose.service=*) s=\${a##*=} ;;
      esac
    done
    # Docker asli keluar 0 walau tidak ada container yang cocok.
    if [[ -e $D/c/$p-$s ]]; then echo "$p-$s"; fi ;;
  inspect)
    IFS='|' read -r status sehat kode oom ulang <"$D/c/\${@: -1}" || exit 1
    case "$3" in
      *State.Running*) [[ $status == running ]] && echo true || echo false ;;
      *) echo "$status|$sehat|$kode|$oom|$ulang" ;;
    esac ;;
  exec)
    id=$3
    while (($#)); do
      case $1 in
        -v) [[ $2 == lama=* ]] && echo "\${2#lama=}" >>"$D/lama" ; shift ;;
        -U) pengguna=$2; shift ;;
      esac
      shift
    done
    cat >"$D/sql-$id-$pengguna"
    if [[ -e $D/db-gagal-$id ]]; then
      if [[ -s $D/db-gagal-$id ]]; then cat "$D/db-gagal-$id" >&2; else echo 'psql: error: koneksi ditolak (tiruan)' >&2; fi
      exit 2
    fi
    if [[ $pengguna == integ_app ]]; then
      echo '2026-12-26 10:00:00.000000+07'
      if [[ -s $D/gagal-kirim-$id ]]; then cat "$D/gagal-kirim-$id"; else echo 0; echo; fi
    else
      cat "$D/router-$id" 2>/dev/null || printf 'WM 100 \\nSUDAH  \\n'
    fi ;;
esac
`;

const DF = `#!/usr/bin/env bash
: "\${TIRUAN:?}"
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\\n'
printf '/dev/vda1 1000 500 500 %s%% /\\n' "$(cat "$TIRUAN/disk" 2>/dev/null || echo 40)"
`;

const OPENSSL = `#!/usr/bin/env bash
: "\${TIRUAN:?}"
case "$*" in
  s_client*) [[ -e $TIRUAN/tls-mati ]] || echo SERTIFIKAT ;;
  *-checkend*) cat >/dev/null; [[ ! -e $TIRUAN/tls-hampir-habis ]] ;;
  *-enddate*) cat >/dev/null; echo 'notAfter=Jan  1 00:00:00 2027 GMT' ;;
  x509) cat ;;
esac
`;

// Mencatat pesan yang "terkirim" dan argumen curl; token hanya boleh datang lewat stdin.
const CURL = `#!/usr/bin/env bash
: "\${TIRUAN:?}"
ulimit -S -f unlimited # catatan tiruan tetap bisa ditulis walau skripnya "kehabisan disk"
printf '%s\\n' "$*" >>"$TIRUAN/argumen"
teks=
while (($#)); do
  case $1 in
    --config) konfigurasi=$(cat "$2"); shift ;;
    --data-urlencode) [[ $2 == text@- ]] && teks=$(cat); shift ;;
  esac
  shift
done
if [[ -e $TIRUAN/telegram-mati ]]; then printf 'curl: (7) gagal (tiruan)\\n\\n000'; exit 7; fi
if [[ $konfigurasi != *"/bot$(cat "$TIRUAN/token")/sendMessage"* ]]; then
  printf '{"ok":false,"description":"Unauthorized"}\\n401'; exit 0
fi
# Saat pesan blokir dikirim, catat apakah kunci putaran monitor masih dipegang.
if [[ $teks == *FAIL2BAN* ]]; then
  if flock -n "$TIRUAN/kunci" true; then echo bebas; else echo terkunci; fi >>"$TIRUAN/kunci-saat-blokir"
fi
n=$(ls "$TIRUAN/terkirim" | wc -l)
printf '%s' "$teks" >"$TIRUAN/terkirim/$(printf '%03d' "$n")"
printf '{"ok":true}\\n200'
`;

function lingkungan(t) {
  const d = mkdtempSync(join(tmpdir(), 'monitor-'));
  t.after(() => rmSync(d, { recursive: true, force: true }));
  for (const f of ['bin', 'c', 'terkirim', 'rahasia/prod', 'rahasia/staging', 'state']) {
    mkdirSync(join(d, f), { recursive: true });
  }
  for (const [nama, isi] of [['docker', DOCKER], ['df', DF], ['openssl', OPENSSL], ['curl', CURL]]) {
    writeFileSync(join(d, 'bin', nama), isi);
    chmodSync(join(d, 'bin', nama), 0o755);
  }
  writeFileSync(join(d, 'token'), TOKEN);
  writeFileSync(join(d, 'telegram.env'), `TELEGRAM_BOT_TOKEN=${TOKEN}\nTELEGRAM_CHAT_ID=-1000000000000\n`, { mode: 0o600 });
  writeFileSync(join(d, 'meminfo'), 'MemTotal: 8000000 kB\nMemAvailable: 6000000 kB\n');
  const u = {
    d,
    tulis: (f, isi = '') => writeFileSync(join(d, f), isi),
    hapus: (f) => rmSync(join(d, f), { force: true }),
    kontainer: (nama, status = 'running', sehat = 'healthy', ulang = 0, kode = 0, oom = false) =>
      writeFileSync(join(d, 'c', nama), `${status}|${sehat}|${kode}|${oom}|${ulang}\n`),
    // Menjalankan skrip dan mengembalikan pesan yang terkirim pada pemakaian ini.
    jalan(skrip, ...args) {
      const sebelum = readdirSync(join(d, 'terkirim')).length;
      // "tanpaTulis": tiap tulisan ke berkas gagal, seperti disk dan /tmp yang penuh.
      const awalan = u.tanpaTulis ? "trap '' XFSZ; ulimit -S -f 0; " : '';
      const h = spawnSync('bash', ['-c', `${awalan}exec bash "$0" "$@"`, join(SKRIP, skrip), ...args], {
        encoding: 'utf8',
        timeout: 60000,
        env: {
          PATH: `${join(d, 'bin')}:${process.env.PATH}`,
          TIRUAN: d,
          // Kalau curl tiruan terlewat, curl asli tetap tidak bisa keluar.
          https_proxy: 'http://127.0.0.1:9',
          INTEGRASI_SECRETS: join(d, 'rahasia'),
          INTEGRASI_STATE: join(d, 'state'),
          INTEGRASI_CADANGAN: join(d, 'memori'),
          INTEGRASI_LOCK: join(d, 'kunci'),
          INTEGRASI_MEMINFO: join(d, 'meminfo'),
          INTEGRASI_TELEGRAM_ENV: join(d, 'telegram.env'),
          INTEGRASI_JEDA_KIRIM: '0',
          INTEGRASI_JEDA_BLOKIR: '0',
        },
      });
      const pesan = readdirSync(join(d, 'terkirim')).sort().slice(sebelum)
        .map((f) => readFileSync(join(d, 'terkirim', f), 'utf8'));
      return { kode: h.status, keluaran: h.stdout, galat: h.stderr, pesan, semua: pesan.join('\n---\n') };
    },
    monitor: (...args) => u.jalan('monitor.sh', ...args),
    // Menggeser waktu yang tercatat ke belakang, sebagai ganti menunggu.
    mundurkan(f, detik, kolom = 0) {
      const baris = readFileSync(join(d, f), 'utf8').split('\n');
      const isi = baris[0].split(' ');
      isi[kolom] = String(Number(isi[kolom]) - detik);
      baris[0] = isi.join(' ');
      writeFileSync(join(d, f), baris.join('\n'));
    },
  };
  for (const c of ['edge-caddy', 'prod-postgres', 'prod-n8n', 'prod-runners', 'staging-postgres', 'staging-n8n', 'staging-runners']) {
    u.kontainer(c);
  }
  return u;
}

test('keadaan sehat: tidak ada pesan', (t) => {
  const u = lingkungan(t);
  const h = u.monitor();
  assert.equal(h.kode, 0, h.galat);
  assert.deepEqual(h.pesan, []);
  assert.ok(existsSync(join(u.d, 'state/terakhir')));
});

test('disk di atas 80%: sekali, diingatkan sesudah 6 jam, lalu PULIH', (t) => {
  const u = lingkungan(t);
  u.tulis('disk', '80');
  assert.deepEqual(u.monitor().pesan, [], 'tepat 80% belum di atas ambang');
  u.tulis('disk', '81');
  const h = u.monitor();
  assert.equal(h.pesan.length, 1);
  assert.match(h.pesan[0], /^\[SERVER\] ALERT server integrasi\n- Disk \/ terpakai 81% \(ambang 80%\) \[DISK\]/);
  assert.deepEqual(u.monitor().pesan, [], 'tidak diulang tiap putaran');
  u.mundurkan('state/k.disk._', 6 * 3600 + 5, 1);
  assert.match(u.monitor().semua, /MASIH: Disk \/ terpakai 81%/);
  u.tulis('disk', '40');
  assert.match(u.monitor().semua, /^\[SERVER\] PULIH server integrasi\n- PULIH: Disk \/ terpakai 40%/);
  assert.deepEqual(u.monitor().pesan, []);
});

test('disk yang bergoyang di batas tidak mengirim ALERT dan PULIH bergantian', (t) => {
  const u = lingkungan(t);
  const isi = (persen) => {
    u.tulis('disk', persen);
    return u.monitor().semua;
  };
  assert.match(isi('81'), /ALERT/);
  for (const persen of ['80', '81', '80']) assert.equal(isi(persen), '');
  assert.match(isi('79'), /PULIH: Disk \/ terpakai 79%/);
  assert.equal(isi('80'), '', 'sesudah pulih, ambang kembali di atas 80%');
});

test('docker ps gagal: satu alert, bukan "container tidak ada"', (t) => {
  const u = lingkungan(t);
  u.tulis('ps-gagal');
  const h = u.monitor();
  assert.match(h.semua, /^\[SERVER\] ALERT server integrasi\n- Docker tidak bisa memberi daftar container \[DOCKER\]/);
  assert.doesNotMatch(h.semua, /tidak ada/);
  assert.equal(h.pesan.length, 1);
  u.hapus('ps-gagal');
  assert.match(u.monitor().semua, /PULIH: Docker memberi daftar container lagi/);
});

test('Telegram mati: alert tidak hilang, dikirim di putaran berikutnya', (t) => {
  const u = lingkungan(t);
  u.tulis('disk', '90');
  u.tulis('telegram-mati');
  const h = u.monitor();
  assert.equal(h.kode, 1);
  assert.match(h.galat, /Telegram tidak menerima pesan \(kode HTTP 000\)/);
  u.hapus('telegram-mati');
  assert.match(u.monitor().semua, /Disk \/ terpakai 90%/);
});

test('gangguan yang selesai sebelum sempat terkirim tetap dilaporkan', (t) => {
  const u = lingkungan(t);
  u.tulis('disk', '90');
  u.tulis('telegram-mati');
  u.monitor();
  u.tulis('disk', '40');
  u.monitor();
  u.hapus('telegram-mati');
  assert.match(u.monitor().semua, /Alert awalnya gagal terkirim: Disk \/ terpakai 90%/);
  assert.deepEqual(u.monitor().pesan, []);
});

test('RAM di atas 85% baru dilaporkan sesudah 10 menit berturut-turut', (t) => {
  const u = lingkungan(t);
  u.tulis('meminfo', 'MemTotal: 1000000 kB\nMemAvailable: 140000 kB\n');
  assert.deepEqual(u.monitor().pesan, []);
  u.mundurkan('state/ram', 300, 0);
  u.mundurkan('state/ram', 300, 1);
  assert.deepEqual(u.monitor().pesan, [], '5 menit belum cukup');
  u.mundurkan('state/ram', 300, 0);
  assert.match(u.monitor().semua, /RAM terpakai 86% \(ambang 85% selama 10 menit\) \[RAM\]/);
});

test('RAM: jeda antar putaran lebih dari 11 menit mengulang hitungan', (t) => {
  const u = lingkungan(t);
  u.tulis('meminfo', 'MemTotal: 1000000 kB\nMemAvailable: 100000 kB\n');
  u.monitor();
  u.mundurkan('state/ram', 3600, 0);
  u.mundurkan('state/ram', 3600, 1);
  assert.deepEqual(u.monitor().pesan, []);
});

test('container staging berhenti, lalu jalan lagi', (t) => {
  const u = lingkungan(t);
  u.kontainer('staging-n8n', 'exited', 'unhealthy', 0, 137);
  const h = u.monitor();
  assert.equal(h.pesan.length, 1);
  assert.match(h.pesan[0], /^\[STAGING\] ALERT server integrasi\n- Container staging\/n8n berhenti \(status exited, kode keluar 137\) \[CONTAINER\]/);
  u.kontainer('staging-n8n', 'running', 'starting');
  assert.deepEqual(u.monitor().pesan, [], 'masih starting: belum PULIH');
  u.kontainer('staging-n8n');
  assert.match(u.monitor().semua, /^\[STAGING\] PULIH[\s\S]*Container staging\/n8n jalan dan sehat/);
});

test('container hilang atau tidak sehat di produksi', (t) => {
  const u = lingkungan(t);
  u.hapus('c/prod-runners');
  u.kontainer('prod-n8n', 'running', 'unhealthy');
  const h = u.monitor().semua;
  assert.match(h, /^\[PRODUKSI\] ALERT/);
  assert.match(h, /Container prod\/n8n tidak sehat/);
  assert.match(h, /Container prod\/runners tidak ada/);
});

test('instance yang belum dipasang tidak dilaporkan', (t) => {
  const u = lingkungan(t);
  rmSync(join(u.d, 'rahasia/staging'), { recursive: true });
  for (const c of ['staging-postgres', 'staging-n8n', 'staging-runners']) u.hapus(`c/${c}`);
  assert.deepEqual(u.monitor().pesan, []);
});

test('restart berulang: dua kali dalam 30 menit, satu kali belum', (t) => {
  const u = lingkungan(t);
  u.monitor();
  u.kontainer('prod-n8n', 'running', 'healthy', 1);
  assert.deepEqual(u.monitor().pesan, []);
  u.kontainer('prod-n8n', 'running', 'healthy', 2);
  assert.match(u.monitor().semua, /Container prod\/n8n restart berulang: 2 kali dalam 30 menit/);
});

test('Docker mati: satu alert, tanpa alert container', (t) => {
  const u = lingkungan(t);
  u.tulis('docker-mati');
  const h = u.monitor();
  assert.equal(h.pesan.length, 1);
  assert.match(h.pesan[0], /Docker tidak menjawab \[DOCKER\]/);
  assert.doesNotMatch(h.semua, /CONTAINER/);
});

test('sertifikat hampir habis dan sertifikat tak terbaca', (t) => {
  const u = lingkungan(t);
  u.tulis('tls-hampir-habis');
  const h = u.monitor().semua;
  assert.match(h, /Sertifikat HTTPS n8n\.trilogikaedutama\.id habis .*kurang dari 14 hari/);
  assert.match(h, /Sertifikat HTTPS n8n-staging\.trilogikaedutama\.id habis/);
  u.hapus('tls-hampir-habis');
  assert.match(u.monitor().semua, /PULIH: Sertifikat HTTPS n8n\.trilogikaedutama\.id sah/);
  u.tulis('tls-mati');
  assert.match(u.monitor().semua, /tidak bisa dibaca \[SERTIFIKAT\]/);
});

test('Integration DB tidak bisa diperiksa', (t) => {
  const u = lingkungan(t);
  u.tulis('db-gagal-staging-postgres');
  const h = u.monitor().semua;
  assert.match(h, /\[STAGING\] ALERT/);
  // Hanya kode galat: teks psql bisa mengutip isi baris (D-51a).
  assert.match(h, /Integration DB staging tidak bisa diperiksa: SAMBUNGAN \[DB\]/);
  assert.doesNotMatch(h, /psql|koneksi ditolak/);
  assert.doesNotMatch(h, /Integration DB prod/);
});

test('galat database diringkas jadi kode; teksnya tidak pernah dikirim', (t) => {
  const kasus = {
    'ERROR:  baris milik "Budi Contoh Fiktif" (orang@contoh.invalid) rusak\n': 'UNKNOWN',
    'psql: error: FATAL:  password authentication failed for user "Budi Contoh"\n': 'AKSES_DITOLAK',
    'ERROR:  relation "Budi Contoh" does not exist\n': 'TIDAK_DITEMUKAN',
    'ERROR:  canceling statement due to statement timeout\n': 'TIMEOUT',
    'Error response from daemon: container Budi Contoh is not running\n': 'KONTAINER',
    'server closed the connection unexpectedly\n': 'SAMBUNGAN',
    'ERROR:  canceling statement due to lock timeout\n': 'TIMEOUT',
  };
  for (const [galat, kode] of Object.entries(kasus)) {
    const u = lingkungan(t);
    u.tulis('db-gagal-staging-postgres', galat);
    const h = u.monitor();
    assert.match(h.semua, new RegExp(`Integration DB staging tidak bisa diperiksa: ${kode} \\[DB\\]`), galat);
    assert.doesNotMatch(h.semua, /Budi|Fiktif|orang@|psql:|ERROR|FATAL|daemon/, galat);
    // Baris aslinya masuk journal server.
    assert.match(h.galat, /monitor: galat database: /, galat);
  }
});

test('alert n8n yang gagal terkirim dikirim ulang sebagai teks biasa, sekali', (t) => {
  const u = lingkungan(t);
  u.tulis('gagal-kirim-staging-postgres', '1\n[STAGING] PERLU TINDAKAN\nWorkflow: a &amp; b &lt;c&gt;\n');
  u.tulis('telegram-mati');
  u.monitor();
  assert.ok(!existsSync(join(u.d, 'state/batas.alert.staging')), 'batas tidak maju kalau gagal');
  u.hapus('telegram-mati');
  const h = u.monitor();
  assert.equal(h.pesan.length, 1);
  assert.match(h.pesan[0], /1 alert dari n8n gagal terkirim ke Telegram \[ALERT-GAGAL\]/);
  assert.match(h.pesan[0], /Workflow: a & b <c>/);
  assert.equal(readFileSync(join(u.d, 'state/batas.alert.staging'), 'utf8').trim(), '2026-12-26 10:00:00.000000+07');
});

test('galat router: paling sering sekali per jam, catatan ditahan selama jeda', (t) => {
  const u = lingkungan(t);
  const catatan = () => readFileSync(join(u.d, 'state/batas.router.prod'), 'utf8');
  u.monitor();
  assert.equal(catatan(), '100\n\n');
  u.tulis('router-prod-postgres', 'GALAT 00-router-web 3\nGALAT 00-router-test 1\nWM 140 \nSUDAH 141,142 \n');
  assert.match(u.monitor().semua, /Eksekusi router galat di n8n prod: 00-router-web 3, 00-router-test 1\./);
  assert.equal(catatan(), '140\n141,142\n');
  u.tulis('router-prod-postgres', 'GALAT 00-router-web 2\nWM 160 \nSUDAH  \n');
  assert.deepEqual(u.monitor().pesan, []);
  assert.match(readFileSync(join(u.d, 'sql-prod-postgres-n8n'), 'utf8'), /^\\set wm '140'\n\\set sudah '141,142'\n/);
  assert.equal(catatan(), '140\n141,142\n', 'catatan ditahan selama jeda');
  u.mundurkan('state/kirim.router.prod', 3605);
  assert.match(u.monitor().semua, /00-router-web 2\./);
  assert.equal(catatan(), '160\n\n');
});

test('--cetak tidak mengirim dan tidak mengubah catatan', (t) => {
  const u = lingkungan(t);
  u.tulis('disk', '95');
  const h = u.monitor('--cetak');
  assert.match(h.keluaran, /Disk \/ terpakai 95%/);
  assert.deepEqual(h.pesan, []);
  assert.deepEqual(readdirSync(join(u.d, 'state')), []);
});

test('uji ambang: berlabel [UJI] dan catatan asli tidak tersentuh', (t) => {
  const u = lingkungan(t);
  const h = u.monitor('--disk', '1');
  assert.match(h.semua, /^\[SERVER\] \[UJI\] ALERT[\s\S]*Disk \/ terpakai 40% \(ambang 1%\)/);
  assert.deepEqual(readdirSync(join(u.d, 'state')), []);
  assert.equal(u.monitor('--disk').kode, 2);
  assert.equal(u.monitor('--ngawur').kode, 2);
});

test('token tidak pernah menjadi argumen curl, dan token salah tidak bocor', (t) => {
  const u = lingkungan(t);
  u.tulis('disk', '90');
  u.monitor();
  assert.doesNotMatch(readFileSync(join(u.d, 'argumen'), 'utf8'), /UJI_bukan_token_asli/);
  u.tulis('token', 'lain');
  const h = u.jalan('kirim-telegram.sh', 'uji');
  assert.equal(h.kode, 1);
  assert.match(h.galat, /kode HTTP 401\): Unauthorized/);
  assert.doesNotMatch(h.galat + h.keluaran, /UJI_bukan_token_asli/);
});

test('berkas Telegram yang bisa dibaca orang lain atau berisi aneh ditolak', (t) => {
  const u = lingkungan(t);
  chmodSync(join(u.d, 'telegram.env'), 0o644);
  assert.match(u.jalan('kirim-telegram.sh', 'periksa').galat, /mode 600/);
  chmodSync(join(u.d, 'telegram.env'), 0o600);
  u.tulis('telegram.env', 'TELEGRAM_BOT_TOKEN=1:a"\\nurl = "http://x\nTELEGRAM_CHAT_ID=-1\n');
  assert.match(u.jalan('kirim-telegram.sh', 'periksa').galat, /bentuknya salah/);
});

test('blokir fail2ban: IP disamarkan, IP uji periksa dilewati', (t) => {
  const u = lingkungan(t);
  assert.deepEqual(u.jalan('alert-blokir.sh', 'catat', 'integrasi-web', '192.0.2.1').pesan, []);
  assert.ok(existsSync(join(u.d, 'state/blokir.uji')), 'ditandai untuk deploy.sh periksa');
  assert.ok(!existsSync(join(u.d, 'state/blokir.antre')));
  const h = u.jalan('alert-blokir.sh', 'catat', 'integrasi-web', '203.0.113.57');
  assert.equal(h.pesan.length, 1, h.galat);
  assert.match(h.pesan[0], /^\[SERVER\] ALERT fail2ban memblokir 1 alamat IP \[FAIL2BAN\]/);
  assert.match(h.pesan[0], /jail integrasi-web: 203\.0\.113\.x/);
  assert.doesNotMatch(h.semua, /203\.0\.113\.57/);
  const v6 = u.jalan('alert-blokir.sh', 'catat', 'sshd', '2001:db8:abcd:12::7');
  assert.match(v6.semua, /jail sshd: 2001:db8:abcd::\/48/);
});

test('blokir fail2ban: bisa dimatikan dengan berkas saklar', (t) => {
  const u = lingkungan(t);
  u.tulis('rahasia/alert-blokir.mati', '');
  assert.deepEqual(u.jalan('alert-blokir.sh', 'catat', 'sshd', '203.0.113.9').pesan, []);
  assert.ok(!existsSync(join(u.d, 'state/blokir.antre')));
});

test('blokir fail2ban: gagal kirim disimpan, lalu dikirim bersama oleh monitor.sh', (t) => {
  const u = lingkungan(t);
  u.tulis('telegram-mati');
  assert.equal(u.jalan('alert-blokir.sh', 'catat', 'sshd', '198.51.100.9').kode, 1);
  u.jalan('alert-blokir.sh', 'catat', 'integrasi-web', '203.0.113.4');
  u.hapus('telegram-mati');
  const h = u.monitor();
  assert.equal(h.pesan.length, 1);
  assert.match(h.pesan[0], /memblokir 2 alamat IP/);
  assert.match(h.pesan[0], /203\.0\.113\.x[\s\S]*198\.51\.100\.x/, 'blokir web di atas blokir SSH');
  assert.equal(readFileSync(join(u.d, 'kunci-saat-blokir'), 'utf8').trim().split('\n').at(-1), 'bebas',
    'kunci putaran dilepas sebelum pengirim blokir dipanggil');
  assert.deepEqual(u.monitor().pesan, []);
});

test('action fail2ban dan cron memanggil skrip lewat bash, dan skripnya tetap bisa dieksekusi', () => {
  const action = readFileSync(join(SKRIP, '../fail2ban/action.d/integrasi-alert.conf'), 'utf8');
  assert.match(action, /^actionban = systemd-run .*--no-block .*\/bin\/bash \/usr\/local\/sbin\/integrasi-alert-blokir catat "<name>" "<ip>"$/m);
  assert.match(readFileSync(join(SKRIP, '../cron/integrasi-monitor'), 'utf8'), / root bash \/usr\/local\/sbin\/integrasi-monitor /);
  for (const nama of ['monitor.sh', 'alert-blokir.sh', 'kirim-telegram.sh']) {
    assert.ok(statSync(join(SKRIP, nama)).mode & 0o100, `${nama} tidak executable`);
  }
});

// ---- disk penuh (audit F0-7 m-1) ----

test('disk penuh: catatan pindah ke memori, alert tidak diulang, lalu kembali ke disk', (t) => {
  const u = lingkungan(t);
  u.tulis('disk', '90');
  assert.equal(u.monitor().pesan.length, 1);
  // Disk "penuh": berkas uji tidak bisa ditulis di folder catatan.
  mkdirSync(join(u.d, 'state/.uji'));
  u.kontainer('staging-n8n', 'exited', 'unhealthy', 0, 1);
  const h = u.monitor();
  assert.match(h.semua, /staging\/n8n berhenti/);
  assert.doesNotMatch(h.semua, /Disk/, 'catatan lama ikut dipindahkan');
  assert.match(h.galat, /tidak bisa ditulis/);
  assert.deepEqual(u.monitor().pesan, [], 'alert yang sama tidak terkirim tiap putaran');
  assert.ok(existsSync(join(u.d, 'memori/terakhir')));

  rmSync(join(u.d, 'state/.uji'), { recursive: true });
  u.tulis('disk', '40');
  u.kontainer('staging-n8n');
  const pulih = u.monitor();
  assert.match(pulih.semua, /PULIH: Disk \/ terpakai 40%/);
  assert.match(pulih.semua, /staging\/n8n jalan dan sehat/);
  assert.ok(!existsSync(join(u.d, 'memori')), 'catatan sudah kembali ke disk');
  assert.deepEqual(u.monitor().pesan, []);
});

test('tidak ada berkas yang bisa ditulis: pesan tetap terisi, tanpa sisa berkas sementara', (t) => {
  const u = lingkungan(t);
  u.monitor(); // ada catatan yang harus disalin
  u.tulis('disk', '90');
  u.tanpaTulis = true;
  const h = u.monitor();
  assert.equal(h.pesan.length, 1, h.galat);
  assert.match(h.pesan[0], /Disk \/ terpakai 90% .*\[DISK\]/);
  for (const folder of ['state', 'memori']) {
    const sisa = existsSync(join(u.d, folder)) ? readdirSync(join(u.d, folder)) : [];
    assert.deepEqual(sisa.filter((f) => f.startsWith('.tulis')), [], folder);
  }
  assert.ok(!existsSync(join(u.d, 'memori')), 'salinan setengah jadi tidak dipakai');
});

test('disk penuh: blokir fail2ban tetap dikirim lewat antrean di memori', (t) => {
  const u = lingkungan(t);
  mkdirSync(join(u.d, 'state/.uji-blokir'));
  const h = u.jalan('alert-blokir.sh', 'catat', 'sshd', '198.51.100.7');
  assert.equal(h.kode, 0, h.galat);
  assert.equal(h.pesan.length, 1);
  assert.match(h.pesan[0], /jail sshd: 198\.51\.100\.x/);
  assert.ok(existsSync(join(u.d, 'memori-blokir')));
  rmSync(join(u.d, 'state/.uji-blokir'), { recursive: true });
  // Sisa yang belum terkirim di memori ikut terkirim sesudah disk pulih.
  writeFileSync(join(u.d, 'memori-blokir/blokir.antre'), '1800000000 sshd 203.0.113.x\n');
  assert.match(u.jalan('alert-blokir.sh', 'kirim').semua, /203\.0\.113\.x/);
  assert.deepEqual(u.jalan('alert-blokir.sh', 'kirim').pesan, []);
});

test('disk penuh: antrean blokir yang sudah ada di disk ikut terkirim, sekali', (t) => {
  const u = lingkungan(t);
  // Tertahan di disk karena Telegram sempat gagal, lalu disk penuh.
  u.jalan('alert-blokir.sh', 'kirim'); // membuat folder dan berkas kunci
  u.tulis('state/blokir.antre.lock');
  u.tulis('state/blokir.kirim.lock');
  u.tulis('state/blokir.dikirim', '1800000000 sshd 203.0.113.x\n');
  u.tulis('state/blokir.antre', '1800000060 integrasi-web 198.51.100.x\n');
  mkdirSync(join(u.d, 'state/.uji-blokir'));
  const h = u.jalan('alert-blokir.sh', 'kirim');
  assert.equal(h.kode, 0, h.galat);
  assert.equal(h.pesan.length, 1, h.galat);
  assert.match(h.pesan[0], /memblokir 2 alamat IP/);
  assert.match(h.pesan[0], /203\.0\.113\.x/);
  assert.match(h.pesan[0], /198\.51\.100\.x/);
  assert.ok(!existsSync(join(u.d, 'state/blokir.dikirim')));
  assert.ok(!existsSync(join(u.d, 'state/blokir.antre')));
  assert.deepEqual(u.jalan('alert-blokir.sh', 'kirim').pesan, []);
});
