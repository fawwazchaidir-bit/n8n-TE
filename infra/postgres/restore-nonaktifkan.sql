-- Mematikan semua yang bisa membuat n8n hasil pemulihan bertindak (F0-8, D-15). Dijalankan
-- restore.sh pada database "n8n" hasil pemulihan SEBELUM n8n pertama kali dinyalakan.
-- JANGAN dijalankan pada database produksi atau staging.
--
-- Mematikan lewat kolom active saja tidak cukup: n8n 3.7.6 memakai activeVersionId, tabel
-- penjadwal, dan antrean eksekusi. Daftar ini harus diuji ulang setiap naik versi n8n.
\set ON_ERROR_STOP on
begin;
update workflow_entity set active = false, "activeVersionId" = null
 where active or "activeVersionId" is not null;
delete from workflow_published_version;
delete from webhook_entity;
delete from scheduled_job where "ownerType" = 'workflow'; -- scheduled_task ikut (cascade)
delete from workflow_publication_outbox;
delete from workflow_publication_trigger_status;
delete from workflow_publication_retry_state;
update execution_entity set status = 'canceled', "waitTill" = null,
  "stoppedAt" = coalesce("stoppedAt", now())
 where status in ('new', 'running', 'waiting');
commit;
