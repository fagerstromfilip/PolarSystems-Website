// Progressive enhancement only: every page works without this file.
(() => {
  if (!navigator.clipboard) return;
  document.querySelectorAll("pre").forEach((pre) => {
    // In the hero terminal only the install command is copied.
    const code = pre.closest(".term") ? pre.querySelector(".cmdline") : pre.querySelector("code");
    if (!code) return;
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "copy";
    btn.textContent = "Copy";
    btn.setAttribute("aria-label", "Copy command");
    btn.addEventListener("click", () => {
      // Copy commands without prompts or trailing comments.
      const text = code.textContent.split("\n")
        .map((l) => l.replace(/^(\$|PS>)\s?/, "").replace(/\s+#\s.*$/, ""))
        .join("\n").trim();
      navigator.clipboard.writeText(text).then(() => {
        btn.textContent = "Copied";
        btn.classList.add("done");
        setTimeout(() => { btn.textContent = "Copy"; btn.classList.remove("done"); }, 1600);
      });
    });
    pre.classList.add("has-copy");
    pre.appendChild(btn);
  });
})();

// Footer theme buttons: set the ps_theme cookie that nginx reads, and apply it at once.
(() => {
  const box = document.querySelector(".theme-switch");
  if (!box) return;
  const html = document.documentElement;
  const domain = location.hostname.endsWith(".polarsystems.net") ? "; Domain=.polarsystems.net" : "";
  const buttons = box.querySelectorAll("button");
  const mark = () => buttons.forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.themeSet === (html.dataset.theme || "system"))));
  buttons.forEach((b) => b.addEventListener("click", () => {
    const v = b.dataset.themeSet;
    // A preference only, set after a click. System removes it and follows the device.
    // First drop any older host-only copy: browsers send both and nginx reads the older one.
    document.cookie = "ps_theme=; Path=/; Max-Age=0; SameSite=Lax; Secure";
    document.cookie = v === "system" ? `ps_theme=; Path=/${domain}; Max-Age=0; SameSite=Lax; Secure`
      : `ps_theme=${v}; Path=/${domain}; Max-Age=15552000; SameSite=Lax; Secure`;
    if (v === "system") delete html.dataset.theme; else html.dataset.theme = v;
    mark();
  }));
  mark();
  box.hidden = false;
})();

// Contact form: counters, "at least one product", no double submit. The form works without this.
(() => {
  const form = document.getElementById("cform");
  if (!form) return;
  const boxes = [...form.querySelectorAll('input[name="products"]')];
  const products = () => boxes[0].setCustomValidity(boxes.some((b) => b.checked) ? "" : "Choose at least one product.");
  boxes.forEach((b) => b.addEventListener("change", products));
  products();
  const sec = document.getElementById("cf-security");
  const topic = () => { sec.hidden = form.elements.topic.value !== "security"; };
  form.addEventListener("change", topic);
  topic();
  form.querySelectorAll("input[maxlength], textarea[maxlength]").forEach((el) => {
    if (el.name === "email" || el.name === "website") return;
    const out = document.createElement("span");
    out.className = "count";
    const max = el.maxLength;
    const show = () => { out.textContent = `${el.value.length} / ${max}`; };
    el.addEventListener("input", show);
    show();
    el.after(out);
  });
  const btn = form.querySelector('button[type="submit"]');
  form.addEventListener("submit", () => { btn.disabled = true; });
  addEventListener("pageshow", () => { btn.disabled = false; }); // back button after a failed send
})();

// Docs: instant search over /search-index.json. The form still works without this.
(() => {
  const input = document.getElementById("docs-q");
  if (!input) return;
  const form = input.form;
  const box = document.createElement("ul");
  box.id = "docs-q-results";
  box.className = "sr";
  box.setAttribute("role", "listbox");
  box.setAttribute("aria-label", "Search results");
  box.hidden = true;
  form.appendChild(box);
  input.setAttribute("role", "combobox");
  input.setAttribute("aria-controls", box.id);
  input.setAttribute("aria-expanded", "false");
  input.setAttribute("aria-autocomplete", "list");
  input.setAttribute("autocomplete", "off");
  input.placeholder = "Press / to search";
  let index = null, items = [], active = -1;

  const load = () => index || (index = fetch("/search-index.json").then((r) => r.json()).catch(() => []));
  const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  // Append text to el, wrapping query words in <mark>. Built with DOM nodes, never innerHTML.
  const mark = (el, text, re) => {
    let last = 0;
    text.replace(re, (m, _g, i) => {
      el.append(text.slice(last, i));
      const k = document.createElement("mark");
      k.textContent = m;
      el.append(k);
      last = i + m.length;
    });
    el.append(text.slice(last));
  };
  const close = () => { box.hidden = true; input.setAttribute("aria-expanded", "false"); input.removeAttribute("aria-activedescendant"); active = -1; };
  const select = (i) => {
    items.forEach((li, j) => li.setAttribute("aria-selected", String(j === i)));
    active = i;
    if (i >= 0) { input.setAttribute("aria-activedescendant", items[i].id); items[i].scrollIntoView({ block: "nearest" }); }
  };

  const run = async () => {
    const q = input.value.trim().toLowerCase();
    const words = q.split(/\s+/).filter((w) => w.length > 1 || /\d/.test(w));
    if (!words.length) return close();
    const data = await load();
    if (input.value.trim().toLowerCase() !== q) return; // a newer keystroke won
    const re = new RegExp(`(${words.map(esc).join("|")})`, "gi");
    const hits = [];
    for (const e of data) {
      const title = e.title.toLowerCase(), heads = e.headings.join(" ").toLowerCase(), text = e.text.toLowerCase();
      let score = 0;
      for (const w of words) {
        const s = (title.includes(w) ? 10 : 0) + (heads.includes(w) ? 4 : 0) + (text.includes(w) ? 1 : 0);
        if (!s) { score = 0; break; }
        score += s;
      }
      if (score) hits.push([score, e, text.indexOf(words[0])]);
    }
    hits.sort((a, b) => b[0] - a[0]);
    box.replaceChildren();
    items = hits.slice(0, 8).map(([, e, at], i) => {
      const li = document.createElement("li");
      li.id = `sr-${i}`;
      li.setAttribute("role", "option");
      const a = document.createElement("a");
      a.href = "/" + e.path;
      a.tabIndex = -1;
      const t = document.createElement("span");
      t.className = "sr-title";
      mark(t, e.title, re);
      const p = document.createElement("span");
      p.className = "sr-text";
      const from = Math.max(0, at - 50);
      mark(p, (from ? "…" : "") + e.text.slice(from, from + 140).trim() + "…", re);
      a.append(t, p);
      li.append(a);
      box.append(li);
      return li;
    });
    if (!items.length) {
      const li = document.createElement("li");
      li.className = "sr-none";
      li.textContent = "No pages match." + (form.getAttribute("action") ? " Press Enter for full search." : "");
      box.append(li);
    }
    box.hidden = false;
    input.setAttribute("aria-expanded", "true");
    select(-1);
  };

  if (!form.getAttribute("action")) form.addEventListener("submit", (e) => e.preventDefault()); // no /search backend
  input.addEventListener("focus", load, { once: true });
  input.addEventListener("input", run);
  input.addEventListener("keydown", (e) => {
    if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      if (!items.length) return;
      e.preventDefault();
      const n = items.length, d = e.key === "ArrowDown" ? 1 : -1;
      select(active < 0 ? (d > 0 ? 0 : n - 1) : (active + d + n) % n);
    } else if (e.key === "Enter" && active >= 0) {
      e.preventDefault();
      location.href = items[active].firstChild.href;
    } else if (e.key === "Escape") {
      if (!box.hidden) { e.preventDefault(); close(); } else input.blur();
    }
  });
  form.addEventListener("focusout", (e) => { if (!form.contains(e.relatedTarget)) close(); });
  box.addEventListener("mousedown", (e) => e.preventDefault()); // keep focus so the click lands
  document.addEventListener("keydown", (e) => {
    if (e.key !== "/" || e.ctrlKey || e.metaKey || e.altKey) return;
    const t = e.target;
    if (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName)) return;
    e.preventDefault();
    input.focus();
    input.select();
  });
})();
