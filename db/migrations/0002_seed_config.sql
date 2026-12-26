-- Nilai awal tabel config (paket F0-5), untuk kedua environment. Baris yang sudah ada
-- tidak ditimpa.
--
-- mode.<kode workflow>: off, shadow, atau live. Semuanya off, kecuali router uji di
-- staging. Pustaka (lib-*) dan templat (99-*) tidak punya mode.
-- Jadwal retry dan retensi: instruksi F0-5; retensi event_inbox: D-11.
insert into config (key, env, value, updated_by)
select
  awal.key,
  lingkungan.env,
  case
    when awal.key = 'mode.00-router-test' and lingkungan.env = 'staging' then '"live"'::jsonb
    else awal.value::jsonb
  end,
  'migrasi 0002'
from (values
  ('mode.00-router-web', '"off"'),
  ('mode.00-router-lms', '"off"'),
  ('mode.00-router-teone', '"off"'),
  ('mode.00-router-finance', '"off"'),
  ('mode.00-router-portal', '"off"'),
  ('mode.00-router-test', '"off"'),
  ('mode.00-error-handler', '"off"'),
  ('mode.00-retry-failed', '"off"'),
  ('mode.00-dispatcher', '"off"'),
  ('mode.00-housekeeping', '"off"'),
  ('mode.00-daily-summary', '"off"'),
  ('retry.schedule_minutes', '[15, 60, 240, 720]'),
  ('retry.max_attempts', '5'),
  ('retention.api_nonces_minutes', '10'),
  ('retention.shadow_log_days', '90'),
  ('retention.processed_events_done_months', '12'),
  ('retention.event_inbox_payload_days', '90'),
  ('retention.event_inbox_metadata_months', '12')
) as awal (key, value)
cross join (values ('staging'), ('production')) as lingkungan (env)
on conflict (key, env) do nothing;
