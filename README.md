# PolarSystems-Website: website and docs for a self-hosted game server manager

Source of [www.polarsystems.net](https://www.polarsystems.net) and
[docs.polarsystems.net](https://docs.polarsystems.net), the sites of
[PolarSystems](https://github.com/fagerstromfilip/PolarSystems) (Minecraft & Stormworks server
manager and Discord bot). Static HTML and CSS built with Python. AGPL-3.0-or-later ([LICENSE](LICENSE)).

## Quickstart

Needs Python 3 and git.

```sh
git clone https://github.com/fagerstromfilip/PolarSystems-Website.git
cd PolarSystems-Website
python3 build.py             # main site into build/
python3 docs-site/build.py   # docs into docs-site/build/
python3 tools/check.py       # link and page checks
```

| Path | What |
|---|---|
| `src/` | pages, layout and styles of the main site |
| `docs-site/` | docs content and build script |
| [`ops/golive`](ops/golive/README.md) | deploy and rollback scripts for the live server |
| [`ops/contact`](ops/contact/README.md) | contact form backend |
| [`ops/stats`](ops/stats/README.md) | visitor counter without cookies or JavaScript |

The `ops/` scripts are written for the PolarSystems server; read them before reusing them.
