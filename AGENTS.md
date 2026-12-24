# AGENTS.md — trilogikaedutama-integrasi

Repo infrastruktur integrasi Trilogika Edutama: n8n self-host, Integration DB,
workflow, dan runbook. Instruksi kerja berasal dari sesi perencana; keputusan
yang berlaku tercatat di docs/KEPUTUSAN.md.

## Peran
- Developer: satu paket satu PR, branch claude/f0-<nomor>-<nama>, laporan sesuai
  template PR. Tidak mengubah keputusan dan tidak menambah scope.
- Auditor: read-only. Menulis docs/audit/AUDIT-<paket>.md. Tidak menulis kode.
- Pemilik: satu-satunya yang memegang rahasia, menjalankan langkah server, dan merge.

## Aturan keras
1. Tidak ada rahasia di repo, PR, issue, log CI, atau chat. File .env tidak pernah
   di-commit. Semua variabel didokumentasikan di infra/.env.example tanpa nilai.
2. Semua versi image dikunci (tanpa tag latest). Perubahan versi lewat PR.
3. Tidak ada edit langsung di produksi. Workflow dibangun di staging, diekspor ke
   workflows/, diaudit, lalu diimpor ke produksi lewat skrip.
4. Skema database hanya berubah lewat file migrasi baru. Migrasi lama tidak diubah.
5. Event dan log tidak dihapus untuk "membereskan" masalah. Perbaikan lewat proses
   ulang yang tercatat.
6. Pesan alert tidak memuat data pribadi (nama, HP, email). Cukup kode workflow,
   jenis event, ID referensi, dan pesan galat.
7. Fase 0 tidak menyentuh aplikasi lain (Web utama, LMS, TE One, Portal, Finance).
8. Setiap workflow punya entri di workflows/README.md: pemicu, sistem yang
   dipanggil, mode (off/shadow/live), dan cara mematikannya.
9. Angka konfigurasi berasal dari instruksi atau docs/KEPUTUSAN.md. Angka baru
   diajukan lewat "PERTANYAAN UNTUK PERENCANA" di PR.
10. Dokumen ditulis dalam bahasa Indonesia.
