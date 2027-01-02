#!/usr/bin/env bash
# Pemantauan server integrasi: dijalankan cron setiap 5 menit, di luar n8n, supaya tetap
# memberi tahu saat n8n sendiri mati (paket F0-7).
# Arti setiap alert dan langkah pertamanya: docs/runbook/05-insiden.md.
#
#   sudo bash monitor.sh            satu putaran (dipakai cron)
#   sudo bash monitor.sh --cetak    tampilkan pesan yang akan dikirim; tidak mengirim dan
#                                   tidak mengubah catatan
#   sudo bash monitor.sh --disk 1   uji dengan ambang sementara (juga "--ram 1 --ram-menit 0"
#                                   dan --hari-sertifikat): pesan berlabel [UJI], catatan
#                                   asli tidak tersentuh
#
# Alert dikirim saat sebuah gangguan mulai, diulang tiap 6 jam selama masih ada, dan diikuti
# pesan PULIH. Kalau Telegram tidak menerima, dicoba lagi di putaran berikutnya.
set -uo pipefail # sengaja tanpa -e: satu pemeriksaan gagal tidak menghentikan yang lain
umask 077
export LC_ALL=C.UTF-8 TZ=Asia/Jakarta

# Ambang dari instruksi F0-7.
AMBANG_DISK=80      # persen, alert bila di atasnya
AMBANG_RAM=85       # persen, alert bila di atasnya selama RAM_MENIT
RAM_MENIT=10        #
HARI_SERTIFIKAT=14  # alert bila sertifikat habis kurang dari ini
# Angka usulan developer (docs/KEPUTUSAN.md, catatan F0-7).
readonly PENGINGAT=$((6 * 3600))  # ulangi alert selama gangguan masih ada
readonly ULANG_BATAS=2            # restart otomatis sebanyak ini ...
readonly ULANG_JENDELA=$((30 * 60)) # ... dalam jendela ini disebut berulang
readonly ROUTER_JEDA=$((60 * 60)) # paling sering satu alert galat router per instance

SKRIP=$(readlink -f "${BASH_SOURCE[0]}")
INFRA=$(dirname "$(dirname "$SKRIP")")
RAHASIA=${INTEGRASI_SECRETS:-/etc/integrasi}
STATE=${INTEGRASI_STATE:-/var/lib/integrasi/monitor}
# Dipakai saat catatan tidak bisa ditulis (disk penuh): di memori, jadi alert tidak terkirim
# ulang tiap putaran. Dikembalikan ke disk begitu bisa ditulis lagi.
readonly CADANGAN=${INTEGRASI_CADANGAN:-/run/integrasi-monitor}
readonly KUNCI=${INTEGRASI_LOCK:-/run/integrasi-monitor.lock}
readonly MEMINFO=${INTEGRASI_MEMINFO:-/proc/meminfo}
readonly DAFTAR=("edge caddy" "prod postgres" "prod n8n" "prod runners"
  "staging postgres" "staging n8n" "staging runners")

CETAK=0
LABEL_UJI=""
SEKARANG=0
SEMENTARA=""

declare -A PESAN=() ADA_ALERT=()
AKSI_LABEL=() AKSI_JENIS=() AKSI_BERKAS=() AKSI_BARIS1=() AKSI_BARIS2=()
PISAH_TEKS=() PISAH_BERKAS=() PISAH_ISI=()

catat() { printf 'monitor: %s\n' "$*" >&2; }
jam() { date -d "@$1" '+%d-%m %H:%M'; }

# Menulis baris-baris ke berkas catatan secara utuh (tidak pernah setengah tertulis).
simpan() {
  local berkas=$1 sementara
  shift
  sementara=$(mktemp "$STATE/.tulis.XXXXXX") || return 1
  printf '%s\n' "$@" >"$sementara" && mv -f "$sementara" "$berkas" && return 0
  rm -f "$sementara"
  return 1
}

# Berkas catatan milik monitor.sh. Catatan blokir diurus alert-blokir.sh.
salin_catatan() {
  local f
  for f in "$1"/k.* "$1"/r.* "$1"/ram "$1"/batas.* "$1"/kirim.* "$1"/terakhir; do
    [[ ! -f $f ]] || cp "$f" "$2/" || return 1
  done
}

hapus_catatan() {
  rm -f "$1"/k.* "$1"/r.* "$1"/ram "$1"/batas.* "$1"/kirim.* "$1"/terakhir
}

bisa_ditulis() {
  local uji="$1/.uji" hasil=1
  # 64 KB: disk yang tinggal beberapa blok tidak cukup untuk semua catatan.
  head -c 65536 /dev/zero 2>/dev/null >"$uji" && hasil=0
  rm -f "$uji" 2>/dev/null
  return $hasil
}

# Menentukan folder catatan untuk putaran ini.
pilih_catatan() {
  if bisa_ditulis "$STATE"; then
    [[ -d $CADANGAN ]] || return 0
    # Catatan di memori lebih baru daripada yang di disk.
    if hapus_catatan "$STATE" && salin_catatan "$CADANGAN" "$STATE"; then
      rm -rf "$CADANGAN"
    else
      STATE=$CADANGAN
    fi
    return 0
  fi
  catat "catatan di $STATE tidak bisa ditulis (disk penuh?), memakai $CADANGAN"
  if [[ ! -d $CADANGAN ]]; then
    # Disalin utuh dulu baru dipakai, supaya salinan yang setengah jadi tidak dipercaya.
    rm -rf "$CADANGAN.baru"
    if mkdir -p "$CADANGAN.baru" && salin_catatan "$STATE" "$CADANGAN.baru"; then
      mv "$CADANGAN.baru" "$CADANGAN" || return 0
    else
      rm -rf "$CADANGAN.baru"
      return 0
    fi
  fi
  STATE=$CADANGAN
}

# tambah <label> <ALERT|PULIH> <baris>
tambah() {
  PESAN[$1]+="- $3"$'\n'
  if [[ $2 == ALERT ]]; then ADA_ALERT[$1]=1; fi
}

# Perubahan catatan yang baru berlaku kalau pesan untuk labelnya benar-benar terkirim.
sesudah_terkirim() {
  AKSI_LABEL+=("$1")
  AKSI_JENIS+=("$2")
  AKSI_BERKAS+=("$3")
  AKSI_BARIS1+=("${4:-}")
  AKSI_BARIS2+=("${5:-}")
}

# kondisi <label> <kunci> <1 buruk|0 baik> <pesan saat buruk> <pesan saat pulih>
kondisi() {
  local label=$1 buruk=$3 pesan=$4 pulih=$5 berkas="$STATE/k.$2"
  local mulai=0 dikirim=0 pesan_lama=""
  if [[ -f $berkas ]]; then
    { read -r mulai dikirim && IFS= read -r pesan_lama; } <"$berkas"
  fi
  if ((buruk)); then
    [[ -f $berkas ]] || mulai=$SEKARANG
    simpan "$berkas" "$mulai $dikirim" "$pesan"
    if ((dikirim == 0)); then
      tambah "$label" ALERT "$pesan, sejak $(jam "$mulai")"
    elif ((SEKARANG - dikirim >= PENGINGAT)); then
      tambah "$label" ALERT "MASIH: $pesan, sejak $(jam "$mulai")"
    else
      return 0
    fi
    sesudah_terkirim "$label" tulis "$berkas" "$mulai $SEKARANG" "$pesan"
  elif [[ -f $berkas ]]; then
    if ((dikirim > 0)); then
      tambah "$label" PULIH "PULIH: $pulih"
    else
      tambah "$label" PULIH "PULIH: $pulih. Alert awalnya gagal terkirim: $pesan_lama, sejak $(jam "$mulai")"
    fi
    sesudah_terkirim "$label" hapus "$berkas"
  fi
}

label_dari() {
  case $1 in
    prod) echo PRODUKSI ;;
    staging) echo STAGING ;;
    *) echo SERVER ;;
  esac
}

# Instance dianggap terpasang kalau folder rahasianya ada, supaya "compose down" tetap
# dilaporkan.
dipasang() {
  if [[ $1 == edge ]]; then [[ -d $RAHASIA ]]; else [[ -d $RAHASIA/$1 ]]; fi
}

id_kontainer() {
  timeout 20 docker ps -aq --filter "label=com.docker.compose.project=$1" \
    --filter "label=com.docker.compose.service=$2" \
    --filter "label=com.docker.compose.oneoff=False" 2>/dev/null | head -n 1
}

berjalan() {
  [[ -n $1 && $(timeout 20 docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null) == true ]]
}

periksa_disk() {
  local jalur akar pakai titik batas sudah=" "
  akar=$(timeout 20 docker info -f '{{.DockerRootDir}}' 2>/dev/null) || akar=""
  for jalur in / "$akar"; do
    [[ -n $jalur && -d $jalur ]] || continue
    pakai="" titik=""
    read -r pakai titik < <(df -P -- "$jalur" 2>/dev/null |
      awk 'NR == 2 {sub(/%/, "", $5); print $5, $6}')
    if [[ ! $pakai =~ ^[0-9]+$ ]]; then
      catat "tidak bisa membaca pemakaian disk $jalur"
      continue
    fi
    [[ $sudah != *" $titik "* ]] || continue
    sudah+="$titik "
    # Yang sedang dilaporkan baru pulih kalau sudah di bawah ambang, supaya pemakaian yang
    # bergoyang di batas tidak mengirim ALERT dan PULIH bergantian.
    batas=$AMBANG_DISK
    [[ ! -f $STATE/k.disk.${titik//\//_} ]] || batas=$((AMBANG_DISK - 1))
    kondisi SERVER "disk.${titik//\//_}" $((pakai > batas)) \
      "Disk $titik terpakai $pakai% (ambang $AMBANG_DISK%) [DISK]" \
      "Disk $titik terpakai $pakai%"
  done
}

periksa_ram() {
  local total bebas persen mulai terakhir berkas="$STATE/ram"
  total=$(awk '$1 == "MemTotal:" {print $2}' "$MEMINFO" 2>/dev/null)
  bebas=$(awk '$1 == "MemAvailable:" {print $2}' "$MEMINFO" 2>/dev/null)
  if [[ ! $total =~ ^[1-9][0-9]*$ || ! $bebas =~ ^[0-9]+$ ]]; then
    catat "tidak bisa membaca $MEMINFO"
    return
  fi
  persen=$(((total - bebas) * 100 / total))
  if (((total - bebas) * 100 > AMBANG_RAM * total)); then
    mulai=$SEKARANG terakhir=$SEKARANG
    [[ ! -f $berkas ]] || read -r mulai terakhir <"$berkas"
    # Jeda lebih dari 11 menit berarti ada putaran yang hilang: hitungan diulang.
    ((SEKARANG - terakhir <= 660)) || mulai=$SEKARANG
    simpan "$berkas" "$mulai $SEKARANG"
    # Cron tidak tepat ke detik, jadi diberi kelonggaran 30 detik.
    if ((SEKARANG - mulai >= RAM_MENIT * 60 - 30)); then
      kondisi SERVER ram 1 \
        "RAM terpakai $persen% (ambang $AMBANG_RAM% selama $RAM_MENIT menit) [RAM]" ""
    fi
  else
    rm -f "$berkas"
    kondisi SERVER ram 0 "" "RAM terpakai $persen%"
  fi
}

# Menghitung restart otomatis Docker (RestartCount) dalam jendela waktu. Container baru
# (id berubah, misalnya sesudah deploy) dihitung dari awal.
pantau_restart() {
  local label=$1 proyek=$2 layanan=$3 id=$4 ulang=$5 berkas="$STATE/r.$2.$3"
  local id_lama="" ulang_lama=0 jumlah=0 waktu tambahan
  local -a baris
  [[ $ulang =~ ^[0-9]+$ ]] || return 0
  baris=("$id $ulang")
  [[ ! -f $berkas ]] || read -r id_lama ulang_lama <"$berkas"
  if [[ $id == "$id_lama" ]]; then
    while read -r waktu tambahan; do
      ((SEKARANG - waktu < ULANG_JENDELA)) || continue
      baris+=("$waktu $tambahan")
      jumlah=$((jumlah + tambahan))
    done < <(tail -n +2 "$berkas")
    if ((ulang > ulang_lama)); then
      baris+=("$SEKARANG $((ulang - ulang_lama))")
      jumlah=$((jumlah + ulang - ulang_lama))
    fi
  fi
  simpan "$berkas" "${baris[@]}"
  kondisi "$label" "ulang.$proyek.$layanan" $((jumlah >= ULANG_BATAS)) \
    "Container $proyek/$layanan restart berulang: $jumlah kali dalam $((ULANG_JENDELA / 60)) menit [CONTAINER]" \
    "Container $proyek/$layanan tidak restart lagi"
}

periksa_kontainer() {
  local butir proyek layanan label nama id info status sehat kode oom ulang rincian gagal_ps=0
  for butir in "${DAFTAR[@]}"; do
    read -r proyek layanan <<<"$butir"
    dipasang "$proyek" || continue
    label=$(label_dari "$proyek")
    nama="$proyek/$layanan"
    # "docker ps" yang gagal atau macet bukan berarti containernya tidak ada.
    if ! id=$(id_kontainer "$proyek" "$layanan"); then
      gagal_ps=1
      continue
    fi
    if [[ -z $id ]]; then
      kondisi "$label" "c.$proyek.$layanan" 1 "Container $nama tidak ada [CONTAINER]" \
        "Container $nama jalan lagi"
      continue
    fi
    info=$(timeout 20 docker inspect -f '{{.State.Status}}|{{if .State.Health}}{{.State.Health.Status}}{{end}}|{{.State.ExitCode}}|{{.State.OOMKilled}}|{{.RestartCount}}' "$id" 2>/dev/null) || {
      catat "tidak bisa memeriksa container $nama"
      continue
    }
    IFS='|' read -r status sehat kode oom ulang <<<"$info"
    pantau_restart "$label" "$proyek" "$layanan" "$id" "$ulang"
    if [[ $status != running ]]; then
      rincian="status $status, kode keluar $kode"
      [[ $oom != true ]] || rincian+=", kehabisan memori"
      kondisi "$label" "c.$proyek.$layanan" 1 "Container $nama berhenti ($rincian) [CONTAINER]" ""
    elif [[ $sehat == unhealthy ]]; then
      kondisi "$label" "c.$proyek.$layanan" 1 "Container $nama tidak sehat [CONTAINER]" ""
    elif [[ $sehat != starting ]]; then
      # "starting" belum bisa dinilai: catatan yang ada dibiarkan.
      kondisi "$label" "c.$proyek.$layanan" 0 "" "Container $nama jalan dan sehat"
    fi
  done
  kondisi SERVER dockerps "$gagal_ps" "Docker tidak bisa memberi daftar container [DOCKER]" \
    "Docker memberi daftar container lagi"
}

periksa_sertifikat() {
  local instance label domain sertifikat habis
  # Caddy yang mati sudah dilaporkan sebagai container.
  berjalan "$(id_kontainer edge caddy)" || return 0
  for instance in prod staging; do
    dipasang "$instance" || continue
    label=$(label_dari "$instance")
    domain=$(sed -n 's/^N8N_DOMAIN=//p' "$INFRA/instance/$instance.conf")
    [[ -n $domain ]] || continue
    sertifikat=$(timeout 15 openssl s_client -connect 127.0.0.1:443 -servername "$domain" \
      </dev/null 2>/dev/null | openssl x509 2>/dev/null)
    if [[ -z $sertifikat ]]; then
      kondisi "$label" "tls.$instance" 1 "Sertifikat HTTPS $domain tidak bisa dibaca [SERTIFIKAT]" ""
    elif ! openssl x509 -checkend $((HARI_SERTIFIKAT * 86400)) -noout <<<"$sertifikat" >/dev/null 2>&1; then
      habis=$(openssl x509 -enddate -noout <<<"$sertifikat" | cut -d= -f2)
      habis=$(date -d "$habis" '+%d-%m-%Y %H:%M WIB' 2>/dev/null) || habis="(tanggal tidak terbaca)"
      kondisi "$label" "tls.$instance" 1 \
        "Sertifikat HTTPS $domain habis $habis (kurang dari $HARI_SERTIFIKAT hari) [SERTIFIKAT]" ""
    else
      kondisi "$label" "tls.$instance" 0 "" "Sertifikat HTTPS $domain sah"
    fi
  done
}

# psql_di <id container> <user> <database> [argumen psql...]; SQL dari stdin.
psql_di() {
  local id=$1 pengguna=$2 database=$3
  shift 3
  timeout 60 docker exec -i "$id" psql -X -q -At -v ON_ERROR_STOP=1 \
    -U "$pengguna" -d "$database" "$@"
}

# Alert hanya memuat kode galat (D-51a): teks psql bisa mengutip isi baris. Baris aslinya
# ditulis ke journal server (journalctl -t integrasi-monitor).
kode_galat_db() {
  local teks
  teks=$(cat "$1" 2>/dev/null)
  catat "galat database: $(head -n 1 <<<"$teks" | cut -c 1-300)"
  case $teks in
    *"password authentication failed"* | *"permission denied"*) echo AKSES_DITOLAK ;;
    *"does not exist"*) echo TIDAK_DITEMUKAN ;;
    *"statement timeout"* | *"lock timeout"*) echo TIMEOUT ;;
    *"No such container"* | *"is not running"* | *"Error response from daemon"*) echo KONTAINER ;;
    *"connection to server"* | *"could not connect"* | *"closed the connection"* | *"koneksi ditolak"*) echo SAMBUNGAN ;;
    "") echo TIMEOUT ;;
    *) echo UNKNOWN ;;
  esac
}

baca_batas() {
  local nilai=""
  [[ ! -f $1 ]] || read -r nilai <"$1"
  [[ $nilai =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9:.+-]+$ ]] || nilai=""
  printf '%s' "$nilai"
}

# Integration DB bisa dihubungi, dan alert dari n8n yang gagal terkirim ke Telegram.
periksa_integration_db() {
  local instance=$1 label id berkas keluaran batas jumlah isi galat
  id=$(id_kontainer "$instance" postgres)
  berjalan "$id" || return 0 # sudah dilaporkan sebagai container
  label=$(label_dari "$instance")
  berkas="$STATE/batas.alert.$instance"
  galat="$STATE/.galat"
  # Jendela (batas lama, 30 detik lalu]: setiap baris masuk tepat satu jendela.
  if ! keluaran=$(
    psql_di "$id" integ_app integration -v "lama=$(baca_batas "$berkas")" 2>"$galat" <<'SQL'
select (now() - interval '30 seconds')::text as batas \gset
select coalesce(nullif(:'lama', ''), :'batas') as sejak \gset
select :'batas';
select count(*) from alert_log
  where delivery_failed_at > :'sejak'::timestamptz and delivery_failed_at <= :'batas'::timestamptz;
select coalesce(string_agg(left(message, 500), E'\n\n' order by delivery_failed_at), '')
  from (select message, delivery_failed_at from alert_log
    where delivery_failed_at > :'sejak'::timestamptz and delivery_failed_at <= :'batas'::timestamptz
    order by delivery_failed_at limit 5) t;
SQL
  ); then
    kondisi "$label" "db.$instance" 1 \
      "Integration DB $instance tidak bisa diperiksa: $(kode_galat_db "$galat") [DB]" ""
    return
  fi
  kondisi "$label" "db.$instance" 0 "" "Integration DB $instance bisa diperiksa lagi"
  batas=$(sed -n 1p <<<"$keluaran")
  jumlah=$(sed -n 2p <<<"$keluaran")
  isi=$(tail -n +3 <<<"$keluaran")
  if [[ $jumlah =~ ^[1-9][0-9]*$ ]]; then
    # Pesan disimpan dalam bentuk HTML untuk Telegram; di sini dikirim sebagai teks biasa.
    isi=${isi//"&lt;"/"<"}
    isi=${isi//"&gt;"/">"}
    isi=${isi//"&amp;"/"&"}
    PISAH_TEKS+=("[$label]$LABEL_UJI ALERT server integrasi"$'\n'"- $jumlah alert dari n8n gagal terkirim ke Telegram [ALERT-GAGAL]. Isinya (paling banyak 5):"$'\n\n'"$isi")
    PISAH_BERKAS+=("$berkas")
    PISAH_ISI+=("$batas")
  elif [[ -n $batas ]]; then
    simpan "$berkas" "$batas"
  fi
}

# Galat router dihitung dari ID eksekusi, bukan dari waktu: eksekusi yang terputus karena n8n
# mati ditandai "crashed" dengan waktu selesai mundur ke sebelum mati. Catatannya dua baris:
# ID terakhir yang sudah tuntas, dan ID di atasnya yang sudah dihitung.
sql_router() {
  cat <<'SQL'
select (:'wm' = '' or nullif(:'wm', '')::bigint > coalesce((select max(id) from execution_entity), 0)) as baru \gset
\if :baru
-- Belum ada catatan, atau database diganti: galat lama tidak dilaporkan.
select 'WM', coalesce(max(id), 0), '' from execution_entity;
select 'SUDAH', '', '';
\else
with lama as (
  select :'wm'::bigint as wm,
    coalesce(string_to_array(nullif(:'sudah', ''), ',')::bigint[], '{}') as sudah
),
router as materialized (
  select e.id, e.status, e.mode, e."createdAt", w.name
  from lama l
  join execution_entity e on e.id > l.wm and e."workflowId" like '00-router-%'
  join workflow_entity w on w.id = e."workflowId"
),
batas as (
  select greatest(l.wm, least(
           -- eksekusi router yang belum selesai tidak dilewati (kecuali sudah 7 hari)
           (select min(id) - 1 from router
             where status in ('new', 'running', 'waiting') and "createdAt" > now() - interval '7 days'),
           -- jeda 1 menit: ID bisa dipesan lebih dulu daripada barisnya tersimpan
           coalesce((select id from execution_entity where "createdAt" < now() - interval '1 minute'
                      order by id desc limit 1), l.wm))) as wm_baru
  from lama l
),
baru as (
  select r.id, r.name from router r, lama l
  where r.status in ('error', 'crashed') and r.mode <> 'manual' and r.id <> all (l.sudah)
)
select 'GALAT', name, count(*)::text from baru group by name
union all
select 'WM', wm_baru::text, '' from batas
union all
select 'SUDAH', coalesce(string_agg(x.id::text, ',' order by x.id), ''), ''
from batas b left join lateral (
  select id from baru union select unnest(sudah) from lama
) x on x.id > b.wm_baru;
\endif
SQL
}

# Eksekusi galat router. Alert n8n sengaja tidak mencatatnya (bisa dipicu siapa pun), jadi
# di sini hanya dihitung per workflow, paling sering sekali per ROUTER_JEDA.
periksa_router() {
  local instance=$1 label id berkas jeda terakhir=0 keluaran galat
  local wm="" sudah="" kunci a b wm_baru="" sudah_baru="" rincian=""
  id=$(id_kontainer "$instance" postgres)
  berjalan "$id" || return 0
  label=$(label_dari "$instance")
  berkas="$STATE/batas.router.$instance"
  jeda="$STATE/kirim.router.$instance"
  galat="$STATE/.galat"
  [[ ! -f $berkas ]] || { read -r wm && read -r sudah; } <"$berkas"
  [[ $wm =~ ^[0-9]+$ ]] || wm=""
  [[ $sudah =~ ^[0-9,]*$ ]] || sudah=""
  if ! keluaran=$(
    { printf "\\\\set wm '%s'\n\\\\set sudah '%s'\n" "$wm" "$sudah" && sql_router; } |
      psql_di "$id" n8n n8n -F ' ' 2>"$galat"
  ); then
    kondisi "$label" "dbn8n.$instance" 1 \
      "Database n8n $instance tidak bisa diperiksa: $(kode_galat_db "$galat") [DB]" ""
    return
  fi
  kondisi "$label" "dbn8n.$instance" 0 "" "Database n8n $instance bisa diperiksa lagi"
  while read -r kunci a b; do
    case $kunci in
      GALAT) rincian+="${rincian:+, }$a $b" ;;
      WM) wm_baru=$a ;;
      SUDAH) sudah_baru=$a ;;
    esac
  done <<<"$keluaran"
  [[ $wm_baru =~ ^[0-9]+$ ]] || return 0
  if [[ -z $rincian ]]; then
    simpan "$berkas" "$wm_baru" "$sudah_baru"
    return
  fi
  [[ ! -f $jeda ]] || read -r terakhir <"$jeda"
  # Selama masa jeda catatan tidak dimajukan: galatnya terkumpul untuk pesan berikutnya.
  ((SEKARANG - terakhir >= ROUTER_JEDA)) || return 0
  tambah "$label" ALERT "Eksekusi router galat di n8n $instance: $rincian. Lihat menu Executions [ROUTER]"
  sesudah_terkirim "$label" tulis "$berkas" "$wm_baru" "$sudah_baru"
  sesudah_terkirim "$label" tulis "$jeda" "$SEKARANG"
}

kirim_pesan() {
  if ((CETAK)); then
    printf '%s\n\n' "$1"
    return 0
  fi
  printf '%s' "$1" | bash "$INFRA/scripts/kirim-telegram.sh"
}

terapkan_aksi() {
  local i
  for i in "${!AKSI_LABEL[@]}"; do
    [[ ${AKSI_LABEL[$i]} == "$1" ]] || continue
    case ${AKSI_JENIS[$i]} in
      hapus) rm -f "${AKSI_BERKAS[$i]}" ;;
      tulis)
        simpan "${AKSI_BERKAS[$i]}" "${AKSI_BARIS1[$i]}" "${AKSI_BARIS2[$i]}"
        ;;
    esac
  done
}

kirim_semua() {
  local label jenis i gagal=0
  for label in SERVER PRODUKSI STAGING; do
    [[ -n ${PESAN[$label]:-} ]] || continue
    jenis=PULIH
    [[ -z ${ADA_ALERT[$label]:-} ]] || jenis=ALERT
    if kirim_pesan "[$label]$LABEL_UJI $jenis server integrasi"$'\n'"${PESAN[$label]}Panduan: docs/runbook/05-insiden.md"; then
      terapkan_aksi "$label"
    else
      gagal=1
    fi
  done
  for i in "${!PISAH_TEKS[@]}"; do
    if kirim_pesan "${PISAH_TEKS[$i]}"; then
      simpan "${PISAH_BERKAS[$i]}" "${PISAH_ISI[$i]}"
    else
      gagal=1
    fi
  done
  return $gagal
}

main() {
  local instance berubah=0 asli gagal=0
  while (($#)); do
    case $1 in
      --cetak) CETAK=1 ;;
      --disk | --ram | --ram-menit | --hari-sertifikat)
        if (($# < 2)) || [[ ! $2 =~ ^[0-9]+$ ]]; then
          catat "$1 butuh angka"
          return 2
        fi
        case $1 in
          --disk) AMBANG_DISK=$2 ;;
          --ram) AMBANG_RAM=$2 ;;
          --ram-menit) RAM_MENIT=$2 ;;
          --hari-sertifikat) HARI_SERTIFIKAT=$2 ;;
        esac
        berubah=1
        shift
        ;;
      *)
        catat "argumen tidak dikenal: $1"
        return 2
        ;;
    esac
    shift
  done

  exec 9>"$KUNCI" || return 1
  if ! flock -n 9; then
    catat "putaran lain masih berjalan, dilewati"
    return 0
  fi
  install -d -m 700 "$STATE" || return 1
  if ((CETAK || berubah)); then
    asli=$STATE
    [[ ! -d $CADANGAN ]] || asli=$CADANGAN
    SEMENTARA=$(mktemp -d) || return 1
    trap 'rm -rf "$SEMENTARA"' EXIT
    STATE=$SEMENTARA
    # --cetak membaca catatan asli; uji ambang mulai dari catatan kosong.
    ((berubah)) || cp -a "$asli/." "$STATE/" || return 1
  else
    pilih_catatan
  fi
  ((berubah == 0)) || LABEL_UJI=" [UJI]"
  SEKARANG=$(date +%s)

  periksa_disk
  periksa_ram
  if timeout 30 docker version -f '{{.Server.Version}}' >/dev/null 2>&1; then
    kondisi SERVER docker 0 "" "Docker menjawab lagi"
    periksa_kontainer
    for instance in prod staging; do
      dipasang "$instance" || continue
      periksa_integration_db "$instance"
      periksa_router "$instance"
    done
    periksa_sertifikat
  else
    kondisi SERVER docker 1 "Docker tidak menjawab [DOCKER]" ""
  fi

  kirim_semua || gagal=1
  if ((CETAK == 0 && berubah == 0)); then
    # Dibaca "deploy.sh periksa" untuk memastikan cron benar-benar berjalan.
    simpan "$STATE/terakhir" "$SEKARANG"
    # Kunci putaran dilepas dulu: saat blokir datang beruntun, pengirimnya bisa berjalan
    # lama dan tidak boleh menahan putaran berikutnya.
    exec 9>&-
    if [[ -f $INFRA/scripts/alert-blokir.sh ]]; then
      bash "$INFRA/scripts/alert-blokir.sh" kirim || gagal=1
    fi
  fi
  return $gagal
}

main "$@"
