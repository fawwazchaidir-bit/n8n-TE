// B0-3b (D-83): angka di aturan nftables dan di deploy.sh harus sama, dan deploy.sh memasang
// serta memeriksanya. Perilaku aturannya diuji tests/uji-batas-sambungan.mjs.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, utimesSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';

const baca = (p) => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8');
const aturan = baca('infra/nftables/batas-sambungan.nft').replace(/^\s*#.*$/gm, '');
const deploy = baca('infra/scripts/deploy.sh');
const fungsi = (nama) => deploy.match(new RegExp(`^${nama}\\(\\) \\{\\n[\\s\\S]*?^\\}`, 'm'))[0];

test('aturan: 200 sambungan per IP, port 80 dan 443, di prerouting', () => {
  assert.match(aturan, /hook prerouting priority -150;/);
  assert.match(aturan, /fib daddr type local tcp dport \{ 80, 443 \} ct state new .*ip saddr ct count over 200 \}.*reject with tcp reset/);
});

test('deploy.sh memeriksa angka dan port yang sama dengan aturannya', () => {
  const batas = aturan.match(/ct count over (\d+)/)[1];
  const port = aturan.match(/tcp dport (\{[^}]*\})/)[1];
  const periksa = fungsi('batas_sambungan_terpasang');
  assert.ok(periksa.includes(`tcp dport ${port} ct state new`), 'port beda');
  assert.ok(periksa.includes(`ct count over ${batas} }`), 'angka beda');
  assert.match(deploy, new RegExp(`cek "batas ${batas} sambungan .*" batas_sambungan_terpasang`));
  assert.match(deploy, /cek "batas sambungan dimuat lagi sesudah reboot" systemctl is-enabled/);
});

test('edge dipasangi batas sebelum Caddy dijalankan', () => {
  const naik = fungsi('naikkan_edge');
  const pasang = naik.indexOf('pasang_batas_sambungan');
  assert.ok(pasang >= 0 && pasang < naik.indexOf('stack edge up'));
});

test('berkas yang dipasang deploy.sh ada, dan unitnya memuat berkas yang terpasang', () => {
  const daftar = [...deploy.matchAll(/^ {2}((?:nftables|systemd)\/\S+):(\/etc\/\S+)$/gm)];
  assert.equal(daftar.length, 2);
  for (const [, dari] of daftar) assert.ok(baca(`infra/${dari}`).length > 0);
  const [, , tujuanAturan] = daftar.find(([, dari]) => dari.startsWith('nftables/'));
  assert.ok(baca('infra/systemd/integrasi-batas-sambungan.service').includes(`nft -f ${tujuanAturan}\n`));
});

test('periksa GAGAL kalau berkas beda, belum dimuat, atau aturan kernelnya lain', () => {
  const dir = mkdtempSync(join(tmpdir(), 'batas-'));
  try {
    // Keluaran "nft list table" dari server uji.
    const kernel = `table ip integrasi_batas {
	chain masuk {
		type filter hook prerouting priority mangle; policy accept;
		fib daddr type local tcp dport { 80, 443 } ct state new add @sambungan { ip saddr ct count over 200 } counter packets 0 bytes 0 reject with tcp reset
	}
}`;
    const mulai = 1_800_000_000;
    const periksa = ({ terpasang = 'aturan', dipasang = mulai - 60, unit = `@${mulai}`, nft = kernel } = {}) => {
      writeFileSync(join(dir, 'repo'), 'aturan');
      writeFileSync(join(dir, 'terpasang'), terpasang);
      utimesSync(join(dir, 'terpasang'), dipasang, dipasang);
      writeFileSync(join(dir, 'kernel'), nft);
      const skrip = `set -euo pipefail
INFRA=${dir}; UNIT_BATAS=contoh; BERKAS_BATAS=("repo:${dir}/terpasang")
systemctl() { printf '%s' '${unit}'; }
nft() { [[ -s ${dir}/kernel ]] && cat ${dir}/kernel; }
${fungsi('batas_sambungan_terpasang')}
if batas_sambungan_terpasang; then echo OK; else echo GAGAL; fi`;
      const jalan = spawnSync('bash', ['-c', skrip], { encoding: 'utf8' });
      // GAGAL harus keputusan fungsi itu sendiri, bukan galat bash yang kebetulan bernilai salah.
      assert.equal(jalan.stderr, '');
      return jalan.stdout.trim();
    };
    assert.equal(periksa(), 'OK');
    assert.equal(periksa({ terpasang: 'aturan lama' }), 'GAGAL', 'berkas beda');
    assert.equal(periksa({ dipasang: mulai + 60 }), 'GAGAL', 'dipasang sesudah unit dimuat');
    assert.equal(periksa({ unit: '' }), 'GAGAL', 'unit belum pernah aktif');
    assert.equal(periksa({ nft: '' }), 'GAGAL', 'tabel tidak ada');
    assert.equal(periksa({ nft: kernel.replace('over 200', 'over 900') }), 'GAGAL', 'angka lain');
    assert.equal(periksa({ nft: kernel.replace('hook prerouting', 'hook input') }), 'GAGAL', 'hook lain');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
