#!/usr/bin/env python3
"""Membandingkan dan menyaring workflow n8n (paket F0-9).

Dipakai import-workflows.sh, export-workflows.sh, dan cek-drift.sh. Isi instance n8n
(workflow, keadaan publikasinya, dan ID/nama kredensial) dibaca dari stdin, hasil kueri di
lib-workflows.sh, tidak pernah lewat berkas.

  banding <folder_workflows> <env>                 selisih antara instance dan folder
  ekspor <folder_dasar> <folder_main> <keluaran>   tulis workflow yang diubah di editor
  rencana <folder_workflows> <env>                 per workflow, urut manifest, dipisah TAB:
                                                   id berkas perlu_impor harus_aktif
                                                   sekarang_aktif sehat diarsipkan (ya/tidak)
                                                   versi_aktif (atau "-")
  kredensial <folder_workflows>                    "jenis<TAB>nama" yang dibutuhkan
  webhook <folder_workflows> <env>                 "id<TAB>metode<TAB>jalur" webhook yang harus terdaftar

Kode keluar: 0 beres, 1 ada selisih, 3 ada yang ditahan, 2 galat.
"""
import copy
import ipaddress
import json
import os
import re
import sys

# Sejalan dengan .gitleaks.toml, ditambah data pribadi. gitleaks di CI baru melihat berkas
# sesudah terunggah ke repo public, jadi penyaring ini yang harus menahannya lebih dulu.
POLA_SENSITIF = (
    ("token bot Telegram", re.compile(r"\d{6,12}:[A-Za-z0-9_-]{30,}")),
    ("kunci privat", re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----|AGE-SECRET-KEY-[A-Z0-9-]{20,}")),
    ("rahasia API proyek", re.compile(r"(?<![A-Za-z0-9])(?:ints|fmsk|fmss)_[A-Za-z0-9_-]{20,}")),
    ("password di URL", re.compile(
        r"(?i)[a-z][a-z0-9+.-]*://[^\s/:@'\"{}]*:(?!\$)[^\s/@'\"{}<>*]{3,}@")),
    ("token JWT", re.compile(r"eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}")),
    ("token Bearer", re.compile(r"(?i)bearer\s+(?!\{)[A-Za-z0-9._~+/=-]{20,}")),
    ("header Basic", re.compile(r"(?i)\bbasic\s+[A-Za-z0-9+/]{16,}={0,2}")),
    ("kunci Google", re.compile(r"(?<![A-Za-z0-9_-])AIza[A-Za-z0-9_-]{30,}")),
    ("token GitHub", re.compile(r"(?<![A-Za-z0-9])(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})")),
    ("kunci API sk-", re.compile(r"(?<![A-Za-z0-9])sk-[A-Za-z0-9_-]{16,}")),
    ("token Meta", re.compile(r"(?<![A-Za-z0-9+/_-])EAA[A-Za-z0-9]{20,}")),
    # 9007199254740991 adalah batas angka aman JavaScript, bukan NIK.
    ("NIK (angka 16 digit)", re.compile(r"(?<!\d)(?<!\d\.)(?!9007199254740991)\d{16}(?!\d)(?!\.\d)")),
    ("kunci 64 heksa", re.compile(r"(?<![0-9A-Fa-f])[0-9A-Fa-f]{64}(?![0-9A-Fa-f])")),
    ("key ID klien", re.compile(r"intk_[0-9a-f]{20}")),
    ("chat ID Telegram", re.compile(r"-100\d{9,11}(?!\d)|(?<![\w.)\]-])-\d{9,13}(?!\d)")),
    ("alamat email", re.compile(
        r"[A-Za-z0-9._%+-]+@(?![A-Za-z0-9.-]*(?:example\.(?:com|org|net)|\.invalid|\.test)\b)"
        r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}")),
    ("nomor HP", re.compile(r"(?<!\w)(?<!\d\.)(?:\+?62|0)[ -]{0,3}8\d(?:[ .-]{0,2}\d){6,11}(?!\w)")),
    ("alamat IP", re.compile(
        r"(?<![\d.])(?!(?:10|127)\.|192\.168\.|172\.(?:1[6-9]|2\d|3[01])\.|192\.0\.2\.|"
        r"198\.51\.100\.|203\.0\.113\.|0\.0\.0\.0|255\.)(?:\d{1,3}\.){3}\d{1,3}(?!\d|\.\d)")),
)
# Diperiksa sebelum UUID dibuang: token heartbeat sering berbentuk UUID.
URL = re.compile(r"(?i)https?://[^\s\"'<>{}]+")
PENANDA_HEARTBEAT = re.compile(
    r"(?i)(?:heartbeat[^/]*/|/api/push/|/ping/|/hb/|hc-ping\.com/|cronitor\.link/p/|nosnch\.in/|"
    r"push\.statuscake\.com/|ping\.checklyhq\.com/).{8}")
# API key yang ditulis di dalam kode, JSON, atau perintah curl. Juga sebelum UUID dibuang.
API_KEY_DIKETIK = re.compile(r"""(?ix)
    api[-_]?key ["'`]? \s* \]? \s* (?: : | ={1,3} | !==? | \|\| | \?\? ) \s*   # nama lalu pemisah
      (["'`]) (?![$={]) [^\s"'`]{8,} \1                                          # nilai berkutip
  | api[-_]?key ["'`]? \s* , \s* (["'`]) (?=[^\s"'`]*\d) [^\s"'`]{8,} \2        # set('X-Api-Key', '...')
  | (?:-H|--header) \s* ["'] x-(?:[a-z0-9]+-)?api-?key \s* : \s* [^\s"'${]{8,}   # curl
  | x-(?:[a-z0-9]+-)?api-?key \s* : \s* (?=[^\s"'`]*\d) [a-z0-9._~+/=-]{8,}       # baris header
""")
LITERAL_CADANGAN = re.compile(r"""(?:\|\||\?\?)\s*(["'`])[^\s"'`]{6,}\1""")
LITERAL_EKSPRESI = re.compile(r"""\{\{\s*(["'`])((?:(?!\1).)*)\1\s*\}\}""", re.S)
CALON_IPV6 = re.compile(r"(?<![0-9A-Za-z_])[0-9A-Fa-f]*:[0-9A-Fa-f:.]+(?![0-9A-Za-z_])")
IPV6_UMUM = ipaddress.ip_network("2000::/3")
CHAT_ID = re.compile(r"-?\d{5,}")
UUID = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
NAMA_AMAN = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,80}")
VERSI = re.compile(r"[A-Za-z0-9-]{1,64}")


def baca_json(jalur):
    with open(jalur, encoding="utf-8") as f:
        return json.load(f)


def manifest(folder):
    return baca_json(os.path.join(folder, "manifest.json"))["workflows"]


def bersih(w):
    """Bentuk yang boleh masuk repo: tanpa pemilik, pinData, ID kredensial, data jalan."""
    nodes = copy.deepcopy(w.get("nodes") or [])
    for node in nodes:
        for jenis, kred in (node.get("credentials") or {}).items():
            nama = kred.get("name") if isinstance(kred, dict) else kred
            node["credentials"][jenis] = {"id": None, "name": nama}
    return {
        "id": w["id"],
        "name": w["name"],
        "active": False,
        "nodes": nodes,
        "connections": w.get("connections") or {},
        # Editor menambahkan binaryMode "separate" (bawaan) saat menyimpan; bukan perubahan.
        "settings": {k: v for k, v in (w.get("settings") or {}).items()
                     if (k, v) != ("binaryMode", "separate")},
        "pinData": {},
    }


def isi_sebanding(w):
    """Sama isinya walau urutan kunci atau urutan node berbeda."""
    b = bersih(w)
    b["nodes"] = sorted(b["nodes"], key=lambda n: (str(n.get("name")), str(n.get("id"))))
    return json.dumps(b, sort_keys=True, ensure_ascii=False)


def urut_seperti(nilai, acuan):
    """Urutan kunci mengikuti berkas di repo, supaya diff PR hanya memuat yang berubah."""
    if isinstance(nilai, dict):
        acuan = acuan if isinstance(acuan, dict) else {}
        kunci = [k for k in acuan if k in nilai] + [k for k in nilai if k not in acuan]
        return {k: urut_seperti(nilai[k], acuan.get(k)) for k in kunci}
    if isinstance(nilai, list):
        acuan = acuan if isinstance(acuan, list) else []
        bernama = {a["name"]: a for a in acuan if isinstance(a, dict) and "name" in a}
        hasil = []
        for i, v in enumerate(nilai):
            contoh = bernama.get(v.get("name")) if isinstance(v, dict) else None
            if contoh is None and i < len(acuan):
                contoh = acuan[i]
            hasil.append(urut_seperti(v, contoh))
        return hasil
    return nilai


def isian_id(nama):
    """chatId, chatIds, userIds, telegram_chat_id, dan sejenisnya."""
    return str(nama).replace("_", "").lower().endswith(("chatid", "chatids", "userid", "userids"))


def chat_id_literal(kamus):
    """ID chat atau pengguna Telegram yang diketik langsung: milik orang atau grup sungguhan."""
    calon = [v for k, v in kamus.items() if isian_id(k)]
    if isian_id(kamus.get("name", "")):
        calon.append(kamus.get("value"))
    for v in calon:
        if isinstance(v, dict):
            v = v.get("value")
        if not isinstance(v, (str, int)):
            continue
        # "=123" adalah angka literal di mode Expression; Telegram Trigger memakai daftar koma.
        for potongan in str(v).removeprefix("=").split(","):
            if CHAT_ID.fullmatch(potongan.strip()):
                yield potongan.strip()


def isian_kunci(nama):
    """Nama header atau isian yang nilainya adalah kredensial, misalnya X-Api-Key."""
    n = re.sub(r"[-_ ]", "", str(nama)).lower()
    return n.endswith("apikey") or n in (
        "authorization", "proxyauthorization", "xauthtoken", "accesstoken", "xaccesstoken",
        "apitoken", "xapitoken")


def bagian_diketik(v):
    """Bagian nilai yang sungguh diketik, bukan yang baru dihitung n8n saat jalan."""
    if not v.startswith("=") and "{{" not in v:
        return v
    if LITERAL_CADANGAN.search(v):
        return v
    v = LITERAL_EKSPRESI.sub(r"\2", v.removeprefix("="))
    return re.sub(r"\{\{.*?\}\}", " ", v, flags=re.S)


def kunci_diketik(kamus):
    """Nilai header atau isian kredensial yang diketik langsung, bukan lewat ekspresi."""
    calon = [v for k, v in kamus.items() if isian_kunci(k)]
    if isian_kunci(kamus.get("name", "")):
        calon.append(kamus.get("value"))
    for v in calon:
        if not isinstance(v, str):
            continue
        if len(re.sub(r"(?i)\b(?:bearer|basic|token|apikey|key|bot)\b", " ", bagian_diketik(v)).strip()) >= 6:
            yield v


def ipv6_publik(calon):
    # Tanda baca akhir kalimat ikut tertangkap; "::" di ujung alamat dipertahankan.
    calon = calon.rstrip(".")
    if calon.endswith(":") and not calon.endswith("::"):
        calon = calon[:-1]
    try:
        alamat = ipaddress.ip_address(calon)
    except ValueError:
        return False
    return alamat.version == 6 and alamat in IPV6_UMUM and alamat.is_global


def temuan(nilai, di="workflow"):
    """(jenis, nilai, tempat) untuk setiap potongan yang tampak rahasia atau data pribadi."""
    if isinstance(nilai, dict):
        di = f"node \"{nilai['name']}\"" if "type" in nilai and "name" in nilai else di
        for isi in chat_id_literal(nilai):
            yield "chat ID Telegram", isi, di
        for isi in kunci_diketik(nilai):
            yield "API key atau token yang diketik langsung", isi, di
        for k, v in nilai.items():
            yield from temuan(k, di)
            yield from temuan(v, di)
    elif isinstance(nilai, list):
        for v in nilai:
            yield from temuan(v, di)
    elif isinstance(nilai, (str, int)) and not isinstance(nilai, bool):
        for cocok in URL.finditer(str(nilai)):
            if PENANDA_HEARTBEAT.search(cocok.group(0)):
                yield "URL heartbeat", cocok.group(0), di
        for cocok in API_KEY_DIKETIK.finditer(str(nilai)):
            yield "API key", cocok.group(0), di
        # jsonHeaders, jsonBody, dan sejenisnya: isinya diperiksa seperti isian biasa.
        json_teks = str(nilai).removeprefix("=").strip()
        if json_teks.startswith(("{", "[")):
            try:
                urai = json.loads(json_teks)
            except (ValueError, RecursionError):
                urai = None
            if urai is not None:
                # Tempatnya tetap node ini, bukan nama apa pun di dalam JSON.
                for jenis, isi, _ in temuan(urai):
                    yield jenis, isi, di
        teks = UUID.sub(" ", str(nilai))
        for cocok in CALON_IPV6.finditer(teks):
            if ipv6_publik(cocok.group(0)):
                yield "alamat IP", cocok.group(0), di
        # Nomor HP sering ditulis berkurung: (0812) 3456-7890.
        tanpa_kurung = teks.replace("(", " ").replace(")", " ")
        for jenis, pola in POLA_SENSITIF:
            for cocok in pola.finditer(tanpa_kurung if jenis == "nomor HP" else teks):
                yield jenis, cocok.group(0), di


def baca_instance():
    """({id: workflow}, {(jenis, nama): {id kredensial}})"""
    data = json.load(sys.stdin)
    if not (isinstance(data, dict) and isinstance(data.get("workflow"), list)
            and isinstance(data.get("kredensial"), list)):
        raise ValueError("isi instance tidak lengkap")
    kred = {}
    for k in data["kredensial"]:
        kred.setdefault((k["type"], k["name"]), set()).add(k["id"])
    return {w["id"]: w for w in data["workflow"]}, kred


def jalan_seperti(w, dasar):
    """"dasar" dengan node dan sambungan versi terbit milik w."""
    return dict(dasar, nodes=w["terbit"].get("nodes"), connections=w["terbit"].get("connections"))


def kredensial_cocok(w, kred):
    """n8n mencari kredensial berdasarkan ID, sedangkan repo hanya menyimpan nama."""
    terbit = w.get("terbit") or {}
    for node in list(w.get("nodes") or []) + list(terbit.get("nodes") or []):
        if node.get("disabled"):
            continue
        for jenis, k in (node.get("credentials") or {}).items():
            k = k if isinstance(k, dict) else {"name": k}
            ids = kred.get((jenis, k.get("name")), set())
            if len(ids) != 1 or k.get("id") not in ids:
                return False
    return True


def beda_isi(w, repo, kred):
    """Kenapa isi workflow di n8n tidak sama dengan repo (tanpa status aktif)."""
    masalah = []
    if isi_sebanding(w) != isi_sebanding(repo):
        masalah.append("isi di editor berbeda")
    # Yang benar-benar berjalan: node dan sambungan versi terbit.
    if w.get("terbit") is not None and isi_sebanding(jalan_seperti(w, repo)) != isi_sebanding(repo):
        masalah.append("versi yang berjalan berbeda")
    if w.get("pinData"):
        masalah.append("ada data tersemat (pinData)")
    if not kredensial_cocok(w, kred):
        masalah.append("kredensial tidak cocok")
    return masalah


def keadaan_jalan(w):
    """Apakah n8n benar-benar menjalankan yang di-Publish, bukan cuma mencatatnya."""
    if w.get("antrean"):
        return "sedang diterapkan n8n"
    if w.get("terbit") is None:
        return "masih dijalankan n8n" if w.get("versiJalan") else None
    if w.get("publishGagal") or w.get("pemicuGagal"):
        return "gagal dijalankan n8n"
    if w.get("versiJalan") != w.get("versiAktif"):
        return "belum dijalankan n8n"
    return None


def banding(folder, env):
    instance, kred = baca_instance()
    baris = []
    dikenal = set()
    for m in manifest(folder):
        wid = m["id"]
        dikenal.add(wid)
        repo = baca_json(os.path.join(folder, m["berkas"]))
        w = instance.get(wid)
        if w is None:
            baris.append(f"{wid}: tidak ada di n8n")
            continue
        masalah = beda_isi(w, repo, kred)
        harus_aktif = bool(m["aktif"][env])
        if harus_aktif != (w.get("terbit") is not None):
            masalah.append("seharusnya aktif" if harus_aktif else "seharusnya mati")
        keadaan = keadaan_jalan(w)
        if keadaan:
            masalah.append(keadaan)
        if w.get("arsip"):
            masalah.append("diarsipkan")
        if masalah:
            baris.append(f"{wid}: {', '.join(masalah)}")
    for wid, w in sorted(instance.items()):
        if wid not in dikenal and not w.get("arsip"):
            # Nama yang diketik di editor bisa memuat data pribadi, jadi hanya ID.
            aman = wid if NAMA_AMAN.fullmatch(wid) else "(ID tidak lazim)"
            status = ", aktif" if w.get("terbit") is not None else ""
            baris.append(f"ID {aman}: ada di n8n tetapi tidak di repo{status}")
    for b in baris:
        print(b)
    return 1 if baris else 0


def ekspor(dasar, utama, keluaran):
    instance, _ = baca_instance()
    peta_dasar = {m["id"]: m["berkas"] for m in manifest(dasar)}
    peta_utama = {m["id"]: m["berkas"] for m in manifest(utama)}
    publik = set()
    for folder, peta in ((dasar, peta_dasar), (utama, peta_utama)):
        for berkas in peta.values():
            publik.update(t[1] for t in temuan(baca_json(os.path.join(folder, berkas))))

    ditulis, ditahan = 0, 0
    # Dibandingkan tanpa huruf besar/kecil: berkasnya disalin ke komputer Windows.
    dipakai = {b.lower() for b in [*peta_dasar.values(), *peta_utama.values(), "manifest.json"]}
    for wid, w in sorted(instance.items()):
        berkas = peta_dasar.get(wid) or peta_utama.get(wid)
        baru = berkas is None
        if w.get("arsip"):
            if not baru:
                print(f"CATATAN {wid} diarsipkan di editor; tidak diekspor.")
            continue
        label = wid if baru else berkas[:-5]
        # Draf yang belum di-Publish belum pernah dijalankan, jadi belum diuji.
        belum_publish = w.get("terbit") is not None and isi_sebanding(jalan_seperti(w, w)) != isi_sebanding(w)
        acuan = None
        if not baru:
            folder = dasar if wid in peta_dasar else utama
            acuan = baca_json(os.path.join(folder, berkas))
            if isi_sebanding(w) == isi_sebanding(acuan):
                if belum_publish:
                    print(f"CATATAN {label}: versi yang di-Publish berbeda dari isi editor; "
                          "isi editor sama dengan repo, jadi tidak diekspor.")
                continue
        if belum_publish:
            ditahan += 1
            print(f"DITAHAN ID {label}: isi editor belum di-Publish. Publish lalu uji, "
                  "atau batalkan perubahannya, kemudian ekspor lagi.")
            continue
        hasil = urut_seperti(bersih(w), acuan)
        bocor = sorted({(jenis, di) for jenis, nilai, di in temuan(hasil) if nilai not in publik})
        if bocor:
            ditahan += 1
            print(f"DITAHAN ID {label}: tampak memuat rahasia atau data pribadi (nilainya tidak ditampilkan).")
            for jenis, di in bocor:
                # Nama node diketik di editor: kalau ia sendiri yang sensitif, jangan diulang.
                print(f"        {jenis} di {'sebuah node' if list(temuan(di)) else di}")
            continue
        if w.get("pinData"):
            print(f"CATATAN data tersemat (pinData) di {label} tidak ikut diekspor.")
        if baru:
            nama = w["name"] if NAMA_AMAN.fullmatch(w["name"]) else wid
            if not NAMA_AMAN.fullmatch(nama) or f"{nama}.json".lower() in dipakai:
                nomor = 1
                while f"baru-{nomor}.json" in dipakai:
                    nomor += 1
                nama = f"baru-{nomor}"
            berkas = f"{nama}.json"
            dipakai.add(berkas.lower())
            print(f"BARU    {berkas} (belum ada di manifest.json)")
            if w.get("terbit") is None:
                print(f"        CATATAN {berkas} belum di-Publish, jadi belum diuji.")
        else:
            print(f"DIUBAH  {berkas}")
            jalur_utama = os.path.join(utama, peta_utama.get(wid, berkas))
            if not os.path.exists(jalur_utama) or isi_sebanding(baca_json(jalur_utama)) != isi_sebanding(acuan):
                print(f"        PERHATIAN: {berkas} juga berubah di main sejak diimpor. Gabungkan lewat PR, jangan timpa.")
        with open(os.path.join(keluaran, os.path.basename(berkas)), "x", encoding="utf-8") as f:
            f.write(json.dumps(hasil, indent=2, ensure_ascii=False) + "\n")
        ditulis += 1

    for wid, berkas in sorted(peta_dasar.items()):
        if wid not in instance:
            print(f"HILANG  {berkas} ada di repo, tidak ada di n8n")
    print(f"{ditulis} berkas ditulis, {ditahan} ditahan.")
    return 3 if ditahan else 0


def rencana(folder, env):
    instance, kred = baca_instance()
    ya = {True: "ya", False: "tidak"}
    for m in manifest(folder):
        w = instance.get(m["id"])
        impor = w is None or bool(beda_isi(w, baca_json(os.path.join(folder, m["berkas"])), kred))
        versi = str((w or {}).get("versiAktif") or "")
        print("\t".join((
            m["id"], m["berkas"], ya[impor], ya[bool(m["aktif"][env])],
            ya[bool(w and w.get("terbit") is not None)],
            ya[w is None or keadaan_jalan(w) is None],
            ya[bool(w and w.get("arsip"))],
            versi if VERSI.fullmatch(versi) else "-",
        )))
    return 0


def semua_node(folder, env=None):
    """(id workflow, node) menurut manifest; dengan env hanya workflow yang aktif."""
    for m in manifest(folder):
        if env is None or m["aktif"][env]:
            for node in baca_json(os.path.join(folder, m["berkas"]))["nodes"]:
                yield m["id"], node


def kredensial(folder):
    butuh = {(jenis, k["name"]) for _, n in semua_node(folder) for jenis, k in (n.get("credentials") or {}).items()}
    for jenis, nama in sorted(butuh):
        print(f"{jenis}\t{nama}")
    return 0


def webhook(folder, env):
    for wid, n in semua_node(folder, env):
        if n["type"] == "n8n-nodes-base.webhook" and not n.get("disabled"):
            print(f"{wid}\t{n['parameters'].get('httpMethod', 'GET')}\t{n['parameters']['path']}")
    return 0


PERINTAH = {"banding": (banding, 2), "ekspor": (ekspor, 3), "rencana": (rencana, 2),
            "kredensial": (kredensial, 1), "webhook": (webhook, 2)}


def main(argv):
    if not argv or argv[0] not in PERINTAH or len(argv) - 1 != PERINTAH[argv[0]][1]:
        print(__doc__, file=sys.stderr)
        return 2
    try:
        return PERINTAH[argv[0]][0](*argv[1:])
    except (OSError, ValueError, KeyError, TypeError) as galat:
        # Hanya jenis galatnya: pesannya bisa memuat potongan isi workflow.
        print(f"GAGAL: workflow-alat {argv[0]}: {type(galat).__name__}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
