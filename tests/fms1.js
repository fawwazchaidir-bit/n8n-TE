// FMS1-HMAC-SHA256 (paket F0-6, spesifikasi D-09): sama persis dengan docs/INTEGRATION.md di
// repo Finance. Bedanya hanya kredensial: key id "intk_" dan rahasia "ints_" yang diturunkan
// dari INTEGRATION_MASTER_KEY.
//
// Berkas ini satu-satunya sumber. Isinya disalin utuh ke Code node "FMS1" di lib-fms1-verify
// dan lib-fms1-sign, dan CI gagal bila salinannya berbeda (tests/fms1.test.mjs). Sesudah
// mengubah berkas ini, salin lagi ke kedua node.
const crypto = require('crypto');

const POLA_KEY_ID = /^intk_[0-9a-f]{20}$/;
const POLA_NONCE = /^[A-Za-z0-9_-]{16,64}$/;
const POLA_TIMESTAMP = /^[0-9]{1,12}$/;
const POLA_TANDA_TANGAN = /^[0-9a-f]{64}$/;
const SELISIH_MAKSIMUM_DETIK = 300;

// Pengodean persen RFC 3986: hanya A-Z a-z 0-9 - _ . ~ yang tidak dikodekan.
function kodekan(teks) {
  return encodeURIComponent(teks).replace(/[!'()*]/g, (c) => '%' + c.charCodeAt(0).toString(16).toUpperCase());
}

// Dekode satu nama atau nilai query seperti URLSearchParams di sisi Finance: "+" berarti
// spasi. Persen yang rusak melempar galat, dan permintaannya ditolak.
function dekode(teks) {
  return decodeURIComponent(teks.replace(/\+/g, ' '));
}

// "b=2&a=1" menjadi [["b","2"],["a","1"]].
function pasanganDariString(query) {
  return String(query || '')
    .replace(/^\?/, '')
    .split('&')
    .filter((bagian) => bagian !== '')
    .map((bagian) => {
      const sama = bagian.indexOf('=');
      return sama === -1 ? [dekode(bagian), ''] : [dekode(bagian.slice(0, sama)), dekode(bagian.slice(sama + 1))];
    });
}

function queryKanonik(pasangan) {
  return pasangan
    .map(([nama, nilai]) => [kodekan(nama), kodekan(nilai)])
    .sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : a[1] < b[1] ? -1 : a[1] > b[1] ? 1 : 0))
    .map(([nama, nilai]) => nama + '=' + nilai)
    .join('&');
}

function stringKanonik({ method, path, query, timestamp, nonce, badan }) {
  const pasangan = Array.isArray(query) ? query : pasanganDariString(query);
  return [
    'FMS1-HMAC-SHA256',
    String(method).toUpperCase(),
    path,
    queryKanonik(pasangan),
    String(timestamp),
    nonce,
    crypto.createHash('sha256').update(badan || '').digest('hex'),
  ].join('\n');
}

function tandaTangan(rahasia, permintaan) {
  if (!rahasia) throw new Error('rahasia kosong');
  return crypto.createHmac('sha256', rahasia).update(stringKanonik(permintaan)).digest('hex');
}

// Rahasia klien tidak disimpan di mana pun: diturunkan dari kunci induk (F0-6).
function rahasiaKlien(kunciInduk, keyId, versi) {
  if (!kunciInduk) throw new Error('INTEGRATION_MASTER_KEY kosong');
  const turunan = crypto.createHmac('sha256', kunciInduk)
    .update('integ-api-secret:v1:' + keyId + ':' + versi)
    .digest('base64url');
  return 'ints_' + turunan;
}

// Pembanding waktu-konstan. Format atau panjang salah menghasilkan false tanpa melempar.
function samaAman(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string') return false;
  if (!POLA_TANDA_TANGAN.test(a) || !POLA_TANDA_TANGAN.test(b)) return false;
  return crypto.timingSafeEqual(Buffer.from(a, 'hex'), Buffer.from(b, 'hex'));
}

// Satu permintaan masuk: apakah tanda tangannya cocok. Badan dikirim sebagai base64 dari
// byte mentah. Masukan yang tidak bisa diolah dianggap tidak cocok, bukan galat.
function periksaTandaTangan(kunciInduk, masuk) {
  try {
    const rahasia = rahasiaKlien(kunciInduk, masuk.key_id, masuk.secret_version);
    const harapan = tandaTangan(rahasia, {
      method: masuk.method,
      path: masuk.path,
      query: masuk.query,
      timestamp: masuk.timestamp,
      nonce: masuk.nonce,
      badan: Buffer.from(masuk.body_b64 || '', 'base64'),
    });
    return samaAman(harapan, masuk.signature);
  } catch (galat) {
    if (galat instanceof URIError) return false;
    throw galat;
  }
}

// Header untuk satu permintaan keluar (dipakai lib-fms1-sign, mulai fase B).
function headerBertanda(kunciInduk, keluar) {
  const rahasia = rahasiaKlien(kunciInduk, keluar.key_id, keluar.secret_version || 1);
  const timestamp = String(keluar.timestamp || Math.floor(Date.now() / 1000));
  const nonce = keluar.nonce || crypto.randomBytes(16).toString('hex');
  const header = {
    'X-FMS-Key': keluar.key_id,
    'X-FMS-Timestamp': timestamp,
    'X-FMS-Nonce': nonce,
    'X-FMS-Signature': tandaTangan(rahasia, {
      method: keluar.method,
      path: keluar.path,
      query: keluar.query,
      timestamp,
      nonce,
      badan: keluar.body_b64 ? Buffer.from(keluar.body_b64, 'base64') : keluar.body,
    }),
  };
  if (keluar.idempotency_key) header['Idempotency-Key'] = keluar.idempotency_key;
  return header;
}

// Di n8n berkas ini adalah isi Code node; di luar n8n berkas ini modul biasa.
if (typeof $input === 'undefined') {
  module.exports = {
    POLA_KEY_ID, POLA_NONCE, POLA_TIMESTAMP, POLA_TANDA_TANGAN, SELISIH_MAKSIMUM_DETIK,
    kodekan, pasanganDariString, queryKanonik, stringKanonik, tandaTangan, rahasiaKlien,
    samaAman, periksaTandaTangan, headerBertanda,
  };
} else {
  // Rahasia diturunkan di sini dan tidak pernah dikeluarkan sebagai data node.
  return $input.all().map((item) => {
    const masuk = item.json;
    if (masuk.operasi === 'sign') {
      return { json: { headers: headerBertanda($env.INTEGRATION_MASTER_KEY, masuk) } };
    }
    return { json: { ...masuk, tanda_tangan_cocok: periksaTandaTangan($env.INTEGRATION_MASTER_KEY, masuk) } };
  });
}
