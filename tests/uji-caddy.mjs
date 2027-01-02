// Uji perilaku pintu masuk (paket B0-3) memakai image Caddy sungguhan dan Caddyfile repo,
// tanpa TLS, tanpa n8n, dan tanpa server:
//
//   docker compose -f infra/docker-compose.edge.yml build caddy
//   node tests/uji-caddy.mjs localhost/integrasi-caddy:<versi>
//
// n8n digantikan server tiruan di komputer yang menjalankan uji. Yang diubah dari Caddyfile
// hanya nama host (jadi HTTP biasa) dan alamat n8n. Dijalankan CI di setiap PR. Hanya Linux:
// satu uji menyambung langsung ke alamat container.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { promisify } from 'node:util';

const image = process.argv[2];
if (!image) {
  console.error('Pakai: node tests/uji-caddy.mjs <image Caddy>');
  process.exit(2);
}
const jalankan = promisify(execFile);
const docker = (...argumen) => jalankan('docker', argumen, { maxBuffer: 64 * 1024 * 1024 });
const tunggu = (ms) => new Promise((selesai) => setTimeout(selesai, ms));
const akhiran = randomBytes(4).toString('hex');
const jaringan = `uji-caddy-${akhiran}`;
const wadah = `uji-caddy-${akhiran}`;
const folder = fs.mkdtempSync(path.join(os.tmpdir(), 'uji-caddy-'));

// --- n8n tiruan ------------------------------------------------------------------
const diterima = [];
const tiruan = http.createServer((permintaan, jawaban) => {
  let besar = 0;
  permintaan.on('data', (bagian) => { besar += bagian.length; });
  permintaan.on('error', () => {});
  permintaan.on('end', () => {
    diterima.push({ url: permintaan.url, besar, header: permintaan.headers });
    const jeda = permintaan.url.includes('lambat') ? 13000 : 0;
    setTimeout(() => jawaban.writeHead(200).end('ok'), jeda);
  });
});

let gagal = 0;
async function uji(nama, isi) {
  try {
    const catatan = await isi();
    console.log(`OK     ${nama}${catatan ? ` (${catatan})` : ''}`);
  } catch (galat) {
    gagal += 1;
    console.log(`GAGAL  ${nama}: ${galat.message}`);
  }
}

let port;
function minta(host, jalur, { metode = 'POST', header = {}, badan = 'x' } = {}) {
  return new Promise((selesai, galat) => {
    const isi = metode === 'POST' ? Buffer.from(badan) : null;
    const permintaan = http.request({
      host: '127.0.0.1', port, path: jalur, method: metode, timeout: 30000,
      headers: { Host: host, ...(isi ? { 'Content-Length': String(isi.length) } : {}), ...header },
    }, (jawaban) => {
      jawaban.resume();
      jawaban.on('end', () => selesai({ status: jawaban.statusCode, header: jawaban.headers }));
      jawaban.on('error', galat);
    });
    permintaan.on('timeout', () => permintaan.destroy(new Error('tidak ada jawaban dalam 30 detik')));
    permintaan.on('error', galat);
    permintaan.end(isi);
  });
}

async function banyak(jumlah, ...argumen) {
  const hasil = [];
  for (let i = 0; i < jumlah; i += 1) hasil.push(await minta(...argumen));
  return hasil;
}
const semua = (hasil, status) => assert.deepEqual([...new Set(hasil.map((h) => h.status))], [status]);

// Mengirim banyak permintaan beruntun tanpa membaca jawabannya, menunggu, lalu membaca.
// Kalau server sudah memutus, sambungannya berakhir dan jawaban yang tiba (kadang nol, karena
// sisa data dibuang saat diputus) lebih sedikit daripada yang diminta. Kalau tidak diputus,
// semua jawaban tiba dan sambungan tetap terbuka.
// Langsung ke alamat container: lewat port yang dipublikasikan, penyangga perantaranya ikut
// menampung jawaban.
function tidakMembaca(alamat, jumlah) {
  const satu = 'GET /x HTTP/1.1\r\nHost: alih-prod.uji\r\n\r\n';
  const mulai = Date.now();
  const soket = net.connect(80, alamat);
  let tersambung = false;
  let putus = false;
  soket.pause();
  soket.on('connect', () => { tersambung = true; });
  soket.on('error', () => { putus = true; });
  soket.on('end', () => { putus = true; });
  soket.write(satu.repeat(jumlah));
  return async (tungguDetik) => {
    await tunggu(Math.max(0, mulai + tungguDetik * 1000 - Date.now()));
    let dijawab = 0;
    let sisa = '';
    await new Promise((selesai) => {
      let diam = setTimeout(selesai, 5000);
      const berhenti = () => { clearTimeout(diam); selesai(); };
      soket.on('data', (bagian) => {
        const teks = sisa + bagian.toString('latin1');
        dijawab += teks.split('HTTP/1.1 ').length - 1;
        sisa = teks.slice(-8);
        clearTimeout(diam);
        diam = setTimeout(selesai, 5000);
      });
      if (soket.destroyed) berhenti();
      else {
        soket.on('close', berhenti);
        soket.resume();
      }
    });
    const hasil = { tersambung, putus, dijawab };
    soket.destroy();
    return hasil;
  };
}

// Mengirim sebagian permintaan lalu diam. Mengembalikan detik sampai server memutus.
function diamSampaiDiputus(teks) {
  return new Promise((selesai, galat) => {
    const mulai = Date.now();
    const soket = net.connect(port, '127.0.0.1', () => soket.write(teks));
    const batas = setTimeout(() => { soket.destroy(); galat(new Error('tidak diputus dalam 30 detik')); }, 30000);
    soket.on('data', () => {});
    soket.on('error', () => {});
    soket.on('close', () => { clearTimeout(batas); selesai((Date.now() - mulai) / 1000); });
  });
}

const PROD = 'prod.uji';
const STAGING = 'staging.uji';
const WEBHOOK = '/webhook/in/test';

try {
  await new Promise((siap) => tiruan.listen(0, '0.0.0.0', siap));
  const alamatTiruan = `host.uji:${tiruan.address().port}`;

  let konfig = fs.readFileSync(new URL('../infra/caddy/Caddyfile', import.meta.url), 'utf8');
  const ganti = (lama, baru) => {
    assert.ok(konfig.includes(lama), `Caddyfile tidak memuat: ${lama.trim()}`);
    konfig = konfig.replace(lama, baru);
  };
  ganti('\nn8n.trilogikaedutama.id {', `\nhttp://${PROD} {`);
  ganti('\nn8n-staging.trilogikaedutama.id {', `\nhttp://${STAGING} {`);
  ganti('\nhttp://n8n.trilogikaedutama.id {', '\nhttp://alih-prod.uji {');
  ganti('\nhttp://n8n-staging.trilogikaedutama.id {', '\nhttp://alih-staging.uji {');
  ganti('n8n-prod:5678', alamatTiruan);
  ganti('n8n-staging:5678', alamatTiruan);
  fs.writeFileSync(path.join(folder, 'Caddyfile'), konfig);
  fs.chmodSync(folder, 0o755);

  await docker('network', 'create', jaringan);
  await docker('run', '-d', '--pull', 'never', '--name', wadah, '--network', jaringan,
    '--add-host', 'host.uji:host-gateway', '-p', '127.0.0.1::80',
    '--tmpfs', '/var/log/integrasi/caddy', '-v', `${folder}:/etc/caddy:ro`, image);
  port = Number((await docker('port', wadah, '80/tcp')).stdout.trim().split('\n')[0].split(':').pop());
  let siap = false;
  for (let i = 0; i < 60 && !siap; i += 1) {
    await tunggu(500);
    siap = await minta(STAGING, '/tidak-ada', { metode: 'GET' }).then((h) => h.status === 403, () => false);
  }
  assert.ok(siap, 'Caddy tidak siap dalam 30 detik');

  console.log(`Uji pintu masuk | ${image} | ${new Date().toISOString()}`);

  // Dimulai paling awal karena harus menunggu lebih dari 60 detik; diperiksa di akhir.
  const alamatWadah = (await docker('inspect', wadah, '--format',
    '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}')).stdout.trim();
  const BERUNTUN = 40000;
  const bacaNanti = tidakMembaca(alamatWadah, BERUNTUN);

  // Zona staging dipakai lebih dulu: yang ditolak aturan lain pun ikut dihitung.
  await uji('badan 262145 byte ditolak 413 dan tetap memakan jatah', async () => {
    assert.equal((await minta(STAGING, WEBHOOK, { badan: 'a'.repeat(262145) })).status, 413);
    semua(await banyak(19, STAGING, WEBHOOK), 200);
    assert.equal((await minta(STAGING, WEBHOOK)).status, 429);
  });

  await uji('batas laju berdiri sendiri per instance: prod masih 20 penuh', async () => {
    semua(await banyak(20, PROD, WEBHOOK), 200);
  });

  let jedaDetik;
  await uji('permintaan ke-21 dan seterusnya 429 dengan Retry-After dan header keamanan', async () => {
    const sebelum = diterima.length;
    const hasil = await banyak(10, PROD, WEBHOOK);
    semua(hasil, 429);
    for (const { header } of hasil) {
      assert.match(header['retry-after'] || '', /^\d+$/);
      assert.ok(Number(header['retry-after']) >= 1 && Number(header['retry-after']) <= 20);
      assert.equal(header['strict-transport-security'], 'max-age=31536000');
      assert.equal(header['x-content-type-options'], 'nosniff');
      assert.equal(header.server, undefined);
    }
    assert.equal(diterima.length, sebelum, 'permintaan yang ditolak sampai ke n8n');
    jedaDetik = Number(hasil[9].header['retry-after']);
    return `Retry-After ${jedaDetik} detik`;
  });

  await uji('X-Forwarded-For, X-Real-IP, dan Forwarded palsu tidak membuka jatah baru', async () => {
    const hasil = [];
    for (let i = 1; i <= 10; i += 1) {
      const palsu = `203.0.113.${i}`;
      hasil.push(await minta(PROD, WEBHOOK, {
        header: { 'X-Forwarded-For': palsu, 'X-Real-IP': palsu, Forwarded: `for=${palsu}` },
      }));
    }
    semua(hasil, 429);
  });

  await uji('alamat webhook lain berbagi jatah yang sama', async () => {
    assert.equal((await minta(PROD, '/webhook/lain')).status, 429);
    assert.equal((await minta(PROD, '/webhook/lain?x=1', { metode: 'GET' })).status, 429);
  });

  await uji('pengirim dari alamat lain tidak ikut tertahan', async () => {
    const { stdout } = await docker('run', '--rm', '--pull', 'never', '--network', jaringan, image,
      'wget', '-q', '-O-', '--header', `Host: ${PROD}`, '--post-data', 'x', `http://${wadah}${WEBHOOK}`);
    assert.equal(stdout, 'ok');
  });

  await uji('alamat di luar /webhook/ dan /healthz tetap 403, bukan 429', async () => {
    assert.equal((await minta(PROD, '/rest/login', { metode: 'GET' })).status, 403);
    assert.equal((await minta(PROD, '/webhook/')).status, 403);
  });

  await uji('/healthz punya jatah sendiri yang longgar (300 per menit)', async () => {
    semua(await banyak(150, PROD, '/healthz', { metode: 'GET' }), 200);
    semua(await banyak(150, PROD, '/healthz/readiness', { metode: 'GET' }), 200);
    assert.equal((await minta(PROD, '/healthz', { metode: 'GET' })).status, 429);
    assert.equal((await minta(STAGING, '/healthz', { metode: 'GET' })).status, 200);
  });

  await uji('sesudah Retry-After lewat, permintaan diterima lagi', async () => {
    await tunggu((jedaDetik + 1) * 1000);
    assert.equal((await minta(PROD, WEBHOOK)).status, 200);
  });

  await uji('header tak selesai diputus (5 detik), badan tak selesai diputus (10 detik), '
    + 'jawaban n8n yang lambat tetap sampai', async () => {
    await tunggu(21000); // jatah kedua zona penuh kembali
    const [header, badan, lambat] = await Promise.all([
      diamSampaiDiputus(`GET /healthz HTTP/1.1\r\nHost: ${PROD}\r\n`),
      diamSampaiDiputus(`POST ${WEBHOOK} HTTP/1.1\r\nHost: ${PROD}\r\nContent-Length: 1000\r\n\r\nsebagian`),
      minta(STAGING, '/webhook/lambat'),
    ]);
    assert.ok(header >= 4 && header <= 8, `header diputus sesudah ${header} detik`);
    assert.ok(badan >= 9 && badan <= 13, `badan diputus sesudah ${badan} detik`);
    assert.equal(lambat.status, 200);
    return `header ${header.toFixed(1)} detik, badan ${badan.toFixed(1)} detik`;
  });

  await uji('batas koneksi terpasang di konfigurasi yang berjalan', async () => {
    const { stdout } = await docker('exec', wadah, 'wget', '-qO-', 'http://127.0.0.1:2019/config/');
    const server = Object.values(JSON.parse(stdout).apps.http.servers);
    for (const s of server) {
      assert.deepEqual([s.read_header_timeout, s.read_timeout, s.write_timeout, s.idle_timeout],
        [5e9, 10e9, 60e9, 60e9]);
      assert.deepEqual(s.protocols, ['h1']);
    }
  });

  // Perilaku saja tidak cukup: jendela yang jauh lebih pendek (batas lebih longgar) lolos uji
  // di atas. Angkanya dibaca dari konfigurasi yang berjalan.
  await uji('angka batas laju dan kuncinya sesuai di konfigurasi yang berjalan', async () => {
    const { stdout } = await docker('exec', wadah, 'wget', '-qO-', 'http://127.0.0.1:2019/config/');
    const zona = {};
    (function cari(o) {
      if (!o || typeof o !== 'object') return;
      if (o.handler === 'rate_limit') Object.assign(zona, o.rate_limits);
      Object.values(o).forEach(cari);
    }(JSON.parse(stdout)));
    const batas = (max, detik) => ({ key: '{http.request.remote.host}', max_events: max, window: detik * 1e9 });
    assert.deepEqual(zona, {
      webhook_prod: batas(20, 20), webhook_staging: batas(20, 20),
      kesehatan_prod: batas(300, 60), kesehatan_staging: batas(300, 60),
    });
  });

  await uji('klien yang tidak membaca jawaban diputus (batas tulis 60 detik)', async () => {
    const { tersambung, putus, dijawab } = await bacaNanti(70);
    assert.ok(tersambung, 'tidak pernah tersambung');
    assert.ok(putus && dijawab < BERUNTUN, `sambungan tidak diputus (${dijawab} dari ${BERUNTUN} jawaban)`);
    return `diputus sesudah paling banyak ${dijawab} dari ${BERUNTUN} jawaban`;
  });

  await uji('penolakan 429 tercatat di log akses, tidak di docker logs', async () => {
    const akses = (await docker('exec', wadah, 'sh', '-c', 'cat /var/log/integrasi/caddy/*.log')).stdout;
    assert.match(akses, /"status":429/);
    const catatan = await docker('logs', wadah);
    assert.doesNotMatch(catatan.stdout + catatan.stderr, /rate limit exceeded|http\.handlers\.rate_limit/);
  });
} catch (galat) {
  gagal += 1;
  console.log(`GAGAL  persiapan uji: ${galat.message}`);
} finally {
  if (gagal) {
    const catatan = await docker('logs', '--tail', '30', wadah).catch(() => null);
    if (catatan) console.log(catatan.stdout + catatan.stderr);
  }
  await docker('rm', '-f', wadah).catch(() => {});
  await docker('network', 'rm', jaringan).catch(() => {});
  fs.rmSync(folder, { recursive: true, force: true });
  tiruan.closeAllConnections();
  tiruan.close();
}

console.log(gagal ? `HASIL: ${gagal} uji TIDAK sesuai` : 'HASIL: semua uji pintu masuk sesuai');
process.exit(gagal ? 1 : 0);
