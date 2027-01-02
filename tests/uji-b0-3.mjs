// Pengirim sah selama uji banjir (B0-3): mengirim satu event bertanda tangan tiap 2 detik ke
// router uji STAGING dan mencatat lamanya sampai dijawab. Router menjawab 202 sesudah event
// tersimpan di event_inbox, jadi lama jawaban adalah batas atas lama pencatatannya.
//
//   node tests/uji-b0-3.mjs <alamat-dasar> [jumlah event, bawaan 30]
//
// Variabel: INTEG_KEY_ID (klien ber-source "test"), INTEG_SECRET_VERSION (bawaan 1), dan
// INTEGRATION_MASTER_KEY (sudah ada di container n8n) atau INTEG_SECRET. Tidak mencetak
// rahasia; data yang dikirim fiktif.
// Lulus: semua dijawab 202 dalam 5 detik. Banjirnya sendiri dikirim dari komputer lain.
import crypto from 'node:crypto';
import http from 'node:http';
import https from 'node:https';
import fms from './fms1.js';

const dasar = new URL(process.argv[2] || 'http://127.0.0.1:5679');
if (dasar.hostname === 'n8n.trilogikaedutama.id') {
  console.error('Skrip uji ini hanya untuk staging.');
  process.exit(2);
}
const jumlah = Number(process.argv[3] || 30);
const keyId = process.env.INTEG_KEY_ID || '';
const rahasia = process.env.INTEG_SECRET
  || (process.env.INTEGRATION_MASTER_KEY && fms.POLA_KEY_ID.test(keyId)
    && fms.rahasiaKlien(process.env.INTEGRATION_MASTER_KEY, keyId,
      Number(process.env.INTEG_SECRET_VERSION || 1)));
if (!fms.POLA_KEY_ID.test(keyId) || !rahasia || !(jumlah >= 1 && jumlah <= 100)) {
  console.error('Isi INTEG_KEY_ID dan INTEGRATION_MASTER_KEY (atau INTEG_SECRET); jumlah 1 sampai 100.');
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

function kirim() {
  const id = ulid();
  const badan = Buffer.from(JSON.stringify({
    event_id: id, event_type: 'test.ping', event_version: 1, source: 'test',
    occurred_at: new Date().toISOString(), data: { pesan: 'uji B0-3' },
  }));
  const path = '/webhook/in/test';
  const timestamp = String(Math.floor(Date.now() / 1000));
  const nonce = crypto.randomBytes(16).toString('hex');
  const headers = {
    'Content-Type': 'application/json',
    'Content-Length': String(badan.length),
    'X-FMS-Key': keyId,
    'X-FMS-Timestamp': timestamp,
    'X-FMS-Nonce': nonce,
    'X-FMS-Signature': fms.tandaTangan(rahasia, { method: 'POST', path, query: '', timestamp, nonce, badan }),
    'Idempotency-Key': id,
  };
  const mulai = Date.now();
  const modul = dasar.protocol === 'https:' ? https : http;
  return new Promise((selesai) => {
    const akhiri = (status) => selesai({ id, status, detik: (Date.now() - mulai) / 1000 });
    const permintaan = modul.request(new URL(path, dasar), { method: 'POST', headers, timeout: 60000 }, (jawab) => {
      jawab.resume();
      jawab.on('end', () => akhiri(jawab.statusCode));
    });
    permintaan.on('timeout', () => permintaan.destroy(new Error('batas waktu')));
    permintaan.on('error', (galat) => akhiri(galat.code || 'tidak ada jawaban'));
    permintaan.end(badan);
  });
}

console.log(`Uji B0-3 (pengirim sah) ke ${dasar.origin} | ${jumlah} event | mulai ${new Date().toISOString()}`);
const berjalan = [];
for (let i = 1; i <= jumlah; i += 1) {
  berjalan.push(kirim().then((h) => {
    console.log(`${String(i).padStart(3)}  ${new Date().toISOString().slice(11, 19)}  ${h.status}  ${h.detik.toFixed(2)} detik  ${h.id}`);
    return h;
  }));
  if (i < jumlah) await new Promise((selesai) => setTimeout(selesai, 2000));
}
const hasil = await Promise.all(berjalan);
const lulus = hasil.filter((h) => h.status === 202 && h.detik <= 5).length;
console.log(`terlama: ${Math.max(...hasil.map((h) => h.detik)).toFixed(2)} detik`);
console.log(lulus === jumlah
  ? `HASIL: ${jumlah} event sah diterima, semuanya dalam 5 detik`
  : `HASIL: ${jumlah - lulus} dari ${jumlah} event TIDAK diterima dalam 5 detik`);
process.exit(lulus === jumlah ? 0 : 1);
