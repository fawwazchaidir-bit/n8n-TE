// Uji batas amplop dan angka besar (B0-1) ke router uji di STAGING lewat alamat publik, jadi
// ikut melewati Caddy. Dijalankan dari container n8n staging (runbook 06).
//
//   node uji-b0-1.mjs [alamat-dasar]     bawaan https://n8n-staging.trilogikaedutama.id
//
// Butuh Node 20 atau lebih baru, dan fms1.js di folder yang sama. Variabel:
//   INTEG_KEY_ID   key id klien ber-source "test" (staging)
//   INTEG_SECRET   rahasianya, atau INTEGRATION_MASTER_KEY untuk menurunkannya
//   INTEG_SECRET_VERSION  versi rahasia klien itu saat diturunkan (bawaan 1)
//
// Keluaran hanya kode jawaban per kasus (D-75): tanpa isi balasan, rahasia, key id, atau IP.
// Semua data yang dikirim fiktif. Satu kasus
// sengaja dijawab 401, jauh di bawah ambang blokir (20 dalam 10 menit).
import crypto from 'node:crypto';
import http from 'node:http';
import https from 'node:https';
import fms from './fms1.js';

const dasar = new URL(process.argv[2] || 'https://n8n-staging.trilogikaedutama.id');
if (dasar.hostname === 'n8n.trilogikaedutama.id') {
  console.error('Skrip uji ini hanya untuk staging.');
  process.exit(2);
}
const keyId = process.env.INTEG_KEY_ID;
const rahasia = process.env.INTEG_SECRET
  || (keyId && process.env.INTEGRATION_MASTER_KEY && fms.rahasiaKlien(process.env.INTEGRATION_MASTER_KEY, keyId,
    Number(process.env.INTEG_SECRET_VERSION || 1)));
if (!keyId || !fms.POLA_KEY_ID.test(keyId) || !rahasia) {
  console.error('Isi INTEG_KEY_ID (intk_ + 20 heksa) dan INTEG_SECRET.');
  process.exit(2);
}

const HURUF = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
function ulid() {
  let waktu = Date.now();
  let depan = '';
  for (let i = 0; i < 10; i += 1) {
    depan = HURUF[waktu % 32] + depan;
    waktu = Math.floor(waktu / 32);
  }
  return depan + Array.from(crypto.randomBytes(16), (b) => HURUF[b % 32]).join('');
}

// Amplop fiktif. `x` disisipkan apa adanya sebagai nilai data.x, supaya bentuk angka tidak
// diubah JSON.stringify. `ukuran` = panjang badan yang diminta dalam byte.
function amplop({ x = '"uji B0-1"', ukuran } = {}) {
  const id = ulid();
  const teks = JSON.stringify({
    event_id: id, event_type: 'test.ping', event_version: 1, source: 'test',
    occurred_at: new Date().toISOString(), data: { x: 0 },
  }).replace('"x":0', () => `"x":${ukuran ? '""' : x}`);
  if (!ukuran) return { id, badan: Buffer.from(teks) };
  const isi = 'x'.repeat(ukuran - Buffer.byteLength(teks));
  return { id, badan: Buffer.from(teks.replace('"x":""', () => `"x":"${isi}"`)) };
}

// Lewat alamat publik, pintu masuk membatasi 20 permintaan per 20 detik (B0-3). Jawaban 429
// ditunggu selama Retry-After lalu dikirim ulang apa adanya: n8n belum melihat permintaan itu,
// jadi tanda tangan dan nonce-nya masih berlaku.
const tunggu = (ms) => new Promise((selesai) => setTimeout(selesai, ms));
async function ikutiBatas(sekali) {
  for (let percobaan = 1; ; percobaan += 1) {
    const jawaban = await sekali();
    if (jawaban.status !== 429 || percobaan === 3) return jawaban;
    const detik = Math.min(Number(jawaban.jeda) || 20, 60);
    console.log(`       (429, menunggu ${detik} detik sesuai Retry-After)`);
    await tunggu(detik * 1000);
  }
}

const kirim = (amplopnya, pilihan) => ikutiBatas(() => kirimSekali(amplopnya, pilihan));

// potongan = true: tanpa Content-Length (Transfer-Encoding: chunked).
function kirimSekali({ id, badan }, { potongan = false, tandaSalah = false } = {}) {
  const path = '/webhook/in/test';
  const timestamp = String(Math.floor(Date.now() / 1000));
  const nonce = crypto.randomBytes(16).toString('hex');
  let tanda = fms.tandaTangan(rahasia, { method: 'POST', path, query: '', timestamp, nonce, badan });
  if (tandaSalah) tanda = tanda.slice(0, -1) + (tanda.endsWith('0') ? '1' : '0');
  const headers = {
    'Content-Type': 'application/json',
    'X-FMS-Key': keyId,
    'X-FMS-Timestamp': timestamp,
    'X-FMS-Nonce': nonce,
    'X-FMS-Signature': tanda,
    'Idempotency-Key': id,
    ...(potongan ? { 'Transfer-Encoding': 'chunked' } : { 'Content-Length': String(badan.length) }),
  };
  const modul = dasar.protocol === 'https:' ? https : http;
  return new Promise((selesai) => {
    let dijawab = false;
    const permintaan = modul.request(new URL(path, dasar), { method: 'POST', headers, timeout: 60000 }, (jawab) => {
      dijawab = true;
      let teks = '';
      jawab.setEncoding('utf8');
      jawab.on('data', (bagian) => { teks += bagian; });
      jawab.on('end', () => selesai({ status: jawab.statusCode, teks, jeda: jawab.headers['retry-after'] }));
      jawab.on('error', () => selesai({ status: jawab.statusCode, teks }));
    });
    permintaan.on('timeout', () => permintaan.destroy(new Error('tidak ada jawaban dalam 60 detik')));
    // Sambungan bisa diputus selagi badan besar masih dikirim; jawaban yang sudah tiba dipakai.
    permintaan.on('error', (galat) => { if (!dijawab) selesai({ status: 0, teks: galat.code || 'tidak ada jawaban' }); });
    if (potongan) {
      for (let i = 0; i < badan.length; i += 16384) permintaan.write(badan.subarray(i, i + 16384));
      permintaan.end();
    } else permintaan.end(badan);
  });
}

// Kode galat dari balasan router, atau kode sambungan bila tidak ada balasan. Isi lain tidak dicetak.
function kodeJawaban({ status, teks }) {
  let kode = status === 0 ? teks : '';
  if (status !== 0) { try { kode = JSON.parse(teks).code; } catch { /* bukan JSON */ } }
  return /^[A-Z0-9_ a-z]{1,40}$/.test(kode || '') ? ` ${kode}` : '';
}

let gagal = 0;
async function uji(nama, permintaan, status, isi = '') {
  const jawaban = await permintaan;
  const cocok = jawaban.status === status && jawaban.teks.includes(isi);
  if (!cocok) gagal += 1;
  const seharusnya = cocok ? '' : `  (seharusnya ${status}${isi ? ` ${isi}` : ''})`;
  console.log(`${cocok ? 'OK   ' : 'GAGAL'}  ${nama}: ${jawaban.status}${kodeJawaban(jawaban)}${seharusnya}`);
}

console.log(`Uji B0-1 ke ${dasar.origin} | ${new Date().toISOString()}`);
await uji('1. event normal', kirim(amplop()), 202, '"accepted"');
await uji('2. badan 262.144 byte', kirim(amplop({ ukuran: 262144 })), 202, '"accepted"');
await uji('3. badan 262.145 byte', kirim(amplop({ ukuran: 262145 })), 413);
await uji('4. badan 300 KB', kirim(amplop({ ukuran: 307200 })), 413);
await uji('5. chunked (tanpa Content-Length) 262.145 byte', kirim(amplop({ ukuran: 262145 }), { potongan: true }), 411);
await uji('6. chunked badan kecil', kirim(amplop(), { potongan: true }), 411);
await uji('7. angka 9007199254740991', kirim(amplop({ x: '9007199254740991' })), 202, '"accepted"');
await uji('8. angka 9007199254740992', kirim(amplop({ x: '9007199254740992' })), 422, 'NUMBER_TOO_LARGE');
await uji('9. angka -9007199254740992 di susunan bersarang',
  kirim(amplop({ x: '[1, [2, [\n  -9007199254740992 ]]]' })), 422, 'NUMBER_TOO_LARGE');
await uji('10. angka 1e20', kirim(amplop({ x: '1e20' })), 422, 'NUMBER_TOO_LARGE');
await uji('11. angka besar di dalam string', kirim(amplop({ x: '"9999999999999999999"' })), 202, '"accepted"');
await uji('12. tanda tangan salah dan angka besar', kirim(amplop({ x: '9007199254740992' }), { tandaSalah: true }),
  401, 'unauthorized');

console.log(gagal ? `HASIL: ${gagal} kasus TIDAK sesuai` : 'HASIL: semua kasus sesuai');
process.exit(gagal ? 1 : 0);
