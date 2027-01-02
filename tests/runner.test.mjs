// Task runner tidak berhenti karena sepi (B0-3c, D-88).
//   node --test tests/runner.test.mjs
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { once } from 'node:events';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const baca = (f) => readFileSync(new URL(`../${f}`, import.meta.url), 'utf8');
const PENGATURAN = 'N8N_RUNNERS_AUTO_SHUTDOWN_TIMEOUT';

test('compose memberi service runners batas sepi 0', () => {
  const blok = baca('infra/docker-compose.yml').split('\n  runners:\n')[1].split('\nsecrets:\n')[0];
  assert.match(blok, new RegExp(`^      ${PENGATURAN}: "0"$`, 'm'));
});

test('periksa dan naik memanggil pemeriksaan itu untuk setiap instance yang dinilai', () => {
  assert.match(baca('infra/scripts/deploy.sh'),
    /for instance in "\$\{dinilai\[@\]\}"; do\n +cek "[^"\n]*\(D-88\)" runner_tidak_tidur "\$instance"\n/);
});

// Fungsi dari deploy.sh dijalankan apa adanya. "docker" diganti tiruan, sedangkan lingkungan
// proses dibaca dari /proc proses sungguhan.
const FUNGSI = baca('infra/scripts/deploy.sh').match(/^runner_tidak_tidur\(\) \{\n[\s\S]*?^\}$/m)?.[0];

const LAUNCHER = [1000, 500, '/usr/local/bin/task-runner-launcher javascript'];

function periksa({ lingkungan = [`${PENGATURAN}=0`], proses = [LAUNCHER], topGagal = false } = {}) {
  const skrip = `set -euo pipefail
id_container() { echo contoh; }
docker() {
  case $1 in
    inspect) printf '%s\\n' "$LINGKUNGAN" ;;
    # Urutan kolom menentukan cara daftar itu dibaca.
    top) [[ -z $TOP_GAGAL && "$*" == 'top contoh -eo pid,ppid,args' ]] || return 1
      printf 'PID PPID COMMAND\\n%s\\n' "$DAFTAR" ;;
  esac
}
${FUNGSI}
if runner_tidak_tidur staging; then echo lolos; else echo gagal; fi`;
  const hasil = spawnSync('bash', ['-c', skrip], {
    encoding: 'utf8',
    env: {
      PATH: process.env.PATH,
      LINGKUNGAN: JSON.stringify(lingkungan),
      DAFTAR: proses.map((kolom) => kolom.join(' ')).join('\n'),
      TOP_GAGAL: topGagal ? '1' : '',
    },
  });
  assert.equal(hasil.status, 0, hasil.stderr);
  return hasil.stdout.trim();
}

// Proses pengganti dengan lingkungan tertentu, hidup selama uji.
async function dengan(nilai, uji) {
  const anak = spawn('sleep', ['30'], { env: nilai === null ? {} : { [PENGATURAN]: nilai }, stdio: 'ignore' });
  try {
    await once(anak, 'spawn');
    uji(anak.pid);
  } finally {
    anak.kill();
  }
}

test('periksa: runner belum berjalan, cukup lingkungan container', () => {
  assert.equal(periksa(), 'lolos');
});

test('periksa: gagal bila lingkungan container tanpa pengaturan, atau bukan 0', () => {
  assert.equal(periksa({ lingkungan: ['TZ=Asia/Jakarta'] }), 'gagal');
  assert.equal(periksa({ lingkungan: [`${PENGATURAN}=15`] }), 'gagal');
  assert.equal(periksa({ lingkungan: [`${PENGATURAN}=00`] }), 'gagal');
});

test('periksa: proses runner yang hidup harus ikut bernilai 0', async () => {
  const runner = (pid) => ({ proses: [LAUNCHER, [pid, LAUNCHER[0], 'n8n task-runner']] });
  await dengan('0', (pid) => assert.equal(periksa(runner(pid)), 'lolos'));
  for (const salah of ['15', null]) {
    await dengan(salah, (pid) => assert.equal(periksa(runner(pid)), 'gagal'));
  }
});

test('periksa: healthcheck dan proses lain di container tidak ikut dinilai', async () => {
  const healthcheck = (pid) => [pid, 500, '/usr/local/bin/node -e fetch()'];
  await dengan(null, (pid) => assert.equal(periksa({ proses: [LAUNCHER, healthcheck(pid)] }), 'lolos'));
  // Sudah selesai sebelum environmentnya sempat dibaca.
  assert.equal(periksa({ proses: [LAUNCHER, healthcheck(999999999)] }), 'lolos');
});

test('periksa: gagal bila daftar proses tidak terbaca atau launcher tidak ada', () => {
  assert.equal(periksa({ topGagal: true }), 'gagal');
  assert.equal(periksa({ proses: [] }), 'gagal');
});
