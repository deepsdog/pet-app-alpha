#!/usr/bin/env python3
"""Bangun pola regex kata kasar dari daftar.json.

Pola yang dihasilkan hanya memakai sintaks yang sama di RE2 (Firestore rules),
JavaScript/Dart RegExp, dan regex PostgreSQL (ARE): kelas karakter, +, ?, {m,n},
alternatif, grup. Tanpa backslash. Teks WAJIB di-lowercase dulu sebelum dicocokkan.

Keluaran (stdout atau --out file JSON): {"versi", "teks", "nama", "nama_tanpa_hewan",
"nama_bagian", "teks_bagian"} (bagian = pola yang sama dipecah per <= 4000 karakter untuk Firestore rules).
  teks             = substring + kata + frasa        (teks bebas)
  nama             = teks + khusus_nama              (username, nama tampilan, nama grup)
  nama_tanpa_hewan = sama dengan teks                (Kumpaw: anjing/babi/monyet wajar)
"""
import json, sys, os, re

HERE = os.path.dirname(os.path.abspath(__file__))
LEET = {
    'a': 'a4@', 'b': 'b8', 'e': 'e3', 'g': 'g9', 'i': 'i1!|', 'l': 'l1|',
    'o': 'o0', 's': 's5$', 't': 't7', 'u': 'uv', 'z': 'z2',
}
SEP = '[^a-z0-9 ]?'          # satu tanda baca di antara huruf: k.o.n.t.o.l, f*ck
SPACED = '[^a-z0-9]{1,3}'    # huruf dipisah spasi semua: k o n t o l
L, R = '(^|[^a-z])', '([^a-z]|$)'
MAX_PART = 4000  # batas Firestore rules 4096, dikurangi pembungkus (?s).*( ).*


def cls(ch):
    s = LEET.get(ch, ch)
    return '[' + s + ']' if len(s) > 1 else s


def collapse(w):
    return re.sub(r'(.)\1+', r'\1', w.lower())


def compact(w):
    return SEP.join(cls(c) + '+' for c in collapse(w))


def spaced(w):
    return SPACED.join(cls(c) for c in collapse(w))


def build(d, with_names, parts=False):
    alts = []
    for w in d['substring']:
        alts.append(compact(w))
        if len(w) >= 4:
            alts.append(L + spaced(w) + R)
    words = list(d['kata']) + (list(d['khusus_nama']) if with_names else [])
    for w in words:
        alts.append(L + compact(w) + R)
        if len(w) >= 4:
            alts.append(L + spaced(w) + R)
    for ph in d['frasa']:
        alts.append(L + '[^a-z0-9]+'.join(compact(w) for w in ph) + R)
    if not parts:
        return '(' + '|'.join(alts) + ')'
    # Firestore rules menolak regex > 4096 karakter: pecah jadi beberapa bagian.
    out, cur = [], []
    for a in alts:
        if cur and len('|'.join(cur + [a])) > MAX_PART:
            out.append('(' + '|'.join(cur) + ')'); cur = []
        cur.append(a)
    out.append('(' + '|'.join(cur) + ')')
    return out


def main():
    d = json.load(open(os.path.join(HERE, 'daftar.json')))
    out = {'versi': d['versi'], 'teks': build(d, False), 'nama': build(d, True)}
    out['nama_tanpa_hewan'] = out['teks']
    out['nama_bagian'] = build(d, True, parts=True)
    out['teks_bagian'] = build(d, False, parts=True)
    assert '\\' not in out['nama']
    # Uji cepat dengan re Python (perilaku sama untuk sintaks yang dipakai).
    t, n = re.compile(out['teks']), re.compile(out['nama'])
    bad = [s for s in d['uji_harus_lolos'] if n.search(s.lower())]
    bad += [s for s in d['uji_teks_lolos'] if t.search(s.lower())]
    miss = [s for s in d['uji_harus_ditolak'] if not t.search(s.lower())]
    miss += [s for s in d['uji_nama_ditolak'] if not n.search(s.lower())]
    for k in ('nama', 'teks'):
        ps = [re.compile(x) for x in out[k + '_bagian']]
        whole = re.compile(out[k])
        for x in d['uji_harus_lolos'] + d['uji_harus_ditolak'] + d['uji_nama_ditolak'] + d['uji_teks_lolos']:
            assert bool(whole.search(x.lower())) == any(q.search(x.lower()) for q in ps), (k, x)
    if bad or miss:
        sys.exit(f'GAGAL uji: salah blok={bad} lolos={miss}')
    js = json.dumps(out, ensure_ascii=False, indent=1)
    if len(sys.argv) > 2 and sys.argv[1] == '--out':
        open(sys.argv[2], 'w').write(js + '\n')
    else:
        print(js)


if __name__ == '__main__':
    main()
