-- Paket F0-8: catatan backup yang berhasil, untuk ringkasan harian ("Hasil sukses masuk
-- ringkasan harian"). Ditulis infra/scripts/backup.sh di server; workflow hanya membaca.
create table backup_log (
  selesai_at timestamptz primary key default now(),
  ukuran_byte bigint not null check (ukuran_byte >= 0),
  berkas text not null
);

-- Hak bawaan dari skrip init (SELECT, INSERT, UPDATE) dicabut: workflow tidak boleh bisa
-- mencatat backup palsu.
revoke all on backup_log from integ_app;
grant select on backup_log to integ_app;
