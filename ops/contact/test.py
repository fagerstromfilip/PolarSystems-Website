#!/usr/bin/env python3
"""Local test: service + tiny SMTP sink (socket module). Run: python3 test.py [-v] (-v prints the raw mails)."""
import http.client, importlib.machinery, importlib.util, os, socket, sys, tempfile, threading, urllib.parse

here = os.path.dirname(os.path.abspath(__file__))
fb_page = os.path.join(tempfile.mkdtemp(), "feedback.html")  # stand-in for the built src/pages/feedback.html
open(fb_page, "w").write("<main><!--PS-FEEDBACK--></main>")
os.environ.update(PS_CONTACT_PORT="18792", PS_CONTACT_SMTP_PORT="12525", PS_CONTACT_FEEDBACK_PAGE=fb_page)
spec = importlib.util.spec_from_loader("ps_contact", importlib.machinery.SourceFileLoader("ps_contact", here + "/ps-contact"))
pc = importlib.util.module_from_spec(spec); spec.loader.exec_module(pc)
mails, VERBOSE = [], "-v" in sys.argv


def sink():
    srv = socket.socket(); srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", 12525)); srv.listen(20)
    def serve(c):
        f = c.makefile("rwb"); w = lambda s: (f.write(s.encode() + b"\r\n"), f.flush())
        w("220 sink ESMTP"); env = []
        while True:
            l = f.readline()
            if not l: return
            u = l.decode().strip().upper()
            if u.startswith("EHLO") or u.startswith("HELO"): w("250 sink")
            elif u.startswith(("MAIL", "RCPT")): env.append(l.decode().strip()); w("250 ok")
            elif u == "DATA":
                w("354 go"); data = b""
                while not data.endswith(b"\r\n.\r\n"): data += f.readline()
                assert data.isascii(), "non-ASCII on the wire"; mails.append((env, data[:-5].decode())); env = []; w("250 queued")
            elif u == "QUIT": w("221 bye"); return
            else: w("250 ok")
    while True:
        c, _ = srv.accept(); threading.Thread(target=serve, args=(c,), daemon=True).start()


threading.Thread(target=sink, daemon=True).start()
srv = pc.ThreadingHTTPServer((pc.HOST, pc.PORT), pc.H); threading.Thread(target=srv.serve_forever, daemon=True).start()


def post(ip="198.51.100.7", body=None, raw=None, ctype="application/x-www-form-urlencoded", **kw):
    f = [("email", "visitor@example.org"), ("topic", "bug"), ("products", "polarbot"), ("products", "website"),
         ("version", "1.2.3"), ("subject", "Crash on start"), ("message", "Hello\nit crashes"), ("website", "")]
    f = [(k, v) for k, v in f if k not in kw] + [(k, x) for k, v in kw.items() for x in (v if isinstance(v, list) else [v])]
    data = raw if raw is not None else urllib.parse.urlencode(f).encode()
    c = http.client.HTTPConnection("127.0.0.1", pc.PORT)
    c.request("POST", "/contact/send", data, {"Content-Type": ctype, "X-Real-IP": ip}); r = c.getresponse()
    return r.status, r.getheader("Location")


bad = 0
def check(name, got, want, nmails=None, before=0):
    global bad
    ok = got == (303, want) and (nmails is None or len(mails) - before == nmails)
    bad += not ok
    print(("ok   " if ok else "FAIL ") + name, got, "" if nmails is None else f"mails+{len(mails) - before}")

S, F = "/contact/sent", "/contact/failed"
n = len(mails); check("success (support + auto-reply)", post(ip="203.0.113.1"), S, 2, n)
n = len(mails); check("same address again: support only, no 2nd auto-reply", post(ip="203.0.113.2"), S, 1, n)
n = len(mails); check("honeypot: success, nothing sent", post(ip="203.0.113.3", website="http://spam"), S, 0, n)
for name, kw in [("invalid email", dict(email="not-an-email")), ("email with CRLF", dict(email="a@example.org\r\nBcc: x@example.net")),
                 ("email with comma", dict(email="a@example.org,b@example.net")), ("email with space", dict(email="a b@example.org")),
                 ("bad topic", dict(topic="spam")), ("two topics", dict(topic=["bug", "other"])), ("no products", dict(products=[])),
                 ("bad product", dict(products="evil")), ("long version", dict(version="x" * 41)), ("empty subject", dict(subject="  ")),
                 ("subject 121 chars", dict(subject="s" * 121)), ("message 5001 chars", dict(message="m" * 5001))]:
    n = len(mails); check(name, post(ip="203.0.113.10", **kw), F, 0, n)
n = len(mails); check("subject injection is flattened, not rejected", post(ip="203.0.113.11", email="inj@example.org", subject="Hi\r\nBcc: evil@example.net\nX-Evil: 1 Z"), S, 2, n)
inj = mails[-2][1]
hdrs = inj.split("\r\n\r\n")[0]
assert "\nBcc:" not in hdrs and "\nX-Evil:" not in hdrs and "evil@example.net" in hdrs.replace("\r\n ", " "), hdrs
n = len(mails); check("oversize body (16 KB + 1)", post(ip="203.0.113.12", raw=b"message=" + b"a" * 16385), F, 0, n)
n = len(mails); check("wrong content type", post(ip="203.0.113.12", ctype="application/json", raw=b"{}"), F, 0, n)
c = http.client.HTTPConnection("127.0.0.1", pc.PORT); c.request("GET", "/contact/send"); print("GET ->", c.getresponse().status, "(405 expected)")
n = len(mails); check("non-ASCII subject/message: pure ASCII on the wire", post(ip="198.18.0.1", email="u@example.org", subject="Fråga om bot ü", message="Hej Åsa, ö ä €"), S, 2, n)
n = len(mails); check("own automation address: support mail, no auto-reply", post(ip="198.18.1.1", email="no-reply@polarsystems.net"), S, 1, n)
n = len(mails); check("other own-domain address gets the auto-reply", post(ip="198.18.2.1", email="someone@polarsystems.net"), S, 2, n)
pc.SMTP = ("127.0.0.1", 1); n = len(mails); before = sum(len(v) for k, v in pc._hits.items() if k[0] == "mail")
check("Postfix unreachable/rejecting: failed page, allowance refunded", post(ip="198.18.3.1", email="x@example.org"), F, 0, n)
assert sum(len(v) for k, v in pc._hits.items() if k[0] == "mail") == before; pc.SMTP = ("127.0.0.1", 12525)
# rate limits
for i in range(5): post(ip="192.0.2.77", email=f"r{i}@example.org")
check("6th from one /24 within the hour", post(ip="192.0.2.99", email="r9@example.org"), F)
check("other network is fine", post(ip="192.0.3.1", email="r10@example.org"), S)
for i in range(3): post(ip=f"10.0.{i}.1", email="same@example.org")
n = len(mails); check("4th submission for one address in 24h", post(ip="10.9.9.9", email="same@example.org"), F, 0, n)
check("ipv6 /48 grouping", [post(ip=f"2001:db8:1:{i}::1", email=f"v{i}@example.org") for i in range(6)][-1], F)

# feedback links: GET /feedback/PS-xxxxxx (records nothing), POST /feedback/PS-xxxxxx (one mail per ticket)
def fget(path):
    c = http.client.HTTPConnection("127.0.0.1", pc.PORT); c.request("GET", path); x = c.getresponse()
    return x.status, x.getheader("Location"), x.read().decode()

def fpost(t, raw=None, ip="100.64.7.1", **fields):
    data = raw if raw is not None else urllib.parse.urlencode({k: v for k, v in fields.items() if v is not None}).encode()
    c = http.client.HTTPConnection("127.0.0.1", pc.PORT)
    c.request("POST", f"/feedback/{t}", data, {"Content-Type": "application/x-www-form-urlencoded", "X-Real-IP": ip}); x = c.getresponse()
    return x.status, x.getheader("Location"), x.read().decode()

def ok_(name, cond, extra=""):
    global bad
    bad += not cond
    print(("ok   " if cond else "FAIL ") + name, extra)

n = len(mails); s, _, body = fget("/feedback/PS-a1b2c3")
ok_("GET form shows ticket, nothing sent", s == 200 and "PS-a1b2c3" in body and "PS-FEEDBACK" not in body and len(mails) == n, s)
ok_("GET form: POST to same path, 5 radios, real fieldset/legend, no script",
    'action="/feedback/PS-a1b2c3"' in body and body.count('type="radio"') == 5 and "<fieldset" in body and "<legend>How was our support?</legend>" in body
    and "<script" not in body and 'maxlength="500"' in body and body.count("<textarea") == 2)
for path in ["/feedback/PS-a1b2c3x", "/feedback/PS-a1b2c", "/feedback/", "/feedback/PS-zzzzzz", "/feedback/PS-a1b2c3/x"]:
    s, loc, _ = fget(path); ok_(f"GET invalid {path}", (s, loc) == (303, "/feedback/failed"), s)
s, _, body = fget("/feedback/PS-a1b2c3?r=4"); ok_("GET ignores a query, still the form", s == 200 and "PS-a1b2c3" in body)
n = len(mails)
r = fpost("PS-a1b2c3", rating="4", good="Fast, thanks\r\nBcc: evil@example.net", better="More examples")
ok_("POST sends one mail, 303 to sent", r[:2] == (303, "/feedback/sent") and len(mails) == n + 1, r[:2])
env, raw = mails[-1]
hdrs = raw.split("\r\n\r\n")[0]
ok_("mail: from no-reply to support, subject [PS-x] Feedback: 4/5",
    env[0].upper().startswith("MAIL FROM:<NO-REPLY@") and "Subject: [PS-a1b2c3] Feedback: 4/5" in hdrs and "To: support@polarsystems.net" in hdrs
    and "From: PolarSystems feedback <no-reply@polarsystems.net>" in hdrs and "Bcc" not in hdrs)
ok_("mail body: rating and both answers", "Rating: 4 of 5" in raw and "Fast, thanks" in raw and "More examples" in raw)
n = len(mails); ok_("same ticket again: thank-you, no second mail", fpost("PS-a1b2c3", rating="2")[:2] == (303, "/feedback/sent") and len(mails) == n)
n = len(mails); ok_("rating only, empty answers: sent, answers shown as -", fpost("PS-d4e5f6", rating="5")[:2] == (303, "/feedback/sent") and len(mails) == n + 1
                    and mails[-1][1].endswith("What could be better?\r\n-"))
n = len(mails)
for name, kw in [("no rating", {}), ("rating 0", dict(rating="0")), ("rating 6", dict(rating="6")), ("two ratings", dict(raw=b"rating=3&rating=4")),
                 ("answer 501 chars", dict(rating="3", good="g" * 501)), ("better 501 chars", dict(rating="3", better="b" * 501))]:
    t = "PS-a1b2c4"; s, loc, body = fpost(t, **kw)
    ok_(f"invalid input ({name}): form again with error, nothing sent", s == 200 and "role=\"alert\"" in body and "PS-a1b2c4" in body and len(mails) == n, s)
ok_("invalid input shows the entered answers", "Fast, thanks" not in fpost("PS-a1b2c4", rating="9", good="Kept text")[2] and "Kept text" in fpost("PS-a1b2c4", rating="9", good="Kept text")[2])
ok_("invalid ticket id on POST: failed page", fpost("PS-a1b2c", rating="3")[:2] == (303, "/feedback/failed") and len(mails) == n)
r = fpost("PS-a1b2c4", raw=b"rating=3&good=a&good=b"); ok_("POST repeated field: form again, nothing sent", r[0] == 200 and "role=\"alert\"" in r[2] and len(mails) == n)
ok_("ticket not used up by invalid input", fpost("PS-a1b2c4", rating="3")[:2] == (303, "/feedback/sent") and len(mails) == n + 1)
n = len(mails)
for i in range(5): fpost(f"PS-00000{i}", rating="3", ip="100.64.8.1")
ok_("6th feedback from one /24 within the hour", fpost("PS-000009", rating="3", ip="100.64.8.2")[:2] == (303, "/feedback/failed"))
pc.SMTP = ("127.0.0.1", 1); ok_("mail fails: failed page", fpost("PS-f00001", rating="3", ip="100.64.9.1")[:2] == (303, "/feedback/failed"))
pc.SMTP = ("127.0.0.1", 12525); n = len(mails)
ok_("ticket not used up by the failed attempt", fpost("PS-f00001", rating="3", ip="100.64.9.2")[:2] == (303, "/feedback/sent") and len(mails) == n + 1)
# global limit last: it fills the 200/day allowance that contact and feedback share
for i in range(210): post(ip=f"{20 + i // 250}.{i % 250}.1.1", email=f"g{i}@example.org")
assert sum(len(v) for k, v in pc._hits.items() if k[0] == "all") == 200
check("global 200/day reached", post(ip="172.31.0.1", email="late@example.org"), F)
if VERBOSE:
    for env, raw in mails[:2]: print("=" * 70, *env, "", raw.replace("\r\n", "\n"), sep="\n")
    print("=" * 70, "\nraw injection test mail headers:\n", hdrs.replace("\r\n", "\n"))
print("FAILED" if bad else "all passed"); sys.exit(bad)
