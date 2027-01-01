// Aturan berkas di workflows/ (F0-9).
//   node --test tests/workflows.test.mjs
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { test } from 'node:test';

const baca = (f) => readFileSync(new URL(`../workflows/${f}`, import.meta.url), 'utf8');
const MANIFEST = JSON.parse(baca('manifest.json')).workflows;
const BERKAS = readdirSync(new URL('../workflows/', import.meta.url))
  .filter((f) => f.endsWith('.json') && f !== 'manifest.json').sort();

test('manifest memuat persis semua berkas workflow, dan ID = nama = nama berkas', () => {
  assert.deepEqual(MANIFEST.map((w) => w.berkas).sort(), BERKAS);
  for (const w of MANIFEST) {
    const isi = JSON.parse(baca(w.berkas));
    assert.deepEqual([isi.id, isi.name, `${w.id}.json`], [w.id, w.id, w.berkas]);
    assert.deepEqual(Object.keys(w.aktif).sort(), ['production', 'staging'], w.id);
  }
});

test('nama workflow lolos pola alert, supaya tidak tampil sebagai "tidak dikenal"', () => {
  // Pola yang sama dengan node "Susun alert" di 00-error-handler (D-51a).
  assert.match(baca('00-error-handler.json'), /\[A-Za-z0-9 _\.-\]\{1,80\}/);
  for (const w of MANIFEST) assert.match(w.id, /^[A-Za-z0-9 _.-]{1,80}$/, w.id);
});

test('berkas workflow tidak memuat data pemilik, pinData, atau ID kredensial', () => {
  for (const f of BERKAS) {
    const isi = JSON.parse(baca(f));
    assert.deepEqual(Object.keys(isi).sort(),
      ['active', 'connections', 'id', 'name', 'nodes', 'pinData', 'settings'], f);
    assert.deepEqual(isi.pinData, {}, f);
    for (const node of isi.nodes) {
      for (const k of Object.values(node.credentials ?? {})) assert.equal(k.id, null, `${f} ${node.name}`);
    }
  }
});

test('README mencatat nama kredensial yang dibutuhkan setiap workflow', () => {
  const bagian = baca('README.md').split('### Kredensial per workflow')[1].split('\nChat ID')[0];
  const tercatat = new Map([...bagian.matchAll(/^\| `([^`]+)` \| (.+) \|$/gm)]
    .map(([, id, isi]) => [id, [...isi.matchAll(/`([^`]+)`/g)].map((c) => c[1]).sort()]));
  const sebenarnya = new Map(MANIFEST.map((w) => [w.id, [...new Set(JSON.parse(baca(w.berkas)).nodes
    .flatMap((n) => Object.values(n.credentials ?? {}).map((k) => k.name)))].sort()]));
  assert.deepEqual(tercatat, sebenarnya);
});
