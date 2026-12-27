// Promosi workflow (F0-9): workflow-alat.py, import-workflows.sh, export-workflows.sh, dan
// cek-drift.sh. Git sungguhan (repo sementara); docker dan curl diganti skrip tiruan.
// Jalankan: node --test tests/*.test.mjs
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import {
  chmodSync, cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync,
  readlinkSync, rmSync, writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { test } from 'node:test';

const AKAR = resolve(import.meta.dirname, '..');
const ALAT = join(AKAR, 'infra/scripts/workflow-alat.py');
const FOLDER = join(AKAR, 'workflows');
const baca = (f) => JSON.parse(readFileSync(join(FOLDER, f), 'utf8'));
const MANIFEST = baca('manifest.json').workflows;
const TOKEN = '123456789:UJI_bukan_token_asli_000000000000000';

// Isi instance seperti sesudah impor: kredensial sudah punya ID, versi terbit = draf.
function instance(ubah = () => {}) {
  const daftar = MANIFEST.map((m) => {
    const f = baca(m.berkas);
    for (const node of f.nodes) {
      for (const k of Object.values(node.credentials ?? {})) k.id = 'Cr3dId0000000001';
    }
    return {
      id: f.id, name: f.name, nodes: f.nodes, connections: f.connections, settings: f.settings,
      arsip: false, terbit: { nodes: structuredClone(f.nodes), connections: structuredClone(f.connections) },
    };
  });
  ubah(Object.fromEntries(daftar.map((w) => [w.id, w])), daftar);
  return JSON.stringify(daftar);
}

const alat = (argumen, masukan) => spawnSync('python3', ['-I', ALAT, ...argumen], { input: masukan, encoding: 'utf8' });

const geser = (w) => { w.nodes[0].position = [w.nodes[0].position[0] + 20, w.nodes[0].position[1]]; };

test('banding: instance yang baru diimpor sama dengan repo, walau urutan kunci dan node berbeda', () => {
  const acak = instance((peta) => {
    const w = peta['00-router-test'];
    w.nodes.reverse();
    w.nodes = w.nodes.map((n) => Object.fromEntries(Object.entries(n).reverse()));
  });
  for (const masukan of [instance(), acak]) {
    const r = alat(['banding', FOLDER, 'production'], masukan);
    assert.deepEqual([r.status, r.stdout, r.stderr], [0, '', '']);
  }
});

test('banding: draf, versi berjalan, status, arsip, hilang, dan workflow luar repo dilaporkan', () => {
  const r = alat(['banding', FOLDER, 'production'], instance((peta, daftar) => {
    geser(peta['00-router-test']);
    peta['00-router-web'].terbit.nodes[0].parameters.path = 'in/lain';
    peta['00-router-lms'].terbit = null;
    peta['lib-router'].arsip = true;
    daftar.splice(daftar.indexOf(peta['00-housekeeping']), 1);
    daftar.push({ id: 'Xy12Zz34', name: 'Kirim ke Budi 0812', nodes: [], connections: {}, settings: {}, arsip: false, terbit: { nodes: [], connections: {} } });
    daftar.push({ id: 'Lama0001', name: 'arsip lama', nodes: [], connections: {}, settings: {}, arsip: true, terbit: null });
  }));
  assert.equal(r.status, 1, r.stderr);
  assert.deepEqual(r.stdout.trim().split('\n').sort(), [
    '00-housekeeping: tidak ada di n8n',
    '00-router-lms: seharusnya aktif',
    '00-router-test: isi di editor berbeda',
    '00-router-web: versi yang berjalan berbeda',
    'ID Xy12Zz34: ada di n8n tetapi tidak di repo, aktif',
    'lib-router: diarsipkan',
  ]);
  assert.doesNotMatch(r.stdout, /Budi/);
});

test('banding: masukan rusak adalah galat, bukan "tidak ada selisih"', () => {
  for (const masukan of ['', 'null', '[{"id":"x"', '{}']) {
    const r = alat(['banding', FOLDER, 'production'], masukan);
    assert.equal(r.status, 2, masukan);
  }
});

test('banding: binaryMode bawaan editor bukan perubahan; binaryMode lain dan pinData adalah perubahan', () => {
  const ubah = (f) => alat(['banding', FOLDER, 'production'], instance((peta) => f(peta['00-router-test'])));
  assert.equal(ubah((w) => { w.settings = { ...w.settings, binaryMode: 'separate' }; }).status, 0);
  assert.match(ubah((w) => { w.settings = { ...w.settings, binaryMode: 'combined' }; }).stdout, /isi di editor berbeda/);
  const r = ubah((w) => { w.pinData = { Webhook: [{ json: {} }] }; });
  assert.equal(r.stdout, '00-router-test: ada data tersemat (pinData)\n');
});

test('rencana: hanya yang berbeda yang perlu diimpor', () => {
  const r = alat(['rencana', FOLDER, 'staging'], instance((peta, daftar) => {
    geser(peta['00-router-test']);
    peta['00-router-web'].terbit = null;
    peta['00-router-lms'].arsip = true;
    for (const node of peta['00-daily-summary'].nodes) {
      for (const k of Object.values(node.credentials ?? {})) k.id = null;
    }
    daftar.splice(daftar.indexOf(peta['00-housekeeping']), 1);
  }));
  assert.equal(r.status, 0, r.stderr);
  const baris = r.stdout.trim().split('\n').map((b) => b.split('\t'));
  assert.deepEqual(baris.map((b) => b[0]), MANIFEST.map((w) => w.id));
  const peta = Object.fromEntries(baris.map(([id, , ...sisa]) => [id, sisa.join(' ')]));
  // perlu_impor harus_aktif sekarang_aktif diarsipkan
  assert.equal(peta['00-router-test'], 'ya ya ya tidak');
  assert.equal(peta['00-router-web'], 'tidak ya tidak tidak');
  assert.equal(peta['00-router-lms'], 'tidak ya ya ya');
  assert.equal(peta['00-daily-summary'], 'ya ya ya tidak');
  assert.equal(peta['00-housekeeping'], 'ya ya tidak tidak');
  assert.equal(peta['lib-router'], 'tidak ya ya tidak');
});

function folderSementara(t, awalan) {
  const d = mkdtempSync(join(tmpdir(), awalan));
  t.after(() => rmSync(d, { recursive: true, force: true }));
  return d;
}

test('ekspor: hanya yang diubah, tanpa data pemilik, urutan kunci mengikuti repo', (t) => {
  const d = folderSementara(t, 'ekspor-');
  const r = alat(['ekspor', FOLDER, FOLDER, d], instance((peta, daftar) => {
    const w = peta['00-daily-summary'];
    geser(w);
    w.shared = [{ user: 'pemilik fiktif' }];
    w.pinData = { Webhook: [{ json: { nama: 'fiktif' } }] };
    daftar.push({ id: 'Qw12Er34', name: '01-uji-baru', nodes: [], connections: {}, settings: {}, arsip: false, terbit: null });
    daftar.splice(daftar.indexOf(peta['lib-fms1-sign']), 1);
  }));
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.deepEqual(readdirSync(d).sort(), ['00-daily-summary.json', '01-uji-baru.json']);
  const teks = readFileSync(join(d, '00-daily-summary.json'), 'utf8');
  const asli = readFileSync(join(FOLDER, '00-daily-summary.json'), 'utf8');
  const harapan = JSON.parse(asli);
  geser(harapan);
  assert.equal(teks, `${JSON.stringify(harapan, null, 2)}\n`);
  assert.match(r.stdout, /^DIUBAH {2}00-daily-summary\.json$/m);
  assert.match(r.stdout, /^BARU {4}01-uji-baru\.json/m);
  assert.match(r.stdout, /^HILANG {2}lib-fms1-sign\.json/m);
});

test('ekspor: rahasia dan data pribadi ditahan tanpa menampilkan nilainya', (t) => {
  const d = folderSementara(t, 'ekspor-');
  // Dirangkai di sini supaya berkas ini sendiri tidak memicu pemindai rahasia.
  const contoh = {
    'token bot Telegram': ['987654321', 'A'.repeat(35)].join(':'),
    'nomor HP': ['0812', '0000', '0000'].join('-'),
    'alamat email': ['orang.fiktif', 'perusahaan.contoh'].join('@'),
    'chat ID Telegram': ['-100', '1234567890'].join(''),
    'kunci 64 heksa': 'ab'.repeat(32),
    'alamat IP': ['8', '8', '4', '4'].join('.'),
  };
  for (const [jenis, nilai] of Object.entries(contoh)) {
    const r = alat(['ekspor', FOLDER, FOLDER, d], instance((peta) => {
      peta['00-router-test'].nodes[0].parameters.catatan = `isi: ${nilai} selesai`;
    }));
    assert.equal(r.status, 3, `${jenis}: ${r.stdout}${r.stderr}`);
    assert.match(r.stdout, new RegExp(`${jenis} di node "Webhook"`), jenis);
    assert.ok(!(r.stdout + r.stderr).includes(nilai), `${jenis} tercetak`);
    assert.deepEqual(readdirSync(d), [], jenis);
  }
  const email = contoh['alamat email'];
  const r = alat(['ekspor', FOLDER, FOLDER, d], instance((peta) => {
    peta['00-router-test'].nodes[0].name = email;
  }));
  assert.equal(r.status, 3);
  assert.ok(!r.stdout.includes(email));
  assert.match(r.stdout, /alamat email di sebuah node/);
});

test('ekspor: workflow repo yang diubah sedikit tidak ditahan karena contoh fiktifnya sendiri', (t) => {
  const d = folderSementara(t, 'ekspor-');
  const r = alat(['ekspor', FOLDER, FOLDER, d], instance((peta) => Object.values(peta).forEach(geser)));
  assert.equal(r.status, 0, r.stdout);
  assert.equal(readdirSync(d).length, MANIFEST.length);
});

// --- Skrip server ------------------------------------------------------------------

const DOCKER = `#!/usr/bin/env bash
D=\${TIRUAN:?}
while (($#)) && [[ $1 != exec ]]; do shift; done
shift
[[ $1 != -T ]] || shift
[[ $1 != -u ]] || shift 2
layanan=$1
shift
printf '%s %s\\n' "$layanan" "$*" >>"$D/perintah"
[[ ! -e $D/docker-mati ]] || { echo 'tidak tersambung (tiruan)' >&2; exit 1; }
case $1 in
  tar) tar -xf - -C "$D/wf" ;;
  n8n)
    case $2 in
      import:workflow)
        [[ ! -e $D/impor-gagal ]] || exit 1
        [[ ! -e $D/sesudah-impor.json ]] || cp "$D/sesudah-impor.json" "$D/instance.json" ;;
      *publish:workflow)
        [[ \${3#--id=} != "$(cat "$D/gagal-publish" 2>/dev/null)" ]] || { echo 'ditolak (tiruan)'; exit 1; }
        echo "$2 \${3#--id=}" >>"$D/publish" ;;
    esac ;;
  psql)
    case \${@: -1} in
      *"from workflow_entity w"*) cat "$D/instance.json" ;;
      *"max(id)"*) echo 7 ;;
      *"from webhook_entity"*) cat "$D/webhook-terdaftar" ;;
      *"'pending', 'in_progress'"*) cat "$D/antre" 2>/dev/null || echo 0 ;;
      *"'failed', 'partial_success'"*) cat "$D/antre-gagal" 2>/dev/null || true ;;
      *credentials_entity*) if [[ -e $D/tanpa-kredensial ]]; then echo 0; else echo 1; fi ;;
      *) echo 1 ;;
    esac ;;
esac
`;

const CURL = `#!/usr/bin/env bash
D=\${TIRUAN:?}
teks=
while (($#)); do
  case $1 in
    --config) cat "$2" >/dev/null; shift ;;
    --data-urlencode) [[ $2 != text@- ]] || teks=$(cat); shift ;;
  esac
  shift
done
printf '%s' "$teks" >"$D/terkirim/$(ls "$D/terkirim" | wc -l)"
printf '{"ok":true}\\n200'
`;

function server(t) {
  const d = folderSementara(t, 'promosi-');
  for (const f of ['bin', 'terkirim', 'wf', 'home', 'repo']) mkdirSync(join(d, f));
  for (const [nama, isi] of [['docker', DOCKER], ['curl', CURL]]) {
    writeFileSync(join(d, 'bin', nama), isi);
    chmodSync(join(d, 'bin', nama), 0o755);
  }
  writeFileSync(join(d, 'telegram.env'), `TELEGRAM_BOT_TOKEN=${TOKEN}\nTELEGRAM_CHAT_ID=-1000000000000\n`, { mode: 0o600 });
  writeFileSync(join(d, 'instance.json'), instance());
  writeFileSync(join(d, 'webhook-terdaftar'), ['web', 'lms', 'teone', 'finance', 'portal', 'test']
    .map((s) => `00-router-${s}\tPOST\tin/${s}\n`).join(''));
  const repo = join(d, 'repo');
  cpSync(join(AKAR, 'infra'), join(repo, 'infra'), { recursive: true });
  cpSync(FOLDER, join(repo, 'workflows'), { recursive: true });
  const env = {
    PATH: `${join(d, 'bin')}:${process.env.PATH}`,
    TIRUAN: d,
    GIT_CONFIG_GLOBAL: '/dev/null',
    GIT_CONFIG_NOSYSTEM: '1',
    INTEGRASI_WORKFLOWS: join(d, 'catatan'),
    INTEGRASI_TELEGRAM_ENV: join(d, 'telegram.env'),
    INTEGRASI_CRON_DRIFT: join(d, 'cron-drift'),
    INTEGRASI_TAUTAN_DRIFT: join(d, 'tautan-drift'),
    INTEGRASI_BATAS_AKTIF: '0',
    INTEGRASI_EKSPOR: join(d, 'home'),
    INTEGRASI_JEDA_KIRIM: '0',
  };
  const git = (...argumen) => {
    const r = spawnSync('git', ['-c', 'user.name=Uji', '-c', 'user.email=uji@example.com', ...argumen],
      { cwd: repo, env, encoding: 'utf8' });
    assert.equal(r.status, 0, `git ${argumen.join(' ')}: ${r.stderr}`);
    return r.stdout.trim();
  };
  spawnSync('git', ['init', '--quiet', '--bare', join(d, 'asal.git')], { env });
  git('init', '--quiet', '-b', 'main');
  git('add', '-A');
  git('commit', '--quiet', '-m', 'awal');
  git('remote', 'add', 'origin', join(d, 'asal.git'));
  git('push', '--quiet', 'origin', 'main');
  const jalan = (skrip, ...argumen) =>
    spawnSync('bash', [join(repo, 'infra/scripts', skrip), ...argumen], { env, encoding: 'utf8' });
  const isi = (f) => (existsSync(join(d, f)) ? readFileSync(join(d, f), 'utf8') : '');
  const pesan = () => readdirSync(join(d, 'terkirim')).sort().map((f) => isi(`terkirim/${f}`));
  // Commit baru di main (di GitHub), sementara server tetap di commit lama.
  const majukanMain = (berkas) => {
    const awal = git('rev-parse', 'HEAD');
    const w = JSON.parse(readFileSync(join(repo, 'workflows', berkas), 'utf8'));
    geser(w);
    writeFileSync(join(repo, 'workflows', berkas), `${JSON.stringify(w, null, 2)}\n`);
    git('commit', '--quiet', '-am', 'ubah');
    git('push', '--quiet', 'origin', 'main');
    git('checkout', '--quiet', '--detach', awal);
    return git('rev-parse', '--short', 'origin/main');
  };
  return { d, repo, env, git, jalan, isi, pesan, majukanMain };
}

const urutan = (s) => s.isi('publish').trim().split('\n').filter(Boolean).map((b) => b.split(' '));
// Server baru: n8n masih kosong, dan sesudah impor berisi seluruh workflow.
const kosongkan = (s) => {
  writeFileSync(join(s.d, 'instance.json'), '[]');
  writeFileSync(join(s.d, 'sesudah-impor.json'), instance());
};
const tersalin = (s) => readdirSync(join(s.d, 'wf')).sort();

test('impor staging: berkas manifest saja, publish sesuai urutan, commit dicatat, tanpa cron', (t) => {
  const s = server(t);
  kosongkan(s);
  const r = s.jalan('import-workflows.sh', 'staging');
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.deepEqual(tersalin(s), MANIFEST.map((w) => w.berkas).sort());
  assert.match(s.isi('perintah'), /^n8n n8n import:workflow --separate --input=\/tmp\/wf$/m);
  assert.deepEqual(urutan(s), MANIFEST.map((w) => ['publish:workflow', w.id]));
  assert.equal(s.isi('catatan/staging.commit').trim(), s.git('rev-parse', 'HEAD'));
  assert.equal(existsSync(join(s.d, 'cron-drift')), false);
  assert.deepEqual(s.pesan(), []);
});

test('impor: hanya workflow yang berbeda yang diimpor, sisanya tidak pernah dimatikan', (t) => {
  const s = server(t);
  writeFileSync(join(s.d, 'sesudah-impor.json'), instance());
  writeFileSync(join(s.d, 'instance.json'), instance((peta) => {
    geser(peta['00-router-test']);
    peta['00-housekeeping'].terbit = null;
  }));
  let r = s.jalan('import-workflows.sh', 'staging');
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.deepEqual(tersalin(s), ['00-router-test.json']);
  assert.deepEqual(urutan(s), [['publish:workflow', '00-router-test'], ['publish:workflow', '00-housekeeping']]);
  assert.match(r.stdout, /17 workflow, 1 diimpor/);

  writeFileSync(join(s.d, 'perintah'), '');
  writeFileSync(join(s.d, 'publish'), '');
  r = s.jalan('import-workflows.sh', 'staging');
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.doesNotMatch(s.isi('perintah'), /import:workflow|publish:workflow/);
  assert.match(r.stdout, /tidak ada yang diimpor/);
});

test('impor yang gagal mengaktifkan lagi workflow yang tadinya aktif', (t) => {
  const s = server(t);
  writeFileSync(join(s.d, 'instance.json'), instance((peta) => {
    geser(peta['00-router-test']);
    geser(peta['lib-router']);
  }));
  writeFileSync(join(s.d, 'impor-gagal'), '');
  const r = s.jalan('import-workflows.sh', 'staging');
  assert.equal(r.status, 1);
  assert.match(r.stderr, /Impor gagal/);
  assert.deepEqual(urutan(s), [['publish:workflow', 'lib-router'], ['publish:workflow', '00-router-test']]);
  assert.equal(s.isi('catatan/staging.commit'), '');
});

test('impor ditolak kalau workflow diarsipkan, dan gagal kalau antrean publish n8n gagal atau macet', (t) => {
  const s = server(t);
  writeFileSync(join(s.d, 'instance.json'), instance((peta) => { peta['lib-router'].arsip = true; }));
  let r = s.jalan('import-workflows.sh', 'staging');
  assert.equal(r.status, 1);
  assert.match(r.stderr, /Diarsipkan di editor staging: lib-router/);
  assert.doesNotMatch(s.isi('perintah'), /import:workflow|publish:workflow/);

  writeFileSync(join(s.d, 'instance.json'), instance());
  writeFileSync(join(s.d, 'antre-gagal'), '00-router-web (failed)');
  r = s.jalan('import-workflows.sh', 'staging');
  assert.equal(r.status, 1);
  assert.match(r.stderr, /n8n gagal menjalankan: 00-router-web \(failed\)/);
  rmSync(join(s.d, 'antre-gagal'));

  writeFileSync(join(s.d, 'antre'), '2');
  r = s.jalan('import-workflows.sh', 'staging');
  assert.equal(r.status, 1);
  assert.match(r.stderr, /antrean publish: 2 belum selesai/);
});

test('impor produksi: memasang pemeriksa drift', (t) => {
  const s = server(t);
  const r = s.jalan('import-workflows.sh', 'prod');
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.equal(s.isi('cron-drift'), readFileSync(join(AKAR, 'infra/cron/integrasi-drift'), 'utf8'));
  assert.equal(readlinkSync(join(s.d, 'tautan-drift')), join(s.repo, 'infra/scripts/cek-drift.sh'));
});

test('impor ditolak tanpa mengubah apa pun: perubahan lokal, commit di luar main, kredensial kurang', (t) => {
  const s = server(t);
  const ditolak = (instanceNya, pola) => {
    const r = s.jalan('import-workflows.sh', instanceNya);
    assert.equal(r.status, 1, r.stdout);
    assert.match(r.stderr, pola);
    assert.doesNotMatch(s.isi('perintah'), /import:workflow|publish:workflow/);
  };
  writeFileSync(join(s.d, 'tanpa-kredensial'), '');
  ditolak('staging', /Buat dulu di editor staging/);
  rmSync(join(s.d, 'tanpa-kredensial'));
  writeFileSync(join(s.repo, 'workflows/baru.json'), '{}');
  ditolak('staging', /perubahan lokal/);
  s.git('add', '-A');
  s.git('commit', '--quiet', '-m', 'belum di-merge');
  ditolak('prod', /belum ada di main/);
  assert.equal(s.jalan('import-workflows.sh', 'lain').status, 2);
});

test('impor produksi dari commit lama di main: jalan, dengan catatan', (t) => {
  const s = server(t);
  const baru = s.majukanMain('00-router-test.json');
  const r = s.jalan('import-workflows.sh', 'prod');
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, new RegExp(`main punya workflows/ yang lebih baru \\(${baru}\\)`));
});

test('impor gagal dengan jelas kalau publish ditolak, hasilnya berbeda, atau webhook belum terdaftar', (t) => {
  const s = server(t);
  kosongkan(s);
  writeFileSync(join(s.d, 'gagal-publish'), 'lib-router');
  let r = s.jalan('import-workflows.sh', 'staging');
  assert.equal(r.status, 1);
  assert.match(r.stderr, /Gagal diaktifkan atau dimatikan: lib-router\./);
  // Yang lain tetap diteruskan, supaya sebanyak mungkin kembali menyala.
  assert.equal(urutan(s).length, MANIFEST.length - 1);
  rmSync(join(s.d, 'gagal-publish'));
  rmSync(join(s.d, 'sesudah-impor.json'));
  writeFileSync(join(s.d, 'instance.json'), instance());

  const terdaftar = s.isi('webhook-terdaftar');
  writeFileSync(join(s.d, 'webhook-terdaftar'), terdaftar.replace(/^00-router-test.*\n/m, ''));
  r = s.jalan('import-workflows.sh', 'staging');
  assert.equal(r.status, 1);
  assert.match(r.stderr, /webhook POST in\/test \(00-router-test\) belum terdaftar/);
  writeFileSync(join(s.d, 'webhook-terdaftar'), terdaftar);

  writeFileSync(join(s.d, 'instance.json'), instance((peta) => geser(peta['00-router-test'])));
  r = s.jalan('import-workflows.sh', 'staging');
  assert.equal(r.status, 1);
  assert.match(r.stderr, /00-router-test: isi di editor berbeda/);
  assert.equal(s.isi('catatan/staging.commit'), '');
});

test('drift: sama berarti diam; berbeda berarti satu alert; --cetak tidak mengirim', (t) => {
  const s = server(t);
  assert.equal(s.jalan('import-workflows.sh', 'prod').status, 0);
  let r = s.jalan('cek-drift.sh');
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.deepEqual(s.pesan(), []);
  // Cron memanggil tautan di /usr/local/sbin, bukan berkas di repo.
  r = spawnSync('bash', [join(s.d, 'tautan-drift')], { env: s.env, encoding: 'utf8' });
  assert.equal(r.status, 0, r.stdout + r.stderr);

  writeFileSync(join(s.d, 'instance.json'), instance((peta) => geser(peta['00-router-test'])));
  r = s.jalan('cek-drift.sh', '--cetak');
  assert.equal(r.status, 1);
  assert.deepEqual(s.pesan(), []);
  r = s.jalan('cek-drift.sh');
  assert.equal(r.status, 1, r.stdout + r.stderr);
  const [pesan, ...lain] = s.pesan();
  const commit = s.git('rev-parse', '--short', 'HEAD');
  assert.deepEqual(lain, []);
  assert.match(pesan, /^\[PRODUKSI\] ALERT drift production: /);
  assert.match(pesan, new RegExp(`main: ${commit} \\| terakhir diimpor: ${commit}`));
  assert.match(pesan, /^00-router-test: isi di editor berbeda$/m);
});

test('drift: main sudah maju tetapi belum diimpor juga dilaporkan', (t) => {
  const s = server(t);
  assert.equal(s.jalan('import-workflows.sh', 'prod').status, 0);
  const diimpor = s.git('rev-parse', '--short', 'HEAD');
  const baru = s.majukanMain('00-router-web.json');
  const r = s.jalan('cek-drift.sh');
  assert.equal(r.status, 1, r.stdout + r.stderr);
  assert.match(s.pesan()[0], new RegExp(`main: ${baru} \\| terakhir diimpor: ${diimpor}`));
});

test('drift: pemeriksa yang tidak bisa memeriksa mengirim alert, bukan diam', (t) => {
  const s = server(t);
  writeFileSync(join(s.d, 'docker-mati'), '');
  let r = s.jalan('cek-drift.sh');
  assert.equal(r.status, 2);
  assert.match(s.pesan()[0], /pemeriksa drift gagal: database n8n tidak bisa dibaca/);
  rmSync(join(s.d, 'docker-mati'));
  s.git('remote', 'set-url', 'origin', join(s.d, 'tidak-ada.git'));
  r = s.jalan('cek-drift.sh');
  assert.equal(r.status, 2);
  assert.match(s.pesan()[1], /main tidak bisa diambil/);
});

test('drift: staging hanya untuk --cetak', (t) => {
  const s = server(t);
  assert.equal(s.jalan('cek-drift.sh', 'staging').status, 2);
  assert.equal(s.jalan('cek-drift.sh', '--cetak', 'staging').status, 0);
  assert.deepEqual(s.pesan(), []);
});

const folderEkspor = (s) => readdirSync(join(s.d, 'home'));

test('ekspor di server: hanya perubahan editor, dan bentrok dengan main diperingatkan', (t) => {
  const s = server(t);
  assert.equal(s.jalan('import-workflows.sh', 'staging').status, 0);
  let r = s.jalan('export-workflows.sh', 'staging');
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.deepEqual(folderEkspor(s), [], 'tanpa perubahan tidak meninggalkan folder');

  writeFileSync(join(s.d, 'instance.json'), instance((peta) => geser(peta['00-router-test'])));
  s.majukanMain('00-router-web.json');
  r = s.jalan('export-workflows.sh', 'staging');
  assert.equal(r.status, 0, r.stdout + r.stderr);
  const [folder] = folderEkspor(s);
  // Yang berubah hanya di main (belum diimpor) tidak ikut: itu bukan perubahan editor.
  assert.deepEqual(readdirSync(join(s.d, 'home', folder)), ['00-router-test.json']);
  assert.doesNotMatch(r.stdout, /PERHATIAN/);

  rmSync(join(s.d, 'home', folder), { recursive: true });
  writeFileSync(join(s.d, 'instance.json'), instance((peta) => geser(peta['00-router-web'])));
  r = s.jalan('export-workflows.sh', 'staging');
  assert.match(r.stdout, /PERHATIAN: 00-router-web\.json juga berubah di main/);
});
