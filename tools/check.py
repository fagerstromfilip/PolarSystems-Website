#!/usr/bin/env python3
"""Check ./build: internal links and fragments, one h1/title/canonical per page,
no leftover placeholders, no .html URLs, no inline styles or scripts, allowed external links only."""
import re, subprocess, sys
from html.parser import HTMLParser
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CLONE = Path.home() / "Projekt/_publish/PolarSystems"  # public repo clone, used read-only
DOCS = len(sys.argv) > 1 and sys.argv[1] == "docs"   # check docs-site/build instead of build
B = ROOT / ("docs-site/build" if DOCS else "build")
EXTERNAL = re.compile(r"^(mailto:(contact|support)@polarsystems\.net(\?subject=[^&]*&body=[^&]*)?"
                      r"|https://discord\.gg/JUjhp4tD4j"
                      r"|https://github\.com/fagerstromfilip/PolarSystems(/issues|/releases|/blob/rawhide/CHANGELOG\.md)?"
                      r"|https://docs(-testing)?\.polarsystems\.net/"
                      r"|https://get(-testing)?\.polarsystems\.net/(install\.sh|install\.ps1|SHA256SUMS)"
                      r"|https://www(-testing)?\.polarsystems\.net/(privacy|security|download|contact)?"
                      r"|https://www\.imy\.se/|https://discord\.com/developers/applications|https://keepachangelog\.com/en/1\.1\.0/|https://semver\.org/"
                      r"|https://github\.com/fagerstromfilip/PolarSystems/blob/rawhide/[\w./-]+)$")


class Page(HTMLParser):
    def __init__(self):
        super().__init__()
        self.ids, self.links, self.h1, self.titles, self.canon, self.bad = set(), [], 0, 0, [], []

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if "id" in a: self.ids.add(a["id"])
        if "style" in a: self.bad.append(f"inline style on <{tag}>")
        if tag in ("style", "script") and not (tag == "script" and (a.get("src", "").startswith("/static/") or a.get("type") == "application/ld+json")):
            self.bad.append(f"<{tag}> block")
        if tag == "h1": self.h1 += 1
        if tag == "svg": self.in_svg = True
        if tag == "title" and not getattr(self, "in_svg", False): self.titles += 1
        if tag == "link" and a.get("rel") == "canonical": self.canon.append(a["href"])
        if tag == "link" and a.get("rel") == "canonical": return
        self.links += [a[k] for k in ("href", "src") if a.get(k)]

    def handle_endtag(self, tag):
        if tag == "svg": self.in_svg = False


def target(path):
    path = path.split("?")[0]
    if path == "/": return B / "index.html"
    f = B / path.lstrip("/")
    if path.endswith("/"): return f / "index.html"
    return f if f.suffix else f.with_suffix(".html")


errors, pages = [], {}
errors += [f"forbidden name in file path {f.relative_to(B)}" for f in B.rglob("*") if "polarcraft" in str(f).lower()]
for extra in ("sitemap.xml", "search-index.json"):
    if (B / extra).exists() and "polarcraft" in (B / extra).read_text().lower(): errors.append(f"{extra}: forbidden name")
    if (B / extra).exists() and "{{" in (B / extra).read_text(): errors.append(f"{extra}: leftover placeholder")
for f in sorted(B.rglob("*.html")):
    name = f.relative_to(B).as_posix()
    p = Page(); text = f.read_text(); p.feed(text); pages[name] = p
    if "{{" in text: errors.append(f"{name}: leftover placeholder")
    if "/theme?" in text or re.search(r"account(-testing)?\.polarsystems\.net/theme", text): errors.append(f"{name}: theme link to the account host")
    if text.count("data-theme-set=") != 3 or '<p class="theme-switch" hidden>' not in text: errors.append(f"{name}: footer theme buttons missing")
    if "polarcraft" in text.lower() or ("sergeant" + "polarbear") in text.lower(): errors.append(f"{name}: forbidden name")
    if p.h1 != 1: errors.append(f"{name}: {p.h1} h1 elements")
    if p.titles != 1: errors.append(f"{name}: {p.titles} titles")
    if len(p.canon) != 1 or (".html" in p.canon[0] and not DOCS): errors.append(f"{name}: canonical {p.canon}")
    errors += [f"{name}: {b}" for b in p.bad]
for name, p in pages.items():
    for link in p.links:
        if link.startswith("#"):
            if link[1:] not in p.ids: errors.append(f"{name}: missing fragment {link}")
        elif not re.match(r"^[a-z]+:", link):
            path, _, frag = link.partition("#")
            if path.endswith(".html") and not DOCS: errors.append(f"{name}: .html link {link}")
            if not path.startswith("/"):  # relative link (docs content)
                path = "/" + (Path(name).parent / path).as_posix() + ("/" if path.endswith("/") else "")
                path = re.sub(r"[^/]+/\.\./", "", path.replace("/./", "/")).replace("//", "/")
                while "/../" in path: path = re.sub(r"[^/]+/\.\./", "", path, count=1)
            t = target(path)
            key = t.relative_to(B).as_posix() if t.exists() else ""
            if not t.exists(): errors.append(f"{name}: broken link {link}")
            elif frag and frag not in pages.get(key, Page()).ids: errors.append(f"{name}: missing fragment {link}")
        elif re.match(r"https://docs(-testing)?\.polarsystems\.net/.", link):  # deep link into the docs site
            path, _, frag = re.sub(r"^https://[^/]+", "", link).partition("#")
            f = ROOT / "docs-site/build" / path.lstrip("/")
            if path.endswith("/"): f = f / "index.html"
            if not f.is_file(): errors.append(f"{name}: broken docs link {link}")
            elif frag:
                d = Page(); d.feed(f.read_text())
                if frag not in d.ids: errors.append(f"{name}: missing docs fragment {link}")
        elif m := re.match(r"https://github\.com/fagerstromfilip/PolarSystems/(?:blob|tree)/([^/]+)/([^#?]+)", link):
            # verify against the public clone (read-only)
            ok = subprocess.run(["git", "-C", str(CLONE), "cat-file", "-e", f"{m.group(1)}:{m.group(2)}"],
                                capture_output=True).returncode == 0
            if not ok: errors.append(f"{name}: not in public repo {link}")
        elif not EXTERNAL.match(link.replace("&amp;", "&")):
            errors.append(f"{name}: unexpected external link {link}")
if not DOCS:  # contact page: a real form posting to the ops/contact backend, plus a plain mailto fallback
    c = (B / "contact.html").read_text()
    for need in ('<form class="cform" id="cform" method="post" action="/contact/send"', 'name="email" type="email" required', 'name="subject" type="text" required maxlength="120"',
                 'name="message" rows="9" required maxlength="5000"', 'name="version" type="text" maxlength="40"', '>Describe the problem<', 'name="topic" value="question" required',
                 '<p class="hp" aria-hidden="true"><label for="cf-website">Leave empty</label>', 'name="website" type="text" tabindex="-1" autocomplete="off"',
                 'href="mailto:support@polarsystems.net"', 'href="mailto:contact@polarsystems.net"', "no-reply@polarsystems.net", 'href="/security"', ">Write to support</button>", "<h1>Write to support</h1>",
                 *(f'name="topic" value="{v}"' for v in ("question", "bug", "feature", "security", "other")),
                 *(f'name="products" value="{v}"' for v in ("polarbot", "polarmanager", "polarscript", "polarbridge", "polarinstall", "polarapi", "website", "other"))):
        if need not in c: errors.append(f"contact.html: missing {need}")
    if c.count('name="topic"') != 5 or c.count('name="products"') != 8: errors.append("contact.html: wrong number of topic or product inputs")
    sm = (B / "sitemap.xml").read_text()
    for sub, h1 in (("sent", "Message sent"), ("failed", "Could not send")):
        f = B / "contact" / f"{sub}.html"
        if not f.exists() or f"<h1>{h1}</h1>" not in f.read_text() or 'content="noindex"' not in f.read_text(): errors.append(f"contact/{sub}: missing, wrong h1 or not noindex")
        if f"/contact/{sub}<" in sm: errors.append(f"sitemap lists /contact/{sub}")
    for path, must in (("feedback", "<!--PS-FEEDBACK-->"), ("feedback/sent", "<h1>Thank you</h1>"), ("feedback/failed", "<h1>Feedback not sent</h1>")):
        f = B / f"{path}.html"  # ticket feedback links: the backend fills the marker; all noindex, none in the sitemap
        if not f.exists() or must not in f.read_text() or 'content="noindex"' not in f.read_text(): errors.append(f"{path}: missing, wrong content or not noindex")
        if f"/{path}<" in sm: errors.append(f"sitemap lists /{path}")
    for name, text in ((n, (B / n).read_text()) for n in pages):
        if not re.search(r'<a href="/contact"[^>]*>Contact</a>', text) and name != "404.html": errors.append(f"{name}: no Contact link")
        if re.search(r"filip\.?\w*@", text, re.I): errors.append(f"{name}: personal address")
seen = {}  # titles and descriptions: unique per canonical URL, descriptions full sentences of a sane length
for f in sorted(B.rglob("*.html")):
    text = f.read_text(); name = f.relative_to(B).as_posix()
    canon = re.search(r'rel="canonical" href="([^"]+)"', text)[1]
    for kind, rx in (("title", r"<title>(.*?)</title>"), ("description", r'name="description" content="([^"]*)"')):
        v = re.search(rx, text)[1]
        if seen.setdefault((kind, v), canon) != canon: errors.append(f"{name}: duplicate {kind}")
        if kind == "description" and (v.endswith("…") or not 90 <= len(v) <= 160): errors.append(f"{name}: description length {len(v)} or cut")
        if kind == "title" and len(v) > 70: errors.append(f"{name}: title too long ({len(v)})")
sitemap = (B / "sitemap.xml").read_text()
if ".html" in sitemap and not DOCS: errors.append("sitemap.xml contains .html")
for need in ("robots.txt", "404.html", *(("search-index.json",) if DOCS else ()), "static/favicon.svg", "static/favicon-32.png", "static/apple-touch-icon.png"):
    if not (B / need).exists(): errors.append(f"missing {need}")
print("\n".join(errors) or f"OK: {len(pages)} pages, {sum(len(p.links) for p in pages.values())} links checked")
sys.exit(1 if errors else 0)
