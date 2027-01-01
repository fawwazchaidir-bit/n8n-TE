-- Paket B0-1: jumlah penolakan amplop per jam, sumber, dan kode, untuk ringkasan harian.
-- Penolakan ini tidak menulis ke event_inbox dan tidak mengirim alert; yang disimpan hanya
-- angka, tanpa isi badan.

create table rejection_counts (
  jam timestamptz not null,
  code text not null,
  source text not null,
  jumlah bigint not null default 1,
  primary key (jam, code, source)
);

revoke all on rejection_counts from integ_app;
grant select, insert, update on rejection_counts to integ_app;

create function catat_tolak(p_source text, p_code text) returns void
language sql
set search_path = public, pg_temp
as $$
  insert into rejection_counts as r (jam, code, source)
  values (date_trunc('hour', now()), p_code, p_source)
  on conflict (jam, code, source) do update set jumlah = r.jumlah + 1
$$;

-- 24 jam penuh sebelum jam yang sedang berjalan: ringkasan 07.00 memuat 07.00 kemarin sampai
-- 07.00 hari ini, tanpa terhitung dua kali.
create function ringkasan_tolak()
returns table (code text, source text, jumlah bigint)
language sql
stable
set search_path = public, pg_temp
as $$
  select r.code, r.source, sum(r.jumlah)::bigint
  from rejection_counts r
  where r.jam >= date_trunc('hour', now()) - interval '24 hours'
    and r.jam < date_trunc('hour', now())
  group by r.code, r.source
  order by r.code, r.source
$$;

revoke execute on function catat_tolak(text, text), ringkasan_tolak() from public;
grant execute on function catat_tolak(text, text), ringkasan_tolak() to integ_app;
