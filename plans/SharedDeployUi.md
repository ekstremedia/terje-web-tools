# Plan: one deploy live view for every project

Status: **draft, waiting for Terje's go** (2026-12-17). Written in the nesthus_2026 session that set up the
shared Mailpit; the research behind it is summarised under "Where we start".

## Goal

`make deploy` looks and feels the same in nesthus_2026, turlink-web, vestfold-info and huskeapp, on every
profile (production on the VPS, dev on the VPS, the Docker copy on a laptop or the NUC, inside the container,
a plain local checkout):

- one redrawn block: header, **phase tabs**, **one progress bar** with elapsed / ~total, the running step with
  its clock and the last line its command wrote;
- every tool's output in log files, never on the terminal while it runs;
- a short summary (steps with what each did, commits shipped, warnings, the log path);
- **the links block at the end**, chosen by the profile (local Docker: App, Vite, Reverb, Mailpit, database...;
  dev: the dev site; production: the live site and its health checks);
- **exactly one terminal bell, as the very last byte**, the ordinary "command is done" ping. Nothing may ping in
  the middle.

It is a **framework**: the core decides the look and the behaviour, and each project declares its own steps,
tabs, summarisers and links per profile.

## Where we start (research, 2026-12-17)

| project | today | tests of the view |
|---|---|---|
| nesthus_2026 | `bin/deploy.sh` + `bin/lib/deploy-ui.sh` (the original, 895 lines): declared steps with ids, per-step logs, summarisers, timings history, lib owns the traps | `tests/Feature/Deploy/DeployUiTest.php` (pty: one BEL, last byte; no OSC ends in BEL; bash 3.2 greps), `DeployProfileResolutionTest.php` |
| turlink-web | a port of nesthus's lib (state dir, tabs, summarisers differ) + `UI_TRAILER` hook + `services-banner.sh` (links, docker profile only) | `tests/deploy_scripts.rs` (dry-run, plain runs, banner, bash 3.2 greps); no pty/BEL test |
| vestfold-info | its own `bin/lib/deploy-live.sh` (539) hooked into a 2015-line `bin/deploy.sh`: `[n/N]` counter, suspend/resume around a prompt, `live_spin`/`pause`, skip state, 99% cap, health table, run labels (`--workers-only`, `--frontend-only`) | `tests/Unit/DeployLiveViewTest.php` (pty, BEL last, timings TSV), `DeployScriptTest.php` |
| huskeapp | no view: `deploy` is Make recipes (prod: backup, image build, up, gated seeders; dev: gated image build, deps, restart, seeders, `print_urls`) | none |

The pty tests use util-linux `script -qec`, so on this Mac (BSD `script`) they skip: the BEL-last rule is only
checked in containers/CI today.

## Decisions

1. **Source of truth: the `deploy-ui/` folder of `ekstremedia/terje-web-tools` (private; renamed from `deploy-ui` on
   2026-12-17, and home of the shared Mailpit too), vendored into each project** at
   `bin/lib/deploy-ui.sh`. Every repo must deploy on its own (the VPS, the NUC), so nothing is read from
   `~/projects` at run time. A submodule was rejected (every checkout and worktree needs an extra step).
2. **The core is nesthus's `deploy-ui.sh`** (most modular, declarative plan, per-step logs, tested), plus
   turlink's trailer hook and bash 3.2 `~` fix, plus what vestfold's view has that it lacks (list below).
3. **The vendored copy is never edited in place.** It starts with a header naming the deploy-ui version and the
   sha256 of the rest of the file; each project gets a small test that recomputes it and fails on a hand edit
   (the fix is a change in terje-web-tools and a re-sync).
4. **Project part in a second file, `bin/lib/deploy-ui.project.sh`** (owned by the project): `UI_NAME`, tabs,
   summarisers, the links per profile, extra summary lines, cleanup hooks. `deploy.sh` keeps the steps and the
   profile resolution, as today.
5. **Profiles are first-class in the core**: `ui_init` takes the profile; the project file's `ui_links_<profile>`
   (or one `ui_links` that switches on `$UI_PROFILE`) adds links with `ui_link LABEL URL [NOTE]`. The core
   prints them as the last block, before the bell. Production never prints local credentials.
6. **The end signal is one BEL, the last byte, nothing else.** The OSC 777 desktop notification the libs send
   today goes away by default (`UI_NOTIFY=1` brings it back), because with Ghostty's own "command finished"
   notification it can read as a second ping. *Terje to confirm after phase 2 by running one deploy.*
7. **bash 3.2 and BSD tools stay a hard rule** (macOS `/bin/bash`, BSD sed/date): the core's tests run under
   `/bin/bash` 3.2 on the Mac and bash 5 in CI, and the pty test drives both `script` flavours.

## The core's interface (phase 1 builds and documents it in the repo's README)

Kept from nesthus (same names, so nesthus and turlink move with few edits): `UI_TABS`, `ui_plan id tab label
secs`, `ui_init live host profile head_before`, `ui_begin id banner`, `capture cmd...`, `ui_detail id text`,
`warn text`, `ui_finish`, `UI_HEAD_AFTER`, `UI_COMMITS`, `summarise_<id>`, timings history, per-step logs under
`${XDG_STATE_HOME:-~/.local/state}/<UI_NAME>-deploy/<checkout>/<run>/`.

New:

| | from |
|---|---|
| `UI_NAME` (state dir, window title) instead of the hard-coded `nesthus-deploy` | turlink's port |
| `ui_link LABEL URL [NOTE]`, printed as "● Links" after the summary; `UI_TRAILER` kept for free-form blocks (vestfold's health table) | turlink's banner, generalised |
| `ui_skip id why` (a skip state, `-` time) | vestfold |
| `ui_suspend` / `ui_resume` around a prompt (saves fd 4) | vestfold |
| `ui_wait cmd...` / `ui_pause secs`: a foreground wait that keeps the view moving | vestfold `live_spin`, `pause` |
| optional `[n/N]` counter (`UI_COUNTER=1`) | vestfold |
| bar capped at 99% until `ui_finish` | vestfold |
| `ui_on_exit_add fn` cleanup list (replaces the hard-coded sudo keepalive kill) | new |
| `ui_summary_line key value` (e.g. vestfold's Nuxt build id, huskeapp's build number) | vestfold |
| colours and symbols owned by the core, ASCII fallback without UTF-8 (no `C_*` from the caller) | both |
| run label in the summary title (`Deployed`, `Workers restarted`, ...) | vestfold |

## Phases

Each phase is one PR in the repo it changes, following that repo's rules (branch, draft PR, checks named in
the PR; CI only when Terje asks). No production deploy is run by an agent; each phase is proven with
`--dry-run`, the plain and live modes on the local Docker profile, and the tests.

1. **terje-web-tools: the core.** `deploy-ui/lib/deploy-ui.sh` (from nesthus + the additions), `deploy-ui/bin/vendor <project-dir>`
   (copies with the version/hash header) and `deploy-ui/bin/vendor --check <project-dir>`, `deploy-ui/tests/` (a bash test runner:
   pty test for BEL-last and no tool bytes on the terminal, OSC-ends-in-ST, plain mode, failure path, Ctrl-C,
   bash 3.2 greps, the links block per profile), `deploy-ui/README.md` with the interface and a 30-line example project.
   Tag `deploy-ui-v1.0.0`.
2. **nesthus_2026.** Vendor the core; move the summarisers and tab list into `deploy-ui.project.sh`; links:
   docker → App, Vite, Reverb, Mailpit, PostgreSQL (127.0.0.1:5433), Redis; host-dev → https://dev.nesthus.no
   (+ the status host if set); host-prod → https://nesthus.no; container/host-local → APP_URL. Adapt
   `DeployUiTest` / `DeployProfileResolutionTest`, add the drift test. Real run: `make deploy` on this Mac
   (docker profile). Terje runs dev/prod himself.
3. **turlink-web.** Vendor; `services-banner.sh` keeps feeding `make up`, and `deploy.sh` turns it into
   `ui_link` calls. Coordinated with the turlink session (its branch `feat/design-and-accounts` holds the
   unmerged trailer); done on a branch off main after that lands, or folded into it, whichever its session prefers.
4. **vestfold-info.** The biggest change: `deploy-live.sh` goes; `deploy.sh`'s `step_begin`/`run`/`must`/`soft`
   become `ui_begin`/`capture`; steps get ids and a declared plan (the hand-kept `count_steps` goes);
   `--workers-only` / `--frontend-only` become run labels with their own plan; the health table becomes the
   trailer; timings move from `storage/logs/*.tsv` to the core's state dir. Port `DeployLiveViewTest`'s
   assertions to the new view. Its own rules apply (`docs/hygiene.md`, sync-prod untouched).
5. **huskeapp.** A new `bin/deploy.sh` that runs the Make recipes' steps as declared steps for the dev and
   prod profiles (backup, build, up, wait, deps, restart, seeders, imports), `make deploy` calling it; links:
   dev → App, Mailpit, Reverb (the `print_urls` set); prod → APP_URL. `make deploy PLAIN=1` keeps the old
   scrolling form.
6. **Close-out.** Each project's deploy doc names deploy-ui and the re-sync command; `~/.claude/CLAUDE.md` gets
   two lines ("deploy view: terje-web-tools/deploy-ui, never edit the vendored copy"); issues filed for anything
   deferred.

## Risks

- **A production deploy that dies in the view, not in the work.** Mitigation: the core keeps `set -euo
  pipefail`-safe code and the lib-owned traps that already ship in nesthus; every phase runs the plain mode,
  the live mode, a failing step and Ctrl-C locally before the PR is ready; `PLAIN=1` stays the escape hatch.
- **vestfold's 2015-line script.** Its step bodies stay; only the plumbing around them changes, one step group
  per commit.
- **Drift returning.** The hash test in each project, and `deploy-ui/bin/vendor --check` over all four.
