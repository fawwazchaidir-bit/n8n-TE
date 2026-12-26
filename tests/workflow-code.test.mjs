// Menguji isi Code node di workflows/ (F0-6): validasi amplop di lib-router, penyaring data
// pribadi di 00-error-handler, normalisasi nomor, dan pembentuk amplop.
//   node --test tests/workflow-code.test.mjs
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { test } from 'node:test';
import vm from 'node:vm';

const require = createRequire(import.meta.url);
const kode = (workflow, node) => JSON.parse(
  readFileSync(new URL(`../workflows/${workflow}.json`, import.meta.url), 'utf8'),
).nodes.find((n) => n.name === node).parameters.jsCode;

// Meniru Code node: $input, $('Node'), $env, $workflow. Hasilnya disalin keluar dari sandbox.
function jalankan(workflow, node, { masuk = [{}], lain = {}, env = {}, nama = workflow } = {}) {
  const item = (daftar) => ({
    all: () => daftar.map((json) => ({ json })),
    first: () => ({ json: daftar[0] }),
    isExecuted: true,
  });
  const $ = (n) => (n in lain ? item([lain[n]]) : { isExecuted: false });
  const fungsi = vm.runInNewContext(
    `(function ($input, $, $env, $workflow, require, Buffer, TextDecoder) {\n${kode(workflow, node)}\n})`,
  );
  const hasil = fungsi(item(masuk), $, env, { name: nama }, require, Buffer, TextDecoder);
  return JSON.parse(JSON.stringify(hasil)).map((i) => i.json);
}

// ---- lib-router: amplop event v1 (D-10) ----

const SAH = {
  event_id: '01J8Z3K5M2N4P6Q8R0S2T4V6W8',
  event_type: 'test.ping',
  event_version: 1,
  source: 'test',
  occurred_at: '2027-01-15T09:30:00+07:00',
  data: {},
};

function periksa(badan, ubah = {}) {
  const teks = typeof badan === 'string' ? badan : JSON.stringify(badan);
  const asal = {
    source: 'test', content_type: 'application/json', key_id: 'intk_0123456789abcdef0123',
    idempotency_key: SAH.event_id, body_b64: Buffer.from(teks).toString('base64'), ...ubah.asal,
  };
  const verifikasi = { sah: true, source: 'test', scopes: ['events:write'], ...ubah.verifikasi };
  return jalankan('lib-router', 'Periksa isi', { masuk: [verifikasi], lain: { Mulai: asal } })[0];
}

test('amplop sah disimpan apa adanya', () => {
  const teks = JSON.stringify(SAH, null, 3);
  const hasil = periksa(teks);
  assert.equal(hasil.simpan, true);
  assert.equal(hasil.payload, teks);
  for (const occurred_at of ['2028-02-29T23:59:59.123Z', '2027-01-15T09:30:00-05:30']) {
    assert.equal(periksa({ ...SAH, occurred_at }).simpan, true, occurred_at);
  }
  assert.equal(periksa({ ...SAH, correlation: { lead_id: 'x' } }).simpan, true);
});

test('tanda tangan, sumber, dan scope diperiksa sebelum isi', () => {
  assert.equal(periksa('bukan json', { verifikasi: { sah: false } }).status, 401);
  assert.equal(periksa('bukan json', { verifikasi: { source: 'web' } }).status, 403);
  assert.equal(periksa('bukan json', { verifikasi: { scopes: [] } }).status, 403);
  assert.equal(periksa(SAH, { asal: { content_type: 'multipart/form-data' } }).status, 415);
});

test('amplop tidak sah dijawab 422', () => {
  const kasus = {
    'bukan objek': '[1]',
    'bukan json': '{"event_id":',
    'field tidak dikenal': { ...SAH, lain: 1 },
    constructor: JSON.stringify(SAH).replace('{', '{"constructor":1,'),
    __proto__: JSON.stringify(SAH).replace('{', '{"__proto__":{},'),
    'event_id huruf kecil': { ...SAH, event_id: SAH.event_id.toLowerCase() },
    'event_id terlalu pendek': { ...SAH, event_id: 'ABC' },
    'event_type tanpa titik': { ...SAH, event_type: 'ping' },
    'event_version nol': { ...SAH, event_version: 0 },
    'event_version teks': { ...SAH, event_version: '1' },
    'source beda dengan alamat': { ...SAH, source: 'web' },
    '30 Februari': { ...SAH, occurred_at: '2027-02-30T00:00:00Z' },
    'tanpa offset': { ...SAH, occurred_at: '2027-02-01T00:00:00' },
    'correlation bukan objek': { ...SAH, correlation: [] },
    'data hilang': { ...SAH, data: undefined },
    'data array': { ...SAH, data: [] },
    'karakter nol': { ...SAH, data: { x: 'a\u0000b' } },
    'surrogate tunggal': { ...SAH, data: { x: '\ud800' } },
    'angka tak hingga': JSON.stringify(SAH).replace('"data":{}', '"data":{"x":1e999}'),
  };
  for (const [nama, badan] of Object.entries(kasus)) assert.equal(periksa(badan).status, 422, nama);
  assert.equal(periksa(SAH, { asal: { idempotency_key: SAH.event_id.replace(/8$/, '9') } }).status, 422);
  const bukanUtf8 = Buffer.from(JSON.stringify(SAH).replace('"data":{}', '"data":{"x":"?"}'));
  bukanUtf8[bukanUtf8.indexOf('?')] = 0xff;
  assert.equal(periksa(SAH, { asal: { body_b64: bukanUtf8.toString('base64') } }).status, 422);
});

test('susunan bersarang dibatasi 32 tingkat', () => {
  // Amplop = tingkat 1, data = tingkat 2; sisanya array bersarang di dalam data.
  const bersarang = (tingkat) => JSON.stringify(SAH).replace('"data":{}',
    `"data":{"x":${'['.repeat(tingkat - 2)}${']'.repeat(tingkat - 2)}}`);
  assert.equal(periksa(bersarang(32)).simpan, true);
  assert.equal(periksa(bersarang(33)).status, 422);
  assert.equal(periksa(bersarang(5000)).status, 422);
  // Nilai yang tertimpa kunci ganda tidak ada di hasil JSON.parse, tetapi tetap diurai Postgres.
  const tertimpa = bersarang(5000).replace('}}', '},"data":{}}');
  assert.deepEqual(JSON.parse(tertimpa).data, {});
  assert.equal(periksa(tertimpa).status, 422);
  // Kurung di dalam string tidak dihitung, termasuk sesudah tanda kutip yang di-escape.
  assert.equal(periksa({ ...SAH, data: { x: `"\\${'['.repeat(100)}{` } }).simpan, true);
});

test('angka berpangkat dibatasi, karena jsonb mengembangkannya penuh', () => {
  const dengan = (x) => JSON.stringify(SAH).replace('"data":{}', `"data":{"x":${x}}`);
  for (const x of ['1e30', '-1.5E-30', '2.5e+7', '1e0000000030', '"1e-99999"', 'true', 'false', 'null']) {
    assert.equal(periksa(dengan(x)).simpan, true, x);
  }
  for (const x of ['1e31', '1E-31', '1e-16000', '0e+999', '[1e-400]', '{"y":1.0e-20000}']) {
    assert.equal(periksa(dengan(x)).status, 422, x);
  }
  // Juga bila tertimpa kunci ganda.
  assert.equal(periksa(dengan('1e-16000').replace('}}', '},"data":{}}')).status, 422);
});

test('pemeriksaan teks mentah tetap cepat pada badan 1 MB penuh tanda kutip', () => {
  const badan = { ...SAH, data: { x: '"\\'.repeat(120000), y: Array(50000).fill('a') } };
  const mulai = performance.now();
  assert.equal(periksa(badan).simpan, true);
  assert.ok(performance.now() - mulai < 5000);
});

test('badan yang ditolak jsonb dijawab 422, bukan diterima atau 500', () => {
  const jawab = (baris) => jalankan('lib-router', 'Diterima', {
    masuk: [baris], lain: { 'Periksa isi': { event_id: SAH.event_id } },
  })[0];
  assert.equal(jawab({ sah: false, baru: null }).status, 422);
  assert.equal(jawab({ sah: true, baru: SAH.event_id }).status, 202);
  assert.equal(jawab({ sah: true, baru: null }).status, 200);
});

// ---- 00-error-handler: alert tanpa data pribadi ----

test('alert disaring dari email, nomor, dan nilai baris database', () => {
  const [alert] = jalankan('00-error-handler', 'Susun alert', {
    env: { INTEG_ENV: 'staging' },
    masuk: [{
      level: 'GAGAL', workflow: '99-x', event_type: 'test.ping', ref: '01J8Z3K5M2N4P6Q8R0S2T4V6W8',
      pesan: 'Key (phone)=(6280000000000) sudah ada; kirim ke orang@contoh.invalid atau +62 800-0000-0000 <b>',
    }],
  });
  assert.ok(alert.teks.startsWith('[STAGING] GAGAL\n'));
  assert.doesNotMatch(alert.teks, /6280000000000|orang@|800-0000|<b>/);
  assert.match(alert.teks, /&lt;b&gt;/);
  assert.match(alert.teks, /01J8Z3K5M2N4P6Q8R0S2T4V6W8/);
});

test('nilai panjang berkutip disamarkan walau ada kutip nama kolom di depannya', () => {
  const pesan = (p) => jalankan('00-error-handler', 'Susun alert', {
    env: { INTEG_ENV: 'staging' }, masuk: [{ level: 'GAGAL', workflow: '99-x', pesan: p }],
  })[0].pesan;
  const nilai = 'Budi Contoh Fiktif Wijaya Kusuma';
  for (const p of [
    `kolom "nama" menolak nilai untuk baris milik "${nilai}"`,
    `kolom "Nama Kolom" menolak nilai untuk baris milik "${nilai}"`,
    `bad " value: "${nilai}"`,
    `terpotong "${nilai}" "`,
    `invalid: "{\\"x\\":\\"${nilai}\\"}"`,
  ]) assert.doesNotMatch(pesan(p), /Budi|Kusuma/, p);
  // Nama tabel dan constraint tidak membuat penjelasannya ikut hilang.
  assert.match(pesan('new row for relation "event_inbox" violates check constraint "uji_tolak"'),
    /violates check constraint/);
  // Galat workflow yang disimpan ke failed_events disaring dengan cara yang sama.
  const [galat] = jalankan('00-error-handler', 'Dari galat', {
    masuk: [{ workflow: { name: '00-dispatcher' }, execution: { id: '1', lastNodeExecuted: 'Ambil',
      error: { message: `kolom "nama" menolak "${nilai}"` } } }],
  });
  assert.doesNotMatch(galat.pesan, /Budi/);
});

test('produksi tanpa label, dan sidik alert tidak bergantung pada ref atau percobaan', () => {
  const susun = (ref, rincian, env) => jalankan('00-error-handler', 'Susun alert', {
    env: { INTEG_ENV: env },
    masuk: [{ level: 'GAGAL', workflow: '99-x', event_type: 'test.ping', ref, rincian, pesan: 'sama' }],
  })[0];
  assert.ok(susun('a', 'percobaan 1', 'production').teks.startsWith('GAGAL\n'));
  assert.equal(susun('a', 'percobaan 1', 'staging').fingerprint, susun('b', 'percobaan 2', 'staging').fingerprint);
});

test('alert yang sangat panjang dipotong di bawah batas Telegram', () => {
  const [alert] = jalankan('00-error-handler', 'Susun alert', {
    env: { INTEG_ENV: 'staging' },
    masuk: [{ level: 'INFO', workflow: '00-dispatcher', event_type: `uji.${'a'.repeat(6000)}`, ref: 'x', pesan: '<' }],
  });
  assert.ok(alert.teks.length < 500);
  const [ringkasan] = jalankan('00-error-handler', 'Susun alert', {
    env: { INTEG_ENV: 'staging' },
    masuk: [{ level: 'RINGKASAN', workflow: '00-daily-summary', pesan: '<'.repeat(6000) }],
  });
  // Batas Telegram dihitung sesudah entitas HTML diurai.
  assert.equal(Array.from(ringkasan.teks.replace(/&(amp|lt|gt);/g, 'x')).length, 3500);
});

test('galat router sebelum tanda tangan terbukti tidak menulis apa pun', () => {
  const galat = (wf, node, message = 'x') => jalankan('00-error-handler', 'Dari galat', {
    masuk: [{ workflow: { name: wf }, execution: { id: '1', lastNodeExecuted: node, error: { message } } }],
  });
  // Unggahan terputus, lib-router sedang tidak aktif, n8n mati di tengah eksekusi.
  assert.deepEqual(galat('00-router-web', 'Webhook'), []);
  assert.deepEqual(galat('00-router-test', 'Proses', 'Workflow is not active and cannot be executed.'), []);
  assert.deepEqual(galat('00-router-test', 'Proses', 'Workflow did not finish, possible out-of-memory issue'), []);
  // "Ke dispatcher" hanya jalan sesudah 202; workflow selain router selalu dilaporkan.
  assert.equal(galat('00-router-test', 'Ke dispatcher')[0].catat, true);
  assert.equal(galat('00-dispatcher', 'Webhook')[0].catat, true);
});

test('galat penyimpanan dilaporkan lib-router sendiri, dan pengirim dijawab 500', () => {
  const lib = JSON.parse(readFileSync(new URL('../workflows/lib-router.json', import.meta.url)));
  const tujuan = (dari, keluaran) => lib.connections[dari].main[keluaran].map((c) => c.node);
  assert.deepEqual(tujuan('Simpan', 1), ['Galat simpan']);
  assert.deepEqual(tujuan('Galat simpan', 0), ['Lapor']);
  assert.equal(lib.nodes.find((n) => n.name === 'Lapor').parameters.workflowId.value, '00-error-handler');
  assert.equal(jalankan('lib-router', 'Jawab gagal', { masuk: [{}] })[0].status, 500);
});

// ---- konsumen, dispatcher, retry ----

test('event yang tidak diklaim hanya dianggap sudah bila done atau skipped', () => {
  const hasil = (status) => jalankan('99-template-consumer', 'Lewati', {
    masuk: [{ status }], lain: { Mulai: { event_id: SAH.event_id } },
  })[0].hasil;
  for (const status of ['done', 'skipped']) assert.equal(hasil(status), 'sudah', status);
  // "failed" milik antrean retry: menganggapnya selesai akan menutup kegagalan tanpa dikerjakan.
  for (const status of ['processing', 'failed', undefined]) assert.equal(hasil(status), 'sedang', String(status));
});

const bacaWorkflow = (nama) => JSON.parse(readFileSync(new URL(`../workflows/${nama}.json`, import.meta.url)));

test('dispatcher dan retry tidak pernah memegang badan event', () => {
  // Badan puluhan event sekaligus menghabiskan memori n8n; konsumen memuatnya satu per satu.
  for (const nama of ['00-dispatcher', '00-retry-failed']) {
    assert.doesNotMatch(JSON.stringify(bacaWorkflow(nama).nodes), /payload/, nama);
  }
});

test('konsumen memuat badan sendiri, dan tidak menandai selesai bila badannya hilang', () => {
  const kerja = (payload) => jalankan('99-template-consumer', 'Pekerjaan', {
    lain: { Mulai: { event_id: SAH.event_id, source: 'test' }, Muat: { payload } },
  });
  assert.deepEqual(kerja(SAH), [{ selesai: true }]);
  // Retensi mengosongkan payload sesudah 90 hari.
  assert.throws(() => kerja(null), /tidak tersimpan/);
  assert.throws(() => kerja({ ...SAH, data: { simulasi_gagal: true } }), /simulasi/);
  const wf = bacaWorkflow('99-template-consumer');
  assert.deepEqual(wf.connections.Muat.main[0].map((c) => c.node), ['Shadow?']);
});

// ---- pustaka ----

test('lib-normalize-phone', () => {
  const kasus = [
    ['0800-0000-0000', '6280000000000'],
    ['+62 800 0000 0000', '6280000000000'],
    ['62800000000', '62800000000'],
    ['(0800) 000.000', '62800000000'],
    ['0800-000', null],
    ['abc', null],
    ['', null],
    [undefined, null],
    ['08000000000000000', null],
  ];
  const hasil = jalankan('lib-normalize-phone', 'Normalisasi', { masuk: kasus.map(([phone]) => ({ phone })) });
  assert.deepEqual(hasil.map((h) => h.phone_normalized), kasus.map(([, harapan]) => harapan));
});

test('lib-build-envelope membuat amplop yang diterima router', () => {
  const [hasil] = jalankan('lib-build-envelope', 'Bentuk', {
    masuk: [{ event_type: 'test.ping', source: 'test', data: { a: 1 } }],
  });
  assert.equal(periksa(hasil.body, { asal: { idempotency_key: hasil.event_id } }).simpan, true);
  assert.match(hasil.envelope.occurred_at, /\+07:00$/);
  assert.equal(crypto.createHash('sha256').update(Buffer.from(hasil.body_b64, 'base64')).digest('hex'),
    crypto.createHash('sha256').update(hasil.body).digest('hex'));
  assert.throws(() => jalankan('lib-build-envelope', 'Bentuk', { masuk: [{ event_type: 'Salah' }] }));
});
