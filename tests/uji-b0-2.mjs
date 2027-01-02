// Mengirim satu event uji B0-2 ke router uji di STAGING: konsumen templat sengaja mati setiap
// kali mengerjakannya, sampai event itu berstatus dead (runbook 06). Dijalankan dari container
// n8n staging.
//
//   node uji-b0-2.mjs [alamat-dasar]     bawaan https://n8n-staging.trilogikaedutama.id
//
// Butuh fms1.js di folder yang sama. Variabel:
//   INTEG_KEY_ID   key id klien ber-source "test" (staging)
//   INTEG_SECRET   rahasianya, atau INTEGRATION_MASTER_KEY untuk menurunkannya
//   INTEG_SECRET_VERSION  versi rahasia klien itu saat diturunkan (bawaan 1)
//
// Tidak mencetak rahasia. Data yang dikirim fiktif.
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
let waktu = Date.now();
let depan = '';
for (let i = 0; i < 10; i += 1) {
  depan = HURUF[waktu % 32] + depan;
  waktu = Math.floor(waktu / 32);
}
const id = depan + Array.from(crypto.randomBytes(16), (b) => HURUF[b % 32]).join('');

const badan = Buffer.from(JSON.stringify({
  event_id: id, event_type: 'test.ping', event_version: 1, source: 'test',
  occurred_at: new Date().toISOString(),
  // Identitas fiktif: pesan galat simulasi mengutipnya, supaya terlihat alert tidak memuatnya.
  data: { pesan: 'uji B0-2', simulasi_mati: true, nama: 'Budi Contoh', email: 'orang@contoh.invalid', hp: '0800-0000-0000' },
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

const status = await new Promise((selesai, galat) => {
  const modul = dasar.protocol === 'https:' ? https : http;
  const permintaan = modul.request(new URL(path, dasar), { method: 'POST', headers, timeout: 60000 }, (jawab) => {
    jawab.resume();
    jawab.on('end', () => selesai(jawab.statusCode));
  });
  permintaan.on('timeout', () => permintaan.destroy(new Error('tidak ada jawaban dalam 60 detik')));
  permintaan.on('error', galat);
  permintaan.end(badan);
});

console.log(`Uji B0-2 ke ${dasar.origin} | ${new Date().toISOString()}`);
console.log(`event_id: ${id}`);
console.log(status === 202 ? 'HASIL: diterima (202)' : `HASIL: TIDAK diterima (${status})`);
process.exit(status === 202 ? 0 : 1);
