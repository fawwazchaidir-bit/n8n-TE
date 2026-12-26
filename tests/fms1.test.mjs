// Tes CI "Tes vektor tanda tangan" (F0-6): vektor uji Finance, kasus tepi, dan jaminan bahwa
// kode yang berjalan di n8n sama persis dengan tests/fms1.js.
//   node --test tests/fms1.test.mjs
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { readFileSync, readdirSync } from 'node:fs';
import { createRequire } from 'node:module';
import { test } from 'node:test';
import fms from './fms1.js';

const require = createRequire(import.meta.url);
const sumber = readFileSync(new URL('./fms1.js', import.meta.url), 'utf8');
const akar = new URL('../', import.meta.url);
const baca = (jalur) => JSON.parse(readFileSync(new URL(jalur, akar), 'utf8'));
const sha256 = (teks) => crypto.createHash('sha256').update(teks).digest('hex');

// Nilai publik dari instruksi Fase 0 dan docs/INTEGRATION.md di repo Finance.
const VEKTOR = {
  rahasia: 'fmss_test-secret',
  permintaan: {
    method: 'POST',
    path: '/api/integration/v1/demo',
    query: 'b=2&a=1&a=%C3%A9%20%21',
    timestamp: 1790000000,
    nonce: 'abcdefghijklmnop0123456789',
    badan: '{"nama":"Budi","jumlah":150000}',
  },
  tandaTangan: 'a70c7bfcd6ecd57efd951934949329c4b5e1c770411ddb127afe47ac2be06501',
};

test('vektor uji Finance', () => {
  assert.equal(fms.stringKanonik(VEKTOR.permintaan), [
    'FMS1-HMAC-SHA256',
    'POST',
    '/api/integration/v1/demo',
    'a=%C3%A9%20%21&a=1&b=2',
    '1790000000',
    'abcdefghijklmnop0123456789',
    'dd4f747734879562489488dc4a73adb1316fa50a188b0a14972434fb77093f86',
  ].join('\n'));
  assert.equal(fms.tandaTangan(VEKTOR.rahasia, VEKTOR.permintaan), VEKTOR.tandaTangan);
});

test('spasi di query: "+" dan "%20" menjadi %20', () => {
  for (const query of ['q=a b', 'q=a+b', 'q=a%20b', '?q=a%20b']) {
    assert.equal(fms.queryKanonik(fms.pasanganDariString(query)), 'q=a%20b', query);
  }
  assert.equal(fms.queryKanonik(fms.pasanganDariString('q=a%2Bb')), 'q=a%2Bb');
});

test('query kosong menjadi baris kosong', () => {
  const dasar = { ...VEKTOR.permintaan };
  const harapan = fms.tandaTangan(VEKTOR.rahasia, { ...dasar, query: '' });
  for (const query of [undefined, null, '?', '&&', []]) {
    assert.equal(fms.tandaTangan(VEKTOR.rahasia, { ...dasar, query }), harapan, String(query));
  }
  assert.equal(fms.stringKanonik({ ...dasar, query: '' }).split('\n')[3], '');
});

test('badan kosong memakai sha256 dari nol byte', () => {
  const kosong = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';
  for (const badan of ['', undefined, Buffer.alloc(0)]) {
    assert.equal(fms.stringKanonik({ ...VEKTOR.permintaan, badan }).split('\n')[6], kosong);
  }
});

test('badan dihitung dari byte mentah, bukan JSON yang disusun ulang', () => {
  const mentah = '{ "a": 1,\n  "b": 1.50 }';
  const garis = fms.stringKanonik({ ...VEKTOR.permintaan, badan: Buffer.from(mentah) }).split('\n')[6];
  assert.equal(garis, sha256(mentah));
  assert.notEqual(garis, sha256(JSON.stringify(JSON.parse(mentah))));
});

test('urutan query menurut byte, pasangan ganda dipertahankan', () => {
  assert.equal(fms.queryKanonik(fms.pasanganDariString('a=2&A=1&a=1&a')), 'A=1&a=&a=1&a=2');
});

test('rahasia klien diturunkan dari kunci induk, key id, dan versi', () => {
  const kunciInduk = 'kunci-induk-khusus-tes';
  const keyId = 'intk_0123456789abcdef0123';
  const harapan = 'ints_' + crypto.createHmac('sha256', kunciInduk)
    .update(`integ-api-secret:v1:${keyId}:1`).digest('base64url');
  assert.equal(fms.rahasiaKlien(kunciInduk, keyId, 1), harapan);
  assert.notEqual(fms.rahasiaKlien(kunciInduk, keyId, 2), harapan);
  assert.throws(() => fms.rahasiaKlien('', keyId, 1));
});

test('pembanding waktu-konstan menolak bentuk yang salah tanpa melempar', () => {
  const benar = VEKTOR.tandaTangan;
  assert.equal(fms.samaAman(benar, benar), true);
  for (const salah of ['', benar.slice(1), benar + '0', benar.toUpperCase(), 'z'.repeat(64), undefined, null, 1, [benar]]) {
    assert.equal(fms.samaAman(benar, salah), false, String(salah));
  }
  assert.match(sumber, /timingSafeEqual/);
});

function masukan(kunciInduk, badan, tambahan = {}) {
  const keyId = 'intk_0123456789abcdef0123';
  const header = fms.headerBertanda(kunciInduk, {
    key_id: keyId, method: 'POST', path: '/webhook/in/test', body: badan, idempotency_key: 'uji-idem-0001',
  });
  return {
    key_id: keyId,
    secret_version: 1,
    method: 'POST',
    path: '/webhook/in/test',
    query: [],
    timestamp: header['X-FMS-Timestamp'],
    nonce: header['X-FMS-Nonce'],
    signature: header['X-FMS-Signature'],
    body_b64: Buffer.from(badan).toString('base64'),
    ...tambahan,
  };
}

test('periksaTandaTangan: cocok, lalu gagal bila badan, path, atau kunci induk berubah', () => {
  const kunciInduk = 'kunci-induk-khusus-tes';
  const masuk = masukan(kunciInduk, '{"a":1}');
  assert.equal(fms.periksaTandaTangan(kunciInduk, masuk), true);
  assert.equal(fms.periksaTandaTangan(kunciInduk, { ...masuk, body_b64: Buffer.from('{"a":2}').toString('base64') }), false);
  assert.equal(fms.periksaTandaTangan(kunciInduk, { ...masuk, path: '/webhook/in/web' }), false);
  assert.equal(fms.periksaTandaTangan(kunciInduk, { ...masuk, query: [['a', '1']] }), false);
  assert.equal(fms.periksaTandaTangan('kunci-lain', masuk), false);
  assert.equal(fms.periksaTandaTangan(kunciInduk, { ...masuk, query: '%E0%A4%A' }), false);
});

// Menjalankan isi Code node seperti n8n: isi berkas menjadi badan fungsi dengan $input dan $env.
function jalankanSebagaiCodeNode(kode, item, env) {
  const fungsi = require('node:vm').runInNewContext(
    `(function ($input, $env, require, Buffer, module) {\n${kode}\n})`, { URIError, Date, Math, encodeURIComponent, decodeURIComponent },
  );
  return fungsi({ all: () => [{ json: item }] }, env, require, Buffer, undefined);
}

test('isi Code node memeriksa dan menandatangani tanpa mengeluarkan rahasia', () => {
  const env = { INTEGRATION_MASTER_KEY: 'kunci-induk-khusus-tes' };
  const [hasil] = jalankanSebagaiCodeNode(sumber, masukan(env.INTEGRATION_MASTER_KEY, '{"a":1}'), env);
  assert.equal(hasil.json.tanda_tangan_cocok, true);
  assert.doesNotMatch(JSON.stringify(hasil), /ints_/);
  const [keluar] = jalankanSebagaiCodeNode(sumber, {
    operasi: 'sign', key_id: 'intk_0123456789abcdef0123', method: 'POST', path: '/x', body: 'y',
  }, env);
  assert.match(keluar.json.headers['X-FMS-Signature'], /^[0-9a-f]{64}$/);
  assert.doesNotMatch(JSON.stringify(keluar), /ints_/);
});

// ---- Workflow di repo ----

const nama = readdirSync(new URL('workflows/', akar)).filter((n) => n.endsWith('.json') && n !== 'manifest.json').sort();
const workflow = Object.fromEntries(nama.map((n) => [n.slice(0, -5), baca(`workflows/${n}`)]));
const node = (kode, namaNode) => workflow[kode].nodes.find((n) => n.name === namaNode);

test('Code node "FMS1" identik dengan tests/fms1.js', () => {
  for (const kode of ['lib-fms1-verify', 'lib-fms1-sign']) {
    assert.equal(node(kode, 'FMS1')?.parameters.jsCode, sumber, `${kode}: salin ulang tests/fms1.js`);
  }
});

test('tidak ada salinan lain dari penghitung tanda tangan', () => {
  for (const [kode, wf] of Object.entries(workflow)) {
    for (const n of wf.nodes) {
      if (n.name !== 'FMS1') assert.doesNotMatch(n.parameters.jsCode ?? '', /createHmac/, `${kode} / ${n.name}`);
    }
  }
});

test('manifest memuat semua workflow, dan id = nama = nama berkas', () => {
  const manifest = baca('workflows/manifest.json').workflows;
  assert.deepEqual(manifest.map((w) => w.berkas).sort(), nama);
  for (const w of manifest) {
    assert.equal(w.berkas, `${w.id}.json`);
    assert.equal(workflow[w.id].id, w.id);
    assert.equal(workflow[w.id].name, w.id);
    assert.deepEqual(Object.keys(w.aktif).sort(), ['production', 'staging']);
  }
});

test('ekspor workflow tersaring: tanpa pinData, pemilik, atau ID kredensial', () => {
  for (const [kode, wf] of Object.entries(workflow)) {
    assert.deepEqual(wf.pinData ?? {}, {}, `${kode}: pinData`);
    for (const kunci of ['shared', 'homeProject', 'ownedBy', 'staticData', 'meta', 'versionId', 'activeVersionId']) {
      assert.ok(wf[kunci] === undefined || wf[kunci] === null, `${kode}: ${kunci}`);
    }
    for (const n of wf.nodes) {
      for (const kredensial of Object.values(n.credentials ?? {})) {
        // Kunci "id" wajib ada dan bernilai null. Tanpa kunci itu, impor n8n bisa memakai
        // kredensial lain yang sejenis tanpa peringatan (mis. integ_owner).
        assert.ok(Object.hasOwn(kredensial, 'id') && kredensial.id === null, `${kode} / ${n.name}: id kredensial harus null`);
        assert.ok(['integ_app (Integration DB)', 'Telegram Integrasi'].includes(kredensial.name), `${kode} / ${n.name}`);
      }
    }
    assert.doesNotMatch(JSON.stringify(wf), /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/, `${kode}: alamat email`);
  }
});

test('parameter SQL selalu berupa satu array, tidak pernah disisipkan ke teks SQL', () => {
  for (const [kode, wf] of Object.entries(workflow)) {
    for (const n of wf.nodes.filter((x) => x.type === 'n8n-nodes-base.postgres')) {
      assert.ok(!n.parameters.query.includes('{{'), `${kode} / ${n.name}: {{ }} di dalam SQL`);
      const parameter = n.parameters.options.queryReplacement;
      if (n.parameters.query.includes('$1')) assert.match(parameter ?? '', /^=\{\{ \[[\s\S]*\}\}$/, `${kode} / ${n.name}`);
    }
  }
});

test('galat dilaporkan sekali: pustaka dan konsumen tanpa errorWorkflow, lainnya ke 00-error-handler', () => {
  for (const [kode, wf] of Object.entries(workflow)) {
    const harapan = /^(lib-|99-)/.test(kode) || kode === '00-error-handler' ? undefined : '00-error-handler';
    assert.equal(wf.settings.errorWorkflow, harapan, kode);
  }
});

// Di bawah 1.3, mode "each" dengan keluaran galat membuang item gagal selain yang pertama.
test('sub-workflow per item memakai executeWorkflow 1.3 ke atas', () => {
  const perItem = Object.entries(workflow).flatMap(([kode, wf]) => wf.nodes
    .filter((n) => n.type === 'n8n-nodes-base.executeWorkflow' && n.parameters.mode === 'each')
    .map((n) => [`${kode} / ${n.name}`, n.typeVersion]));
  assert.ok(perItem.length > 0);
  for (const [nama, versi] of perItem) assert.ok(versi >= 1.3, nama);
});

test('enam router identik selain nama sumbernya', () => {
  const sumberRouter = ['web', 'lms', 'teone', 'finance', 'portal', 'test'];
  // webhookId wajib berbeda per webhook, jadi tidak ikut dibandingkan.
  const bentuk = (source) => JSON.stringify(workflow[`00-router-${source}`], (kunci, nilai) => (kunci === 'webhookId' ? undefined : nilai))
    .replaceAll(`00-router-${source}`, '00-router-<source>')
    .replaceAll(`in/${source}`, 'in/<source>')
    .replaceAll(`"source":"${source}"`, '"source":"<source>"');
  const acuan = bentuk('test');
  for (const source of sumberRouter) assert.equal(bentuk(source), acuan, source);
});

// Versi 1 dengan binaryData: n8n tidak mengurai badan sebelum workflow berjalan. Di versi lain
// badan JSON bersarang dalam tanpa tanda tangan membuat router macet dan memicu alert, dan
// ekspor ulang dari editor tidak boleh diam-diam menaikkan versinya.
test('webhook router memakai badan mentah tanpa diurai n8n', () => {
  for (const source of ['web', 'lms', 'teone', 'finance', 'portal', 'test']) {
    const webhook = workflow[`00-router-${source}`].nodes.find((n) => n.type === 'n8n-nodes-base.webhook');
    assert.equal(webhook.typeVersion, 1, source);
    assert.deepEqual(webhook.parameters.options, { binaryData: true }, source);
    assert.equal(webhook.parameters.path, `in/${source}`);
    assert.equal(webhook.parameters.httpMethod, 'POST');
    assert.ok(webhook.webhookId, `${source}: webhookId`);
  }
});
