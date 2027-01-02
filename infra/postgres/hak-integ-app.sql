-- Hak integ_app di database "integration" harus persis seperti daftar ini (F0-5, F0-6).
-- Keluarannya "sesuai", atau daftar bedanya. Dipakai deploy.sh periksa dan CI.
-- Migrasi yang menambah tabel atau fungsi harus menambah barisnya di sini.
-- Tabel: S=SELECT I=INSERT U=UPDATE D=DELETE T=TRUNCATE R=REFERENCES G=TRIGGER M=MAINTAIN
-- S, I, U, dan R juga terhitung bila diberikan hanya pada sebagian kolom.
-- Fungsi: X=integ_app boleh menjalankan, P=PUBLIC boleh menjalankan (tidak pernah
-- diharapkan), D=SECURITY DEFINER, tanpa_path=SECURITY DEFINER tanpa search_path tetap.
with harapan (objek, hak) as (values
  ('alert_log', 'SIU'),
  ('api_clients', 'SIU'),
  ('api_nonces', 'SIUD'),
  ('backup_log', 'S'),
  ('config', 'SIU'),
  ('contact_links', 'SIU'),
  ('contacts', 'SIU'),
  ('event_inbox', 'SIU'),
  ('failed_events', 'SIU'),
  ('processed_events', 'SIUD'),
  ('rejection_counts', 'SIU'),
  ('reminder_log', 'SIU'),
  ('schema_migrations', 'S'),
  ('shadow_log', 'SIUD'),
  ('fungsi ambil_ulang(text)', 'X'),
  ('fungsi angka_config(text, text)', 'X'),
  ('fungsi bersihkan_data(text)', 'X'),
  ('fungsi catat_alert(text, text, text, text, text)', 'X'),
  ('fungsi cek_klien(text, text)', 'X'),
  ('fungsi catat_galat_workflow(text, text)', 'X'),
  ('fungsi catat_gagal(text, text, text, jsonb, text)', 'X'),
  ('fungsi catat_selesai(text, text, text)', 'X'),
  ('fungsi catat_tolak(text, text)', 'X'),
  ('fungsi hapus_event_inbox_lama()', 'XD'),
  ('fungsi bentuk_galat(text)', 'X'),
  ('fungsi klaim_event(text, text, text)', 'X'),
  -- B0-2: pemulihan dead hanya oleh integ_owner; tanpa hak apa pun untuk integ_app.
  ('fungsi proses_ulang_dead(bigint, text)', ''),
  ('fungsi ringkasan_harian(text)', 'X'),
  ('fungsi ringkasan_tolak()', 'X')
), nyata as (
  select c.relname::text as objek, concat(
    case when has_any_column_privilege('integ_app', c.oid, 'SELECT') then 'S' end,
    case when has_any_column_privilege('integ_app', c.oid, 'INSERT') then 'I' end,
    case when has_any_column_privilege('integ_app', c.oid, 'UPDATE') then 'U' end,
    case when has_table_privilege('integ_app', c.oid, 'DELETE') then 'D' end,
    case when has_table_privilege('integ_app', c.oid, 'TRUNCATE') then 'T' end,
    case when has_any_column_privilege('integ_app', c.oid, 'REFERENCES') then 'R' end,
    case when has_table_privilege('integ_app', c.oid, 'TRIGGER') then 'G' end,
    case when has_table_privilege('integ_app', c.oid, 'MAINTAIN') then 'M' end
  ) as hak
  from pg_class as c
  where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p', 'v', 'm', 'f')
  union all
  select format('fungsi %s(%s)', p.proname, oidvectortypes(p.proargtypes)), concat(
    case when has_function_privilege('integ_app', p.oid, 'EXECUTE') then 'X' end,
    case when has_function_privilege('public', p.oid, 'EXECUTE') then 'P' end,
    case when p.prosecdef then 'D' end,
    case when p.prosecdef and not coalesce(p.proconfig::text, '') like '%search_path=%'
      then ' tanpa_path' end
  )
  from pg_proc as p
  where p.pronamespace = 'public'::regnamespace
)
select coalesce(
  string_agg(
    format('%s: %s, seharusnya %s', objek,
      coalesce(nyata.hak, 'tidak ada'), coalesce(harapan.hak, 'tidak ada di daftar')),
    '; ' order by objek),
  'sesuai')
from harapan full join nyata using (objek)
where harapan.hak is distinct from nyata.hak;
