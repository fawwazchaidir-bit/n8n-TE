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

const KRED = 'Cr3dId0000000001';

// Isi instance seperti sesudah impor: kredensial sudah punya ID, versi terbit = draf, dan
// versi itu yang dijalankan n8n.
function instance(ubah = () => {}) {
  const kredensial = new Map();
  const daftar = MANIFEST.map((m) => {
    const f = baca(m.berkas);
    for (const node of f.nodes) {
      for (const [type, k] of Object.entries(node.credentials ?? {})) {
        k.id = KRED;
        kredensial.set(`${type}/${k.name}`, { id: KRED, type, name: k.name });
      }
    }
    return {
      id: f.id, name: f.name, nodes: f.nodes, connections: f.connections, settings: f.settings,
      arsip: false, versiAktif: 'versi-1', versiJalan: 'versi-1', antrean: false, publishGagal: false, pemicuGagal: false,
      terbit: { nodes: structuredClone(f.nodes), connections: structuredClone(f.connections) },
    };
  });
  const daftarKred = [...kredensial.values()];
  ubah(Object.fromEntries(daftar.map((w) => [w.id, w])), daftar, daftarKred);
  return JSON.stringify({ workflow: daftar, kredensial: daftarKred });
}
const matikan = (w) => Object.assign(w, { terbit: null, versiAktif: null, versiJalan: null });
const lain = (id, name, tambahan = {}) =>
  ({ id, name, nodes: [], connections: {}, settings: {}, arsip: false, terbit: null, ...tambahan });

const alat = (argumen, masukan) => spawnSync('python3', ['-I', ALAT, ...argumen], { input: masukan, encoding: 'utf8' });

const geser = (w) => { w.nodes[0].position = [w.nodes[0].position[0] + 20, w.nodes[0].position[1]]; };
// Diubah di editor lalu di-Publish.
const publikasi = (w) => { w.terbit = { nodes: structuredClone(w.nodes), connections: structuredClone(w.connections) }; };
const geserPublish = (w) => { geser(w); publikasi(w); };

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
    matikan(peta['00-router-lms']);
    peta['lib-router'].arsip = true;
    daftar.splice(daftar.indexOf(peta['00-housekeeping']), 1);
    daftar.push(lain('Xy12Zz34', 'Kirim ke Budi 0812', { terbit: { nodes: [], connections: {} } }));
    daftar.push(lain('Lama0001', 'arsip lama', { arsip: true }));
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

test('banding: yang sungguh dijalankan n8n ikut dinilai, bukan hanya yang tercatat', () => {
  const r = alat(['banding', FOLDER, 'production'], instance((peta) => {
    peta['00-dispatcher'].publishGagal = true;
    peta['00-housekeeping'].pemicuGagal = true;
    peta['00-retry-failed'].antrean = true;
    peta['00-router-web'].versiJalan = 'versi-0';
    Object.assign(matikan(peta['00-router-lms']), { versiJalan: 'versi-1' });
  }));
  assert.equal(r.status, 1, r.stderr);
  assert.deepEqual(r.stdout.trim().split('\n').sort(), [
    '00-dispatcher: gagal dijalankan n8n',
    '00-housekeeping: gagal dijalankan n8n',
    '00-retry-failed: sedang diterapkan n8n',
    '00-router-lms: seharusnya aktif, masih dijalankan n8n',
    '00-router-web: belum dijalankan n8n',
  ]);
});

test('keadaan publish: riwayat antrean tidak dipakai, karena n8n menyimpan yang gagal lebih lama', () => {
  const lib = readFileSync(join(AKAR, 'infra/scripts/lib-workflows.sh'), 'utf8');
  const antrean = lib.slice(lib.indexOf("'antrean'"), lib.indexOf("'publishGagal'"));
  assert.match(antrean, /o\.status in \('pending', 'in_progress'\)/);
  assert.doesNotMatch(lib, /from workflow_publication_outbox[\s\S]{0,120}order by/);
  assert.match(lib, /from workflow_publication_retry_state r[\s\S]{0,160}w\.\\"activeVersionId\\"/);
});

test('banding: ID kredensial yang sudah dihapus atau nama ganda dilaporkan', () => {
  const pakai = MANIFEST.filter((m) => JSON.stringify(baca(m.berkas)).includes('"telegramApi"')).map((m) => m.id);
  assert.ok(pakai.length > 0);
  for (const ubah of [
    (kred) => { kred.find((k) => k.type === 'telegramApi').id = 'DibuatUlang00001'; },
    (kred) => { kred.push({ ...kred.find((k) => k.type === 'telegramApi'), id: 'Kembar0000000001' }); },
  ]) {
    const r = alat(['banding', FOLDER, 'production'], instance((peta, daftar, kred) => ubah(kred)));
    assert.equal(r.status, 1, r.stderr);
    assert.deepEqual(r.stdout.trim().split('\n').sort(), pakai.map((id) => `${id}: kredensial tidak cocok`).sort());
    assert.doesNotMatch(r.stdout, /Kembar|DibuatUlang/);
  }
});

test('banding: masukan rusak adalah galat, bukan "tidak ada selisih"', () => {
  for (const masukan of ['', 'null', '[]', '{"workflow":[{"id":"x"', '{}', '{"workflow":[]}']) {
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
    matikan(peta['00-router-web']);
    peta['00-router-lms'].arsip = true;
    peta['00-router-teone'].publishGagal = true;
    for (const node of peta['00-daily-summary'].nodes) {
      for (const k of Object.values(node.credentials ?? {})) k.id = null;
    }
    daftar.splice(daftar.indexOf(peta['00-housekeeping']), 1);
  }));
  assert.equal(r.status, 0, r.stderr);
  const baris = r.stdout.trim().split('\n').map((b) => b.split('\t'));
  assert.deepEqual(baris.map((b) => b[0]), MANIFEST.map((w) => w.id));
  const peta = Object.fromEntries(baris.map(([id, , ...sisa]) => [id, sisa.join(' ')]));
  // perlu_impor harus_aktif sekarang_aktif sehat diarsipkan versi_aktif
  assert.equal(peta['00-router-test'], 'ya ya ya ya tidak versi-1');
  assert.equal(peta['00-router-web'], 'tidak ya tidak ya tidak -');
  assert.equal(peta['00-router-lms'], 'tidak ya ya ya ya versi-1');
  assert.equal(peta['00-router-teone'], 'tidak ya ya tidak tidak versi-1');
  assert.equal(peta['00-daily-summary'], 'ya ya ya ya tidak versi-1');
  assert.equal(peta['00-housekeeping'], 'ya ya tidak ya tidak -');
  assert.equal(peta['lib-router'], 'tidak ya ya ya tidak versi-1');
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
    geserPublish(w);
    w.shared = [{ user: 'pemilik fiktif' }];
    w.pinData = { Webhook: [{ json: { nama: 'fiktif' } }] };
    daftar.push(lain('Qw12Er34', '01-uji-baru'));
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
  const bentukLain = [
    ['rahasia API proyek', `ints_${'Ab1-'.repeat(11)}`],
    ['rahasia API proyek', `fmss_${'x'.repeat(30)}`],
    ['password di URL', ['postgres://integ_app', 'Rahasia-Palsu-1234@postgres/integration'].join(':')],
    ['header Basic', `Basic ${'dXNlcjpwYXNz'.repeat(2)}`],
    ['kunci privat', `AGE-SECRET-KEY-1${'Q'.repeat(40)}`],
    ['alamat IP', `server ${['8', '8', '4', '4'].join('.')}.`],
    ['nomor HP', ['No.0812', '00001111'].join('')],
    ['nomor HP', ['(0812)', '3456-7890'].join(' ')],
    ['nomor HP', ['+62 (812)', '3456 7890'].join(' ')],
    ['chat ID Telegram', ['-4', '123456789'].join('')],
  ];
  const rangkai = (...bagian) => bagian.join('');
  const uuid = rangkai('1f2e3d4c', '-0000-4000-8000-', '0123456789ab');
  const kunci = rangkai('rahasia', 'Palsu1234');
  const sandi = rangkai('tanpaAngka', 'SamaSekali');
  bentukLain.push(
    ['kunci Google', rangkai('AI', 'za', 'Sy'.repeat(18))],
    ['token GitHub', rangkai('gh', 'p_', 'Ab1'.repeat(12))],
    ['token GitHub', rangkai('github', '_pat_', 'Ab1'.repeat(12))],
    ['kunci API sk-', rangkai('s', 'k-proj-', 'Ab1'.repeat(12))],
    ['token Meta', rangkai('EA', 'A', 'Bz9'.repeat(20))],
    ['API key', `{"X-Api-Key": "${kunci}"}`],
    ['API key', `const apiKey = '${kunci}';`],
    ['API key', `curl -H "X-Api-Key: ${kunci}" http://localhost`],
    ['API key', `headers['X-Api-Key'] = '${kunci}';`],
    ['API key', `const headers = { 'X-Api-Key': \`${kunci}\` };`],
    ['API key', `const apiKey = $env.API_KEY || '${kunci}';`],
    ['API key', `const k = $env.API_KEY ?? "${kunci}";`],
    ['API key', `if (headers['x-api-key'] !== '${kunci}') return [];`],
    ['API key', `req.setRequestHeader('X-Api-Key', '${kunci}')`],
    ['API key', `headers = { 'X-Api-Key': '${uuid}' }`],
    ['API key', `curl --header 'X-Api-Key: ${sandi}' http://localhost`],
    ['URL heartbeat', `https://hc-ping.com/${uuid}`],
    ['URL heartbeat', rangkai('https://uptime.betterstack.com/api/v1/', 'heartbeat/AbC123def456')],
    ['URL heartbeat', rangkai('https://kuma.example.org/api/', 'push/Ab12Cd34Ef?status=up')],
    ['URL heartbeat', rangkai('https://heartbeat.uptimerobot.com/', 'm123456789-abcdef')],
    ['NIK \\(angka 16 digit\\)', rangkai('3201', '234567890123')],
    ['alamat IP', rangkai('2606:4700', ':4700::1111')],
    ['alamat IP', rangkai('IP:2400:cb00', ':2048:1::6814:1')],
  );
  const semua = [...Object.entries(contoh), ...bentukLain];
  for (const [jenis, nilai] of semua) {
    const r = alat(['ekspor', FOLDER, FOLDER, d], instance((peta) => {
      peta['00-router-test'].nodes[0].parameters.catatan = `isi: ${nilai} selesai`;
      publikasi(peta['00-router-test']);
    }));
    assert.equal(r.status, 3, `${jenis}: ${r.stdout}${r.stderr}`);
    assert.match(r.stdout, new RegExp(`${jenis} di node "Webhook"`), `${jenis}: ${r.stdout}`);
    assert.ok(!(r.stdout + r.stderr).includes(nilai), `${jenis} tercetak`);
    assert.deepEqual(readdirSync(d), [], jenis);
  }
  // ID chat yang diketik di isian chatId, juga yang positif (ID orang).
  for (const parameter of [{ chatId: '123456789' }, { chatId: { __rl: true, value: '123456789' } },
    { name: 'chat_id', value: 123456789 }, { chatId: '=123456789' },
    // Telegram Trigger: "Restrict to Chat IDs" dan "Restrict to User IDs".
    { additionalFields: { chatIds: '123456789' } }, { additionalFields: { userIds: '1,123456789' } },
    { name: 'adminChatId', value: '123456789' }, { name: 'telegram_chat_id', value: '123456789' }]) {
    const r = alat(['ekspor', FOLDER, FOLDER, d], instance((peta) => {
      Object.assign(peta['00-router-test'].nodes[0].parameters, { isian: parameter });
      publikasi(peta['00-router-test']);
    }));
    assert.equal(r.status, 3, `${JSON.stringify(parameter)}: ${r.stdout}`);
    assert.match(r.stdout, /chat ID Telegram di node "Webhook"/);
    assert.ok(!r.stdout.includes('123456789'));
  }
  // Header atau isian kredensial yang diketik langsung, dan NIK yang tersimpan sebagai angka.
  for (const [jenis, parameter] of [
    ['API key atau token', { name: 'X-Api-Key', value: 'sandiTanpaAngka' }],
    ['API key atau token', { name: 'xi-api-key', value: '=abcdefghij' }],
    ['API key atau token', { name: 'Authorization', value: 'Token abcdefghij' }],
    ['API key atau token', { 'x-api-key': 'abcdefghij' }],
    ['NIK', { nomor: Number(rangkai('3201', '234567890123')) }],
    ['API key atau token', { name: 'X-Api-Key', value: "={{ 'abcdefghij' }}" }],
    ['API key atau token', { name: 'X-Api-Key', value: "={{ $env.KUNCI || 'abcdefghij' }}" }],
    ['API key atau token', { name: 'X-Api-Key', value: uuid }],
    ['API key atau token', { jsonHeaders: '{"X-Api-Key": "sandiTanpaAngka"}' }],
    ['API key atau token', { jsonHeaders: '={"X-Api-Key": "abc:def!ghi#jkl"}' }],
    ['API key atau token', { jsonBody: `{"a": [{"name": "Authorization", "value": "${uuid}"}]}` }],
  ]) {
    const r = alat(['ekspor', FOLDER, FOLDER, d], instance((peta) => {
      Object.assign(peta['00-router-test'].nodes[0].parameters, { isian: parameter });
      publikasi(peta['00-router-test']);
    }));
    assert.equal(r.status, 3, `${JSON.stringify(parameter)}: ${r.stdout}`);
    assert.match(r.stdout, new RegExp(`${jenis}.* di node "Webhook"`));
    assert.doesNotMatch(r.stdout, /sandiTanpaAngka|abcdefghij|3201234567|abc:def|1f2e3d4c/);
    assert.deepEqual(readdirSync(d), []);
  }
  // Ekspresi, rujukan variabel, SQL, jam, alamat bukan publik, dan kata biasa tidak ditahan.
  const wajar = {
    a: { name: 'X-Api-Key', value: '={{ $env.API_KEY }}' },
    b: { name: 'Authorization', value: '=Bearer {{ $json.token }}' },
    c: 'const apiKey = $json.apiKey; headers: { "x-api-key": $env.KUNCI_2 }',
    d: 'Header X-Api-Key: tersimpan di kredensial',
    e: "select now()::date, '5'::dec, x::bad from t where jam = '10:00:00'",
    f: 'MAC 00:11:22:33:44:55, lokal ::1 dan fe80::1, contoh 2001:db8::1, privat fd12:3456::1',
    g: 'const bagi = 0.3333333333333333; const maks = 9007199254740991;',
    h: 'task-management-automation-flow dan risk-based-authentication-settings',
    i: 'https://n8n.trilogikaedutama.id/healthz/readiness dan https://example.com/heartbeat',
    j: '=https://hc-ping.com/{{$env.HEARTBEAT}}',
    k: { jsonHeaders: '={"X-Api-Key": "{{ $env.API_KEY }}", "Authorization": "Bearer {{ $json.token }}"}' },
    l: { name: 'X-Api-Key', value: "={{ $('Ambil Kunci 2').item.json.kunci || '' }}" },
    m: "headers['x-api-key'] = $env.API_KEY_2; const apiKey = $json['apiKey']; const h = { 'X-Api-Key': apiKey };",
    n: 'const wajib = ["apiKey", "username"]; if (auth === "apiKey") return "headerAuth";',
    o: 'headers: { "x-api-key": "={{$env.API_KEY}}" }',
  };
  const bersihSaja = alat(['ekspor', FOLDER, FOLDER, d], instance((peta) => {
    Object.assign(peta['00-router-test'].nodes[0].parameters, {
      chatId: '={{ $json.chat_id }}', url: 'http://localhost:5678/x', teks: 'basic configuration, versi 2026-12-27',
      additionalFields: { chatIds: '={{ $json.ids }}', userIds: '' }, userId: 'pemilik', chatIdField: 'message.chat.id',
      wajar,
    });
    publikasi(peta['00-router-test']);
  }));
  assert.equal(bersihSaja.status, 0, bersihSaja.stdout);
  rmSync(join(d, '00-router-test.json'));
  const email = contoh['alamat email'];
  const r = alat(['ekspor', FOLDER, FOLDER, d], instance((peta) => {
    peta['00-router-test'].nodes[0].name = email;
    publikasi(peta['00-router-test']);
  }));
  assert.equal(r.status, 3);
  assert.ok(!r.stdout.includes(email));
  assert.match(r.stdout, /alamat email di sebuah node/);
});

test('ekspor: workflow repo yang diubah sedikit tidak ditahan karena contoh fiktifnya sendiri', (t) => {
  const d = folderSementara(t, 'ekspor-');
  const r = alat(['ekspor', FOLDER, FOLDER, d], instance((peta) => Object.values(peta).forEach(geserPublish)));
  assert.equal(r.status, 0, r.stdout);
  assert.equal(readdirSync(d).length, MANIFEST.length);
});

test('ekspor: draf yang belum di-Publish ditahan, karena belum pernah diuji', (t) => {
  const d = folderSementara(t, 'ekspor-');
  const r = alat(['ekspor', FOLDER, FOLDER, d], instance((peta) => {
    geser(peta['00-router-test']);
    // Draf sama dengan repo, tetapi yang berjalan lain.
    peta['lib-router'].terbit.nodes[0].position = [1, 1];
  }));
  assert.equal(r.status, 3, r.stdout + r.stderr);
  assert.match(r.stdout, /^DITAHAN ID 00-router-test: isi editor belum di-Publish/m);
  assert.match(r.stdout, /^CATATAN lib-router: versi yang di-Publish berbeda/m);
  assert.deepEqual(readdirSync(d), []);
});

test('ekspor: dua workflow baru bernama sama, atau bernama "manifest", tetap terekspor', (t) => {
  const d = folderSementara(t, 'ekspor-');
  const r = alat(['ekspor', FOLDER, FOLDER, d], instance((peta, daftar) => {
    for (const [id, nama] of [['Aa1', 'uji-crm'], ['Bb2', 'uji-crm'], ['Cc3', 'UJI-CRM'], ['Dd4', 'manifest']]) {
      daftar.push(lain(id, nama));
    }
  }));
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.deepEqual(readdirSync(d).sort(), ['baru-1.json', 'baru-2.json', 'baru-3.json', 'uji-crm.json']);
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
        if [[ -e $D/sinyal ]]; then
          kill -HUP "$(cat "$D/pid")"; kill -INT "$(cat "$D/pid")"; kill -TERM "$(cat "$D/pid")"
          sleep 1
        fi
        [[ ! -e $D/impor-gagal ]] || exit 1
        [[ ! -e $D/sesudah-impor.json ]] || cp "$D/sesudah-impor.json" "$D/instance.json" ;;
      *publish:workflow)
        [[ \${3#--id=} != "$(cat "$D/gagal-publish" 2>/dev/null)" ]] || { echo 'ditolak (tiruan)'; exit 1; }
        echo "$2 \${3#--id=}\${4:+ \${4#--versionId=}}" >>"$D/publish" ;;
    esac ;;
  psql)
    case \${@: -1} in
      *"from workflow_entity w"*) cat "$D/instance.json" ;;
      *"from webhook_entity"*) cat "$D/webhook-terdaftar" ;;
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
    INTEGRASI_LOCK_IMPOR: join(d, 'impor'),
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
  // PID skrip dicatat supaya tiruan docker bisa mengiriminya sinyal.
  const jalan = (skrip, ...argumen) =>
    spawnSync('bash', ['-c', 'echo $$ >"$TIRUAN/pid"; exec bash "$0" "$@"', join(repo, 'infra/scripts', skrip),
      ...argumen], { env, encoding: 'utf8' });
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
  writeFileSync(join(s.d, 'instance.json'), JSON.stringify({ workflow: [], kredensial: [] }));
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
    matikan(peta['00-housekeeping']);
  }));
  let r = s.jalan('import-workflows.sh', 'staging');
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.deepEqual(tersalin(s), ['00-router-test.json']);
  assert.deepEqual(urutan(s), [['publish:workflow', '00-router-test'], ['publish:workflow', '00-housekeeping']]);
  assert.match(r.stdout, new RegExp(`${MANIFEST.length} workflow, 1 diimpor`));

  writeFileSync(join(s.d, 'perintah'), '');
  writeFileSync(join(s.d, 'publish'), '');
  r = s.jalan('import-workflows.sh', 'staging');
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.doesNotMatch(s.isi('perintah'), /import:workflow|publish:workflow/);
  assert.match(r.stdout, /tidak ada yang diimpor/);
});

test('impor yang gagal menyalakan lagi versi yang tadi berjalan, bukan draf editor', (t) => {
  const s = server(t);
  writeFileSync(join(s.d, 'instance.json'), instance((peta) => {
    geser(peta['00-router-test']);
    geser(peta['lib-router']);
  }));
  writeFileSync(join(s.d, 'impor-gagal'), '');
  const r = s.jalan('import-workflows.sh', 'staging');
  assert.equal(r.status, 1);
  assert.match(r.stderr, /Impor gagal/);
  assert.deepEqual(urutan(s), [['publish:workflow', 'lib-router', 'versi-1'], ['publish:workflow', '00-router-test', 'versi-1']]);
  assert.equal(s.isi('catatan/staging.commit'), '');
});

test('impor tidak terpotong oleh SSH putus atau Ctrl+C', (t) => {
  const s = server(t);
  kosongkan(s);
  writeFileSync(join(s.d, 'sinyal'), '');
  const r = s.jalan('import-workflows.sh', 'staging');
  assert.equal(r.signal, null, r.stderr);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.equal(urutan(s).length, MANIFEST.length);
});

test('impor ditolak kalau workflow diarsipkan', (t) => {
  const s = server(t);
  writeFileSync(join(s.d, 'instance.json'), instance((peta) => { peta['lib-router'].arsip = true; }));
  const r = s.jalan('import-workflows.sh', 'staging');
  assert.equal(r.status, 1);
  assert.match(r.stderr, /Diarsipkan di editor staging: lib-router/);
  assert.doesNotMatch(s.isi('perintah'), /import:workflow|publish:workflow/);
});

test('mengulang impor sesudah n8n gagal menjalankan: di-Publish lagi, dan tidak pernah bilang Selesai', (t) => {
  const s = server(t);
  writeFileSync(join(s.d, 'instance.json'), instance((peta) => { peta['00-dispatcher'].publishGagal = true; }));
  let r = s.jalan('import-workflows.sh', 'staging');
  assert.equal(r.status, 1, r.stdout);
  assert.deepEqual(urutan(s), [['publish:workflow', '00-dispatcher']]);
  assert.match(r.stderr, /00-dispatcher: gagal dijalankan n8n/);
  assert.match(r.stderr, /n8n gagal menjalankan sebagian workflow/);
  assert.doesNotMatch(r.stdout, /Selesai/);

  writeFileSync(join(s.d, 'instance.json'), instance((peta) => { peta['00-dispatcher'].antrean = true; }));
  r = s.jalan('import-workflows.sh', 'staging');
  assert.equal(r.status, 1, r.stdout);
  assert.match(r.stderr, /00-dispatcher: sedang diterapkan n8n/);
  assert.match(r.stderr, /belum sama dengan repo/);
});

test('impor: selama impor sebelumnya masih berjalan, yang kedua tidak menyentuh apa pun', (t) => {
  const s = server(t);
  const kunci = join(s.d, 'impor-staging.lock');
  // Kunci dipegang di deskriptor 8 oleh shell induk selama skrip berjalan.
  const tahan = `exec 8>"$1"; flock -n 8 || exit 9; : >"$1.siap"; bash "$2" staging`;
  const r = spawnSync('bash', ['-c', tahan, 'x', kunci, join(s.repo, 'infra/scripts/import-workflows.sh')],
    { env: s.env, encoding: 'utf8' });
  assert.ok(existsSync(`${kunci}.siap`), r.stderr);
  assert.equal(r.status, 1, r.stdout);
  assert.match(r.stderr, /Impor staging sebelumnya masih berjalan/);
  assert.equal(s.isi('perintah'), '');
});

test('impor: kredensial yang dibuat ulang membuat workflow pemakainya diimpor lagi', (t) => {
  const s = server(t);
  writeFileSync(join(s.d, 'sesudah-impor.json'), instance());
  writeFileSync(join(s.d, 'instance.json'), instance((peta, daftar, kred) => {
    kred.find((k) => k.type === 'telegramApi').id = 'DibuatUlang00001';
  }));
  const r = s.jalan('import-workflows.sh', 'staging');
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.deepEqual(tersalin(s), MANIFEST.filter((m) => JSON.stringify(baca(m.berkas)).includes('"telegramApi"'))
    .map((m) => m.berkas).sort());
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

test('impor produksi menolak commit di dalam cabang PR, walau sudah ikut ter-merge', (t) => {
  const s = server(t);
  s.git('checkout', '--quiet', '-b', 'cabang');
  const tulis = (teks) => {
    const berkas = join(s.repo, 'workflows/00-router-test.json');
    const w = JSON.parse(readFileSync(berkas, 'utf8'));
    w.nodes[0].notes = teks;
    writeFileSync(berkas, `${JSON.stringify(w, null, 2)}\n`);
    s.git('commit', '--quiet', '-am', teks);
    return s.git('rev-parse', 'HEAD');
  };
  const antara = tulis('ditolak audit');
  tulis('koreksi');
  s.git('checkout', '--quiet', 'main');
  s.git('merge', '--quiet', '--no-ff', '-m', 'merge', 'cabang');
  s.git('push', '--quiet', 'origin', 'main');
  s.git('checkout', '--quiet', '--detach', antara);
  const r = s.jalan('import-workflows.sh', 'prod');
  assert.equal(r.status, 1, r.stdout);
  assert.match(r.stderr, /belum ada di main sebagai hasil merge/);
  assert.doesNotMatch(s.isi('perintah'), /import:workflow|publish:workflow/);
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

test('drift: workflow yang gagal dijalankan n8n dilaporkan walau isinya sama', (t) => {
  const s = server(t);
  assert.equal(s.jalan('import-workflows.sh', 'prod').status, 0);
  writeFileSync(join(s.d, 'instance.json'), instance((peta) => { peta['00-dispatcher'].pemicuGagal = true; }));
  assert.equal(s.jalan('cek-drift.sh').status, 1);
  assert.match(s.pesan()[0], /^00-dispatcher: gagal dijalankan n8n$/m);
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

  writeFileSync(join(s.d, 'instance.json'), instance((peta) => geserPublish(peta['00-router-test'])));
  s.majukanMain('00-router-web.json');
  r = s.jalan('export-workflows.sh', 'staging');
  assert.equal(r.status, 0, r.stdout + r.stderr);
  const [folder] = folderEkspor(s);
  // Yang berubah hanya di main (belum diimpor) tidak ikut: itu bukan perubahan editor.
  assert.deepEqual(readdirSync(join(s.d, 'home', folder)), ['00-router-test.json']);
  assert.doesNotMatch(r.stdout, /PERHATIAN/);

  rmSync(join(s.d, 'home', folder), { recursive: true });
  writeFileSync(join(s.d, 'instance.json'), instance((peta) => geserPublish(peta['00-router-web'])));
  r = s.jalan('export-workflows.sh', 'staging');
  assert.match(r.stdout, /PERHATIAN: 00-router-web\.json juga berubah di main/);
});
