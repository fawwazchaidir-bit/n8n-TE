-- Uji proses_ulang_dead (B0-2), dijalankan sebagai integ_owner (job CI "Migrasi Postgres").
-- Di dalam satu transaksi yang dibatalkan di akhir. Semua data fiktif.
\set ON_ERROR_STOP 1
begin;

do $$
declare
  baris bigint;
  r record;
begin
  insert into api_clients (key_id, source, scopes)
  values ('intk_ffffffffffffffffffff', 'test', '{events:write}');
  insert into event_inbox (event_id, key_id, source, event_type, event_version, occurred_at, payload)
  values ('UJI-ULANG', 'intk_ffffffffffffffffffff', 'test', 'test.ping', 1, now(), '{"source":"test"}');
  insert into processed_events (event_id, consumer, status, claimed_at, attempts)
  values ('UJI-ULANG', 'uji', 'processing', now() - interval '11 minutes', 5);
  assert (select hasil = 'mati_baru' from klaim_event('staging', 'UJI-ULANG', 'uji'));
  select id into baris from failed_events where event_id = 'UJI-ULANG';

  begin
    perform proses_ulang_dead(baris, '  ');
    raise exception 'catatan kosong diterima';
  exception when raise_exception then
    assert sqlerrm like 'catatan wajib diisi%', sqlerrm;
  end;

  select * into r from proses_ulang_dead(baris, 'pemilik: sebab sudah diperbaiki');
  assert r.failed_id = baris and r.event_id = 'UJI-ULANG' and r.consumer = 'uji', format('%s', r);
  assert (select status = 'pending' and next_attempt_at <= now()
      and note like '%proses ulang % WIB: pemilik: sebab sudah diperbaiki'
    from failed_events where id = baris), 'tercatat';
  assert (select status = 'failed' and attempts = 5 from processed_events where event_id = 'UJI-ULANG');

  -- Alur retry mengambilnya; satu kegagalan (atau mati) lagi langsung dead lagi.
  assert exists (select 1 from ambil_ulang('staging') a where a.event_id = 'UJI-ULANG');
  assert (select hasil = 'diklaim' and percobaan = 6 from klaim_event('staging', 'UJI-ULANG', 'uji'));
  update processed_events set claimed_at = now() - interval '11 minutes' where event_id = 'UJI-ULANG';
  assert (select hasil = 'mati_baru' from klaim_event('staging', 'UJI-ULANG', 'uji'));
  assert (select count(*) = 1 from failed_events where event_id = 'UJI-ULANG' and status = 'dead');

  -- Bukan baris dead, baris yang tidak ada, dan galat workflow ditolak.
  perform proses_ulang_dead(baris, 'uji');
  begin
    perform proses_ulang_dead(baris, 'uji');
    raise exception 'baris pending diterima';
  exception when raise_exception then
    assert sqlerrm like '%tidak ada atau tidak berstatus dead', sqlerrm;
  end;
  baris := catat_galat_workflow('00-uji', 'galat');
  begin
    perform proses_ulang_dead(baris, 'uji');
    raise exception 'galat workflow diterima';
  exception when raise_exception then
    assert sqlerrm like '%galat workflow, bukan event%', sqlerrm;
  end;

  -- Isi yang sudah tidak tersimpan: ditolak, bukan menunggu selamanya.
  insert into failed_events (event_id, consumer, status) values ('UJI-TANPA-ISI', 'uji', 'dead')
  returning id into baris;
  begin
    perform proses_ulang_dead(baris, 'uji');
    raise exception 'baris tanpa isi diterima';
  exception when raise_exception then
    assert sqlerrm like '%sudah tidak tersimpan%', sqlerrm;
  end;
end
$$;

rollback;
\echo uji proses ulang B0-2 lulus
