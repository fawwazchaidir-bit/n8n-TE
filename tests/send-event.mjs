// Delapan skenario uji router (F0-6) dan uji badan separuh (D-39) ke router uji di STAGING.
//
//   node tests/send-event.mjs [alamat-dasar]     bawaan http://127.0.0.1:5679 (SSH tunnel)
//
// Variabel:
//   INTEG_KEY_ID      key id klien ber-source "test"
//   INTEG_KEY_ID_WEB  key id klien ber-source "web" (skenario sumber salah)
//   INTEGRATION_MASTER_KEY  rahasia klien diturunkan darinya. Di container n8n sudah ada.
//     Tanpa kunci induk, isi INTEG_SECRET dan INTEG_SECRET_WEB.
//
// Tidak mencetak rahasia. Semua data yang dikirim fiktif. Keluar dengan kode 1 bila ada
// skenario yang jawabannya tidak sesuai.
import crypto from 'node:crypto';
import http from 'node:http';
import https from 'node:https';
import net from 'node:net';
import tls from 'node:tls';
import fms from './fms1.js';

const dasar = new URL(process.argv[2] || 'http://127.0.0.1:5679');
if (dasar.hostname === 'n8n.trilogikaedutama.id') {
  console.error('Skrip uji ini hanya untuk staging.');
  process.exit(2);
}

function klien(namaKey, namaRahasia) {
  const keyId = process.env[namaKey];
  if (!keyId || !fms.POLA_KEY_ID.test(keyId)) {
    console.error(`${namaKey} belum diisi atau bukan intk_ + 20 heksa.`);
    process.exit(2);
  }
  const rahasia = process.env[namaRahasia]
    || (process.env.INTEGRATION_MASTER_KEY && fms.rahasiaKlien(process.env.INTEGRATION_MASTER_KEY, keyId, 1));
  if (!rahasia) {
    console.error(`Isi ${namaRahasia} atau INTEGRATION_MASTER_KEY.`);
    process.exit(2);
  }
  return { keyId, rahasia };
}

const UJI = klien('INTEG_KEY_ID', 'INTEG_SECRET');
const WEB = klien('INTEG_KEY_ID_WEB', 'INTEG_SECRET_WEB');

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

function amplop(tambahan = {}) {
  return {
    event_id: ulid(),
    event_type: 'test.ping',
    event_version: 1,
    source: 'test',
    occurred_at: new Date().toISOString(),
    data: { pesan: 'uji kirim' },
    ...tambahan,
  };
}

// Menyusun satu permintaan bertanda tangan. Badan dikirim persis seperti yang ditandatangani.
function susun(klienDipakai, source, isi, ubah = {}) {
  const badan = Buffer.from(typeof isi === 'string' ? isi : JSON.stringify(isi));
  const path = `/webhook/in/${source}`;
  const timestamp = String(Math.floor(Date.now() / 1000) + (ubah.geserDetik || 0));
  const nonce = crypto.randomBytes(16).toString('hex');
  const tanda = fms.tandaTangan(klienDipakai.rahasia, { method: 'POST', path, query: '', timestamp, nonce, badan });
  const header = {
    'Content-Type': 'application/json',
    'Content-Length': String(badan.length),
    'X-FMS-Key': klienDipakai.keyId,
    'X-FMS-Timestamp': timestamp,
    'X-FMS-Nonce': nonce,
    'X-FMS-Signature': tanda,
    'Idempotency-Key': ubah.kunciIdempotensi || (typeof isi === 'string' ? ulid() : isi.event_id),
  };
  return { path, header, badan };
}

// Lewat alamat publik, pintu masuk membatasi 10 permintaan per 10 detik (B0-3). Jawaban 429
// ditunggu selama Retry-After lalu dikirim ulang apa adanya: n8n belum melihat permintaan itu,
// jadi tanda tangan dan nonce-nya masih berlaku.
const tunggu = (ms) => new Promise((selesai) => setTimeout(selesai, ms));
async function ikutiBatas(sekali) {
  for (let percobaan = 1; ; percobaan += 1) {
    const jawaban = await sekali();
    if (jawaban.status !== 429 || percobaan === 3) return jawaban;
    const detik = Math.min(Number(jawaban.jeda) || 10, 60);
    console.log(`       (429, menunggu ${detik} detik sesuai Retry-After)`);
    await tunggu(detik * 1000);
  }
}

const kirim = (permintaan) => ikutiBatas(() => kirimSekali(permintaan));

function kirimSekali({ path, header, badan }) {
  const modul = dasar.protocol === 'https:' ? https : http;
  return new Promise((selesai, galat) => {
    const permintaan = modul.request(new URL(path, dasar), { method: 'POST', headers: header, timeout: 30000 }, (jawab) => {
      let teks = '';
      jawab.setEncoding('utf8');
      jawab.on('data', (potongan) => { teks += potongan; });
      jawab.on('end', () => selesai({ status: jawab.statusCode, teks, jeda: jawab.headers['retry-after'] }));
    });
    permintaan.on('timeout', () => permintaan.destroy(new Error('tidak ada jawaban dalam 30 detik')));
    permintaan.on('error', galat);
    permintaan.end(badan);
  });
}

// Unggahan terputus: header menyatakan panjang penuh, hanya separuh yang dikirim, lalu
// sisi tulis ditutup. Mengembalikan status jawaban, atau 0 bila sambungan diputus tanpa jawaban.
const kirimTerputus = (permintaan) => ikutiBatas(() => putusSekali(permintaan));

function putusSekali({ path, header, badan }) {
  const port = Number(dasar.port || (dasar.protocol === 'https:' ? 443 : 80));
  const kepala = [`POST ${path} HTTP/1.1`, `Host: ${dasar.host}`, 'Connection: close',
    ...Object.entries(header).map(([nama, nilai]) => `${nama}: ${nilai}`), '', ''].join('\r\n');
  return new Promise((selesai) => {
    let teks = '';
    const tulis = (soket) => {
      soket.write(kepala);
      soket.write(badan.subarray(0, Math.floor(badan.length / 2)), () => soket.end());
    };
    const soket = dasar.protocol === 'https:'
      ? tls.connect({ host: dasar.hostname, port, servername: dasar.hostname, allowHalfOpen: true }, () => tulis(soket))
      : net.connect({ host: dasar.hostname, port, allowHalfOpen: true }, () => tulis(soket));
    const akhiri = () => {
      const cocok = /^HTTP\/1\.1 (\d{3})/.exec(teks);
      soket.destroy();
      const jeda = /\r\nRetry-After: (\d+)\r\n/i.exec(teks);
      selesai({ status: cocok ? Number(cocok[1]) : 0, teks: '', jeda: jeda?.[1] });
    };
    soket.setTimeout(30000, akhiri);
    soket.setEncoding('utf8');
    soket.on('data', (potongan) => { teks += potongan; });
    soket.on('end', akhiri);
    soket.on('error', akhiri);
  });
}

let gagal = 0;
function nilai(nama, jawaban, status, isi) {
  const cocok = [].concat(status).includes(jawaban.status) && (!isi || jawaban.teks.includes(isi));
  if (!cocok) gagal += 1;
  const tambahan = cocok ? '' : `  (seharusnya ${[].concat(status).join(' atau ')}${isi ? ' ' + isi : ''})`;
  console.log(`${cocok ? 'OK   ' : 'GAGAL'}  ${nama}: ${jawaban.status} ${jawaban.teks.slice(0, 80)}${tambahan}`);
}

console.log(`Uji router ke ${dasar.origin} | ${new Date().toISOString()}`);

const pertama = amplop();
nilai('1. event valid', await kirim(susun(UJI, 'test', pertama)), 202, '"accepted"');
nilai('2. event diulang', await kirim(susun(UJI, 'test', pertama)), 200, '"duplicate"');

const salah = susun(UJI, 'test', amplop());
const akhir = salah.header['X-FMS-Signature'].slice(-1);
salah.header['X-FMS-Signature'] = salah.header['X-FMS-Signature'].slice(0, -1) + (akhir === '0' ? '1' : '0');
nilai('3. tanda tangan salah', await kirim(salah), 401);

const sekali = susun(UJI, 'test', amplop());
nilai('4a. nonce pertama kali dipakai', await kirim(sekali), 202);
nilai('4b. nonce dipakai ulang', await kirim(sekali), 401);

nilai('5. timestamp kedaluwarsa', await kirim(susun(UJI, 'test', amplop(), { geserDetik: -600 })), 401);
nilai('6. sumber salah (kunci web ke router test)', await kirim(susun(WEB, 'test', amplop())), 403);

const rusak = amplop({ tidak_dikenal: true });
delete rusak.data;
nilai('7a. amplop rusak', await kirim(susun(UJI, 'test', rusak)), 422);
nilai('7b. Idempotency-Key tidak sama dengan event_id',
  await kirim(susun(UJI, 'test', amplop(), { kunciIdempotensi: ulid() })), 422);
nilai('7c. badan bukan JSON', await kirim(susun(UJI, 'test', '{"event_id": rusak')), 422);

const digagalkan = amplop({ data: { pesan: 'konsumen sengaja digagalkan', simulasi_gagal: true } });
nilai('8. konsumen sengaja digagalkan', await kirim(susun(UJI, 'test', digagalkan)), 202, '"accepted"');

// Badan bersarang sangat dalam. Tanpa tanda tangan sah harus 401 tanpa membebani apa pun;
// bertanda tangan sah harus 422, bukan diterima lalu memacetkan dispatcher.
const dalam = (n) => '['.repeat(n) + ']'.repeat(n);
const liar = susun(UJI, 'test', dalam(5000));
liar.header['X-FMS-Signature'] = '0'.repeat(64);
nilai('tambahan. JSON bersarang dalam, tanda tangan salah', await kirim(liar), 401);
const sarang = amplop();
const teksSarang = JSON.stringify(sarang).replace('"uji kirim"', dalam(5000));
nilai('tambahan. JSON bersarang dalam, bertanda tangan', await kirim(susun(UJI, 'test', teksSarang,
  { kunciIdempotensi: sarang.event_id })), 422);
// Lolos pemeriksaan JavaScript tetapi ditolak jsonb: harus 422, bukan 500 yang diulang terus.
const kecil = amplop();
const teksKecil = JSON.stringify(kecil).replace('"uji kirim"', '1e-20000');
nilai('tambahan. angka di luar jangkauan database', await kirim(susun(UJI, 'test', teksKecil,
  { kunciIdempotensi: kecil.event_id })), 422);
// Diterima jsonb, tetapi dikembangkan menjadi 16 ribu karakter per angka saat dibaca.
const mekar = amplop();
const teksMekar = JSON.stringify(mekar).replace('"uji kirim"', '1e-16000');
nilai('tambahan. angka berpangkat besar', await kirim(susun(UJI, 'test', teksMekar,
  { kunciIdempotensi: mekar.event_id })), 422);
// Susunan dalam yang tertimpa kunci ganda: tidak ada di hasil JSON.parse, tetapi diurai Postgres.
const ganda = amplop();
const teksGanda = `${JSON.stringify(ganda).slice(0, -1)},"data":${dalam(20000)},"data":{}}`;
nilai('tambahan. kunci ganda berisi susunan dalam', await kirim(susun(UJI, 'test', teksGanda,
  { kunciIdempotensi: ganda.event_id })), 422);

// D-39: badan separuh harus ditolak. Kasus terberat dulu: badan yang ditandatangani dua kali
// panjang amplopnya (sisanya spasi), lalu hanya separuh yang sampai. Separuh itu amplop yang
// sah seutuhnya, jadi hanya verifikasi tanda tangan atas badan mentah yang bisa menolaknya.
const korban = amplop();
const utuh = JSON.stringify(korban);
const terpotong = susun(UJI, 'test', utuh + ' '.repeat(utuh.length), { kunciIdempotensi: korban.event_id });
terpotong.badan = terpotong.badan.subarray(0, utuh.length);
terpotong.header['Content-Length'] = String(terpotong.badan.length);
nilai('D-39a. separuh badan, isinya masih amplop sah', await kirim(terpotong), 401);
// Separuh yang JSON-nya rusak: n8n tidak mengurai badan, jadi ditolak tanda tangan.
const rusakSeparuh = susun(UJI, 'test', amplop());
rusakSeparuh.badan = rusakSeparuh.badan.subarray(0, Math.floor(rusakSeparuh.badan.length / 2));
rusakSeparuh.header['Content-Length'] = String(rusakSeparuh.badan.length);
nilai('D-39b. separuh badan, JSON rusak', await kirim(rusakSeparuh), 401);
// Sambungan putus: Content-Length menyatakan utuh, hanya separuh yang dikirim.
// Tergantung jalurnya: 400 dari n8n, 499 atau 502 dari Caddy, atau sambungan diputus (0).
nilai('D-39c. unggahan terputus di tengah', await kirimTerputus(susun(UJI, 'test', amplop())), [401, 0, 400, 499, 502]);

nilai('tambahan. router yang modenya off (web)', await kirim(susun(WEB, 'web', amplop({ source: 'web' }))), 503);

console.log(`\nevent skenario 8: ${digagalkan.event_id}`);
console.log(`event D-39a (tidak boleh tersimpan): ${korban.event_id}`);
console.log(gagal ? `HASIL: ${gagal} skenario TIDAK sesuai` : 'HASIL: semua skenario sesuai');
process.exit(gagal ? 1 : 0);
