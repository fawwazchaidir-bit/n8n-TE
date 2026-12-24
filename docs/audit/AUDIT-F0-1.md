# AUDIT F0-1: Repo, tata kelola, CI

- PR: [fawwazchaidir-bit/n8n-TE#1](https://github.com/fawwazchaidir-bit/n8n-TE/pull/1)
- Commit yang diaudit: `27890902c0c725490ae1a6d6ae7e46bc0d13b812`
- Tanggal: 24 Des 2026
- Acuan: "Instruksi Developer Fase 0 — Infrastruktur Integrasi n8n", termasuk revisi v1.1

## Kesimpulan

**Belum layak merge.** Tidak ada Blocker, ada 5 Mayor terbuka
(M-1 ditutup lewat keputusan pemilik). Kualitas CI baik; masalah
utamanya PR belum mengikuti revisi v1.1.

| Kode | Tingkat | Temuan | Penanggung jawab |
| --- | --- | --- | --- |
| M-1 | Ditutup | Repo public: dikonfirmasi pemilik, risiko diterima | Perencana (perbarui instruksi) |
| M-2 | Mayor | Proteksi `main` baru sebagian: CI tidak diwajibkan, admin bisa melewati | Pemilik |
| M-3 | Mayor | D-04 sampai D-20 tidak ada di `docs/KEPUTUSAN.md` | Developer |
| M-4 | Mayor | CI memakai Postgres 16, v1.1 menetapkan 17 | Developer |
| M-5 | Mayor | Bukti wajib "satu run CI merah" belum ada | Developer, izin pemilik |
| M-6 | Mayor | `.gitignore` melewatkan file sensitif, termasuk `kunci.txt` | Developer |

## Mayor

### M-1. Repo public (ditutup, risiko diterima pemilik)
v1.1 mewajibkan repo private. Pada 24 Des 2026 pemilik mengonfirmasi ke sesi auditor
bahwa repo **tetap public**. Ini sesuai dengan catatan di `docs/KEPUTUSAN.md:24`.

Risiko yang tersisa: pemindai CI baru berjalan setelah push, jadi rahasia yang ter-push
sudah terbuka sebelum CI merah. Rahasia yang pernah ter-push harus dianggap bocor dan
diganti, bukan cukup dihapus. Karena itu M-2 dan M-6 makin penting.

Mitigasi yang sudah aktif menurut API GitHub: secret scanning dan push protection.
Keduanya terutama mengenali format token penyedia umum, bukan kunci acak milik proyek ini.

Tindak lanjut: perencana memperbarui A-04 dan bagian "Hal mendesak" di v1.1 supaya
instruksi dan `docs/KEPUTUSAN.md` tidak bertentangan.

### M-2. Proteksi `main` baru sebagian
Pemilik memasang ruleset `main-protection` pada 24 Des 2026. Hasil verifikasi lewat API:
aktif untuk `main`, wajib lewat PR dengan 1 persetujuan, force push dan penghapusan diblokir.

Yang masih kurang:

- Belum ada "Require status checks to pass", jadi PR dengan CI merah tetap bisa di-merge.
- Peran admin bisa melewati aturan kapan saja (`bypass_mode: always`). Push langsung dari
  akun admin ke `main` tetap lolos, padahal CI hanya berjalan pada `pull_request`
  (`.github/workflows/ci.yml:7`).

Perbaikan: wajibkan keenam pemeriksaan CI, dan ubah atau hapus bypass admin.

### M-3. Keputusan v1.1 belum disalin
v1.1 meminta D-04 sampai D-20 disalin ke `docs/KEPUTUSAN.md`. Tidak satu pun ada.
Akibatnya isi berikut sudah usang:

- `docs/KEPUTUSAN.md:27-32`: VPN masih "belum diputuskan", padahal D-04 menetapkan
  tanpa VPN, editor lewat SSH tunnel.
- `docs/KEPUTUSAN.md:36`: Postgres 16, padahal D-08 menetapkan 17.
- `AGENTS.md:1` dan A-04: nama `trilogikaedutama-integrasi`, seharusnya `n8n-TE`.

Kesebelas baris D-01 sampai A-08 cocok dengan instruksi.

### M-4. Versi Postgres di CI
`.github/workflows/ci.yml:129` memakai `postgres:16.16`. D-08 berlaku untuk F0-1 dan
menetapkan Postgres 17 untuk image CI. Bila dibiarkan, migrasi diuji di versi yang
berbeda dari produksi. Perbarui juga digest, `README.md:54`, dan `docs/KEPUTUSAN.md:48`.

### M-5. Bukti run CI merah belum ada
Instruksi mewajibkan satu run merah dari branch uji berisi rahasia palsu. PR mengakui
belum ada dan menunggu izin pemilik. Uji lokal auditor mendukung klaim bahwa pemindai
bekerja, tetapi tidak membuktikan perilakunya di GitHub.

Perbaikan: pemilik memberi izin, developer menjalankan lalu menghapus branch dan
menautkan run-nya. Pakai nilai acak yang tidak pernah dipakai di sistem mana pun.

### M-6. `.gitignore` belum menutup semua file sensitif
Diuji dengan `git check-ignore`. File berikut masih bisa masuk Git:

- `kunci.txt`: nama file kunci privat `age` yang dipakai di D-16. Yang tertutup hanya `key.txt`.
- `*.sql` hasil dump (misalnya `backup.sql`), `*.sqlite`, `*.bak`, `*.zip`
- `*.p12`, `.pgpass`, `.envrc`, `env.prod`, dan kunci SSH bernama bebas (misalnya `ops_ed25519`)

Untuk `*.sql`, kecualikan `db/migrations/` dan skrip init Postgres.

## Minor

- **m-1. Password pendek bisa lolos dari gitleaks.** Diuji 100 nilai acak per format untuk
  `POSTGRES_PASSWORD=`: `hex 32` tertangkap 100, `base64 24` 97, `hex 16` 84, `hex 12` 40.
  Password kata biasa juga lolos pada satu uji. Format resmi (`openssl rand -hex 32`) aman.
  Tambahkan aturan untuk variabel `*_PASSWORD=` yang berisi nilai.
- **m-2. Uji diri tidak menangkap semua pelonggaran.** Dengan allowlist `paths = ["infra/.*"]`,
  uji diri tetap lulus dan rahasia di `infra/` lolos. Klaim "config dilonggarkan → gagal" di PR
  hanya benar sebagian. Perubahan `.gitleaks.toml` wajib diperiksa auditor di setiap PR.
- **m-3. Pengecualian bawaan gitleaks ikut berlaku.** Rahasia di `node_modules/`, `.pdf`, dan
  `.png` tidak terdeteksi. Cukup dicatat, dan tutup `node_modules/` di `.gitignore`.
- **m-4. Tes tanda tangan bisa terlewat diam-diam.** Bila `tests/*.test.mjs` ada tetapi
  `tests/fms1.js` tidak ada, job lulus walau tesnya gagal (`ci.yml:212`). Seharusnya galat.
- **m-5. Validasi compose belum siap untuk F0-3.** `image: caddy:latest` lulus, padahal
  dilarang. Compose yang memakai `${VAR:?}` gagal karena tidak ada nilai contoh. Tangani di F0-3.
- **m-6. `.gitignore` terlalu lebar di satu pola.** `*credentials*.json` juga mengabaikan
  misalnya `workflows/credentials-check.json`, dan `.env.staging.example` ikut terabaikan.
- **m-7. Daftar pertanyaan di PR perlu diperbarui.** v1.1 sudah menjawab nomor 1, 2, dan 5
  sampai 10. Yang masih terbuka: nomor 3 (angka CI) dan 4 (versi Node). Nama branch
  yang menyimpang dapat diterima.

## Fokus audit

| Fokus | Hasil |
| --- | --- |
| CI benar-benar gagal saat ada rahasia | Terbukti lokal untuk format resmi; bukti di GitHub belum ada (M-5) |
| `.gitignore` menutup semua file sensitif | Belum (M-6) |
| `docs/KEPUTUSAN.md` sama persis dengan instruksi | D-01 sampai A-08 cocok, D-04 sampai D-20 tidak ada (M-3) |

## Checklist auditor

| Butir | Hasil |
| --- | --- |
| Isi PR sesuai instruksi, tidak lebih dan tidak kurang | Belum (M-3, M-4, M-5). Tambahan `.gitleaks.toml` dan uji diri wajar |
| Tidak ada rahasia di diff, riwayat, log CI, bukti | Lulus |
| Semua versi dikunci | Lulus, kecuali Node (pertanyaan 4) |
| Skrip gagal dengan jelas | Lulus, kecuali m-4 |
| Bukti membuktikan klaim | Sebagian (M-5, m-2) |
| Cara membatalkan tertulis di runbook | Tidak berlaku, F0-1 tidak punya runbook |
| Alert dan log tanpa data pribadi | Lulus |

## Cara pengujian

Langkah `run` diambil dari `ci.yml` pada commit di atas dan dijalankan di salinan lokal.
Untuk pemindai rahasia, perintah pindainya disalin.

| Pemeriksaan | Hasil |
| --- | --- |
| gitleaks 8.30.1 (checksum cocok) | Repo bersih lulus. Tertangkap: kunci enkripsi, rahasia yang sudah dihapus, `gitleaks:allow`, URL Postgres, token Telegram, `ints_`, kunci `age`, kunci PEM, token rclone |
| Migrasi (Postgres 16 lokal) | Berversi lulus dua kali; SQL rusak, skrip naif, dan tanpa `migrate.sh` gagal |
| shellcheck, JSON, compose | Berkas rusak gagal, berkas baik lulus (compose lihat m-5) |
| Run CI 51524939073 | Keenam job `success`, tetapi lima dilewati karena berkasnya belum ada. Log pemindai: 2 commit, tanpa temuan |

Tidak diverifikasi:

- Simulasi "30/30 skenario" milik developer. Auditor memakai skenario sendiri.
- Kecocokan commit `actions/checkout` dengan tag `v7.0.1`; repo itu di luar akses sesi audit.
- Digest image Postgres, dan versi shellcheck lokal mungkin berbeda dari runner.
