// Uji perilaku batas sambungan serentak per IP (B0-3b, D-83).
//   sudo node tests/uji-batas-sambungan.mjs
// Butuh root, "ip", dan "nft". Semuanya berjalan di network namespace sementara, jadi
// aturan firewall mesin ini tidak disentuh.
//
// Susunannya meniru server: "server" menjalankan infra/nftables/batas-sambungan.nft apa
// adanya lalu meneruskan port 80 dan 443 lewat DNAT ke "container", seperti port Docker.
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import net from 'node:net';
import { fileURLToPath } from 'node:url';

const SKRIP = fileURLToPath(import.meta.url);
const ATURAN = fileURLToPath(new URL('../infra/nftables/batas-sambungan.nft', import.meta.url));
const BATAS = 200;

// --- Peran di dalam namespace -----------------------------------------------------

const [peran, ...argumen] = process.argv.slice(2);

if (peran === 'dengar') {
  // Menahan setiap sambungan sampai klien menutupnya.
  for (const port of argumen.map(Number)) {
    net.createServer((s) => { s.on('error', () => {}); s.on('end', () => s.end()); }).listen(port);
  }
  console.log('siap');
} else if (peran === 'sambung') {
  // Membuka N sambungan sekaligus, melaporkan hasilnya, lalu menahannya sampai diminta tutup.
  const [alamat, port, jumlah] = argumen;
  const soket = Array.from({ length: Number(jumlah) }, () => new Promise((selesai) => {
    const s = net.connect({ host: alamat, port: Number(port) });
    const batas = setTimeout(() => { s.destroy(); selesai({ hasil: 'TIMEOUT' }); }, 5000);
    s.on('connect', () => { clearTimeout(batas); selesai({ s, hasil: 'tersambung' }); });
    s.on('error', (g) => { clearTimeout(batas); selesai({ hasil: g.code }); });
  }));
  const semua = await Promise.all(soket);
  const hitung = {};
  for (const { hasil } of semua) hitung[hasil] = (hitung[hasil] || 0) + 1;
  console.log(JSON.stringify(hitung));
  process.stdin.on('end', () => {
    for (const { s } of semua) s?.end();
    setTimeout(() => process.exit(0), 500);
  }).resume();
} else {
  await uji();
}

// --- Uji ------------------------------------------------------------------------------

async function uji() {
  const id = `ub${process.pid}`;
  const [server, klien1, klien2, wadah] = ['s', 'a', 'b', 'c'].map((x) => `${id}${x}`);
  const ip = (...args) => execFileSync('ip', args, { stdio: ['ignore', 'pipe', 'pipe'] }).toString();
  const di = (ns, ...args) => ip('netns', 'exec', ns, ...args);
  const anak = new Set();

  // Menjalankan peran di namespace dan menunggu baris keluaran pertamanya.
  const jalankan = (ns, ...args) => new Promise((selesai, gagal) => {
    const p = spawn('ip', ['netns', 'exec', ns, process.execPath, SKRIP, ...args],
      { stdio: ['pipe', 'pipe', 'inherit'] });
    anak.add(p);
    p.on('exit', (kode) => { anak.delete(p); if (kode) gagal(new Error(`${args[0]} keluar ${kode}`)); });
    p.stdout.once('data', (d) => selesai({
      baris: d.toString().trim(),
      tutup: () => new Promise((beres) => { p.once('exit', beres); p.stdin.end(); }),
    }));
  });
  const sambung = async (ns, alamat, port, jumlah) => {
    const c = await jalankan(ns, 'sambung', alamat, String(port), String(jumlah));
    return { hasil: JSON.parse(c.baris), tutup: c.tutup };
  };
  let lulus = 0;
  const cek = (nama, nyata, harus) => {
    assert.deepEqual(nyata, harus, nama);
    lulus += 1;
    console.log(`OK  ${nama}: ${JSON.stringify(nyata)}`);
  };

  try {
    for (const ns of [server, klien1, klien2, wadah]) {
      ip('netns', 'add', ns);
      di(ns, 'ip', 'link', 'set', 'lo', 'up');
    }
    // Tiap pihak punya kabel sendiri ke server: 10.201.<n>.1 (server) dan .2 (pihak itu).
    for (const [n, ns] of [[1, klien1], [2, klien2], [3, wadah]]) {
      ip('link', 'add', `${id}v${n}`, 'netns', server, 'type', 'veth', 'peer', 'name', 'eth0', 'netns', ns);
      di(server, 'ip', 'addr', 'add', `10.201.${n}.1/24`, 'dev', `${id}v${n}`);
      di(server, 'ip', 'link', 'set', `${id}v${n}`, 'up');
      di(ns, 'ip', 'addr', 'add', `10.201.${n}.2/24`, 'dev', 'eth0');
      di(ns, 'ip', 'link', 'set', 'eth0', 'up');
      di(ns, 'ip', 'route', 'add', 'default', 'via', `10.201.${n}.1`);
    }
    di(server, 'sysctl', '-qw', 'net.ipv4.ip_forward=1');
    di(server, 'nft', '-f', ATURAN);
    di(server, 'nft', '-f', ATURAN); // dimuat ulang: aturannya tidak boleh berlipat
    cek('aturan tetap satu sesudah dimuat dua kali',
      (di(server, 'nft', 'list', 'table', 'ip', 'integrasi_batas').match(/ct count over/g) || []).length, 1);
    di(server, 'nft', 'add table ip docker_tiruan');
    di(server, 'nft', 'add chain ip docker_tiruan pra { type nat hook prerouting priority -100 ; }');
    di(server, 'nft', 'add rule ip docker_tiruan pra fib daddr type local tcp dport { 80, 443 } dnat to 10.201.3.2');
    await jalankan(wadah, 'dengar', '80', '443');
    await jalankan(klien2, 'dengar', '443');

    const pertama = await sambung(klien1, '10.201.1.1', 443, BATAS + 5);
    cek(`satu IP: ${BATAS} diterima, sisanya ditolak`, pertama.hasil, { tersambung: BATAS, ECONNREFUSED: 5 });

    const port80 = await sambung(klien1, '10.201.1.1', 80, 1);
    cek('IP yang penuh juga ditolak di port 80 (dihitung bersama)', port80.hasil, { ECONNREFUSED: 1 });

    const lain = await sambung(klien2, '10.201.2.1', 443, 5);
    cek('IP lain tetap dilayani', lain.hasil, { tersambung: 5 });
    await lain.tutup();

    // Container membuka sambungan keluar ke port 443: lewat prerouting, tetapi bukan ke
    // alamat server ini.
    const keluar = await sambung(wadah, '10.201.2.2', 443, BATAS + 5);
    cek('sambungan keluar dari container tidak dibatasi', keluar.hasil, { tersambung: BATAS + 5 });
    await keluar.tutup();

    await pertama.tutup();
    await new Promise((beres) => setTimeout(beres, 1500));
    const lagi = await sambung(klien1, '10.201.1.1', 443, 5);
    cek('jatah kembali sesudah sambungan ditutup', lagi.hasil, { tersambung: 5 });
    await lagi.tutup();

    console.log(`\nHASIL: ${lulus} kasus sesuai`);
  } finally {
    for (const p of anak) p.kill('SIGKILL');
    for (const ns of [server, klien1, klien2, wadah]) {
      try { ip('netns', 'delete', ns); } catch { /* belum sempat dibuat */ }
    }
  }
}
