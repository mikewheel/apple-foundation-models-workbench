# Maintaining this site

The site is [Sphinx](https://www.sphinx-doc.org/) with the
[Furo](https://pradyunsg.me/furo/) theme; every page is Markdown
([MyST](https://myst-parser.readthedocs.io/) — CommonMark plus directives), so
writing here feels the same as writing the repo's other `.md` files.

## Building locally

```bash
python3 -m venv .venv
.venv/bin/pip install -r docs/requirements.txt

just docs         # sphinx-build -W → docs/_build/html
just docs-serve   # build + serve at http://localhost:8000
```

`just docs` prefers `.venv/bin/sphinx-build` when it exists, falling back to
whatever `sphinx-build` is on your `PATH`. Builds run with `-W`: **warnings
are errors**, locally and in CI, so a broken cross-reference or a malformed
directive fails the build instead of shipping.

## How the pages are sourced

Two kinds of page, worth keeping straight:

**Single-sourced pages** — thin wrappers that `include` a root Markdown file,
so there is exactly one copy to edit:

| Page | Renders |
|---|---|
| [Divergences](divergences.md) | `DIVERGENCES.md` |
| [Foreground runs & checkpointing](background.md) | `BACKGROUND_AND_CHECKPOINTING.md` |
| Test-plans section of [ReasoningKit](reasoningkit.md) | `ReasoningKit/TestPlans/README.md` |

The wrappers skip the source file's own `#` title line with `:start-line: 1`
and supply their own — if you retitle one of those files, retitle its wrapper
page to match.

**Hand-written pages** — everything else (`index`, `getting-started`, the
three component pages, `python-tools`, this page). The landing page and
`getting-started` deliberately overlap the repo README: the README stays the
GitHub front door, the site goes deeper. When the README's headline facts
change (results, requirements, recipes), give those two pages a quick pass.

## Adding a page

1. Create `docs/your-page.md` with a single `#` title.
2. Add it to one of the `toctree` blocks at the bottom of `docs/index.md` —
   that's what puts it in the sidebar.
3. `just docs` and fix anything `-W` flags.

## Deploying

`.github/workflows/docs.yml` builds the site and publishes it to GitHub Pages
via the official Pages actions on every push to `main` (plus on-demand runs
from the Actions tab). One-time repository setup: **Settings → Pages → Build
and deployment → Source: "GitHub Actions"**.

The published URL is
<https://mikewheel.github.io/apple-foundation-models-workbench/>.

:::{note}
GitHub Pages is available on private repositories only on paid plans, and the
published site is **publicly reachable** either way (truly private Pages is an
Enterprise feature). If the repo should stay private on a free plan, build
locally and read from `docs/_build/html`, or deploy the same build artifact
anywhere static (Netlify, Cloudflare Pages, a `docs.mbw.dev` host, …).
:::

## Dependency pins

`docs/requirements.txt` pins exact versions so local builds and CI agree.
`pip list --outdated` in the venv shows when a bump is due; bump, build, and
commit the new pins together.
