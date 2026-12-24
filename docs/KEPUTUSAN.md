# Log Keputusan

Sumber: "Instruksi Developer Fase 0 — Infrastruktur Integrasi n8n" (24 Des 2026).
Hanya sesi perencana dan pemilik yang mengubah keputusan.

## Keputusan dan asumsi

| Kode | Keputusan | Status | Dibutuhkan sebelum |
| --- | --- | --- | --- |
| D-01 | n8n Community Edition self-host, bukan n8n Cloud | Dikunci (15 Des 2026) | — |
| D-02 | VPS di data center Indonesia | Dikunci (15 Des 2026) | — |
| D-03 | Staging dan produksi berada di **VPS yang sama** sebagai project Docker terpisah (database, volume, rahasia, dan subdomain sendiri). Dievaluasi ulang saat integrasi go-live Februari 2027. Menggantikan rencana dua VPS | Dikunci (24 Des 2026) | — |
| A-01 | Satu VPS Hostinger baru khusus integrasi: 2 vCPU, 6 GB RAM, 80 GB NVMe, bandwidth 8 TB. Tidak dipakai bersama aplikasi lain | Dikunci (24 Des 2026) | — |
| A-02 | VPS kosong: Ubuntu 26.04 LTS polos tanpa template Hostinger (dukungan standar sampai April 2031). Docker dan seluruh stack dipasang dari repo | Dikunci (24 Des 2026) | — |
| A-03 | Domain `n8n.trilogikaedutama.id` (produksi) dan `n8n-staging.trilogikaedutama.id` (staging), keduanya mengarah ke IP VPS yang sama | Asumsi | F0-2 |
| A-04 | Repo `trilogikaedutama-integrasi` berstatus **private** (sejalan dengan K1) | Asumsi | F0-1 |
| A-05 | Autentikasi event masuk memakai skema `FMS1-HMAC-SHA256` milik Finance, dengan header dan string kanonik yang sama, supaya Web utama bisa memakai ulang klien FMS-nya (sejalan dengan K3) | Asumsi | F0-6 |
| A-06 | Alert dikirim ke grup Telegram “Integrasi Trilogika” | Asumsi | F0-7 |
| A-07 | Backup terenkripsi disalin ke Google Drive kantor lewat `rclone`, sama seperti tujuan backup Finance (keputusan Finance #141) | Asumsi | F0-8 |
| A-08 | Sesi AI tidak diberi akses SSH ke server. Semua langkah di server dijalankan pemilik/admin dari runbook yang disiapkan developer | Asumsi | F0-2 |

## Keputusan pemilik di luar tabel

- 24 Des 2026: repo `n8n-TE` tetap **public** untuk fase awal. Ini berbeda dari
  A-04 (private). Perencana diminta memperbarui A-04.

## Belum diputuskan

- Akses editor dari luar kantor: cukup allowlist IP kantor, atau ditambah VPN
  (Tailscale atau WireGuard) untuk akses dari rumah. Perencana merekomendasikan
  VPN, karena IP rumah dan seluler berubah-ubah sehingga allowlist IP saja akan
  sering terkunci.

## Versi

Postgres 16 (sama dengan Portal dan Finance), Caddy 2, dan n8n dikunci ke versi
stabil terbaru saat F0-3 dikerjakan. Nomor versi n8n persisnya dicatat di sini.

## Angka baru yang diajukan (menunggu persetujuan perencana)

Dipakai CI sejak F0-1. Image dan checksum dikunci supaya tidak berubah diam-diam.

| Butir | Nilai | Dipakai di |
| --- | --- | --- |
| Runner CI | `ubuntu-24.04` (shellcheck 0.9.0 bawaan) | `.github/workflows/ci.yml` |
| `actions/checkout` | `v7.0.1`, commit `3d3c42e5aac5ba805825da76410c181273ba90b1` | `.github/workflows/ci.yml` |
| gitleaks | `8.30.1`, SHA-256 `551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb` (linux x64) | `.github/workflows/ci.yml` |
| Image Postgres untuk CI | `postgres:16.16`, digest `sha256:8c56a5f8982cf54400049fdfa1887ac6c3894f9a3c2e1c96646a69a7b9751084` | `.github/workflows/ci.yml` |
