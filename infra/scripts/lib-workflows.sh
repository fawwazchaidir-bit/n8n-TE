#!/usr/bin/env bash
# Bagian bersama import-workflows.sh, export-workflows.sh, dan cek-drift.sh (paket F0-9).
# Tidak dijalankan sendiri.

SKRIP=$(readlink -f "${BASH_SOURCE[1]}")
readonly SKRIP
INFRA=$(dirname "$(dirname "$SKRIP")")
readonly INFRA
REPO=$(dirname "$INFRA")
readonly REPO
readonly ALAT=$INFRA/scripts/workflow-alat.py
# Commit yang terakhir diimpor ke tiap instance.
readonly CATATAN=${INTEGRASI_WORKFLOWS:-/var/lib/integrasi/workflows}

# Nilai dari shell tidak boleh menimpa berkas konfigurasi instance.
unset INSTANCE INTEG_ENV N8N_DOMAIN EDITOR_PORT EDITOR_URL N8N_IMAGE RUNNERS_IMAGE POSTGRES_IMAGE \
  N8N_CPUS N8N_MEMORY N8N_CONCURRENCY RUNNER_CPUS RUNNER_MEMORY POSTGRES_CPUS POSTGRES_MEMORY \
  COMPOSE_PROJECT_NAME COMPOSE_FILE COMPOSE_PROFILES COMPOSE_ENV_FILES

instance=""
lingkungan=""

info() { printf '==> %s\n' "$*"; }
gagal() {
  printf 'GAGAL: %s\n' "$*" >&2
  exit 1
}
wajib_root() {
  ((EUID == 0)) || [[ -n ${INTEGRASI_WORKFLOWS:-} ]] || gagal "Jalankan dengan sudo."
}

# pilih_instance <prod|production|staging>
pilih_instance() {
  case ${1:-} in
    prod | production) instance=prod lingkungan=production ;;
    staging) instance=staging lingkungan=staging ;;
    *) return 1 ;;
  esac
}

# Diisi import-workflows.sh (setsid) selama bagian yang tidak boleh terputus.
AWALAN=()

dc() {
  "${AWALAN[@]}" docker compose --env-file "$INFRA/instance/$instance.conf" -f "$INFRA/docker-compose.yml" "$@"
}

# sql <database> <kueri>
sql() {
  dc exec -T postgres psql -X -U postgres -d "$1" -v ON_ERROR_STOP=1 -Atqc "$2" </dev/null
}

# Semua workflow di instance: isi di editor (draf), versi yang di-Publish (terbit), dan apa
# yang benar-benar dijalankan n8n; ditambah ID dan nama kredensial (tanpa isinya).
# Antrean publish hanya dipakai untuk yang masih diproses: riwayatnya menyesatkan, karena n8n
# menghapus baris berhasil sesudah 1 jam tetapi menyimpan baris gagal 7 hari. Kegagalan
# dibaca dari catatan ulang dan status pemicu, yang keduanya dibersihkan n8n saat berhasil.
isi_instance() {
  sql n8n "select json_build_object(
    'workflow', coalesce((select json_agg(json_build_object(
        'id', w.id, 'name', w.name, 'nodes', w.nodes, 'connections', w.connections,
        'settings', w.settings, 'pinData', w.\"pinData\", 'arsip', w.\"isArchived\",
        'versiAktif', w.\"activeVersionId\",
        'versiJalan', (select p.\"publishedVersionId\" from workflow_published_version p
                       where p.\"workflowId\" = w.id),
        'antrean', exists(select 1 from workflow_publication_outbox o
                          where o.\"workflowId\" = w.id and o.status in ('pending', 'in_progress')),
        'publishGagal', exists(select 1 from workflow_publication_retry_state r
                               where r.\"workflowId\" = w.id
                                 and r.\"targetVersionId\" = w.\"activeVersionId\"),
        'pemicuGagal', exists(select 1 from workflow_publication_trigger_status t
                              where t.\"workflowId\" = w.id and t.status = 'failed'),
        'terbit', (select json_build_object('nodes', h.nodes, 'connections', h.connections)
                   from workflow_history h where h.\"versionId\" = w.\"activeVersionId\")
      ) order by w.id) from workflow_entity w), '[]'),
    'kredensial', coalesce((select json_agg(json_build_object(
        'id', c.id, 'type', c.type, 'name', c.name)) from credentials_entity c), '[]'))"
}

alat() { python3 -I "$ALAT" "$@"; }

commit_pendek() { git -C "$REPO" rev-parse --short "$1" 2>/dev/null; }

# Ambil main terbaru. Server hanya membaca repo (tidak pernah push).
ambil_main() {
  GIT_TERMINAL_PROMPT=0 timeout 60 git -C "$REPO" fetch --quiet origin main >/dev/null 2>&1 </dev/null
}

# ekstrak <commit> <folder>: isi workflows/ pada commit itu, ke <folder>/workflows.
ekstrak() {
  git -C "$REPO" archive "$1" workflows | tar -x -C "$2"
}

commit_terimpor() {
  local c=""
  [[ -r $CATATAN/$lingkungan.commit ]] && c=$(<"$CATATAN/$lingkungan.commit")
  [[ $c =~ ^[0-9a-f]{40}$ ]] && git -C "$REPO" cat-file -e "$c^{commit}" 2>/dev/null || return 1
  printf '%s\n' "$c"
}
