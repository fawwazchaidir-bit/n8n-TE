#!/usr/bin/env python3
"""Membandingkan dan menyaring workflow n8n (paket F0-9).

Dipakai import-workflows.sh, export-workflows.sh, dan cek-drift.sh. Isi instance n8n
dibaca dari stdin (hasil kueri di lib-workflows.sh), tidak pernah lewat berkas.

  banding <folder_workflows> <env>                 selisih antara instance dan folder
  ekspor <folder_dasar> <folder_main> <keluaran>   tulis workflow yang diubah di editor
  rencana <folder_workflows> <env>                 per workflow, urut manifest, dipisah TAB:
                                                   id berkas perlu_impor harus_aktif
                                                   sekarang_aktif diarsipkan (ya/tidak)
  kredensial <folder_workflows>                    "jenis<TAB>nama" yang dibutuhkan
  webhook <folder_workflows> <env>                 "id<TAB>metode<TAB>jalur" webhook yang harus terdaftar

Kode keluar: 0 beres, 1 ada selisih, 3 ada yang ditahan, 2 galat.
"""
import copy
import json
import os
import re
import sys

POLA_SENSITIF = (
    ("token bot Telegram", re.compile(r"\d{6,12}:[A-Za-z0-9_-]{30,}")),
    ("kunci privat", re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----")),
    ("token JWT", re.compile(r"eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}")),
    ("token Bearer", re.compile(r"(?i)bearer\s+(?!\{)[A-Za-z0-9._~+/=-]{20,}")),
    ("kunci 64 heksa", re.compile(r"(?<![0-9A-Fa-f])[0-9A-Fa-f]{64}(?![0-9A-Fa-f])")),
    ("key ID klien", re.compile(r"intk_[0-9a-f]{20}")),
    ("chat ID Telegram", re.compile(r"-100\d{9,11}(?!\d)")),
    ("alamat email", re.compile(
        r"[A-Za-z0-9._%+-]+@(?![A-Za-z0-9.-]*(?:example\.(?:com|org|net)|\.invalid|\.test)\b)"
        r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}")),
    ("nomor HP", re.compile(r"(?<![\w.])(?:\+?62|0)[ -]?8\d(?:[ .-]?\d){6,11}(?!\w)")),
    ("alamat IP", re.compile(
        r"(?<![\d.])(?!(?:10|127)\.|192\.168\.|172\.(?:1[6-9]|2\d|3[01])\.|192\.0\.2\.|"
        r"198\.51\.100\.|203\.0\.113\.|0\.0\.0\.0|255\.)(?:\d{1,3}\.){3}\d{1,3}(?![\d.])")),
)
UUID = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
NAMA_AMAN = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,80}")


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


def temuan(nilai, di="workflow"):
    """(jenis, nilai, tempat) untuk setiap potongan yang tampak rahasia atau data pribadi."""
    if isinstance(nilai, dict):
        di = f"node \"{nilai['name']}\"" if "type" in nilai and "name" in nilai else di
        for k, v in nilai.items():
            yield from temuan(k, di)
            yield from temuan(v, di)
    elif isinstance(nilai, list):
        for v in nilai:
            yield from temuan(v, di)
    elif isinstance(nilai, (str, int)) and not isinstance(nilai, bool):
        teks = UUID.sub(" ", str(nilai))
        for jenis, pola in POLA_SENSITIF:
            for cocok in pola.finditer(teks):
                yield jenis, cocok.group(0), di


def baca_instance():
    data = json.load(sys.stdin)
    if not isinstance(data, list):
        raise ValueError("isi instance bukan daftar")
    return {w["id"]: w for w in data}


def beda_isi(w, repo):
    """Kenapa isi workflow di n8n tidak sama dengan repo (tanpa status aktif)."""
    masalah = []
    if isi_sebanding(w) != isi_sebanding(repo):
        masalah.append("isi di editor berbeda")
    terbit = w.get("terbit")
    if terbit is not None:
        # Yang benar-benar berjalan: node dan sambungan versi terbit.
        jalan = dict(repo, nodes=terbit.get("nodes"), connections=terbit.get("connections"))
        if isi_sebanding(jalan) != isi_sebanding(repo):
            masalah.append("versi yang berjalan berbeda")
    if w.get("pinData"):
        masalah.append("ada data tersemat (pinData)")
    return masalah


def banding(folder, env):
    instance = baca_instance()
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
        masalah = beda_isi(w, repo)
        harus_aktif = bool(m["aktif"][env])
        if harus_aktif != (w.get("terbit") is not None):
            masalah.append("seharusnya aktif" if harus_aktif else "seharusnya mati")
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
    instance = baca_instance()
    peta_dasar = {m["id"]: m["berkas"] for m in manifest(dasar)}
    peta_utama = {m["id"]: m["berkas"] for m in manifest(utama)}
    publik = set()
    for folder, peta in ((dasar, peta_dasar), (utama, peta_utama)):
        for berkas in peta.values():
            publik.update(t[1] for t in temuan(baca_json(os.path.join(folder, berkas))))

    ditulis, ditahan = 0, 0
    for wid, w in sorted(instance.items()):
        berkas = peta_dasar.get(wid) or peta_utama.get(wid)
        baru = berkas is None
        if w.get("arsip"):
            if not baru:
                print(f"CATATAN {wid} diarsipkan di editor; tidak diekspor.")
            continue
        acuan = None
        if not baru:
            folder = dasar if wid in peta_dasar else utama
            acuan = baca_json(os.path.join(folder, berkas))
            if isi_sebanding(w) == isi_sebanding(acuan):
                continue
        hasil = urut_seperti(bersih(w), acuan)
        bocor = sorted({(jenis, di) for jenis, nilai, di in temuan(hasil) if nilai not in publik})
        label = wid if baru else berkas[:-5]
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
            if not NAMA_AMAN.fullmatch(nama) or f"{nama}.json" in set(peta_utama.values()):
                nama = f"baru-{ditulis + 1}"
            berkas = f"{nama}.json"
            print(f"BARU    {berkas} (belum ada di manifest.json)")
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


def tanpa_id_kredensial(w):
    """n8n tidak mengisi ID kalau kredensialnya belum ada saat impor; publish lalu gagal."""
    return any(not (isinstance(k, dict) and k.get("id"))
               for n in w.get("nodes") or [] if not n.get("disabled")
               for k in (n.get("credentials") or {}).values())


def rencana(folder, env):
    instance = baca_instance()
    ya = {True: "ya", False: "tidak"}
    for m in manifest(folder):
        w = instance.get(m["id"])
        impor = w is None or bool(beda_isi(w, baca_json(os.path.join(folder, m["berkas"])))) \
            or tanpa_id_kredensial(w)
        print("\t".join((m["id"], m["berkas"], ya[impor], ya[bool(m["aktif"][env])],
                         ya[bool(w and w.get("terbit") is not None)], ya[bool(w and w.get("arsip"))])))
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
