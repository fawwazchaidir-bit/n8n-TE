-- Paket B0-2: status dead untuk klaim basi (D-51b), jumlah kejadian per alert (D-51a), dan
-- pesan galat utuh di failed_events yang disaring 90 hari sesudah dibuat (D-80).
-- Aman diulang. Semua fungsi SECURITY INVOKER.

alter table processed_events drop constraint if exists processed_events_status_check;
alter table processed_events add constraint processed_events_status_check
  check (status in ('processing','done','failed','skipped','dead'));

-- Klaim idempotensi (D-12), dipindah ke sini dari node "Klaim" konsumen. Aturan lama tetap;
-- tambahannya: klaim basi (lebih dari 10 menit) yang sudah mencapai retry.max_attempts tidak
-- diklaim lagi, tetapi ditandai dead. Hasil:
--   diklaim   konsumen mengerjakan event
--   mati_baru baru saja ditandai dead: pemanggil mengirim satu alert [DEAD]
--   mati      sudah dead sebelumnya
--   sudah     sudah done atau skipped
--   sedang    dipegang eksekusi lain, atau sedang menunggu retry
create or replace function klaim_event(p_env text, p_event_id text, p_consumer text)
returns table (hasil text, percobaan int)
language plpgsql
set search_path = public, pg_temp
as $$
declare
  maksimum int := angka_config('retry.max_attempts', p_env);
  baris processed_events%rowtype;
  pesan text;
  n int;
begin
  insert into processed_events (event_id, consumer, status, claimed_at, attempts)
  values (p_event_id, p_consumer, 'processing', now(), 1)
  on conflict (event_id, consumer) do nothing;
  if found then
    return query select 'diklaim'::text, 1;
    return;
  end if;

  -- Baris dikunci: dua eksekusi yang menemukan klaim basi yang sama antre di sini, jadi
  -- hanya satu yang menandai dead dan mengirim alert.
  select * into baris from processed_events p
  where p.event_id = p_event_id and p.consumer = p_consumer
  for update;
  if not found then
    return query select 'sedang'::text, 0;
    return;
  end if;

  if baris.status = 'processing' and baris.claimed_at < now() - interval '10 minutes'
      and baris.attempts >= maksimum then
    pesan := format('klaim basi sesudah %s percobaan: eksekusi konsumen berhenti tanpa hasil',
      baris.attempts);
    update processed_events p set status = 'dead', processed_at = now()
    where p.event_id = p_event_id and p.consumer = p_consumer;
    update failed_events f
    set status = 'dead', next_attempt_at = null, attempts = greatest(f.attempts, baris.attempts),
        error = concat_ws(E'\n', f.error, pesan)
    where f.event_id = p_event_id and f.consumer = p_consumer and f.status <> 'resolved';
    if not found then
      insert into failed_events (event_id, consumer, payload, error, attempts, status)
      values (p_event_id, p_consumer,
        (select e.payload from event_inbox e where e.event_id = p_event_id),
        pesan, baris.attempts, 'dead');
    end if;
    -- Tanpa ini 00-dispatcher memanggil konsumen lagi tiap 2 menit.
    update event_inbox e set status = 'dispatched', dispatched_at = now()
    where e.event_id = p_event_id and e.status = 'received';
    return query select 'mati_baru'::text, baris.attempts;
    return;
  end if;

  if (baris.status = 'failed' and not exists (select 1 from failed_events f
        where f.event_id = p_event_id and f.consumer = p_consumer
          and f.status in ('pending', 'dead')))
     or (baris.status = 'processing' and baris.claimed_at < now() - interval '10 minutes') then
    update processed_events p
    set status = 'processing', claimed_at = now(), attempts = p.attempts + 1
    where p.event_id = p_event_id and p.consumer = p_consumer
    returning p.attempts into n;
    return query select 'diklaim'::text, n;
    return;
  end if;

  return query select case
    when baris.status in ('done', 'skipped') then 'sudah'
    when baris.status = 'dead' then 'mati'
    else 'sedang' end, baris.attempts;
end
$$;

-- Sama dengan migrasi 0004, ditambah: yang sudah dead tetap dead. Tanpa ini eksekusi lambat
-- yang melapor gagal sesudahnya bisa mengubah statusnya (atau menghidupkannya lagi bila
-- retry.max_attempts dinaikkan).
create or replace function catat_gagal(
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

  -- Urutan kunci di semua fungsi: processed_events dulu, baru failed_events. Tanpa ini laporan
  -- gagal yang berbarengan dengan klaim dead tidak melihat baris barunya (menambah baris
  -- 'pending' kedua) atau deadlock.
  perform 1 from processed_events p
  where p.event_id = p_event_id and p.consumer = p_consumer
  for update;

  select * into baris from failed_events f
  where f.event_id = p_event_id and f.consumer = p_consumer and f.status <> 'resolved'
  order by f.id desc limit 1
  for update;

  n := coalesce(baris.attempts, 0) + 1;
  if n >= maksimum or baris.status = 'dead' then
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

  update processed_events p
  set status = case when p.status = 'dead' then 'dead' else 'failed' end, processed_at = now()
  where p.event_id = p_event_id and p.consumer = p_consumer;

  -- Percobaan berikutnya urusan 00-retry-failed. Tanpa ini 00-dispatcher bisa menjalankan
  -- ulang event yang sama sebelum jadwalnya (mis. restart sebelum "Tandai dispatched").
  update event_inbox e set status = 'dispatched', dispatched_at = now()
  where e.event_id = p_event_id and e.status = 'received';

  return query select id_baris, n, status_baru;
end
$$;

-- Sama dengan migrasi 0004, ditambah: 'skipped' tidak menghidupkan yang sudah dead. 'done'
-- tetap menutupnya, karena pekerjaannya memang selesai.
create or replace function catat_selesai(p_event_id text, p_consumer text, p_status text)
returns void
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
    update processed_events p
    set status = case when p.status = 'dead' then 'dead' else 'failed' end, processed_at = now()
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

-- Satu-satunya jalan mengembalikan event dead ke antrean: tindakan manual pemilik, tercatat
-- di failed_events.note (runbook 05). Hanya integ_owner: workflow tidak bisa memanggilnya.
-- Hitungan percobaan tidak diulang dari nol, jadi satu kegagalan lagi langsung dead lagi.
create or replace function proses_ulang_dead(p_failed_id bigint, p_catatan text)
returns table (failed_id bigint, event_id text, consumer text)
language plpgsql
set search_path = public, pg_temp
as $$
#variable_conflict use_column
declare
  baris failed_events%rowtype;
begin
  if coalesce(btrim(p_catatan), '') = '' then
    raise exception 'catatan wajib diisi: siapa yang memproses ulang dan kenapa';
  end if;
  perform 1 from processed_events p
  join failed_events f on f.event_id = p.event_id and f.consumer = p.consumer
  where f.id = p_failed_id
  for update of p;
  select * into baris from failed_events f where f.id = p_failed_id for update;
  if baris.id is null or baris.status <> 'dead' then
    raise exception 'failed_events % tidak ada atau tidak berstatus dead', p_failed_id;
  end if;
  if baris.event_id is null then
    raise exception 'failed_events % adalah galat workflow, bukan event: tidak bisa diproses ulang', p_failed_id;
  end if;
  -- Tanpa isi, ambil_ulang melewati barisnya dan ia menunggu selamanya.
  if baris.payload is null then
    update failed_events f
    set payload = (select e.payload from event_inbox e where e.event_id = baris.event_id)
    where f.id = p_failed_id
    returning f.payload into baris.payload;
    if baris.payload is null then
      raise exception 'isi event % sudah tidak tersimpan: tidak bisa diproses ulang', baris.event_id;
    end if;
  end if;

  update failed_events f
  set status = 'pending', next_attempt_at = now(),
      note = concat_ws(' | ', f.note, 'proses ulang '
        || to_char(now() at time zone 'Asia/Jakarta', 'YYYY-MM-DD HH24:MI') || ' WIB: '
        || btrim(p_catatan))
  where f.id = p_failed_id;
  update processed_events p set status = 'failed'
  where p.event_id = baris.event_id and p.consumer = baris.consumer and p.status = 'dead';

  return query select baris.id, baris.event_id, baris.consumer;
end
$$;

-- Bentuk tersaring sebuah pesan galat: penyaring lama di 00-error-handler (email, deretan
-- angka, nilai =(...), nama berkutip dikecualikan, kutipan panjang, 300 karakter pertama).
-- Dipakai mengelompokkan galat workflow dan oleh retensi D-80. Tambahan atas penyaring lama,
-- karena D-80 melarang email, deretan angka, dan kutipan panjang tersisa:
--   - satu saringan bisa membuka kecocokan baru, jadi diulang sampai tidak ada yang berubah;
--   - email tidak menelan kutip ganda di sekitarnya, jadi pasangan kutip tidak bergeser;
--   - =( tanpa penutup ikut disamarkan, begitu juga kutipan panjang tanpa penutup bila jumlah
--     kutipnya ganjil atau kutip terakhirnya tampak sebagai pembuka;
--   - spasi tak-putus dihitung spasi di dalam deretan angka;
--   - pesan lebih dari 4.000 karakter dipotong dulu (supaya regex tidak lambat), dan kata
--     yang terpotong di ujungnya dibuang.
-- Yang disamarkan hanya kutip ganda. Nama orang dan nilai berkutip pendek tetap terbaca.
create or replace function bentuk_galat(p_teks text) returns text
language plpgsql immutable
set search_path = public, pg_temp
as $$
declare
  hasil text := p_teks;
  baru text;
begin
  if length(p_teks) > 4000 then
    -- Kalau tidak ada yang tersisa, kolomnya tetap diberi penanda (D-80: tidak dikosongkan).
    hasil := coalesce(nullif(regexp_replace(left(p_teks, 4000), '[^[:space:]",;{}]+$', ''), ''),
      '[pesan tidak bisa disaring]');
  end if;
  -- Dua atau tiga putaran cukup untuk pesan biasa.
  for putaran in 1..10 loop
    baru := regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(
      hasil,
      '[\r\n]+', ' ', 'g'),
      -- Email berbagian lokal kutip: kutip pertamanya harus tampak sebagai pembuka.
      '(^|[[:space:]<(:=,{[])"[^"]*"@[^[:space:]@"]+', '\1[email]', 'g'),
      '[^[:space:]@"]+(@[^[:space:]@"]+)+', '[email]', 'g'),
      '\+?[0-9][0-9[:space:]\u00a0\u2007\u202f().-]{7,}[0-9]', '[angka]', 'g'),
      '=\([^)]*(\)|$)', '=(...)', 'g'),
      '"([a-z_][a-z0-9_.]{0,62})"', '“\1”', 'g');
    -- Kutip terakhir tanpa penutup: jumlah kutip ganjil, atau kutip itu didahului awal pesan,
    -- spasi, atau salah satu dari : = ( , { [ @. Diperiksa sebelum kutipan berpasangan, yang
    -- bisa mengganti teks di depan kutip itu.
    if (length(baru) - length(replace(baru, '"', ''))) % 2 = 1 then
      baru := regexp_replace(baru, '"[^"]{25,}$', '"...');
    end if;
    baru := regexp_replace(baru, '(^|[[:space:]:=(,{[@])"[^"]{25,}$', '\1"...');
    baru := left(regexp_replace(baru, '"[^"]{25,}(?=")', '"...', 'g'), 300);
    if baru is not distinct from hasil then
      return hasil;
    end if;
    hasil := baru;
  end loop;
  -- Tidak pernah stabil (hanya mungkin pada masukan buatan): jangan simpan hasil setengah jadi.
  return '[pesan tidak bisa disaring]';
end
$$;

-- Galat workflow kini disimpan utuh (tidak disaring dulu). Galat yang bentuk tersaringnya sama
-- (bentuk_galat) dihitung di satu baris; pesan yang disimpan adalah yang terbaru.
create or replace function catat_galat_workflow(p_workflow text, p_error text) returns bigint
language plpgsql
set search_path = public, pg_temp
as $$
declare
  hasil bigint;
begin
  perform pg_advisory_xact_lock(hashtextextended('galat:' || p_workflow, 0));
  -- Status diperiksa lagi di UPDATE: baris yang baru saja ditandai selesai tidak ikut dihitung.
  update failed_events f set attempts = f.attempts + 1, error = p_error
  where f.status = 'dead' and f.id = (select g.id from failed_events g
    where g.event_id is null and g.consumer = p_workflow and g.status = 'dead'
      and bentuk_galat(g.error) is not distinct from bentuk_galat(p_error)
    order by g.id limit 1)
  returning f.id into hasil;
  if hasil is null then
    insert into failed_events (consumer, error, attempts, status, note)
    values (p_workflow, p_error, 1, 'dead', 'galat workflow; tidak diulang otomatis')
    returning id into hasil;
  end if;
  return hasil;
end
$$;

-- "Jumlah kejadian" di alert: yang ini ditambah yang diredam sejak alert sama sebelumnya
-- dikirim. Tipe hasil berubah, jadi fungsinya dibuat ulang; pemanggil lama tetap jalan.
drop function if exists catat_alert(text, text, text, text, text);
create function catat_alert(
  p_env text, p_level text, p_workflow text, p_fingerprint text, p_message text
) returns table (kirim boolean, alert_id bigint, jumlah int)
language plpgsql
set search_path = public, pg_temp
as $$
declare
  jendela int := angka_config('alert.dedupe_minutes', p_env);
  id_lama bigint;
  id_baru bigint;
  diredam int;
begin
  perform pg_advisory_xact_lock(hashtext('n8n-te:alert:' || p_fingerprint));
  select a.id into id_lama from alert_log a
  where a.fingerprint = p_fingerprint and a.sent_at > now() - make_interval(mins => jendela)
    and a.delivery_failed_at is null
  order by a.sent_at desc limit 1;

  if id_lama is not null then
    update alert_log a set suppressed_count = a.suppressed_count + 1 where a.id = id_lama
    returning a.suppressed_count into diredam;
    return query select false, id_lama, diredam + 1;
    return;
  end if;

  select a.suppressed_count into diredam from alert_log a
  where a.fingerprint = p_fingerprint and a.delivery_failed_at is null
  order by a.sent_at desc, a.id desc limit 1;
  insert into alert_log (level, workflow, fingerprint, message)
  values (p_level, p_workflow, p_fingerprint, p_message)
  returning id into id_baru;
  return query select true, id_baru, coalesce(diredam, 0) + 1;
end
$$;

-- D-80: umur pesan galat mentah di failed_events.
insert into config (key, env, value, updated_by)
select 'retention.failed_events_error_days', lingkungan.env, '90'::jsonb, 'migrasi 0007'
from (values ('staging'), ('production')) as lingkungan (env)
on conflict (key, env) do nothing;

-- Sama dengan migrasi 0004, ditambah D-80: kolom error di SEMUA baris failed_events diganti
-- bentuk tersaringnya 90 hari sesudah dibuat, apa pun statusnya. Barisnya tetap ada dan
-- aturan payload (D-47) tidak berubah.
create or replace function bersihkan_data(p_env text)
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

  -- Baris yang sudah tersaring tidak ditulis ulang.
  update failed_events f set error = bentuk_galat(f.error)
  where f.created_at <= now() - make_interval(days => angka_config('retention.failed_events_error_days', p_env))
    and f.error is distinct from bentuk_galat(f.error);

  return query select n_nonce, n_shadow, n_processed, n_inbox, n_hapus, n_gagal;
end
$$;

revoke execute on function klaim_event(text, text, text), catat_alert(text, text, text, text, text),
  proses_ulang_dead(bigint, text), bentuk_galat(text) from public;
grant execute on function klaim_event(text, text, text), catat_alert(text, text, text, text, text),
  bentuk_galat(text) to integ_app;
