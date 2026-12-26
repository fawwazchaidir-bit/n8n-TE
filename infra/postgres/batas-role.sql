-- Batas sesi role integ_app (D-31). Dijalankan sebagai superuser "postgres" oleh
-- deploy.sh di setiap "naik", karena skrip init tidak berjalan lagi di database yang sudah
-- ada. Aman diulang.
--
-- Setelan khusus database dibuang dulu: setelan itu mengalahkan setelan role, dan integ_app
-- bisa menambahkannya sendiri.
ALTER ROLE integ_app IN DATABASE integration RESET ALL;
ALTER ROLE integ_app SET temp_file_limit = '1GB';
ALTER ROLE integ_app SET statement_timeout = '60s';
ALTER ROLE integ_app SET idle_in_transaction_session_timeout = '60s';
