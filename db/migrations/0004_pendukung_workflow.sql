-- Paket F0-6: objek pendukung workflow dasar. Semua fungsi di bawah SECURITY INVOKER:
-- berjalan dengan hak integ_app sendiri, dipakai supaya aturan retry, dedup alert, dan
-- retensi bisa diuji di CI dan tidak tersebar di banyak node.

-- "Alert yang sama dalam 15 menit hanya dihitung, tidak dikirim ulang" (F0-6). Alert yang
-- gagal terkirim ditandai, supaya tidak meredam kejadian berikutnya.
alter table alert_log add column suppressed_count int not null default 0;
alter table alert_log add column delivery_failed_at timestamptz;

insert into config (key, env, value, updated_by)
select awal.key, lingkungan.env,
  case when awal.key = 'mode.99-template-consumer' and lingkungan.env = 'staging'
    then '"live"'::jsonb else awal.value::jsonb end,
  'migrasi 0004'
from (values
  -- D-44: konsumen punya mode. Templat hanya untuk uji, jadi live di staging saja.
  ('mode.99-template-consumer', '"off"'),
  -- D-47.
  ('retention.failed_events_resolved_payload_days', '90'),
  ('summary.dead_lama_days', '30'),
  -- F0-6: jendela dedup alert.
  ('alert.dedupe_minutes', '15')
) as awal (key, value)
cross join (values ('staging'), ('production')) as lingkungan (env)
on conflict (key, env) do nothing;

-- Nilai angka dari config. Galat bila baris tidak ada, supaya salah konfigurasi tidak
-- diam-diam menjadi nol.
create function angka_config(p_key text, p_env text) returns int
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  nilai int;
begin
  select (value #>> '{}')::int into nilai from config where key = p_key and env = p_env;
  if nilai is null then
    raise exception 'config % untuk env % tidak ada', p_key, p_env;
  end if;
  return nilai;
end
$$;

-- Klien aktif untuk satu key id, beserta apakah IP pengirim diizinkan. Tanpa baris =
-- kunci tidak dikenal, nonaktif, atau dicabut. allowed_ips boleh berisi alamat atau CIDR.
-- IP yang tidak terbaca dianggap tidak diizinkan bila klien punya daftar IP.
create function cek_klien(p_key_id text, p_ip text)
returns table (source text, secret_version int, scopes text[], ip_diizinkan boolean)
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  ip inet;
begin
  if p_ip is not null and pg_input_is_valid(p_ip, 'inet') then
    ip := p_ip::inet;
  end if;
  return query
    select c.source, c.secret_version, c.scopes,
      c.allowed_ips is null or coalesce(ip <<= any (c.allowed_ips), false)
    from api_clients c
    where c.key_id = p_key_id and c.active and c.revoked_at is null;
end
$$;

-- Satu kegagalan konsumen. Satu baris failed_events per (event, konsumen) selama belum
-- resolved. Jadwal retry dan batas percobaan dari config (F0-5): percobaan ke-n yang gagal
-- dijadwalkan ulang sesudah elemen ke-n jadwal; setelah retry.max_attempts, status dead.
create function catat_gagal(
  p_env text, p_event_id text, p_consumer text, p_payload jsonb, p_error text
) returns table (failed_id bigint, percobaan int, status_akhir text)
language plpgsql
set search_path = public, pg_temp
as $$
declare
  jadwal jsonb;
  maksimum int := angka_config('retry.max_attempts', p_env);
  baris failed_events%rowtype;
  n int;
  jeda int;
  status_baru text;
  berikutnya timestamptz;
  id_baris bigint;
begin
  select value into jadwal from config where key = 'retry.schedule_minutes' and env = p_env;
  if jadwal is null or jsonb_array_length(jadwal) = 0 then
    raise exception 'config retry.schedule_minutes untuk env % tidak ada', p_env;
  end if;

  select * into baris from failed_events f
  where f.event_id = p_event_id and f.consumer = p_consumer and f.status <> 'resolved'
  order by f.id desc limit 1
  for update;

  n := coalesce(baris.attempts, 0) + 1;
  if n >= maksimum then
    status_baru := 'dead';
    berikutnya := null;
  else
    status_baru := 'pending';
    jeda := (jadwal ->> (least(n, jsonb_array_length(jadwal)) - 1))::int;
    -- Dibulatkan ke menit: tanpa ini baris jatuh tempo beberapa detik sesudah putaran 15
    -- menitan yang seharusnya mengambilnya, lalu menunggu satu putaran lagi.
    berikutnya := date_trunc('minute', now()) + make_interval(mins => jeda);
  end if;

  if baris.id is null then
    insert into failed_events (event_id, consumer, payload, error, attempts, next_attempt_at, status)
    values (p_event_id, p_consumer, p_payload, p_error, n, berikutnya, status_baru)
    returning id into id_baris;
  else
    update failed_events f
    set attempts = n, next_attempt_at = berikutnya, status = status_baru, error = p_error,
        payload = coalesce(p_payload, f.payload)
    where f.id = baris.id;
    id_baris := baris.id;
  end if;

  update processed_events p set status = 'failed', processed_at = now()
  where p.event_id = p_event_id and p.consumer = p_consumer;

  -- Percobaan berikutnya urusan 00-retry-failed. Tanpa ini 00-dispatcher bisa menjalankan
  -- ulang event yang sama sebelum jadwalnya (mis. restart sebelum "Tandai dispatched").
  update event_inbox e set status = 'dispatched', dispatched_at = now()
  where e.event_id = p_event_id and e.status = 'received';

  return query select id_baris, n, status_baru;
end
$$;

-- Konsumen selesai ('done') atau sengaja melewati ('skipped'). Baris gagal yang masih
-- terbuka untuk event itu ikut ditutup.
create function catat_selesai(p_event_id text, p_consumer text, p_status text) returns void
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if p_status not in ('done', 'skipped') then
    raise exception 'status tidak dikenal: %', p_status;
  end if;
  -- Konsumen yang dimatikan di tengah putaran retry tidak menutup kegagalan yang masih
  -- terbuka: barisnya menunggu sampai konsumen aktif lagi.
  if p_status = 'skipped' and exists (select 1 from failed_events f
      where f.event_id = p_event_id and f.consumer = p_consumer and f.status <> 'resolved') then
    update processed_events p set status = 'failed', processed_at = now()
    where p.event_id = p_event_id and p.consumer = p_consumer;
    update failed_events f set status = 'pending', next_attempt_at = now()
    where f.event_id = p_event_id and f.consumer = p_consumer and f.status = 'retrying';
    return;
  end if;
  update processed_events p set status = p_status, processed_at = now()
  where p.event_id = p_event_id and p.consumer = p_consumer;
  update failed_events f
  set status = 'resolved', resolved_at = now(), resolved_by = 'otomatis'
  where f.event_id = p_event_id and f.consumer = p_consumer and f.status <> 'resolved';
end
$$;

-- Baris yang jatuh tempo untuk 00-retry-failed. Status retrying memakai sewa 10 menit,
-- sama dengan klaim D-12: kalau eksekusi retry mati di tengah, baris diambil lagi.
-- Badan event tidak ikut dikembalikan: konsumen memuatnya sendiri, satu per eksekusi.
-- Konsumen yang modenya off atau shadow dilewati: barisnya menunggu sampai live, bukan
-- dianggap selesai.
create function ambil_ulang(p_env text)
returns table (failed_id bigint, event_id text, consumer text, source text, event_type text, percobaan int)
language sql
set search_path = public, pg_temp
as $$
  update failed_events f
  set status = 'retrying', next_attempt_at = now() + interval '10 minutes'
  from (
    select g.id from failed_events g
    where g.status in ('pending', 'retrying') and g.next_attempt_at <= now()
      and g.payload is not null and g.event_id is not null
      and not exists (select 1 from config c
                      where c.key = 'mode.' || g.consumer and c.env = p_env
                        and c.value in ('"off"'::jsonb, '"shadow"'::jsonb))
    order by g.next_attempt_at, g.id
    limit 20
    for update skip locked
  ) as jatuh_tempo
  where f.id = jatuh_tempo.id
  returning f.id, f.event_id, f.consumer, coalesce(f.payload ->> 'source', ''),
    coalesce(f.payload ->> 'event_type', ''), f.attempts
$$;

-- Galat workflow di luar pekerjaan konsumen (dilaporkan 00-error-handler). Tidak diulang
-- otomatis, jadi langsung berstatus dead. Galat yang sama dan belum ditangani hanya
-- menambah hitungan, supaya workflow yang gagal tiap 2 menit tidak menumpuk baris.
create function catat_galat_workflow(p_workflow text, p_error text) returns bigint
language plpgsql
set search_path = public, pg_temp
as $$
declare
  hasil bigint;
begin
  perform pg_advisory_xact_lock(hashtextextended('galat:' || p_workflow, 0));
  update failed_events f set attempts = f.attempts + 1
  where f.event_id is null and f.consumer = p_workflow and f.error is not distinct from p_error
    and f.status = 'dead'
  returning f.id into hasil;
  if hasil is null then
    insert into failed_events (consumer, error, attempts, status, note)
    values (p_workflow, p_error, 1, 'dead', 'galat workflow; tidak diulang otomatis')
    returning id into hasil;
  end if;
  return hasil;
end
$$;

-- Dedup alert. kirim = true hanya untuk kejadian pertama dalam jendelanya; sisanya
-- menambah suppressed_count. Kunci advisory mencegah dua eksekusi sama-sama mengirim.
create function catat_alert(
  p_env text, p_level text, p_workflow text, p_fingerprint text, p_message text
) returns table (kirim boolean, alert_id bigint)
language plpgsql
set search_path = public, pg_temp
as $$
declare
  jendela int := angka_config('alert.dedupe_minutes', p_env);
  id_lama bigint;
  id_baru bigint;
begin
  perform pg_advisory_xact_lock(hashtext('n8n-te:alert:' || p_fingerprint));
  select a.id into id_lama from alert_log a
  where a.fingerprint = p_fingerprint and a.sent_at > now() - make_interval(mins => jendela)
    and a.delivery_failed_at is null
  order by a.sent_at desc limit 1;

  if id_lama is not null then
    update alert_log a set suppressed_count = a.suppressed_count + 1 where a.id = id_lama;
    return query select false, id_lama;
    return;
  end if;

  insert into alert_log (level, workflow, fingerprint, message)
  values (p_level, p_workflow, p_fingerprint, p_message)
  returning id into id_baru;
  return query select true, id_baru;
end
$$;

-- 00-housekeeping: retensi dari config (F0-5, D-11, D-47) dan penghapusan metadata
-- event_inbox lewat fungsi D-43. Aman diulang.
create function bersihkan_data(p_env text)
returns table (nonce bigint, shadow bigint, processed bigint, inbox_payload bigint,
  inbox_hapus bigint, gagal_payload bigint)
language plpgsql
set search_path = public, pg_temp
as $$
declare
  n_nonce bigint; n_shadow bigint; n_processed bigint; n_inbox bigint; n_hapus bigint; n_gagal bigint;
begin
  delete from api_nonces a
  where a.seen_at < now() - make_interval(mins => angka_config('retention.api_nonces_minutes', p_env));
  get diagnostics n_nonce = row_count;

  delete from shadow_log s
  where s.created_at < now() - make_interval(days => angka_config('retention.shadow_log_days', p_env));
  get diagnostics n_shadow = row_count;

  delete from processed_events p
  where p.status = 'done' and coalesce(p.processed_at, p.received_at)
    < now() - make_interval(months => angka_config('retention.processed_events_done_months', p_env));
  get diagnostics n_processed = row_count;

  -- Hapus dulu yang lebih dari 12 bulan, baru kosongkan payload yang tersisa.
  n_hapus := hapus_event_inbox_lama();

  update event_inbox e set payload = null, payload_redacted_at = now()
  where e.payload is not null
    and e.received_at < now() - make_interval(days => angka_config('retention.event_inbox_payload_days', p_env));
  get diagnostics n_inbox = row_count;

  update failed_events f set payload = null, payload_redacted_at = now()
  where f.status = 'resolved' and f.payload is not null
    and f.created_at < now() - make_interval(days => angka_config('retention.failed_events_resolved_payload_days', p_env));
  get diagnostics n_gagal = row_count;

  return query select n_nonce, n_shadow, n_processed, n_inbox, n_hapus, n_gagal;
end
$$;

-- 00-daily-summary: jumlah 24 jam terakhir per sumber (kolom gagal juga menghitung baris
-- yang masih menunggu retry, berapa pun umurnya), plus semua baris dead yang belum
-- diselesaikan. Baris dead lama (D-47) dihitung terpisah. Sumber "sistem" = baris tanpa
-- event (galat workflow).
create function ringkasan_harian(p_env text)
returns table (sumber text, diterima bigint, gagal bigint, dead bigint, dead_lama bigint)
language sql
stable
set search_path = public, pg_temp
as $$
  with masuk as (
    select e.source as sumber, count(*) as jumlah from event_inbox e
    where e.received_at > now() - interval '24 hours' group by 1
  ), gagal as (
    select coalesce(e.source, 'sistem') as sumber,
      count(*) filter (where f.created_at > now() - interval '24 hours'
        or f.status in ('pending', 'retrying')) as baru,
      count(*) filter (where f.status = 'dead') as mati,
      count(*) filter (where f.status = 'dead'
        and f.created_at < now() - make_interval(days => angka_config('summary.dead_lama_days', p_env))) as mati_lama
    from failed_events f left join event_inbox e on e.event_id = f.event_id
    group by 1
  )
  select coalesce(masuk.sumber, gagal.sumber),
    coalesce(masuk.jumlah, 0), coalesce(gagal.baru, 0),
    coalesce(gagal.mati, 0), coalesce(gagal.mati_lama, 0)
  from masuk full join gagal on gagal.sumber = masuk.sumber
  where coalesce(masuk.jumlah, 0) + coalesce(gagal.baru, 0) + coalesce(gagal.mati, 0) > 0
  order by 1
$$;

do $$
declare
  fungsi text;
begin
  foreach fungsi in array array[
    'angka_config(text, text)',
    'cek_klien(text, text)',
    'catat_gagal(text, text, text, jsonb, text)',
    'catat_selesai(text, text, text)',
    'ambil_ulang(text)',
    'catat_galat_workflow(text, text)',
    'catat_alert(text, text, text, text, text)',
    'bersihkan_data(text)',
    'ringkasan_harian(text)'
  ] loop
    execute format('revoke execute on function %s from public', fungsi);
    execute format('grant execute on function %s to integ_app', fungsi);
  end loop;
end
$$;
