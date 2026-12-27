#!/usr/bin/env python3
"""Builds Kumpaw's policies from legal/*.md.

Outputs (both committed, so CI and the app need no extra step):
  assets/legal/<slug>.md          read inside the app (offline)
  branding/web/legal/<slug>.html  published with the web app on GitHub Pages
  branding/web/legal/index.html   list of all policies

Usage: python3 tool/build_legal.py [--check]
  --check  exit 1 if the outputs are not up to date (used by CI).
"""
import html
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "legal"
APP_OUT = ROOT / "assets" / "legal"
WEB_OUT = ROOT / "branding" / "web" / "legal"

# Same order and titles as lib/config/legal.dart.
DOCS = [
    ("privacy", "Kebijakan Privasi"),
    ("terms", "Syarat & Ketentuan"),
    ("community", "Pedoman Komunitas"),
    ("merchant", "Ketentuan Merchant"),
    ("promotions", "Kebijakan Promo & Sponsor"),
    ("payments", "Pembayaran, Pembatalan & Refund"),
    ("delete-account", "Hapus Akun"),
    ("child-safety", "Standar Keselamatan Anak"),
]
DOCS_EN = [
    ("privacy", "Privacy Policy"),
    ("terms", "Terms & Conditions"),
    ("community", "Community Guidelines"),
    ("merchant", "Merchant Terms"),
    ("promotions", "Promo & Sponsorship Policy"),
    ("payments", "Payments, Cancellations & Refunds"),
    ("delete-account", "Delete Account"),
    ("child-safety", "Child Safety Standards"),
]
MISSING = "[belum diisi]"
MONTHS_EN = {
    "Januari": "January", "Februari": "February", "Maret": "March",
    "April": "April", "Mei": "May", "Juni": "June", "Juli": "July",
    "Agustus": "August", "September": "September", "Oktober": "October",
    "November": "November", "Desember": "December",
}


def entity_en(entity):
    """English copies (legal/en/*.md) get the effective date in English."""
    out = dict(entity)
    date = str(out.get("TANGGAL_BERLAKU", ""))
    for idn, eng in MONTHS_EN.items():
        date = date.replace(idn, eng)
    out["TANGGAL_BERLAKU"] = date
    return out


def fill(text, entity):
    def sub(m):
        v = str(entity.get(m.group(1), "")).strip()
        return v or MISSING

    return re.sub(r"\{\{([A-Z_]+)\}\}", sub, text)


def inline(s):
    s = html.escape(s, quote=False)
    s = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", s)

    def link(m):
        label, target = m.group(1), m.group(2)
        if re.fullmatch(r"[a-z]+", target):
            target = f"{target}.html"
        return f'<a href="{html.escape(target)}">{label}</a>'

    return re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", link, s)


def to_html(md):
    out, para, lst, table = [], [], None, []

    def flush():
        nonlocal para, lst, table
        if para:
            out.append("<p>" + "<br>".join(inline(p) for p in para) + "</p>")
            para = []
        if lst:
            tag, items = lst
            out.append(f"<{tag}>" + "".join(f"<li>{inline(i)}</li>" for i in items) + f"</{tag}>")
            lst = None
        if table:
            rows = [r for r in table if not re.fullmatch(r"\|[\s\-|]+\|", r)]
            cells = [[c.strip() for c in r.strip("|").split("|")] for r in rows]
            head = "".join(f"<th>{inline(c)}</th>" for c in cells[0])
            body = "".join(
                "<tr>" + "".join(f"<td>{inline(c)}</td>" for c in r) + "</tr>" for r in cells[1:]
            )
            out.append(f'<div class="t"><table><thead><tr>{head}</tr></thead><tbody>{body}</tbody></table></div>')
            table = []

    for raw in md.splitlines():
        line = raw.rstrip()
        stripped = line.strip()
        if not stripped:
            flush()
            continue
        m = re.match(r"(#{1,3}) (.+)", stripped)
        if m:
            flush()
            n = len(m.group(1))
            out.append(f"<h{n}>{inline(m.group(2))}</h{n}>")
            continue
        if stripped.startswith("|"):
            if para or lst:
                flush()
            table.append(stripped)
            continue
        m = re.match(r"(- |\d+\. )(.+)", stripped)
        if m:
            tag = "ul" if m.group(1) == "- " else "ol"
            if para or table:
                flush()
            if lst and lst[0] != tag:
                flush()
            if not lst:
                lst = (tag, [])
            lst[1].append(m.group(2))
            continue
        if lst and raw.startswith("    "):
            lst[1][-1] += " " + stripped
            continue
        if lst or table:
            flush()
        para.append(stripped)
    flush()
    return "\n".join(out)


PAGE = """<!DOCTYPE html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title} · Kumpaw</title>
<link rel="icon" href="{up}favicon.png">
<style>
:root {{ --ink:#4e2d17; --soft:#7a5a44; --coral:#f28c38; --teal:#a94e0b; --cream:#fff7e4; --line:#f1dcb5; }}
* {{ box-sizing:border-box; }}
body {{ margin:0; background:var(--cream); color:var(--ink);
  font:17px/1.65 Nunito, "Segoe UI", Roboto, system-ui, -apple-system, sans-serif; }}
header {{ background:#fff; border-bottom:1px solid var(--line); }}
header .w {{ display:flex; align-items:center; gap:12px; padding:12px 20px; }}
header img {{ width:40px; height:40px; border-radius:12px; }}
header a {{ color:var(--ink); text-decoration:none; font-weight:800; font-size:20px; }}
.w {{ max-width:760px; margin:0 auto; padding:24px 20px 64px; }}
h1 {{ font-size:30px; line-height:1.25; margin:8px 0 4px; }}
h2 {{ font-size:21px; margin:32px 0 8px; }}
h3 {{ font-size:18px; margin:24px 0 6px; }}
a {{ color:var(--teal); }}
.t {{ overflow-x:auto; }}
table {{ border-collapse:collapse; width:100%; background:#fff; border-radius:12px; font-size:15px; }}
th, td {{ border:1px solid var(--line); padding:8px 10px; text-align:left; vertical-align:top; }}
th {{ background:#fff0c7; }}
nav.docs {{ margin-top:40px; padding-top:16px; border-top:1px solid var(--line); font-size:15px; color:var(--soft); }}
nav.docs a {{ margin-right:14px; white-space:nowrap; }}
ul.list {{ list-style:none; padding:0; }}
ul.list li {{ background:#fff; border:1px solid var(--line); border-radius:16px; margin:10px 0; }}
ul.list a {{ display:block; padding:14px 18px; color:var(--ink); text-decoration:none; font-weight:700; }}
</style>
</head>
<body>
<header><div class="w" style="padding-top:12px;padding-bottom:12px"><img src="{up}icons/Icon-192.png" alt=""><a href="{up}">Kumpaw</a></div></header>
<main class="w">
{body}
<nav class="docs">{nav}</nav>
</main>
</body>
</html>
"""


def build():
    entity = json.loads((SRC / "entity.json").read_text(encoding="utf-8"))
    files = {}
    nav = " ".join(f'<a href="{s}.html">{html.escape(t)}</a>' for s, t in DOCS)
    for slug, title in DOCS:
        md = fill((SRC / f"{slug}.md").read_text(encoding="utf-8"), entity)
        files[APP_OUT / f"{slug}.md"] = md
        files[WEB_OUT / f"{slug}.html"] = PAGE.format(
            title=html.escape(title), body=to_html(md), nav=nav, lang="id", up="../"
        )
    # English translations (app language English). Indonesian prevails.
    ent_en = entity_en(entity)
    nav_en = " ".join(f'<a href="{s}.html">{html.escape(t)}</a>' for s, t in DOCS_EN)
    for slug, title in DOCS_EN:
        md = fill((SRC / "en" / f"{slug}.md").read_text(encoding="utf-8"), ent_en)
        files[APP_OUT / "en" / f"{slug}.md"] = md
        files[WEB_OUT / "en" / f"{slug}.html"] = PAGE.format(
            title=html.escape(title), body=to_html(md), nav=nav_en, lang="en", up="../../"
        )
    items_en = "".join(f'<li><a href="{s}.html">{html.escape(t)}</a></li>' for s, t in DOCS_EN)
    files[WEB_OUT / "en" / "index.html"] = PAGE.format(
        title="Policies",
        body=f"<h1>Kumpaw Policies</h1><p>Version {html.escape(str(ent_en.get('VERSI', '')))}, "
        f"effective from {html.escape(str(ent_en.get('TANGGAL_BERLAKU', '')))}. "
        "English translation; the Indonesian version prevails.</p>"
        f"<ul class=\"list\">{items_en}</ul>",
        nav="",
        lang="en",
        up="../../",
    )
    items = "".join(f'<li><a href="{s}.html">{html.escape(t)}</a></li>' for s, t in DOCS)
    files[WEB_OUT / "index.html"] = PAGE.format(
        lang="id",
        up="../",
        title="Kebijakan",
        body=f"<h1>Kebijakan Kumpaw</h1><p>Versi {html.escape(str(entity.get('VERSI', '')))}, "
        f"berlaku sejak {html.escape(str(entity.get('TANGGAL_BERLAKU', '')))}.</p><ul class=\"list\">{items}</ul>",
        nav="",
    )
    return files


def main():
    check = "--check" in sys.argv
    stale = []
    for path, content in build().items():
        if path.exists() and path.read_text(encoding="utf-8") == content:
            continue
        if check:
            stale.append(str(path.relative_to(ROOT)))
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content, encoding="utf-8")
            print("wrote", path.relative_to(ROOT))
    if stale:
        print("Out of date (run python3 tool/build_legal.py):", *stale, sep="\n  ")
        sys.exit(1)


if __name__ == "__main__":
    main()
