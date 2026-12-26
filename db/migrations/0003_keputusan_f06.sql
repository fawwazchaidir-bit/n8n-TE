-- Paket F0-6: perubahan skema dan isi yang diminta keputusan D-43, D-44, dan D-47.

-- D-44: config.mode hanya untuk router dan konsumen. Workflow sistem dikendalikan lewat
-- status aktif di n8n (workflows/manifest.json) dan selalu aktif.
delete from config
where key in (
  'mode.00-error-handler',
  'mode.00-retry-failed',
  'mode.00-dispatcher',
  'mode.00-housekeeping',
  'mode.00-daily-summary'
);

-- D-47: payload baris failed_events yang sudah resolved dan berumur lebih dari 90 hari
-- dikosongkan oleh 00-housekeeping. Waktunya dicatat di sini.
alter table failed_events add column payload_redacted_at timestamptz;

-- D-43: integ_app tidak diberi DELETE di event_inbox. Fungsi ini milik integ_owner
-- (SECURITY DEFINER) dan hanya bisa menghapus baris berumur lebih dari 12 bulan. Batas
-- itu sengaja ditulis di sini, bukan dibaca dari tabel config, karena integ_app bisa
-- mengubah config.
create function hapus_event_inbox_lama() returns bigint
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  jumlah bigint;
begin
  delete from public.event_inbox where received_at < now() - interval '12 months';
  get diagnostics jumlah = row_count;
  return jumlah;
end
$$;

revoke execute on function hapus_event_inbox_lama() from public;
grant execute on function hapus_event_inbox_lama() to integ_app;

-- D-43: fungsi di atas memilih baris lewat received_at. Selama integ_app boleh mengubah
-- kolom itu, baris baru bisa "dituakan" lalu ikut terhapus. Hak UPDATE dipersempit ke
-- kolom yang memang diubah workflow.
revoke update on event_inbox from integ_app;
grant update (status, dispatched_at, payload, payload_redacted_at) on event_inbox to integ_app;
