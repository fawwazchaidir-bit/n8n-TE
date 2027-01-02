# n8n-TE: Infrastruktur Integrasi Trilogika Edutama

Sumber kebenaran untuk n8n self-host (staging dan produksi), Integration DB,
workflow, dan runbook. Apa pun yang berjalan di server harus bisa dibangun ulang
dari isi repo ini ditambah rahasia di password manager kantor.

Fase 0 hanya membangun infrastruktur. Tidak ada aplikasi lain yang disentuh
(Web utama, LMS, TE One, Portal, Finance).

## Cara mulai

1. Baca [AGENTS.md](AGENTS.md): peran dan aturan keras.
2. Baca [docs/KEPUTUSAN.md](docs/KEPUTUSAN.md): keputusan, asumsi, dan angka yang berlaku.
3. Kerjakan satu paket per PR di branch `claude/f0-<nomor>-<nama>`, dengan laporan
   sesuai [template PR](.github/pull_request_template.md).
4. Auditor menulis `docs/audit/AUDIT-F0-<nomor>.md`. Merge dilakukan pemilik.

## Paket Fase 0

| Paket | Isi |
| --- | --- |
| F0-1 | Repo, tata kelola, CI |
| F0-2 | Provision dan hardening server |
| F0-3 | Stack Docker |
| F0-4 | Kontrol akses |
| F0-5 | Integration DB |
| F0-6 | Workflow dasar dan autentikasi |
| F0-7 | Alert dan monitoring |
| F0-8 | Backup dan restore |
| F0-9 | Versi dan promosi workflow |

## Runbook

Runbook berada di `docs/runbook/` dan ditambahkan oleh paketnya masing-masing.

| Berkas | Dibuat di |
| --- | --- |
| [`01-provision-server.md`](docs/runbook/01-provision-server.md) | F0-2 |
| [`02-deploy-stack.md`](docs/runbook/02-deploy-stack.md) | F0-3 |
| [`03-backup-restore.md`](docs/runbook/03-backup-restore.md) | F0-8 |
| [`04-promosi-workflow.md`](docs/runbook/04-promosi-workflow.md) | F0-9 |
| [`05-insiden.md`](docs/runbook/05-insiden.md) | F0-7 |
| [`06-workflow-staging.md`](docs/runbook/06-workflow-staging.md) | F0-6 |

## Pemeriksaan otomatis

`.github/workflows/ci.yml` berjalan di setiap PR:

| Pemeriksaan | Aktif sejak |
| --- | --- |
| Pemindai rahasia (gitleaks) atas seluruh riwayat dan berkas | F0-1 |
| `shellcheck` untuk skrip shell | F0-1, ada isi sejak F0-2 |
| Validasi JSON di `workflows/`, `samples/`, dan `infra/` | F0-1, ada isi sejak F0-3 |
| Validasi Docker Compose, image terkunci versi dan digest, dan Caddyfile | F0-3 |
| Image Caddy dibangun ulang (biner harus sama) dan diuji: batas laju, batas koneksi (`tests/uji-caddy.mjs`) | B0-3 |
| Batas sambungan serentak per IP diuji di network namespace sementara (`tests/uji-batas-sambungan.mjs`) | B0-3b |
| Migrasi dijalankan dua kali di Postgres 17 sementara | F0-5 |
| Tes vektor tanda tangan dan isi workflow (`tests/*.test.mjs`) | F0-6 |

Pemeriksaan yang berkasnya belum ada dilewati dan tercatat sebagai `notice` di run CI.

Batas pemindai rahasia: pengecualian bawaan gitleaks ikut berlaku, jadi isi
`node_modules/` dan berkas seperti `.pdf` atau `.png` tidak dipindai. Jangan taruh
rahasia atau tangkapan layar berisi rahasia dalam bentuk apa pun di repo.

Aturan password hanya mencakup variabel berakhiran `_PASSWORD` dan `PGPASSWORD`,
dalam bentuk `NAMA=nilai` atau YAML satu per baris. JSON satu baris, perintah SQL
`PASSWORD '...'`, dan `.pgpass` tidak tercakup. Di dokumen, tulis nama variabel di
dalam backtick dan contoh nilai sebagai `<...>` atau `***`.
