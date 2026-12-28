# pricePatrol — personal instance

This repository is the maintainer's daily instance of pricePatrol: the
browser extension writes tracked products here, and GitHub Actions checks
their prices twice a day and commits the results back. The repository is
the source of truth — there is no local server or separate database.

A clean, empty public template lives in a separate repository
(`owner/pricePatrol`-style template meant for forking). Code changes are
developed and tested here first, then published to that template
occasionally — code only, never data. See
[Development workflow](#development-workflow-maintainer) below.

## How it works

1. You open a product page and click the price element with the extension
   picker. You can confirm/edit the value, currency and product name
   (required; a suggestion from the page is prefilled), and
   optionally paste a `page.locator('...')` selector copied from
   SelectorsHub (inside the editor's Advanced / Manual section; CSS
   stays plain, XPath is stored as `xpath=...`). The
   picker validates that an advanced selector matches exactly one element.
   The picker also generates several ranked selector candidates for the
   marked element (stable attributes, semantic classes, anchored paths,
   attribute XPath) — the best one is preselected and the rest are stored
   as `fallbackSelectors`, which the checker tries if the main selector
   stops matching after a site redesign.
2. The extension saves the product through the GitHub API into
   `data/prices.json` in this repository and dispatches the check workflow
   immediately.
3. The scheduled check (every 12 hours, plus on every save) loads each
   product page with Camoufox, extracts the price with the stored selector
   (falling back to Open Graph / product meta tags), and appends a snapshot
   to `data/prices.json`.
4. A screenshot is captured in Git LFS only when a first baseline is needed
   or the price changed — unless the product opted into
   "Screenshot on every check" in the picker (uses more storage, roughly
   1 MB per screenshot).
5. The extension popup lists the products; the product dashboard shows
   current price, an interactive price timeline with baseline / changed /
   unchanged / error markers, and screenshot links with a lightbox view.
   Screenshots are loaded through GitHub's media URL (LFS objects), not the
   raw URL (which only serves the small LFS pointer file).

## Daily use

1. Load the `extension/` folder as an unpacked extension
   (Chrome/Edge/Brave: `chrome://extensions` → Developer mode → Load
   unpacked; Firefox: `about:debugging` → Load Temporary Add-on →
   `extension/manifest.json`).
2. In the extension Settings, set the repository to this repository
   (`owner/repo` format), the branch (usually `main`), and a GitHub
   fine-grained Personal Access Token with access to *this* repository:
   Contents read/write and Actions read/write (Metadata read-only is added
   automatically). The token is stored only in the extension's local
   browser storage — never commit it anywhere.
3. Make sure Actions are enabled for this repository (open the Actions tab
   once), and that Settings → Actions → General → Workflow permissions is
   set to **Read and write permissions**. The workflow declares
   `permissions: contents: write` so the built-in `GITHUB_TOKEN` can commit
   the updated `data/` back.
4. Open a product page, click the extension icon, press
   **Save current price**, click the price element, adjust if needed, and
   confirm. Tick "Screenshot on every check" only if you want a capture
   even when the price is unchanged.
5. In the popup, click a product row to open its dashboard with price
   history and reference screenshots. You can also change
   "Screenshot on every check" later — use the camera button on the row in
   the popup or the toggle on the dashboard. Turning it on starts a
   check immediately. The popup shows the last price change, and the
   dashboard adds overall change/lowest/highest stats plus Run check
   now and Delete actions. If a site redesign breaks the saved price
   selector, replace it from the dashboard's Price selector section
   (CSS, `xpath=...` or a SelectorsHub `page.locator('...')`) — the
   previous selector is kept for restore, syntactically invalid
   selectors are rejected before saving, and a verification check
   starts right away.

## What gets stored

- `data/prices.json` — `watchTargets` (tracked products with their
  selectors and last known price) and `snapshots` (every check result)
- `data/screenshots/` — reference screenshots via Git LFS
  (see `.gitattributes`)

Tracked products, prices and screenshots are visible to anyone who can see
this repository. Do not add secrets (tokens, `.env` files, proxy
credentials) to the repository.

## GitHub Actions

- Schedule: `3 */12 * * *` (twice a day) plus `workflow_dispatch` whenever
  the extension saves a product
- Node 22, Camoufox browser (cached, with fetch retries), optional
  Playwright fallback, optional proxy via the `PROXY_URL` repository secret
  or Tor (`USE_TOR`, off by default)

## Residential proxy (optional)

Some sites block GitHub-hosted (Azure/datacenter) runners with `403`. If
that happens, route checks through a residential HTTP proxy instead:

1. Get a residential proxy from any provider (sticky session, HTTP,
   country near the shop — e.g. Bulgaria for Bulgarian stores; a session
   lifetime around 10 minutes is plenty for one check run).
2. In **this repository's** GitHub settings (Settings → Secrets and
   variables → Actions), add a secret named `PROXY_URL` with the value
   `http://USER:PASS@HOST:PORT` from your provider. Fork/template users
   do the same in their own fork — secrets are per-repository and are
   never copied by forking or by updating the code.
3. Optionally, per product, set the proxy mode in its dashboard
   (Quick actions → Proxy routing): `Auto` (default: direct first,
   proxy only if direct is blocked/unreachable), `Always` (proxy first,
   for sites that always block datacenter IPs), or `Never`. Saving
   `Always` starts a verification check immediately.

The provider behind the proxy route is chosen once per repository via
the non-secret Actions variable `PROXY_PROVIDER` (Settings → Secrets
and variables → Variables). The default needs no setting at all: when
the variable is unset (a plain fork), the workflow tries the free
VPNGate volunteer tunnel first (no account or secret needed — slower
and less reliable, candidates are preflighted and may disappear
between runs) and falls back to the `PROXY_URL` secret above when no
candidate passes and a secret is configured. `vpngate` and
`vpngate-then-custom` mean the same and are kept for clarity. Set the
variable to `custom` only to skip VPNGate entirely and use the secret
alone. The per-product mode decides *when* the
proxy route is used in every case, so `Auto` spends paid/free proxy
traffic only on blocked checks. For VPNGate candidates, preflight
smokes the homepages of tracked products that currently need the
proxy (latest attempt errored, or mode `Always`) and accepts a
candidate when the tunnel works and at least one of those sites
answers in time; with no such products, the generic tunnel check
alone decides. Set `VPNGATE_SMOKE_URL` to override the smoke list
with a single homepage.

Security rules:

- Proxy credentials live **only** in the `PROXY_URL` Actions secret.
  Never put them in extension settings, in `data/prices.json`, in code,
  or in a committed file — git history keeps secrets forever.
- Keep provider-downloaded proxy lists outside the repository (e.g. in
  a password manager); the maintainer `.gitignore` covers the common
  filenames, but treat any download as a secret regardless.
- If a proxy credential is ever committed by mistake, rotate it at the
  provider and update the secret — deleting the file is not enough.
- Tor (`USE_TOR`) and `PROXY_URL` are mutually exclusive; Tor wins when
  enabled. Leave Tor off when using a residential proxy.
- Commits `data/` back with the bot identity; if the commit races an
  extension save, `backend/merge-prices-state.js` performs a semantic
  three-way merge of `prices.json` instead of failing

## Development workflow (maintainer)

Variant B — **this personal copy is the main development copy**:

1. Make code changes here and test them with the extension loaded from
   `extension/`.
2. Push code and your own `data/` to this repository as usual.
3. Publish to the public template **rarely**, only when a version is stable,
   and **code only** — the template must stay empty. From PowerShell:

   ```powershell
   # Preview only, changes nothing:
   .\scripts\publish-template.ps1 -DryRun
   # Safety checks only:
   .\scripts\publish-template.ps1 -ValidateOnly
   # Mirror code into the sibling template working copy
   # (default: ..\pricepatrol-final):
   .\scripts\publish-template.ps1
   ```

   The script mirrors `extension/`, `backend/`, `.github/`,
   `.gitignore` and `.gitattributes` into the template working copy,
   resets its `data/` to the empty template state, scans the copied code
   for `.env` files and secret patterns, and refuses to continue if the
   target looks like this personal copy. It **never commits or pushes** —
   review the template copy's `git status` / `git diff` and open its
   `data/prices.json` (must be empty) before committing and pushing there
   manually.

   `README.md` is intentionally not copied by the script: each repository
   keeps its own README for its audience. The `scripts/` folder is not
   copied either — the publish script is a maintainer-only tool that lives
   in this personal copy.

## Notes

- Price extraction depends on page markup, so saved CSS selectors can break
  when a site redesigns. The optional pasted SelectorsHub locator is the
  most stable way to target a price.
- Some sites block GitHub-hosted runners or show anti-bot challenges; those
  checks are recorded as `error` snapshots. A proxy (`PROXY_URL` secret) or
  another exit route may be needed for such sites.
- pricePatrol is meant for long-term tracking of real discounts — for
  example, spotting "fake" Black Friday deals that were inflated just
  before the sale.
