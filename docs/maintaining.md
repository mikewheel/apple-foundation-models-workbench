# Maintaining this site

The site is [Sphinx](https://www.sphinx-doc.org/) with the
[Furo](https://pradyunsg.me/furo/) theme; every page is Markdown
([MyST](https://myst-parser.readthedocs.io/) — CommonMark plus directives), so
writing here feels the same as writing any other Markdown in the repo.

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

## Where the content lives

Almost everything on this site is a normal page in `docs/` — edit the page,
rebuild, done. That includes the [divergence ledger](divergences.md) and
[Foreground runs & checkpointing](background.md), which used to live at the
repository root as `DIVERGENCES.md` and `BACKGROUND_AND_CHECKPOINTING.md`
and were folded into `docs/` in August 2026 (their history is preserved in
git under the old paths).

Two places are special:

- The **test-plans section** of the [ReasoningKit page](reasoningkit.md) is
  included from `ReasoningKit/TestPlans/README.md`, so the explanation stays
  next to the `.xctestplan` files it describes. Edit that file, not the
  page.
- The **repo README** deliberately overlaps the landing page and
  [Getting started](getting-started.md): the README is the GitHub front
  door, the site goes deeper. When headline facts change (results, test
  counts, requirements), give all three a quick pass.

Some code comments cite ledger entries by number ("D-003") — those numbers
are stable identifiers; keep them when editing the ledger.

## Adding a page

1. Create `docs/your-page.md` with a single `#` title.
2. Add it to one of the `toctree` blocks at the bottom of `docs/index.md` —
   that's what puts it in the sidebar (and with `-W`, a page in no toctree
   fails the build).
3. `just docs` and fix anything the build flags.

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
