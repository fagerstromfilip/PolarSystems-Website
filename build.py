#!/usr/bin/env python3
"""Build the static site into ./build. POLAR_TESTING=1 selects the testing hosts."""
import hashlib, json, os, re, shutil, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
POLARBOT_VERSION = "0.4.0"
SRC, OUT = ROOT / "src", ROOT / "build"
sys.path.insert(0, str(ROOT / "tools"))
import ridges  # noqa: E402

env = "-testing" if os.environ.get("POLAR_TESTING") == "1" else ""
HOSTS = {k: f"https://{k.lower()}{env}.polarsystems.net" for k in ("WWW", "ACCOUNT", "DOCS", "GET")}


# Self-hosted OFL fonts: a face is emitted only if its file is in src/static/fonts.
FONTS = (("newsreader.woff2", "Newsreader", "200 800", "normal"),
         ("newsreader-italic.woff2", "Newsreader", "200 800", "italic"),
         ("familjen-grotesk.woff2", "Familjen Grotesk", "400 700", "normal"),
         ("plex-sans.woff2", "IBM Plex Sans", "100 700", "normal"),
         ("plex-sans-italic.woff2", "IBM Plex Sans", "100 700", "italic"),
         ("plex-mono-400.woff2", "IBM Plex Mono", "400", "normal"),
         ("plex-mono-600.woff2", "IBM Plex Mono", "600", "normal"))


PRELOAD_HOME = '<link rel="preload" href="/static/fonts/newsreader.woff2" as="font" type="font/woff2" crossorigin>\n'


def font_faces():
    return "".join(
        f'@font-face {{ font-family: "{fam}"; src: url(/static/fonts/{f}) format("woff2"); '
        f'font-weight: {w}; font-style: {st}; font-display: swap; }}\n'
        for f, fam, w, st in FONTS if (SRC / "static" / "fonts" / f).exists()).encode()


def lastmod(src):
    """Date of the last commit that touched src (today's date if it is not committed yet)."""
    out = subprocess.run(["git", "log", "-1", "--format=%cs", "--", str(src)], cwd=ROOT, capture_output=True, text=True).stdout.strip()
    return out or __import__("datetime").date.today().isoformat()


def sitemap(urls):
    return ('<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
            + "".join(f"<url><loc>{u}</loc><lastmod>{d}</lastmod></url>\n" for u, d in urls) + "</urlset>\n")


def jsonld(data):
    return '<script type="application/ld+json">' + json.dumps(data, ensure_ascii=False).replace("</", "<\\/") + "</script>\n"


def www_jsonld(path):
    """Structured data, only types that are true: the project, its site and PolarBot as free software."""
    org = {"@type": "Organization", "@id": HOSTS["WWW"] + "/#org", "name": "PolarSystems", "url": HOSTS["WWW"] + "/",
           "logo": HOSTS["WWW"] + "/static/icon-512.png",
           "sameAs": ["https://github.com/fagerstromfilip/PolarSystems", "https://discord.gg/JUjhp4tD4j"]}
    if path == "/":
        return jsonld({"@context": "https://schema.org", "@graph": [org, {
            "@type": "WebSite", "@id": HOSTS["WWW"] + "/#site", "url": HOSTS["WWW"] + "/", "name": "PolarSystems",
            "publisher": {"@id": HOSTS["WWW"] + "/#org"}, "inLanguage": "en"}]})
    if path == "/polarbot":
        return jsonld({"@context": "https://schema.org", "@type": "SoftwareApplication", "name": "PolarBot",
                       "applicationCategory": "SecurityApplication", "operatingSystem": "Windows 10, Windows 11, macOS, Linux",
                       "softwareVersion": POLARBOT_VERSION, "license": "https://www.gnu.org/licenses/agpl-3.0.html",
                       "offers": {"@type": "Offer", "price": "0", "priceCurrency": "EUR"},
                       "description": "Discord moderation bot that scores messages 0-100 for scams and spam. Moderators decide.",
                       "url": HOSTS["WWW"] + "/polarbot", "publisher": org})
    return ""


def main():
    OUT.mkdir(exist_ok=True)
    for old in OUT.iterdir():  # keep the directory itself (a preview server may sit in it)
        shutil.rmtree(old) if old.is_dir() else old.unlink()
    shutil.copytree(SRC / "static", OUT / "static")
    shutil.copy(SRC / "static" / "favicon.ico", OUT / "favicon.ico")  # browsers and crawlers ask for /favicon.ico
    css = font_faces() + (SRC / "site.css").read_bytes()
    (OUT / "static" / "site.css").write_bytes(css)
    css_hash = hashlib.sha256(css).hexdigest()[:12]
    js_hash = hashlib.sha256((SRC / "static" / "site.js").read_bytes()).hexdigest()[:12]
    layout = (SRC / "layout.html").read_text()
    urls = []
    for src in sorted((SRC / "pages").rglob("*.html")):
        meta_block, body = re.match(r"<!--\n(.*?)\n-->\n(.*)", src.read_text(), re.S).groups()
        meta = dict(line.split(": ", 1) for line in meta_block.splitlines())
        rel = src.relative_to(SRC / "pages").with_suffix("").as_posix()
        path = "/" if rel == "index" else "/" + rel
        url = HOSTS["WWW"] + path
        html = layout
        for key, val in (("CONTENT", body.strip()), ("TITLE", meta["title"]),
                         ("DESCRIPTION", meta["description"]), ("URL", url),
                         ("CSS_HASH", css_hash), ("JS_HASH", js_hash),
                         ("PRELOAD", PRELOAD_HOME if src.stem == "index" else ""), ("BODY", meta.get("body", "page")), ("JSONLD", www_jsonld(path)), ("RIDGES", ridges.svg()),
                         ("DIAGRAM", (SRC / "partials" / "diagram.svg").read_text().strip()),
                         ("ROBOTS", '<meta name="robots" content="noindex">\n' if rel == "404" or meta.get("robots") == "noindex" else "")):
            html = html.replace("{{%s}}" % key, val)
        html = html.replace(f'<a href="{path}">', f'<a href="{path}" aria-current="page">')
        for k, v in HOSTS.items():
            html = html.replace("{{%s_URL}}" % k, v)
        (OUT / rel).parent.mkdir(parents=True, exist_ok=True)
        (OUT / f"{rel}.html").write_text(html)
        if rel != "404" and meta.get("robots") != "noindex":
            urls.append((url, lastmod(src)))
    urls.sort(key=lambda u: u[0] != HOSTS["WWW"] + "/")  # home first
    (OUT / "sitemap.xml").write_text(sitemap(urls))
    (OUT / "robots.txt").write_text(f"User-agent: *\nAllow: /\n\nSitemap: {HOSTS['WWW']}/sitemap.xml\n")
    print(f"built {len(urls) + 1} pages, css v={css_hash}, hosts={HOSTS['WWW']}")


if __name__ == "__main__":
    main()
