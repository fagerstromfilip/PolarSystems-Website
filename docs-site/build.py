#!/usr/bin/env python3
"""Build the docs site into docs-site/build. POLAR_TESTING=1 selects the testing hosts.
POLAR_DOCS_NO_FORM=1 drops the /search form (no polarweb behind this host).
Shares the stylesheet, fonts, icons and site.js with the main site (../src)."""
import hashlib, html, json, os, re, shutil, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
OUT = HERE / "build"
sys.path.insert(0, str(ROOT))
from build import HOSTS, font_faces, jsonld, lastmod, sitemap  # noqa: E402  (same hosts and fonts as the main site)

NAV = json.loads((HERE / "nav.json").read_text())


def flat(items):
    for it in items:
        if it.get("path"): yield it
        yield from flat(it.get("children", []))


ORDER = [it for g in NAV for it in flat(g["items"])]


def href(path):
    """One URL per page: the introduction is /, section index pages end in a slash."""
    if path in ("index.html", "introduction.html"): return "/"
    return "/" + (path[:-len("index.html")] if path.endswith("/index.html") else path)


def nav_html(current):
    def li(it):
        if not it.get("path"):
            return f'<li class="draft"><span>{html.escape(it["title"])}</span></li>'
        cur = ' aria-current="page"' if it["path"] == current else ""
        kids = "".join(li(k) for k in it.get("children", []))
        return (f'<li><a href="{href(it["path"])}"{cur}>{html.escape(it["title"])}</a>'
                + (f"<ol>{kids}</ol>" if kids else "") + "</li>")
    out = []
    for g in NAV:
        if g["title"]: out.append(f'<p class="toc-group">{html.escape(g["title"])}</p>')
        out.append("<ol>" + "".join(li(it) for it in g["items"]) + "</ol>")
    return "\n".join(out)


def onpage(body):
    heads = re.findall(r'<h2 id="([^"]+)">(.*?)</h2>', body, re.S)
    if len(heads) < 2: return ""
    links = "".join(f'<li><a href="#{i}">{re.sub(r"<[^>]+>", "", t)}</a></li>' for i, t in heads)
    return f'<details class="onpage" open><summary>On this page</summary><ol>{links}</ol></details>'


def pager(path):
    if path not in [it["path"] for it in ORDER]: return ""
    i = [it["path"] for it in ORDER].index(path)
    prev = f'<a class="prev" href="{href(ORDER[i-1]["path"])}"><small>Previous</small>{html.escape(ORDER[i-1]["title"])}</a>' if i else "<span></span>"
    nxt = f'<a class="next" href="{href(ORDER[i+1]["path"])}"><small>Next</small>{html.escape(ORDER[i+1]["title"])}</a>' if i + 1 < len(ORDER) else ""
    return f'<nav class="doc-pager" aria-label="Next and previous pages">{prev}{nxt}</nav>'


def text_of(fragment):
    return re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", fragment))).strip()


def main():
    OUT.mkdir(exist_ok=True)
    for old in OUT.iterdir():
        shutil.rmtree(old) if old.is_dir() else old.unlink()
    shutil.copytree(ROOT / "src" / "static", OUT / "static")
    shutil.copy(ROOT / "src" / "static" / "favicon.ico", OUT / "favicon.ico")
    css = font_faces() + (ROOT / "src" / "site.css").read_bytes() + (HERE / "docs.css").read_bytes()
    (OUT / "static" / "site.css").write_bytes(css)
    css_hash = hashlib.sha256(css).hexdigest()[:12]
    js_hash = hashlib.sha256((OUT / "static" / "site.js").read_bytes()).hexdigest()[:12]
    layout = (HERE / "layout.html").read_text()
    if os.environ.get("POLAR_DOCS_NO_FORM") == "1":  # no /search backend on this host: in-browser search only
        form = re.search(r'<form action="/search".*?</form>', layout).group(0)
        layout = layout.replace(form, '<form class="docs-search" role="search"><label for="docs-q">Search the docs</label>'
                                      '<input type="search" name="q" id="docs-q" maxlength="200">'
                                      '<noscript><p>Search needs JavaScript.</p></noscript></form>')
    pages, index = [], []
    for src in sorted((HERE / "content").rglob("*.html")):
        path = src.relative_to(HERE / "content").as_posix()
        meta_block, body = re.match(r"<!--\n(.*?)\n-->\n(.*)", src.read_text(), re.S).groups()
        meta = dict(line.split(": ", 1) for line in meta_block.splitlines())
        pages.append((path, meta, body.strip(), lastmod(src)))
    intro = next(p for p in pages if p[0] == "introduction.html")
    pages.append(("index.html", *intro[1:]))
    urls = []
    for path, meta, body, mod in pages:
        url = HOSTS["DOCS"] + href(path)
        # Point links at the one URL of each page (see href).
        body = re.sub(r'href="(/?)introduction\.html', r'href="/', body)
        body = re.sub(r'href="([^"#:]*/)?index\.html', lambda m: f'href="{m[1] or "./"}', body)
        title = meta["title"] + (" — PolarSystems docs" if len(meta["title"]) <= 44 else " — Docs")
        page = layout
        for key, val in (("CONTENT", body), ("NAV", nav_html(path)), ("ONPAGE", onpage(body)),
                         ("PAGER", pager(path)), ("TITLE", html.escape(title)),
                         ("JSONLD", jsonld({"@context": "https://schema.org", "@type": "WebSite", "name": "PolarSystems docs",
                                            "url": HOSTS["DOCS"] + "/", "inLanguage": "en"}) if path == "index.html" else ""),
                         ("DESCRIPTION", html.escape(meta["description"], quote=True)), ("URL", url),
                         ("CSS_HASH", css_hash), ("JS_HASH", js_hash),
                         ("ROBOTS", '<meta name="robots" content="noindex">\n' if path == "404.html" else "")):
            page = page.replace("{{%s}}" % key, val)
        for k, v in HOSTS.items():
            page = page.replace("{{%s_URL}}" % k, v)
        (OUT / path).parent.mkdir(parents=True, exist_ok=True)
        (OUT / path).write_text(page)
        if path not in ("index.html", "404.html"):
            urls.append((path, url, mod))
            heads = [text_of(h) for h in re.findall(r"<h[1-3][^>]*>(.*?)</h[1-3]>", body, re.S)]
            entry = json.dumps({"path": path, "title": meta["title"], "headings": heads, "text": text_of(body)}, ensure_ascii=False)
            for k, v in HOSTS.items():  # same placeholder substitution as the pages
                entry = entry.replace("{{%s_URL}}" % k, v)
            index.append(json.loads(entry))
    order = {it["path"]: n for n, it in enumerate(ORDER)}
    index.sort(key=lambda e: order.get(e["path"], 999))
    (OUT / "search-index.json").write_text(json.dumps(index, ensure_ascii=False, separators=(",", ":")))
    urls.sort(key=lambda u: order.get(u[0], 999))
    (OUT / "sitemap.xml").write_text(sitemap([u[1:] for u in urls]))
    # Search results (/search) are thin, endless URLs: keep crawlers out.
    (OUT / "robots.txt").write_text(f"User-agent: *\nDisallow: /search\nAllow: /\n\nSitemap: {HOSTS['DOCS']}/sitemap.xml\n")
    print(f"built {len(pages)} docs pages, css v={css_hash}, hosts={HOSTS['DOCS']}")


if __name__ == "__main__":
    main()
