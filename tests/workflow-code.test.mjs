// Menguji isi Code node di workflows/ (F0-6): validasi amplop di lib-router, penyaring data
// pribadi di 00-error-handler, normalisasi nomor, dan pembentuk amplop.
//   node --test tests/workflow-code.test.mjs
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { readdirSync, readFileSync } from 'node:fs';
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

const dengan = (x) => JSON.stringify(SAH).replace('"data":{}', () => `"data":{"x":${x}}`);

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
  for (const x of ['1e15', '-1.5E-30', '2.5e+7', '1e0000000015', '"1e-99999"', 'true', 'false', 'null']) {
    assert.equal(periksa(dengan(x)).simpan, true, x);
  }
  for (const x of ['1E-31', '1e-16000', '0e+999', '[1e-400]', '{"y":1.0e-20000}']) {
    assert.deepEqual(periksa(dengan(x)).jawaban, { status: 'invalid', field: 'body' }, x);
  }
  // Juga bila tertimpa kunci ganda.
  assert.equal(periksa(dengan('1e-16000').replace('}}', '},"data":{}}')).status, 422);
});

test('pemeriksaan teks mentah tetap cepat pada badan sepenuh batas', () => {
  const kutip = { ...SAH, data: { x: '"\\'.repeat(30000), y: Array(30000).fill('a') } };
  const angka = { ...SAH, data: { x: Array(130000).fill(7) } };
  for (const badan of [kutip, angka]) {
    const panjang = Buffer.byteLength(JSON.stringify(badan));
    assert.ok(panjang > 200000 && panjang <= 262144, `${panjang}`);
    const mulai = performance.now();
    assert.equal(periksa(badan).simpan, true);
    assert.ok(performance.now() - mulai < 5000);
  }
});

// ---- lib-router: B0-1, batas 256 KiB dan angka di atas 2^53 ----

// Amplop sah yang panjangnya persis `byte`.
function amplopSepanjang(byte, isi = 'x') {
  const kosong = Buffer.byteLength(JSON.stringify({ ...SAH, data: { isi: '' } }));
  const lebar = Buffer.byteLength(isi);
  const teks = JSON.stringify({ ...SAH, data: { isi: isi.repeat(Math.floor((byte - kosong) / lebar)) } });
  return teks + ' '.repeat(byte - Buffer.byteLength(teks));
}

const TERLALU_BESAR = { status: 'too_large', code: 'ENVELOPE_TOO_LARGE' };
const ANGKA_BESAR = { status: 'invalid', code: 'NUMBER_TOO_LARGE' };

test('B0-1: badan 262.144 byte diterima, 262.145 byte ditolak 413', () => {
  for (const isi of ['x', 'é', '€']) {
    assert.equal(Buffer.byteLength(amplopSepanjang(262144, isi)), 262144);
    assert.equal(periksa(amplopSepanjang(262144, isi)).simpan, true, isi);
    const lebih = periksa(amplopSepanjang(262145, isi));
    assert.equal(lebih.status, 413, isi);
    assert.deepEqual(lebih.jawaban, TERLALU_BESAR);
    assert.equal(lebih.kode_tolak, 'ENVELOPE_TOO_LARGE');
  }
});

test('B0-1: angka di atas 9007199254740991 ditolak 422, sebelum badan diurai', () => {
  const terima = ['9007199254740991', '-9007199254740991', '9.007199254740991e15', '900719925474099.1e1',
    '1000000000000000', '0.00000000000000000001', '"9999999999999999999"', '"-9007199254740992"',
    '"a\\"9007199254740992"', '["\\\\","9007199254740992"]', '"\\u0022 9007199254740992"',
    '{"9007199254740992":1}', '[[["12345678901234567890"]]]'];
  for (const x of terima) assert.equal(periksa(dengan(x)).simpan, true, x);
  const tolak = ['9007199254740992', '-9007199254740992', '9007199254740993', '10000000000000000',
    '9007199254740991.5', '9007199254740992.0', '9.007199254740992e15', '1e16', '1e20', '1E+30', '1e999',
    '1e99999999999999999999', '0.000001e22', '12345678901234567890',
    '[1,[2,[\n\t 9007199254740992 ]]]', '{"a":"\\"","b":9007199254740992}', '{"a":"\\\\","b":9007199254740992}',
    '{"a":1,\r\n"b" :\n-9007199254740992}'];
  for (const x of tolak) {
    const hasil = periksa(dengan(x));
    assert.equal(hasil.status, 422, x);
    assert.deepEqual(hasil.jawaban, ANGKA_BESAR, x);
    assert.equal(hasil.kode_tolak, 'NUMBER_TOO_LARGE', x);
    assert.equal(hasil.simpan, false, x);
  }
  // Di luar data pun sama, termasuk nilai yang tertimpa kunci ganda.
  for (const badan of [
    JSON.stringify(SAH).replace('"event_version":1', '"event_version":9007199254740992'),
    dengan('9007199254740992').replace('}}', '},"data":{}}'),
  ]) assert.deepEqual(periksa(badan).jawaban, ANGKA_BESAR, badan);
  // Dipindai dari teks mentah: badan yang bukan JSON pun ditolak di sini, tanpa diurai.
  assert.deepEqual(periksa('{"x": 9007199254740992,').jawaban, ANGKA_BESAR);
});

test('B0-1: batas angka sama dengan hitungan BigInt untuk bentuk acak', () => {
  let benih = 7;
  const acak = (n) => { benih = (benih * 48271) % 2147483647; return benih % n; };
  const digit = (n) => Array.from({ length: n }, () => '0123456789'[acak(10)]).join('');
  const BATAS = 9007199254740991n;
  let ditolak = 0;
  for (let i = 0; i < 1000; i += 1) {
    // Sepertiga contoh sengaja berada di sekitar batas.
    const sumber = acak(3) === 0 ? String(BATAS + BigInt(acak(21) - 10)) : (1 + acak(9)) + digit(acak(20));
    const koma = 1 + acak(sumber.length);
    const nol = acak(5) === 0;
    const bulat = nol ? '0' : sumber.slice(0, koma);
    const pecahan = nol ? '0'.repeat(acak(5)) + sumber : sumber.slice(koma);
    // Pangkat yang mengembalikan koma ke tempatnya, atau pangkat bebas.
    const geser = acak(2) === 0 ? pecahan.length : acak(29) - 5;
    const literal = (acak(2) ? '-' : '') + bulat + (pecahan ? '.' + pecahan : '') + (acak(4) === 0 ? '' : `e${geser}`);
    const pangkat = BigInt(/e(-?\d+)$/.exec(literal)?.[1] ?? 0) - BigInt(pecahan.length);
    const nilai = BigInt(bulat + pecahan);
    const lewat = pangkat >= 0n ? nilai * 10n ** pangkat > BATAS : nilai > BATAS * 10n ** -pangkat;
    assert.equal(periksa(dengan(literal)).kode_tolak === 'NUMBER_TOO_LARGE', lewat, literal);
    ditolak += lewat ? 1 : 0;
  }
  assert.ok(ditolak > 200 && ditolak < 800, `${ditolak}`);
});

test('B0-1: tanda tangan, sumber, dan scope tetap diperiksa lebih dulu', () => {
  for (const badan of [amplopSepanjang(300000), dengan('9007199254740992')]) {
    assert.equal(periksa(badan, { verifikasi: { sah: false } }).status, 401);
    assert.equal(periksa(badan, { verifikasi: { source: 'web' } }).status, 403);
    assert.equal(periksa(badan, { asal: { content_type: 'text/plain' } }).status, 415);
    assert.equal(periksa(badan, { verifikasi: { sah: false } }).kode_tolak, undefined);
  }
  // Penolakan lain tidak ikut dihitung.
  assert.equal(periksa('bukan json').kode_tolak, undefined);
  assert.equal(periksa({ ...SAH, lain: 1 }).kode_tolak, undefined);
});

test('B0-1: penolakan berkode dihitung tanpa alert dan tanpa event_inbox', () => {
  const lib = JSON.parse(readFileSync(new URL('../workflows/lib-router.json', import.meta.url)));
  const tujuan = (dari, keluaran) => (lib.connections[dari]?.main[keluaran] || []).map((c) => c.node);
  assert.deepEqual(tujuan('Perlu disimpan?', 1), ['Dihitung?']);
  assert.deepEqual(tujuan('Dihitung?', 0), ['Catat tolak']);
  assert.deepEqual(tujuan('Dihitung?', 1), ['Ditolak']);
  assert.deepEqual(tujuan('Catat tolak', 0), ['Ditolak']);
  assert.deepEqual(tujuan('Ditolak', 0), []);
  const catat = lib.nodes.find((n) => n.name === 'Catat tolak');
  assert.equal(catat.parameters.query, 'select catat_tolak($1, $2)');
  // Database yang bermasalah tidak boleh mengubah 413 atau 422 menjadi 500 yang diulang terus.
  assert.equal(catat.onError, 'continueRegularOutput');
  // Sesudah dicatat, jawabannya tetap hasil "Periksa isi".
  const isi = periksa(dengan('1e20'));
  assert.deepEqual(jalankan('lib-router', 'Ditolak', { masuk: [{ catat_tolak: '' }], lain: { 'Periksa isi': isi } }), [isi]);
});

test('B0-1: ringkasan harian memuat jumlah penolakan per kode', () => {
  const susun = (baris) => jalankan('00-daily-summary', 'Susun', { masuk: baris })[0].pesan;
  const tolak = [
    { code: 'ENVELOPE_TOO_LARGE', source: 'test', jumlah: 1 },
    { code: 'NUMBER_TOO_LARGE', source: 'test', jumlah: 2 },
    { code: 'NUMBER_TOO_LARGE', source: 'web', jumlah: '3' },
  ];
  assert.match(susun([{ tolak, sumber: 'test', diterima: 4, gagal: 0, dead: 0, dead_lama: 0 }]),
    /test: diterima 4, gagal 0, dead 0\nditolak ENVELOPE_TOO_LARGE: 1 \(test 1\)\nditolak NUMBER_TOO_LARGE: 5 \(test 2, web 3\)\nbackup:/);
  assert.match(susun([{ tolak: [], sumber: null }]), /tidak ada event dan tidak ada kegagalan\nbackup:/);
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

const ULID = '01J8Z3K5M2N4P6Q8R0S2T4V6W8';
const alertDari = (masuk, env = 'staging') => jalankan('00-error-handler', 'Susun alert', {
  env: { INTEG_ENV: env }, masuk: [masuk],
})[0];
const dasar = { level: 'GAGAL', workflow: '99-x', event_type: 'test.ping', ref: ULID };

test('B0-2: alert hanya memuat kode, workflow, jenis event, ID event, dan kode galat', () => {
  const nama = 'Budi Contoh Fiktif';
  const rahasia = /Budi|Contoh|Fiktif|orang@|6280000000000|800-0000|rahasia|payload/;
  for (const pesan of [
    `kolom "nama" menolak nilai "${nama}"`,
    `Key (phone)=(6280000000000) sudah ada untuk '${nama}'`,
    'kirim ke orang@contoh.invalid atau +62 800-0000-0000 gagal',
    `{"data":{"nama":"${nama}","payload":"rahasia"}}`,
    `${nama} tidak ditemukan`,
    `baris pertama\n${nama}\n<b>rahasia</b>`,
    `node Pekerjaan ${nama}: invalid input syntax for type integer: "${nama}"`,
  ]) {
    const alert = alertDari({ ...dasar, pesan, catat: true, rincian: nama });
    assert.doesNotMatch(alert.teks, rahasia, pesan);
    assert.match(alert.teks,
      new RegExp(`^\\[STAGING\\] GAGAL\nWorkflow: 99-x\nJenis event: test\\.ping\nEvent: ${ULID}\nKode galat: [A-Z_0-9]+$`), pesan);
    // Pesan utuh tetap diteruskan ke failed_events.
    assert.equal(alert.pesan, pesan);
  }
});

test('B0-2: bagian alert yang bentuknya tidak sesuai tidak ikut', () => {
  const nama = 'Budi Contoh';
  const alert = alertDari({ level: nama, workflow: `x\n${nama}`, event_type: nama, ref: nama, pesan: nama });
  assert.equal(alert.teks, '[STAGING] GAGAL\nWorkflow: tidak dikenal\nKode galat: UNKNOWN');
  assert.equal(alertDari({}).teks, '[STAGING] GAGAL\nWorkflow: tidak dikenal\nKode galat: UNKNOWN');
  // Teks bebas hanya untuk ringkasan harian.
  assert.doesNotMatch(alertDari({ level: 'RINGKASAN', workflow: '99-x', pesan: nama }).teks, /Budi/);
  assert.match(alertDari({ level: 'RINGKASAN', workflow: '00-daily-summary', pesan: 'web: diterima 1\nbackup: ada' }).teks,
    /^\[STAGING\] RINGKASAN\nWorkflow: 00-daily-summary\nweb: diterima 1\nbackup: ada$/);
});

test('B0-2: kode galat dari satu daftar, yang tidak dikenal UNKNOWN', () => {
  const kasus = {
    'klaim basi sesudah 5 percobaan': 'KLAIM_BASI',
    'konsumen tidak bisa dijalankan: Workflow does not exist': 'KONSUMEN_TIDAK_JALAN',
    'event gagal disimpan: connect ECONNREFUSED': 'SIMPAN_GAGAL',
    'jenis event tidak dikenal, ditandai skipped': 'JENIS_TIDAK_DIKENAL',
    'isi event sudah tidak tersimpan': 'ISI_HILANG',
    'simulasi kegagalan konsumen uji': 'UJI_SIMULASI',
    'node Pekerjaan: simulasi kegagalan konsumen uji': 'UJI_SIMULASI',
    'config mode.99-x tidak ada atau bukan off, shadow, live': 'KONFIG_SALAH',
    'config retry.max_attempts untuk env staging tidak ada': 'KONFIG_SALAH',
    'canceling statement due to statement timeout': 'TIMEOUT',
    'The connection timed out': 'TIMEOUT',
    'connect ECONNREFUSED 127.0.0.1:5432': 'SAMBUNGAN',
    'Request failed with status code 503': 'HTTP_503',
    'permission denied for table config': 'AKSES_DITOLAK',
    'duplicate key value violates unique constraint "x"': 'DB_GANDA',
    'new row violates check constraint "x"': 'DB_BATASAN',
    'invalid input syntax for type json': 'DB_FORMAT',
    'relation "x" does not exist': 'TIDAK_DITEMUKAN',
    'JavaScript heap out of memory': 'MEMORI',
    'sesuatu yang belum pernah ada': 'UNKNOWN',
    '': 'UNKNOWN',
  };
  for (const [pesan, kode] of Object.entries(kasus)) {
    assert.match(alertDari({ ...dasar, pesan }).teks, new RegExp(`\nKode galat: ${kode}$`), pesan);
  }
});

test('B0-2: kalimat galat milik node n8n ikut dikenali', () => {
  const kasus = {
    'The service refused the connection - perhaps it is offline': 'SAMBUNGAN',
    'The connection cannot be established, this usually occurs due to an incorrect host (domain) value': 'SAMBUNGAN',
    'The connection to the server was closed unexpectedly, perhaps it is offline.': 'SAMBUNGAN',
    'Connection refused': 'SAMBUNGAN',
    'Host not found': 'SAMBUNGAN',
    'sorry, too many clients already': 'SAMBUNGAN',
    'Bad request - please check your parameters': 'HTTP_400',
    'The resource you are requesting could not be found': 'HTTP_404',
    'The service is receiving too many requests from you': 'HTTP_429',
    'The service was not able to process your request': 'HTTP_500',
    'Bad gateway - the service failed to handle your request': 'HTTP_502',
    'Service unavailable - try again later or consider setting this node to retry automatically (in the node settings)': 'HTTP_503',
    'The service failed to process your request': 'HTTP_5XX',
    'Authorization failed - please check your credentials': 'AKSES_DITOLAK',
    'Gateway timed out - perhaps try again later?': 'TIMEOUT',
    'Workflow did not finish, possible out-of-memory issue': 'MEMORI',
    'Connection ended unexpectedly': 'SAMBUNGAN',
    'Client has encountered a connection error and is not queryable': 'SAMBUNGAN',
  };
  for (const [pesan, kode] of Object.entries(kasus)) {
    assert.match(alertDari({ ...dasar, pesan }).teks, new RegExp(`\nKode galat: ${kode}$`), pesan);
  }
});

test('B0-2: alert yang gagal dikirim punya kode sendiri, bukan UNKNOWN', () => {
  // Kalimatnya dibaca dari node "Gagal kirim"; kegagalannya ditangani 00-error-handler sendiri.
  const node = JSON.parse(readFileSync(new URL('../workflows/00-error-handler.json', import.meta.url)))
    .nodes.find((n) => n.name === 'Gagal kirim');
  const pesan = `node Gagal kirim: ${node.parameters.errorMessage}`;
  assert.match(alertDari({ ...dasar, workflow: '00-error-handler', pesan }).teks, /\nKode galat: ALERT_GAGAL_KIRIM$/);
});

test('B0-2: galat UNKNOWN yang berbeda dikabarkan sendiri, yang hanya beda isi dihitung', () => {
  const sidik = (pesan) => alertDari({ ...dasar, pesan }).fingerprint;
  assert.notEqual(sidik('kuota penyimpanan habis'), sidik('format berkas tidak didukung'));
  assert.equal(sidik('baris 12 milik a@contoh.invalid ditolak: "Budi Contoh"'),
    sidik('baris 977 milik b@contoh.invalid ditolak: "Siti Fiktif"'));
});

test('B0-2: pesan 256 KiB tidak membekukan penyaring', () => {
  for (const potongan of ['x', 'violates ', '"', 'a@', 'node ']) {
    const pesan = potongan.repeat(Math.ceil(262144 / potongan.length));
    const mulai = Date.now();
    const alert = alertDari({ ...dasar, pesan });
    assert.ok(Date.now() - mulai < 5000, `${JSON.stringify(potongan)}: ${Date.now() - mulai} ms`);
    assert.equal(alert.pesan, pesan, 'failed_events tetap menerima pesan utuh');
  }
});

test('B0-2: [DEAD] dikabarkan per event; alert lain yang sama dihitung jadi satu', () => {
  const mati = { ...dasar, level: 'DEAD', pesan: 'klaim basi sesudah 5 percobaan' };
  const lain = { ...mati, ref: '01J8Z3K5M2N4P6Q8R0S2T4V6W9' };
  assert.ok(alertDari(mati).teks.startsWith('[STAGING] [DEAD]\n'));
  assert.equal(alertDari(mati).fingerprint, alertDari({ ...mati }).fingerprint);
  assert.notEqual(alertDari(mati).fingerprint, alertDari(lain).fingerprint);
  const gagal = { ...dasar, pesan: 'connect ECONNREFUSED' };
  assert.equal(alertDari(gagal).fingerprint, alertDari({ ...gagal, ref: lain.ref, pesan: 'socket hang up' }).fingerprint);
  assert.notEqual(alertDari(gagal).fingerprint, alertDari({ ...gagal, pesan: 'The connection timed out' }).fingerprint);
});

test('B0-2: jumlah kejadian ditambahkan saat dikirim, kecuali pada ringkasan', () => {
  const wf = JSON.parse(readFileSync(new URL('../workflows/00-error-handler.json', import.meta.url)));
  const ekspresi = wf.nodes.find((n) => n.name === 'Telegram').parameters.text.replace(/^=\{\{|\}\}$/g, '');
  const kirim = (level) => vm.runInNewContext(ekspresi, {
    $: () => ({ first: () => ({ json: { teks: 'T', level } }) }), $json: { jumlah: 3 },
  });
  assert.equal(kirim('GAGAL'), 'T\nKejadian: 3');
  assert.equal(kirim('RINGKASAN'), 'T');
});

test('B0-2: Telegram dan alert_log menerima teks tersaring; failed_events menerima pesan utuh', () => {
  const wf = JSON.parse(readFileSync(new URL('../workflows/00-error-handler.json', import.meta.url)));
  const ganti = (nama) => wf.nodes.find((n) => n.name === nama).parameters.options.queryReplacement;
  // alert_log.message diteruskan monitor.sh ke Telegram bila pengiriman gagal: harus 'teks'.
  assert.match(ganti('Dedup'), /\['env', 'level', 'workflow', 'fingerprint', 'teks'\]/);
  assert.match(ganti('Catat galat'), /\[\$json\.catat, \$json\.workflow, \$json\.pesan\]/);

  const panjang = `galat "Budi Contoh" ${'x'.repeat(2000)}`;
  const [dari] = jalankan('00-error-handler', 'Dari galat', {
    masuk: [{ workflow: { name: '00-dispatcher' }, execution: { id: '1', lastNodeExecuted: 'Ambil', error: { message: panjang } } }],
  });
  assert.equal(dari.pesan, `node Ambil: ${panjang}`);
  assert.equal(alertDari(dari).pesan, dari.pesan);
});

test('B0-2: hanya 00-error-handler yang mengirim ke Telegram', () => {
  for (const f of readdirSync(new URL('../workflows/', import.meta.url))) {
    if (!f.endsWith('.json') || f === 'manifest.json' || f === '00-error-handler.json') continue;
    assert.doesNotMatch(readFileSync(new URL(`../workflows/${f}`, import.meta.url), 'utf8'),
      /n8n-nodes-base\.telegram|api\.telegram\.org/i, f);
  }
});

test('produksi tanpa label, dan sidik alert tidak bergantung pada ID event', () => {
  assert.ok(alertDari({ ...dasar, pesan: 'sama' }, 'production').teks.startsWith('GAGAL\n'));
  assert.equal(alertDari({ ...dasar, ref: ULID, pesan: 'sama' }).fingerprint,
    alertDari({ ...dasar, ref: '01J8Z3K5M2N4P6Q8R0S2T4V6W9', pesan: 'sama' }).fingerprint);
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

const konsumen = () => JSON.parse(readFileSync(new URL('../workflows/99-template-consumer.json', import.meta.url)));
const tujuanKonsumen = (dari, keluaran) => konsumen().connections[dari].main[keluaran].map((c) => c.node);
const param = (nama) => konsumen().nodes.find((n) => n.name === nama).parameters;
const nilai = (ekspresi, lingkungan) => vm.runInNewContext(ekspresi.replace(/^=\{\{|\}\}$/g, ''), lingkungan);

test('B0-2: klaim lewat klaim_event; hanya "diklaim" yang dikerjakan', () => {
  assert.match(param('Klaim').query, /from klaim_event\(\$1, \$2, \$3\)/);
  const syarat = (nama, hasil) => nilai(param(nama).conditions.conditions[0].leftValue, { $json: { hasil } });
  for (const hasil of ['diklaim', 'mati_baru', 'mati', 'sudah', 'sedang']) {
    assert.equal(syarat('Diklaim?', hasil), hasil === 'diklaim', hasil);
    assert.equal(syarat('Baru mati?', hasil), hasil === 'mati_baru', hasil);
  }
  assert.deepEqual(tujuanKonsumen('Diklaim?', 1), ['Baru mati?']);
  assert.deepEqual(tujuanKonsumen('Baru mati?', 0), ['Susun lapor mati']);
  assert.deepEqual(tujuanKonsumen('Baru mati?', 1), ['Lewati']);
});

test('B0-2: baru mati dilaporkan sekali sebagai DEAD, lalu dianggap mati oleh pemanggil', () => {
  const isi = Object.fromEntries(param('Susun lapor mati').assignments.assignments.map((a) => [a.name, a.value]));
  assert.equal(isi.level, 'DEAD');
  // Tanpa event_id, semua event mati dalam 15 menit diredam menjadi satu alert.
  assert.equal(isi.ref, "={{ $('Mulai').first().json.event_id }}");
  assert.equal(nilai(isi.pesan, { $json: { percobaan: 5 } }), 'klaim basi sesudah 5 percobaan');
  assert.equal(param('Lapor mati').workflowId.value, '00-error-handler');
  const mati = jalankan('99-template-consumer', 'Hasil mati', { lain: { Mulai: { event_id: SAH.event_id } } });
  assert.deepEqual(mati, [{ event_id: SAH.event_id, hasil: 'mati' }]);
});

test('event yang tidak diklaim hanya dianggap sudah bila klaim_event bilang sudah', () => {
  const hasil = (h) => jalankan('99-template-consumer', 'Lewati', {
    masuk: [{ hasil: h }], lain: { Mulai: { event_id: SAH.event_id } },
  })[0].hasil;
  for (const h of ['sudah', 'sedang', 'mati']) assert.equal(hasil(h), h);
});

test('B0-2: simulasi mati hanya untuk sumber test di staging', () => {
  const mati = (env, source, data) => nilai(param('Simulasi mati (uji)?').conditions.conditions[0].leftValue, {
    $env: { INTEG_ENV: env },
    $: (n) => ({ first: () => ({ json: n === 'Mulai' ? { source } : { payload: data === null ? null : { data } } }) }),
  });
  assert.equal(mati('staging', 'test', { simulasi_mati: true }), true);
  for (const [env, source, data] of [
    ['production', 'test', { simulasi_mati: true }], ['staging', 'web', { simulasi_mati: true }],
    ['staging', 'test', { simulasi_mati: 'true' }], ['staging', 'test', {}], ['staging', 'test', null],
  ]) assert.equal(mati(env, source, data), false, JSON.stringify([env, source, data]));
  assert.deepEqual(tujuanKonsumen('Shadow?', 1), ['Simulasi mati (uji)?']);
  assert.deepEqual(tujuanKonsumen('Simulasi mati (uji)?', 0), ['Mati (uji)']);
  assert.deepEqual(tujuanKonsumen('Simulasi mati (uji)?', 1), ['Pekerjaan']);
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
