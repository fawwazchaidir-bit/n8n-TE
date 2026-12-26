-- Skema awal Integration DB (paket F0-5). Dijalankan infra/scripts/migrate.sh sebagai
-- integ_owner. Migrasi yang sudah pernah dijalankan tidak diubah: perubahan skema ditulis
-- sebagai berkas migrasi baru.
--
-- DDL mengikuti instruksi F0-5, ditambah event_inbox (D-11) dan dua kolom klaim di
-- processed_events (D-12).

create table schema_migrations (
  version text primary key,
  applied_at timestamptz not null default now()
);

create table config (
  key text not null,
  env text not null check (env in ('staging','production')),
  value jsonb not null,
  updated_at timestamptz not null default now(),
  updated_by text,
  primary key (key, env)
);

create table api_clients (
  key_id text primary key,              -- 'intk_' + 20 heksa
  source text not null,                 -- web, lms, teone, finance, portal, test
  secret_version int not null default 1,
  scopes text[] not null default '{}',
  allowed_ips inet[],                   -- null = tanpa batas IP
  active boolean not null default true,
  created_at timestamptz not null default now(),
  revoked_at timestamptz
);

create table api_nonces (
  key_id text not null references api_clients,
  nonce text not null,
  seen_at timestamptz not null default now(),
  primary key (key_id, nonce)
);

create table event_inbox (
  event_id text primary key,
  key_id text not null references api_clients,
  source text not null, event_type text not null,
  event_version int not null, occurred_at timestamptz not null,
  payload jsonb,                      -- dikosongkan setelah 90 hari
  status text not null default 'received'
    check (status in ('received','dispatched','skipped')),
  received_at timestamptz not null default now(),
  dispatched_at timestamptz,
  payload_redacted_at timestamptz
);

create table contacts (
  global_contact_id uuid primary key,
  phone text unique, email text, name text,
  created_at timestamptz not null default now()
);

create table contact_links (
  global_contact_id uuid not null references contacts,
  system text not null, external_id text not null,
  primary key (system, external_id)
);

create table processed_events (
  event_id text not null, consumer text not null,
  source text, event_type text,
  status text not null default 'processing'
    check (status in ('processing','done','failed','skipped')),
  received_at timestamptz not null default now(),
  processed_at timestamptz,
  claimed_at timestamptz,
  attempts int not null default 0,
  primary key (event_id, consumer)
);

create table failed_events (
  id bigserial primary key,
  event_id text, consumer text, payload jsonb, error text,
  attempts int not null default 0,
  next_attempt_at timestamptz,
  status text not null default 'pending'
    check (status in ('pending','retrying','dead','resolved')),
  created_at timestamptz not null default now(),
  resolved_at timestamptz, resolved_by text, note text
);

create table reminder_log (
  order_ref text not null, reminder_type text not null, send_date date not null,
  channel text, status text,
  primary key (order_ref, reminder_type, send_date)
);

create table shadow_log (
  id bigserial primary key, workflow text, event_id text,
  would_call text, payload jsonb,
  created_at timestamptz not null default now()
);

create table alert_log (
  id bigserial primary key, level text, workflow text,
  fingerprint text, message text,
  sent_at timestamptz not null default now()
);

-- Hak integ_app (dipakai workflow). Ditulis di sini juga, tidak hanya mengandalkan hak
-- bawaan dari skrip init, supaya hasilnya sama di database mana pun. Daftar yang sama
-- diperiksa lewat infra/postgres/hak-integ-app.sql.
grant select, insert, update on
  config, api_clients, api_nonces, event_inbox, contacts, contact_links,
  processed_events, failed_events, reminder_log, shadow_log, alert_log
  to integ_app;
-- DELETE hanya untuk pembersihan berkala (housekeeping).
grant delete on api_nonces, shadow_log, processed_events to integ_app;
grant usage on sequence failed_events_id_seq, shadow_log_id_seq, alert_log_id_seq to integ_app;

-- Catatan migrasi hanya boleh dibaca: kalau bisa ditulis dari workflow, migrasi berikutnya
-- bisa dibuat terlewat.
revoke all on schema_migrations from integ_app;
grant select on schema_migrations to integ_app;
