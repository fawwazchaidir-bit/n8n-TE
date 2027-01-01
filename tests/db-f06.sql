-- Uji fungsi database paket F0-6, dijalankan sebagai integ_app (job CI "Migrasi Postgres").
-- Seluruhnya di dalam satu transaksi yang dibatalkan di akhir, jadi tidak menyisakan data.
-- Semua data fiktif.
\set ON_ERROR_STOP 1
begin;

insert into api_clients (key_id, source, scopes)
values ('intk_ffffffffffffffffffff', 'test', '{events:write}');
insert into processed_events (event_id, consumer, status, claimed_at, attempts)
values ('UJI-RETRY', 'uji', 'processing', now(), 1);

do $$
declare
  r record;
  menit int;
  harapan int[] := array[15, 60, 240, 720];
  i int;
begin
  -- Jadwal retry 15, 60, 240, 720 menit, lalu dead pada kegagalan kelima. Satu baris saja.
  for i in 1..4 loop
    select * into r from catat_gagal('staging', 'UJI-RETRY', 'uji',
      case when i = 1 then '{"a":1}'::jsonb end, 'galat uji');
    assert r.percobaan = i and r.status_akhir = 'pending', format('percobaan %s: %s', i, r);
    select round(extract(epoch from next_attempt_at - date_trunc('minute', now())) / 60) into menit
      from failed_events where event_id = 'UJI-RETRY';
    assert menit = harapan[i], format('jeda percobaan %s: %s menit', i, menit);
  end loop;
  select * into r from catat_gagal('staging', 'UJI-RETRY', 'uji', null, 'galat uji');
  assert r.percobaan = 5 and r.status_akhir = 'dead', format('percobaan 5: %s', r);
  assert (select count(*) = 1 and bool_and(payload = '{"a":1}'::jsonb and next_attempt_at is null)
    from failed_events where event_id = 'UJI-RETRY'), 'baris failed_events';
  assert (select status = 'failed' from processed_events where event_id = 'UJI-RETRY'), 'processed_events';

  -- Event yang gagal diserahkan ke retry: tidak lagi diambil dispatcher.
  insert into event_inbox (event_id, key_id, source, event_type, event_version, occurred_at, payload)
  values ('UJI-SERAH', 'intk_ffffffffffffffffffff', 'test', 'test.ping', 1, now(), '{}');
  perform catat_gagal('staging', 'UJI-SERAH', 'uji', '{}', 'galat uji');
  assert (select status = 'dispatched' and dispatched_at is not null from event_inbox
    where event_id = 'UJI-SERAH'), 'catat_gagal menandai inbox';

  -- ambil_ulang: hanya yang jatuh tempo dan punya payload, sekali, dengan sewa 10 menit.
  insert into failed_events (event_id, consumer, payload, status, next_attempt_at) values
    ('UJI-TEMPO', 'uji', '{}', 'pending', now() - interval '1 minute'),
    ('UJI-KOSONG', 'uji', null, 'pending', now() - interval '1 minute'),
    ('UJI-NANTI', 'uji', '{}', 'pending', now() + interval '1 hour');
  update failed_events set payload = '{"source":"test","event_type":"test.ping","data":{}}' where event_id = 'UJI-TEMPO';
  assert (select array_agg(event_id || ' ' || source || ' ' || event_type) = array['UJI-TEMPO test test.ping']
    from ambil_ulang('staging')), 'ambil_ulang pertama';
  assert not exists (select 1 from ambil_ulang('staging')), 'ambil_ulang kedua';
  assert (select round(extract(epoch from next_attempt_at - now()) / 60) = 10 and status = 'retrying'
    from failed_events where event_id = 'UJI-TEMPO'), 'sewa retry';

  perform catat_selesai('UJI-RETRY', 'uji', 'done');
  assert (select status = 'resolved' and resolved_at is not null from failed_events
    where event_id = 'UJI-RETRY'), 'catat_selesai';

  -- Alert yang sama hanya dikirim sekali per 15 menit, sisanya dihitung.
  assert (select kirim from catat_alert('staging', 'galat', 'uji', 'sidik-uji', 'pesan'));
  assert not (select kirim from catat_alert('staging', 'galat', 'uji', 'sidik-uji', 'pesan'));
  assert not (select kirim from catat_alert('staging', 'galat', 'uji', 'sidik-uji', 'pesan'));
  assert (select suppressed_count = 2 from alert_log where fingerprint = 'sidik-uji');
  update alert_log set sent_at = now() - interval '16 minutes' where fingerprint = 'sidik-uji';
  assert (select kirim from catat_alert('staging', 'galat', 'uji', 'sidik-uji', 'pesan'));
  -- Alert yang gagal terkirim tidak meredam kejadian berikutnya.
  update alert_log set delivery_failed_at = now() where fingerprint = 'sidik-uji';
  assert (select kirim from catat_alert('staging', 'galat', 'uji', 'sidik-uji', 'pesan')), 'gagal kirim';
  assert not (select kirim from catat_alert('staging', 'galat', 'uji', 'sidik-uji', 'pesan'));

  -- Retensi (F0-5, D-11, D-43, D-47).
  insert into event_inbox (event_id, key_id, source, event_type, event_version, occurred_at, payload, received_at)
  select id, 'intk_ffffffffffffffffffff', 'test', 'test.ping', 1, now(), '{}', now() - umur
  from (values ('UJI-13BULAN', interval '13 months'), ('UJI-100HARI', interval '100 days'),
    ('UJI-BARU', interval '0')) as v (id, umur);
  insert into api_nonces values ('intk_ffffffffffffffffffff', 'nonce-uji-lama-00001', now() - interval '11 minutes'),
    ('intk_ffffffffffffffffffff', 'nonce-uji-baru-00001', now());
  insert into failed_events (event_id, consumer, payload, status, created_at) values
    ('UJI-RESOLVED-TUA', 'uji', '{}', 'resolved', now() - interval '91 days'),
    ('UJI-DEAD-TUA', 'uji', '{}', 'dead', now() - interval '91 days');
  select * into r from bersihkan_data('staging');
  assert r.nonce = 1 and r.inbox_hapus = 1 and r.inbox_payload = 1 and r.gagal_payload = 1, format('retensi: %s', r);
  assert not exists (select 1 from event_inbox where event_id = 'UJI-13BULAN');
  assert (select payload is null and payload_redacted_at is not null from event_inbox where event_id = 'UJI-100HARI');
  assert (select payload is not null from event_inbox where event_id = 'UJI-BARU');
  assert (select payload is null and payload_redacted_at is not null from failed_events where event_id = 'UJI-RESOLVED-TUA');
  assert (select payload is not null from failed_events where event_id = 'UJI-DEAD-TUA');
  assert (select sum(dead_lama) >= 1 and sum(diterima) >= 1 from ringkasan_harian('staging')), 'ringkasan';
  -- Baris yang masih menunggu retry tetap dihitung walau lebih tua dari 24 jam.
  select sum(gagal) into menit from ringkasan_harian('staging');
  insert into failed_events (event_id, consumer, payload, status, next_attempt_at, created_at)
  values ('UJI-MENUNGGU', 'uji', '{}', 'pending', now() + interval '1 hour', now() - interval '26 hours');
  assert (select sum(gagal) = menit + 1 from ringkasan_harian('staging')), 'ringkasan menunggu';
end
$$;

-- B0-1: hitungan penolakan. catat_tolak menambah baris jam ini; ringkasan memuat 24 jam penuh
-- sebelum jam ini.
do $$
declare
  awal bigint;
begin
  select coalesce(sum(jumlah), 0) into awal from rejection_counts
  where source = 'uji' and jam = date_trunc('hour', now());
  perform catat_tolak('uji', 'NUMBER_TOO_LARGE');
  perform catat_tolak('uji', 'NUMBER_TOO_LARGE');
  assert (select sum(jumlah) = awal + 2 from rejection_counts
    where source = 'uji' and jam = date_trunc('hour', now())), 'hitungan jam ini';

  insert into rejection_counts (jam, code, source, jumlah) values
    (date_trunc('hour', now()) - interval '1 hour', 'UJI', 'uji', 2),
    (date_trunc('hour', now()) - interval '24 hours', 'UJI', 'uji', 3),
    (date_trunc('hour', now()) - interval '25 hours', 'UJI', 'uji', 100);
  assert (select jumlah = 5 from ringkasan_tolak() where code = 'UJI' and source = 'uji'), 'jendela 24 jam';
  assert not exists (select 1 from ringkasan_tolak() where source = 'uji' and code = 'NUMBER_TOO_LARGE'
    and jumlah >= awal + 2), 'jam berjalan tidak ikut';
end
$$;

-- B0-1: rejection_counts hanya memuat angka per jam. Kolom lain (isi badan, IP, dan sebagainya)
-- atau kolom yang hilang harus menggagalkan uji ini.
do $$
declare
  kolom text;
begin
  select string_agg(attname, ',' order by attname collate "C") into kolom
  from pg_attribute
  where attrelid = 'public.rejection_counts'::regclass and attnum > 0 and not attisdropped;
  assert kolom = 'code,jam,jumlah,source', 'kolom rejection_counts: ' || coalesce(kolom, '(kosong)');
end
$$;

-- Klien: aktif, daftar IP (alamat dan CIDR), IP tidak terbaca.
do $$
begin
  insert into api_clients (key_id, source, scopes, allowed_ips)
  values ('intk_eeeeeeeeeeeeeeeeeeee', 'web', '{events:write}', '{192.0.2.10,198.51.100.0/24}');
  assert (select ip_diizinkan from cek_klien('intk_eeeeeeeeeeeeeeeeeeee', '192.0.2.10'));
  assert (select ip_diizinkan from cek_klien('intk_eeeeeeeeeeeeeeeeeeee', '198.51.100.77'));
  assert not (select ip_diizinkan from cek_klien('intk_eeeeeeeeeeeeeeeeeeee', '203.0.113.1'));
  assert not (select ip_diizinkan from cek_klien('intk_eeeeeeeeeeeeeeeeeeee', 'bukan-ip'));
  assert not (select ip_diizinkan from cek_klien('intk_eeeeeeeeeeeeeeeeeeee', null));
  assert (select ip_diizinkan from cek_klien('intk_ffffffffffffffffffff', null));
  update api_clients set active = false where key_id = 'intk_eeeeeeeeeeeeeeeeeeee';
  assert not exists (select 1 from cek_klien('intk_eeeeeeeeeeeeeeeeeeee', '192.0.2.10'));
  update api_clients set active = true, revoked_at = now() where key_id = 'intk_eeeeeeeeeeeeeeeeeeee';
  assert not exists (select 1 from cek_klien('intk_eeeeeeeeeeeeeeeeeeee', '192.0.2.10'));
end
$$;

-- ambil_ulang mengambil paling banyak 20 baris per putaran.
do $$
begin
  insert into failed_events (event_id, consumer, payload, status, next_attempt_at)
  select 'UJI-BANYAK-' || n, 'uji-banyak', '{}', 'pending', now() - interval '1 minute'
  from generate_series(1, 30) n;
  assert (select count(*) = 20 from ambil_ulang('staging')), 'batas 20 per putaran';
  assert (select count(*) = 10 from ambil_ulang('staging')), 'sisanya di putaran berikut';
end
$$;

-- ambil_ulang melewati konsumen yang modenya off.
do $$
begin
  update config set value = '"off"' where key = 'mode.99-template-consumer' and env = 'staging';
  insert into failed_events (event_id, consumer, payload, status, next_attempt_at)
  values ('UJI-OFF', '99-template-consumer', '{}', 'pending', now() - interval '1 minute');
  assert not exists (select 1 from ambil_ulang('staging') a where a.event_id = 'UJI-OFF'), 'mode off dilewati';
  update config set value = '"shadow"' where key = 'mode.99-template-consumer' and env = 'staging';
  assert not exists (select 1 from ambil_ulang('staging') a where a.event_id = 'UJI-OFF'), 'mode shadow menunggu';
  update config set value = '"live"' where key = 'mode.99-template-consumer' and env = 'staging';
  assert exists (select 1 from ambil_ulang('staging') a where a.event_id = 'UJI-OFF'), 'mode live diambil';
end
$$;

-- Konsumen dimatikan di tengah retry: baris menunggu, tidak ditutup.
do $$
begin
  insert into processed_events (event_id, consumer, status, claimed_at, attempts)
  values ('UJI-MATI', 'uji', 'processing', now(), 2);
  insert into failed_events (event_id, consumer, payload, status, next_attempt_at)
  values ('UJI-MATI', 'uji', '{}', 'retrying', now() + interval '10 minutes');
  perform catat_selesai('UJI-MATI', 'uji', 'skipped');
  assert (select status = 'pending' and resolved_at is null and next_attempt_at <= now()
    from failed_events where event_id = 'UJI-MATI'), 'retry saat mode off';
  assert (select status = 'failed' from processed_events where event_id = 'UJI-MATI');
  -- Tanpa kegagalan terbuka, 'skipped' dicatat seperti biasa.
  insert into processed_events (event_id, consumer, status) values ('UJI-LEWAT', 'uji', 'processing');
  perform catat_selesai('UJI-LEWAT', 'uji', 'skipped');
  assert (select status = 'skipped' from processed_events where event_id = 'UJI-LEWAT');
end
$$;

-- received_at tidak boleh diubah integ_app (D-43).
do $$
begin
  update event_inbox set received_at = now() - interval '13 months' where event_id = 'UJI-BARU';
  raise exception 'integ_app bisa mengubah received_at';
exception when insufficient_privilege then
  null;
end
$$;

-- Galat workflow yang sama tidak menumpuk baris.
do $$
declare
  pertama bigint;
begin
  pertama := catat_galat_workflow('00-uji', 'galat sama');
  assert catat_galat_workflow('00-uji', 'galat sama') = pertama;
  assert catat_galat_workflow('00-uji', 'galat lain') <> pertama;
  assert (select attempts = 2 and status = 'dead' from failed_events where id = pertama);
end
$$;

-- Penghapusan di luar fungsi D-43 tetap ditolak.
do $$
begin
  delete from event_inbox where event_id = 'UJI-BARU';
  raise exception 'integ_app bisa menghapus event_inbox';
exception when insufficient_privilege then
  null;
end
$$;

-- B0-2: klaim. Aturan D-12 tetap; klaim basi yang jatahnya habis menjadi dead, sekali.
do $$
declare
  r record;
  i int;
  basi constant interval := interval '11 minutes';
begin
  insert into event_inbox (event_id, key_id, source, event_type, event_version, occurred_at, payload)
  values ('UJI-KLAIM', 'intk_ffffffffffffffffffff', 'test', 'test.ping', 1, now(), '{"source":"test","event_type":"test.ping"}');
  select * into r from klaim_event('staging', 'UJI-KLAIM', 'uji');
  assert r.hasil = 'diklaim' and r.percobaan = 1, format('klaim pertama: %s', r);
  assert (select hasil = 'sedang' from klaim_event('staging', 'UJI-KLAIM', 'uji')), 'klaim masih segar';
  -- Eksekusi mati berulang: tiap klaim basi diambil lagi sampai retry.max_attempts (5).
  for i in 2..5 loop
    update processed_events set claimed_at = now() - basi where event_id = 'UJI-KLAIM';
    select * into r from klaim_event('staging', 'UJI-KLAIM', 'uji');
    assert r.hasil = 'diklaim' and r.percobaan = i, format('klaim %s: %s', i, r);
  end loop;
  assert (select status = 'received' from event_inbox where event_id = 'UJI-KLAIM');
  update processed_events set claimed_at = now() - basi where event_id = 'UJI-KLAIM';
  select * into r from klaim_event('staging', 'UJI-KLAIM', 'uji');
  assert r.hasil = 'mati_baru' and r.percobaan = 5, format('jatah habis: %s', r);
  assert (select status = 'dead' and processed_at is not null and attempts = 5
    from processed_events where event_id = 'UJI-KLAIM'), 'processed_events dead';
  assert (select count(*) = 1 and bool_and(status = 'dead' and attempts = 5 and next_attempt_at is null
      and payload is not null and error like 'klaim basi sesudah 5 percobaan%')
    from failed_events where event_id = 'UJI-KLAIM'), 'failed_events dead';
  assert (select status = 'dispatched' and dispatched_at is not null from event_inbox
    where event_id = 'UJI-KLAIM'), 'dispatcher tidak mengambil lagi';
  -- Tidak kembali sendiri: bukan lewat klaim, retry, laporan gagal yang terlambat, atau
  -- jatah yang dinaikkan.
  update processed_events set claimed_at = now() - basi where event_id = 'UJI-KLAIM';
  assert (select hasil = 'mati' from klaim_event('staging', 'UJI-KLAIM', 'uji')), 'klaim kedua';
  update config set value = '50' where key = 'retry.max_attempts' and env = 'staging';
  assert (select hasil = 'mati' from klaim_event('staging', 'UJI-KLAIM', 'uji')), 'jatah dinaikkan';
  assert not exists (select 1 from ambil_ulang('staging') a where a.event_id = 'UJI-KLAIM'), 'retry';
  assert (select status_akhir = 'dead' from catat_gagal('staging', 'UJI-KLAIM', 'uji', null, 'terlambat'));
  perform catat_selesai('UJI-KLAIM', 'uji', 'skipped');
  assert (select status = 'dead' from processed_events where event_id = 'UJI-KLAIM'), 'tetap dead';
  assert (select bool_and(status = 'dead') from failed_events where event_id = 'UJI-KLAIM');
  update config set value = '5' where key = 'retry.max_attempts' and env = 'staging';
  -- Eksekusi lambat yang ternyata selesai menutupnya.
  perform catat_selesai('UJI-KLAIM', 'uji', 'done');
  assert (select status = 'done' from processed_events where event_id = 'UJI-KLAIM');
  assert (select status = 'resolved' from failed_events where event_id = 'UJI-KLAIM');
  assert (select hasil = 'sudah' from klaim_event('staging', 'UJI-KLAIM', 'uji'));
end
$$;

-- B0-2: klaim basi saat retry berjalan menutup baris gagal yang sama, bukan membuat baru.
do $$
begin
  insert into processed_events (event_id, consumer, status, claimed_at, attempts)
  values ('UJI-RETRY-MATI', 'uji', 'processing', now() - interval '11 minutes', 5);
  insert into failed_events (event_id, consumer, payload, error, attempts, status, next_attempt_at)
  values ('UJI-RETRY-MATI', 'uji', '{}', 'galat sebelumnya', 2, 'retrying', now() - interval '1 minute');
  assert (select hasil = 'mati_baru' from klaim_event('staging', 'UJI-RETRY-MATI', 'uji'));
  assert (select count(*) = 1 and bool_and(status = 'dead' and attempts = 5
      and error like E'galat sebelumnya\nklaim basi%')
    from failed_events where event_id = 'UJI-RETRY-MATI');
  -- Gagal biasa (bukan klaim basi) masih seperti D-12: diklaim lewat retry.
  insert into processed_events (event_id, consumer, status, claimed_at, attempts)
  values ('UJI-BIASA', 'uji', 'failed', now(), 1);
  assert (select hasil = 'diklaim' and percobaan = 2 from klaim_event('staging', 'UJI-BIASA', 'uji'));
  update processed_events set status = 'failed' where event_id = 'UJI-BIASA';
  insert into failed_events (event_id, consumer, payload, status, next_attempt_at)
  values ('UJI-BIASA', 'uji', '{}', 'pending', now() + interval '1 hour');
  assert (select hasil = 'sedang' from klaim_event('staging', 'UJI-BIASA', 'uji')), 'menunggu jadwal';
end
$$;

-- B0-2: proses ulang hanya untuk pemilik database.
do $$
begin
  perform proses_ulang_dead(1, 'uji');
  raise exception 'integ_app bisa memproses ulang';
exception when insufficient_privilege then
  null;
end
$$;

-- B0-2: jumlah kejadian per alert.
do $$
declare
  r record;
begin
  select * into r from catat_alert('staging', 'GAGAL', 'uji', 'sidik-hitung', 'pesan');
  assert r.kirim and r.jumlah = 1, format('pertama: %s', r);
  select * into r from catat_alert('staging', 'GAGAL', 'uji', 'sidik-hitung', 'pesan');
  assert not r.kirim and r.jumlah = 2, format('diredam: %s', r);
  perform catat_alert('staging', 'GAGAL', 'uji', 'sidik-hitung', 'pesan');
  update alert_log set sent_at = now() - interval '16 minutes' where fingerprint = 'sidik-hitung';
  select * into r from catat_alert('staging', 'GAGAL', 'uji', 'sidik-hitung', 'pesan');
  assert r.kirim and r.jumlah = 3, format('sesudah jendela: 2 diredam + ini: %s', r);
end
$$;

-- B0-2: pesan galat workflow disimpan utuh; yang hanya beda di bagian yang dulu disamarkan
-- tetap satu baris, sedangkan kode status yang berbeda menjadi baris terpisah.
do $$
declare
  pertama bigint;
begin
  pertama := catat_galat_workflow('00-uji2', 'tanggal 2027-01-01 untuk a@contoh.invalid, HP 0800-0000-0000, "nilai yang cukup panjang sekali"');
  assert catat_galat_workflow('00-uji2', 'tanggal 2027-02-03 untuk b@contoh.invalid, HP 0800-1111-1111, "isi lain yang juga panjang sekali"') = pertama;
  assert (select attempts = 2 and error like '%b@contoh.invalid, HP 0800-1111-1111%' from failed_events where id = pertama);
  assert catat_galat_workflow('00-uji2', 'Request failed with status code 401')
    <> catat_galat_workflow('00-uji2', 'Request failed with status code 503'), '401 dan 503 dipisah';
  assert catat_galat_workflow('00-uji2', 'Key (id)=(5) sudah ada') = catat_galat_workflow('00-uji2', 'Key (id)=(977) sudah ada');
  -- Nama tabel atau constraint berkutip membedakan, sepanjang apa pun namanya.
  assert catat_galat_workflow('00-uji2', 'violates unique constraint "contact_links_global_contact_id_fkey"')
    <> catat_galat_workflow('00-uji2', 'violates unique constraint "processed_events_event_id_consumer_pkey"');
  assert catat_galat_workflow('00-uji2', 'column "id" is of type integer but expression is of type "text"')
    <> catat_galat_workflow('00-uji2', 'column "id" cannot be cast automatically to the target type "text"');
  -- Yang beda sesudah 300 karakter pertama tetap satu baris, seperti dulu.
  assert catat_galat_workflow('00-uji2', repeat('a ', 200) || 'satu') = catat_galat_workflow('00-uji2', repeat('a ', 200) || 'dua');
  -- Baris yang sudah ditandai selesai tidak dihitung lagi.
  pertama := catat_galat_workflow('00-uji2', 'selesai lalu muncul lagi');
  update failed_events set status = 'resolved', resolved_at = now() where id = pertama;
  assert catat_galat_workflow('00-uji2', 'selesai lalu muncul lagi') <> pertama;
end
$$;

-- B0-2: pesan galat baris resolved ikut dikosongkan sesudah 90 hari (D-47).
do $$
begin
  insert into failed_events (event_id, consumer, payload, error, status, created_at) values
    ('UJI-PESAN-TUA', 'uji', null, 'galat lama', 'resolved', now() - interval '91 days'),
    ('UJI-PESAN-DEAD', 'uji', null, 'galat lama', 'dead', now() - interval '91 days');
  perform bersihkan_data('staging');
  assert (select error is null and payload_redacted_at is not null from failed_events where event_id = 'UJI-PESAN-TUA');
  assert (select error = 'galat lama' from failed_events where event_id = 'UJI-PESAN-DEAD');
end
$$;

rollback;
\echo uji fungsi F0-6 lulus
