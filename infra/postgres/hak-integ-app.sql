-- Hak integ_app atas tabel di database "integration" harus persis seperti daftar ini
-- (F0-5). Keluarannya "sesuai", atau daftar bedanya. Dipakai deploy.sh periksa dan CI.
-- Migrasi yang menambah tabel harus menambah barisnya di sini.
-- S=SELECT I=INSERT U=UPDATE D=DELETE T=TRUNCATE R=REFERENCES G=TRIGGER M=MAINTAIN
-- S, I, U, dan R juga terhitung bila diberikan hanya pada sebagian kolom.
with harapan (tabel, hak) as (values
  ('alert_log', 'SIU'),
  ('api_clients', 'SIU'),
  ('api_nonces', 'SIUD'),
  ('config', 'SIU'),
  ('contact_links', 'SIU'),
  ('contacts', 'SIU'),
  ('event_inbox', 'SIU'),
  ('failed_events', 'SIU'),
  ('processed_events', 'SIUD'),
  ('reminder_log', 'SIU'),
  ('schema_migrations', 'S'),
  ('shadow_log', 'SIUD')
), nyata as (
  select c.relname::text as tabel, concat(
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
)
select coalesce(
  string_agg(
    format('%s: %s, seharusnya %s', tabel,
      coalesce(nyata.hak, 'tabel tidak ada'), coalesce(harapan.hak, 'tidak ada di daftar')),
    '; ' order by tabel),
  'sesuai')
from harapan full join nyata using (tabel)
where harapan.hak is distinct from nyata.hak;
