/**
 * Retensi backup di Google Drive (paket F0-8, D-17).
 *
 * Dijalankan di Google Apps Script, di luar server. Dengan Shared drive: oleh akun berperan
 * Content manager, BUKAN akun server (yang hanya Contributor, tidak bisa menghapus). Tanpa
 * Shared drive: oleh akun server, karena di My Drive hanya pemilik berkas yang bisa
 * membuangnya. Cara memasang: docs/runbook/03-backup-restore.md. Butuh layanan lanjutan
 * "Drive API" (v3).
 *
 * Yang disimpan per environment: 30 hari backup terbaru dan backup pertama tiap bulan untuk
 * 12 bulan terakhir. Sisanya yang sudah berumur lebih dari 30 hari dipindah ke sampah
 * (sampah Shared drive terhapus permanen 30 hari kemudian). Berkas dengan nama lain tidak
 * pernah disentuh.
 */
const FOLDER_ID = 'ISI_ID_FOLDER_INTEGRASI';
const UJI_COBA = true; // true: hanya mencatat apa yang akan dibuang
const HARIAN = 30; // F0-8
const BULANAN = 12; // F0-8
const POLA = /^(staging|production)_(\d{4}-\d{2}-\d{2})T\d{6}_(n8n\.dump\.age|integration\.dump\.age|volume\.tar\.gz\.age|manifest\.txt)$/;
const BAGIAN = 4; // jumlah berkas satu backup lengkap

function geser_(tanggal, hari) {
  const p = tanggal.split('-').map(Number);
  return new Date(Date.UTC(p[0], p[1] - 1, p[2] + hari)).toISOString().slice(0, 10);
}

// Logika murni, supaya bisa diuji: berkas [{id, name}], hariIni 'YYYY-MM-DD'.
function pilihYangDibuang(berkas, hariIni) {
  const dikenal = [];
  const isi = {}; // env -> tanggal -> jenis berkas yang ada
  berkas.forEach(function (f) {
    const m = POLA.exec(f.name);
    // Nama tak dikenal atau bertanggal masa depan tidak disentuh dan tidak dihitung.
    if (!m || m[2] > hariIni) return;
    dikenal.push({ f: f, env: m[1], tanggal: m[2] });
    const env = (isi[m[1]] = isi[m[1]] || {});
    (env[m[2]] = env[m[2]] || {})[m[3]] = true;
  });

  const simpan = {};
  Object.keys(isi).forEach(function (env) {
    // Hanya backup lengkap yang dihitung, supaya sisa unggahan gagal tidak menggeser
    // backup yang utuh.
    const lengkap = Object.keys(isi[env])
      .filter(function (t) { return Object.keys(isi[env][t]).length === BAGIAN; })
      .sort();
    lengkap.slice(-HARIAN).forEach(function (t) { simpan[env + t] = true; });
    const awalBulan = {};
    lengkap.forEach(function (t) {
      if (!awalBulan[t.slice(0, 7)]) awalBulan[t.slice(0, 7)] = t;
    });
    Object.keys(awalBulan).sort().slice(-BULANAN).forEach(function (b) {
      simpan[env + awalBulan[b]] = true;
    });
  });

  // Yang berumur 30 hari atau kurang tidak pernah dibuang, apa pun hitungannya.
  const batas = geser_(hariIni, -HARIAN);
  return dikenal
    .filter(function (x) { return !simpan[x.env + x.tanggal] && x.tanggal < batas; })
    .map(function (x) { return x.f; });
}

function daftarBerkas_(akar) {
  const antre = [akar];
  const berkas = [];
  while (antre.length) {
    const induk = antre.shift();
    let halaman;
    do {
      const hasil = Drive.Files.list({
        q: "'" + induk + "' in parents and trashed = false",
        supportsAllDrives: true,
        includeItemsFromAllDrives: true,
        pageSize: 1000,
        pageToken: halaman,
        fields: 'nextPageToken, files(id,name,mimeType)',
      });
      (hasil.files || []).forEach(function (f) {
        if (f.mimeType === 'application/vnd.google-apps.folder') antre.push(f.id);
        else berkas.push(f);
      });
      halaman = hasil.nextPageToken;
    } while (halaman);
  }
  return berkas;
}

function jalankanRetensi() {
  const berkas = daftarBerkas_(FOLDER_ID);
  const hariIni = Utilities.formatDate(new Date(), 'Asia/Jakarta', 'yyyy-MM-dd');
  const buang = pilihYangDibuang(berkas, hariIni);
  const galat = [];
  buang.forEach(function (f) {
    try {
      if (!UJI_COBA) Drive.Files.update({ trashed: true }, f.id, null, { supportsAllDrives: true });
      Logger.log((UJI_COBA ? 'AKAN dibuang: ' : 'Dibuang: ') + f.name);
    } catch (e) {
      galat.push(f.name + ': ' + e.message);
      Logger.log('GAGAL dibuang: ' + f.name + ': ' + e.message);
    }
  });
  Logger.log(berkas.length + ' berkas diperiksa, ' + buang.length + (UJI_COBA ? ' akan dibuang' : ' dipilih untuk dibuang'));
  // Galat dilempar di akhir, supaya Google mengirim email kegagalan pemicu ke pemiliknya.
  if (galat.length) throw new Error(galat.length + ' berkas gagal dibuang. Contoh: ' + galat[0]);
}

// Jalankan sekali untuk memasang jadwal harian pukul 04.00 WIB (dua jam sesudah backup).
function pasangPemicu() {
  ScriptApp.getProjectTriggers().forEach(function (t) {
    if (t.getHandlerFunction() === 'jalankanRetensi') ScriptApp.deleteTrigger(t);
  });
  ScriptApp.newTrigger('jalankanRetensi').timeBased().everyDays(1).atHour(4).inTimezone('Asia/Jakarta').create();
}
