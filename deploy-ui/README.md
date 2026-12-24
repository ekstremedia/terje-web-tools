# deploy-ui

One deploy live view for every project: phase tabs, one progress bar, the running step and its last line,
a short summary, the links for the profile the run used, and exactly one terminal bell as the very last byte.

It is a framework: the core in [`lib/deploy-ui.sh`](lib/deploy-ui.sh) decides the look and the behaviour, and each
project declares its own steps, tabs, summarisers and links per profile. The core is vendored into each project as
`bin/lib/deploy-ui.sh` (see [Vendoring](#vendoring-and-the-drift-check)), because every repo has to deploy on its own,
on the VPS and the NUC too.

Plan and decisions: [`../plans/SharedDeployUi.md`](../plans/SharedDeployUi.md).

## What it looks like

While it runs (live mode, one block redrawn ten times a second; every tool's output goes to log files instead):

```
  nesthus.no · host-prod · 3a5f4d93 → 7c1e0b22 (2 commits)

  ✓ Code   ✓ Backend   ◉ Frontend   ○ Caches   ○ Go live
  ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━   58%   1:41 / ~2:55
  ⠹ [5/9] Building frontend assets  0:52
    ✓ 1166 modules transformed.
```

When it ends (the block is replaced by this, then the links, then the bell):

```
  ✓ Deployed nesthus.no in 2:41   host-prod
    3a5f4d93 → 7c1e0b22, 2 new commits
    Build     4f2a91

  Code      ✓ Pull          already up to date                         1.2s
  Backend   ✓ PHP deps      nothing to install                         2.1s
            ✓ Migrations    none pending                               0.9s
  Frontend  ✓ JS deps       up to date                                 1.4s
            ✓ Build         client + SSR, 4566 modules                1:34
  Caches    ↷ Cache config  skipped (--no-optimize)                       -
  Go live   ✓ Workers       12 restarted                               8.0s

  Shipped   7c1e0b22 Fix the tide table
            1b2f3c4d Add the sunrise card

  ran  2026-12-17 14:02:11 to 14:04:52 CET
  log  ~/.local/state/nesthus-deploy/nesthus-prod/2026-12-17T14-02-11/

  ● Links

    Site      https://nesthus.no
    Health    https://nesthus.no/up  returns 200
```

A step that fails stops the run with `✗ Deploy failed at <step> after <time> (exit <n>)`, the tabs, the error lines
(below), the last 25 lines of the step's log and of `deploy.log`, and no Links block. Ctrl-C ends with `Deploy aborted`,
exit status 130, and the step's processes killed.

### The failure view: the line that names the error

A tool that prints its cause early (a `docker build` whose `apt-get` timed out, an `npm ci`) goes on to print many
more lines, so the cause is far above the last 25. The failure view therefore also picks the lines of the failing
step's log that look like errors and shows them first, under a heading in the same style as the log tails:

```
  ✗ Deploy failed at Build image after 2:14 (exit 100)

  ✗ Code   ○ Backend   ○ Frontend

  ── the error ──
    E: Could not connect to deb.debian.org:80 - connect (110: Connection timed out)

  ── up.log ──
    ... the last 25 lines ...
```

- The lines are those that match `UI_ERROR_PATTERN` (case-insensitive, `grep -E`), in log order, the first ones first,
  consecutive duplicates collapsed, at most `UI_ERROR_LINES` (8); more than that ends with a dim `… and N more in the
  log`. They are printed in red (when colour is on) and **whole**: not cut to the terminal width, the terminal wraps them.
  The core's own `command failed (exit N): ...` line is never one of them (the title says it already).
- A line is never printed twice. A match that is among the last 25 lines shown below is not repeated in the block: it is
  printed red inside the tail, and when every match is in the tail there is no `the error` block. With no match at
  all the view is as it was.
- If the step's log has no match, the script's own output (the run dir's `deploy.log`, where a `die` message lands) is
  searched the same way, and the heading says `the error (script output)`.
- Plain mode (no tty, nothing redrawn) shows no tails, since the tool's output has already streamed past; it prints the
  same `the error` block right after the failure title, so the cause is repeated where the eye ends up.
- The root `deploy.log` gets the same lines as an `errors:` block above its `RESULT:` line.
- Nothing here can break the failure path: an invalid `UI_ERROR_PATTERN` just means no block. Exit code, the one bell
  last and the missing Links are the same as before.

Without UTF-8 in the locale, or with `NO_COLOR` set, or `UI_ASCII=1`, the glyphs fall back to ASCII (`v ! x - @ .`,
a `=` bar, a `|/-\` spinner). Colour needs a terminal on stdout, no `NO_COLOR`, and a `TERM` that is not `dumb`.

**Containers have no UTF-8 locale by default** (`LANG` unset, or `POSIX`), so a deploy run inside a container
(`docker exec`, `docker compose exec`, a test run there) shows the ASCII glyphs even in a UTF-8 terminal. nesthus's
tests hit this. To get the Unicode look, give the container a UTF-8 locale: `LANG=C.UTF-8` (Debian and Alpine images
have it; no locale package needed) in the image's `ENV`, in the compose `environment:`, or in the command
(`docker exec -e LC_ALL=C.UTF-8 ...`), or `export LC_ALL=C.UTF-8` in `deploy.sh` before sourcing the core (the core
reads `LC_ALL`, then `LC_CTYPE`, then `LANG`, at source time and again in `ui_init`). Set the locale rather than
forcing glyphs: it also makes the core's text trimming count characters, not bytes, so a long line cannot be cut in the
middle of a multibyte character. A test that wants ASCII output sets `UI_ASCII=1`.

## The guarantees

- **One bell.** Exactly one BEL (`\a`) is written, it is the last byte the run writes to the terminal, on success, on
  failure and on Ctrl-C. Nothing pings in the middle.
- **No tool bytes on the terminal (live mode).** The script's stdout and stderr go to `deploy.log` in the run directory,
  every tool run through `capture` goes to its step's log, and the only bytes that reach the terminal are written by the
  core on fd 3. A tool's own BEL or OSC title cannot get through.
- **OSC sequences end in ST** (`ESC \`), never BEL. The progress (`OSC 9;4`) and window title (`OSC 2`) are always sent
  in live mode; the OSC 777 desktop notification only with `UI_NOTIFY=1`.
- Plain mode streams a tool's output as the tool wrote it, bytes included (that is its job: readable scrolling output
  you can pipe to a file). Only the live view promises the single bell. The core's own output in plain mode has no
  escape codes when stdout is not a terminal.

## Public API

Source order in a project's `deploy.sh`: the core, then the project file, then the plan.

### Variables a project sets

| variable | default | meaning |
|---|---|---|
| `UI_NAME` | none, **required** by `ui_init` | short project name: state dir `${XDG_STATE_HOME:-~/.local/state}/<UI_NAME>-deploy/<checkout dir>/<run>/`, window title |
| `UI_TABS` | `(Code Backend Frontend Caches "Go live")` | the phase tabs, in order; a tab with no planned step is not shown |
| `UI_LABEL` | `Deployed` | the verb of the summary title: `Deployed`, `Workers restarted` (title: `✓ <UI_LABEL> <host> in 2:41`) |
| `UI_FAIL_LABEL` | `Deploy` | the noun of the failure title: `Deploy failed at ...`, `Workers restart failed at ...` |
| `UI_COUNTER` | `0` | `1` shows `[n/N]` before the step name (position in the plan; in plain banners too) |
| `UI_NOTIFY` | `0` | `1` also sends the OSC 777 desktop notification at the end |
| `UI_ASCII` | `0` | `1` forces the ASCII glyphs |
| `UI_TRAILER` | none | name of a function whose stdout is printed after the Links block, before the bell (a health table) |
| `UI_HEAD_AFTER`, `UI_COMMITS` | none, `0` | the commit after the pull and how many are new; set by `deploy.sh` after `git pull`, drawn in the header and as `Shipped` |
| `UI_ROOT_LOG` | `deploy.log` | where the last run's plain-text log goes, relative to the directory `ui_init` runs from (see [The root log](#the-root-log-deploylog-in-the-checkout)); empty turns it off |
| `UI_ERROR_PATTERN` | `^E: \|error\|fatal\|failed\|failure\|exception\|cannot \|can't \|could not\|couldn't\|unable to\|denied\|not found\|no such\|timed out\|timeout\|refused\|unreachable\|invalid\|ERR!\|traceback\|panic` | the ERE (`grep -iE`) that picks the error lines of a failure (see [the failure view](#the-failure-view-the-line-that-names-the-error)). Extend it (`UI_ERROR_PATTERN="$UI_ERROR_PATTERN_DEFAULT|my word"`) or replace it; empty turns the block off; an invalid one is ignored |
| `UI_ERROR_LINES` | `8` | the most lines the block shows |
| `UI_SHOW_COMMITS` | `1` | `0` for a deploy that never pulls: no `<sha>, no new commits` line in the summary, and no `?` in the header when `HEAD_BEFORE` is empty. New commits (`UI_HEAD_AFTER` set) are still shown |

### Functions a project calls

| function | when | what |
|---|---|---|
| `ui_want_live` | before `ui_init` | exit 0 if a person is watching: stdout is a terminal, `TERM` is not `dumb`, `PLAIN` is not `1` |
| `ui_plan ID TAB LABEL SECS` | at the top, in order | declare a step: `ID` lower-case letters/digits/`_`, `TAB` one of `UI_TABS`, `LABEL` the short name in the summary, `SECS` the first-run estimate (later runs use this host's own average) |
| `ui_init LIVE HOST PROFILE HEAD_BEFORE` | once, after the profile is resolved and any sudo prompt is done | `LIVE` 1 or 0; `HOST` the name in the header and title; `PROFILE` goes to `ui_links` as `UI_PROFILE`; creates the run directory, installs the exit/INT/TERM traps. Not calling it is the **dry-run**: `ui_begin` prints the banner, `capture` just runs, `ui_finish` does nothing |
| `ui_begin ID TEXT` | where a step starts | ends the running step and starts `ID`; `TEXT` is shown while it runs (an unplanned `ID` is added to the first tab) |
| `capture CMD...` | for every command of a step | live: runs it in the background with its output in the step log, redrawing until it exits; plain: streams it and tees it into the log. Returns the command's status. stdin is `/dev/null` in live mode |
| `ui_detail ID TEXT` | any time | what the summary says about `ID`, overriding its summariser |
| `ui_skip ID WHY` | where `ui_begin` would have been, or right after `ui_begin ID` | the step is not run: summary row `↷ ... WHY` with `-` as time, no time on the bar. If `ID` is the running step (the step looked and found nothing to do) it ends here as skipped; for any other step nothing begins or ends |
| `ui_step_failed ID WHY` | when a step did not work but the run should go on (a worker restart or health check failing after the code is live) | the row is a red `✗` with `WHY` as its detail, `ID`'s tab shows `✗`, the step is not timed. If `ID` is the running step it ends here. At `ui_finish`: the full success summary with the problem in the title (`✗ Deployed host in 0:12, 1 problem`, red), the Links and the trailer still printed, the one bell last, and **the script exits 1**. A failure that must stop the run is just a failing `capture` |
| `ui_end_step` | rarely | ends the running step (done, or warn if it warned) and fills its summary line from `summarise_<id>`. `ui_begin` and `ui_finish` call it; call it yourself before work that belongs to no step |
| `warn TEXT` | any time | a warning that is printed to the log, marks the running step's tab yellow and is repeated in the summary |
| `ui_summary_line KEY VALUE` | before `ui_finish` | an extra line under the summary head (`Build 4f2a91`) |
| `ui_link LABEL URL [NOTE]` | in `ui_links`, or any time before `ui_finish` | a line in the Links block; an empty `URL` is ignored; a URL starting `http(s)://` is underlined blue |
| `ui_links_preview [--bare] [PROFILE]` | in a dry run, or a `make urls`-style command | prints the collected links as plain text (`Links:` and rows) on stdout; calls `ui_links` first; `--bare` leaves out the `Links:` heading; works without `ui_init` (give `PROFILE`) |
| `ui_suspend` / `ui_resume` | around an interactive prompt | hands the terminal back (block cleared, cursor and wrap restored, stdout/stderr point at the terminal again), and takes it again. No-ops outside live mode |
| `ui_wait CMD...` | a probe whose stdout you need | runs `CMD` (command or function, in a subshell) while the view keeps animating; its stdout is printed on `ui_wait`'s own stdout afterwards, so `x=$(ui_wait curl ...)` works; its stderr goes to the log; returns its status. Inside `CMD`, `ui_wait`, `ui_pause` and `capture` do not draw. Ctrl-C while inside `$(ui_wait ...)` lets `CMD` finish by itself |
| `ui_pause SECS` | instead of `sleep` in a wait loop | sleeps while redrawing (whole seconds; anything else just sleeps) |
| `ui_on_exit_add FN` | any time | run `FN` when the script exits, however it exits (kill a sudo keep-alive); runs from the exit trap with `set +e`, before the failure report |
| `ui_finish` | last | success: summary, `Shipped`, warnings and log path, Links, trailer, title, then the bell (and `exit 1` after it if a step was marked with `ui_step_failed`). Failure and Ctrl-C do not call it: the lib-owned exit trap prints the failure view, **without** links, then the bell |
| `ui_summarise_composer`, `_yarn`, `_npm`, `_migrate`, `_cargo`, `_vite`, `_supervisor` | inside a project's `summarise_<id>` | read a log on stdin, print one short line (`nothing to install`, `2 ran`, `client + SSR, 4566 modules`, `12 restarted`), `done` when they do not recognise it. `_supervisor` counts programs `supervisorctl restart` reports as `started` and programs `supervisorctl update` reports as `added process group` or `updated process group` (so an update-only run says `3 restarted`, not `nothing restarted`) |

### Functions a project defines (all optional)

| function | meaning |
|---|---|
| `summarise_<id>` | reads step `<id>`'s log on stdin, prints one line for the summary: `summarise_composer() { ui_summarise_composer; }` |
| `ui_links` | calls `ui_link` for the profile in `$UI_PROFILE`. Called once by `ui_finish` (and `ui_links_preview`), its stdout discarded, a failure ignored |

### Other things the core exposes

`ui_theme` (recomputes colours and glyphs; runs at source time and in `ui_init`), the colour variables `U_RESET U_BOLD
U_DIM U_RED U_GREEN U_YELLOW U_VIOLET U_LINK` and glyph variables `UI_S_*` (empty or ASCII as above; use them in a
trailer), `ui_plural N WORD`, `ui_fit TEXT WIDTH`, `ui_sanitize` (stdin to plain text, for printing a tool's output),
`UI_RUN_DIR` (this run's directory), `UI_PROFILE`, `UI_VERSION`.

### Files a run leaves

`<state>/<UI_NAME>-deploy/<checkout dir>/<run>/` holds `deploy.log` (the script's own stdout/stderr, live mode), one
`<step id>.log` per step, and the directory above it a `timings` file (a running average per step, so the bar learns how
long this host's build takes). The newest 15 runs are kept.

### The root log: `deploy.log` in the checkout

`UI_ROOT_LOG` (default `deploy.log`; an empty value turns it off) is a plain-text file in the directory `ui_init` runs
from, which is the checkout root because `deploy.sh` `cd`s there first. A relative value is resolved against that
directory, an absolute one is used as is. It exists so that when a deploy fails the log is right there, not three
directories down in the state dir. Nothing is written in a dry run (no `ui_init`).

- **It holds the last run only.** `ui_init` truncates it. Older runs stay in the state dir (newest 15). One file per
  checkout, mode 600 (tool output can hold sensitive values; an existing wider mode is tightened).
- **It fills as the run goes**, so a run that is killed (SIGKILL, a closed terminal) still leaves everything up to its
  last finished step: first a header (name, host, profile, start time with date, head before, checkout, run directory,
  live or plain); then, each time a step ends (done, warn, failed, skipped, `ui_step_failed`), one section: a heading
  `--- [2/4] PHP deps (composer) | Backend | done | 0.1s`, the summary line (or the skip or problem reason) and that step's
  log.
- **At the end, on every exit path** (`ui_finish`, `ui_finish` with problems, a failure, Ctrl-C or TERM): the
  still-running step's section (state `failed` or `aborted`), the script's own output (the run dir's `deploy.log`, live
  mode), the warnings and problems, on success the links as plain text, and a last line
  `RESULT: Deployed | exit 0 | took 41s | ended 2026-12-18 10:15:03 +0100`, or `Deployed with 1 problem | exit 1`,
  `Deploy failed at <step> | exit 3`, `Deploy aborted at <step> | exit 130` (`UI_LABEL` and `UI_FAIL_LABEL` supply the
  words). On a failure an `errors:` block with the error lines of the failure view comes right above it.
- **Plain text only:** escape sequences (CSI, OSC) and control bytes (BEL) are stripped from tool output on the way in,
  and a CR progress line keeps only its last state. Works in live and in plain mode.
- **It never breaks a deploy.** If the file cannot be created or written (a read-only checkout, a full disk, a directory
  named `deploy.log`) there is simply no file: no error on the terminal, the exit status and the bell are untouched.
  The first failed write turns the file off for the rest of the run.
- The terminal's footer names it under the state-dir line (`./deploy.log`), on success and on failure, and only when
  the file was written.

It must be gitignored: `deploy-ui/bin/vendor <checkout>` appends `/deploy.log` to the project's `.gitignore` (with a
comment, once) unless `git check-ignore deploy.log` already says it is ignored, and `--check` notes a project where it
is not. A project that sets another `UI_ROOT_LOG` name adds that to its `.gitignore` itself.

## A project

Two files. `bin/lib/deploy-ui.sh` is the vendored core and is never edited. `bin/lib/deploy-ui.project.sh` is the
project's own part; `bin/deploy.sh` keeps its steps and its profile resolution.

`bin/lib/deploy-ui.project.sh`:

```bash
# shellcheck shell=bash
UI_NAME=myapp
UI_TABS=(Code Backend Frontend "Go live")

summarise_composer() { ui_summarise_composer; }
summarise_yarn() { ui_summarise_yarn; }
summarise_migrate() { ui_summarise_migrate; }

# One place chooses the links for the profile. Production never prints local credentials.
ui_links() {
	case "$UI_PROFILE" in
	docker)
		ui_link App http://localhost:8100
		ui_link Mailpit http://localhost:8025/mailpit/ "shared inbox"
		ui_link Postgres 127.0.0.1:5433 "db=myapp user=myapp"
		;;
	host-prod) ui_link Site https://myapp.example "health: /up" ;;
	*) ui_link App "${APP_URL:-http://localhost}" ;;
	esac
}
```

`bin/deploy.sh` (profiles, plan, init, steps, finish):

```bash
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
. bin/lib/deploy-ui.sh
. bin/lib/deploy-ui.project.sh

PROFILE=$(resolve_profile)             # the project's own: docker, host-dev, host-prod, ...
DRY_RUN=0; [ "${1:-}" = --dry-run ] && DRY_RUN=1

ui_plan pull    Code     "Pull"       2
ui_plan composer Backend "PHP deps"   6
ui_plan build   Frontend "Build"     45
ui_plan workers "Go live" "Workers"   8

if [ "$DRY_RUN" = 1 ]; then
	echo "[dry-run] git pull, composer install, yarn build, restart workers"
	ui_links_preview "$PROFILE"
	exit 0
fi

# live view when a person watches, plain streaming otherwise (PLAIN=1, a pipe, TERM=dumb)
if ui_want_live; then ui_init 1 myapp.example "$PROFILE" "$(git rev-parse --short=8 HEAD)"
else ui_init 0 myapp.example "$PROFILE" "$(git rev-parse --short=8 HEAD)"; fi

ui_begin pull "Pulling latest code";        capture git pull --ff-only
UI_HEAD_AFTER=$(git rev-parse --short=8 HEAD)
UI_COMMITS=$(git rev-list --count "$UI_HEAD_BEFORE..$UI_HEAD_AFTER" 2>/dev/null || echo 0)
ui_begin composer "Installing PHP dependencies"; capture composer install --no-interaction
ui_begin build "Building frontend assets";  capture yarn build
ui_begin workers "Restarting workers";      capture ./restart-workers.sh
ui_finish
```

(The working copy of that example, with test knobs, is [`tests/fixtures/example/`](tests/fixtures/example/).)

## Live, plain and dry-run

| mode | when | what you get |
|---|---|---|
| live | `ui_init 1`: `ui_want_live` is true (stdout a terminal, `TERM` not `dumb`, `PLAIN` not `1`) | the redrawn block; all tool output in logs; summary, links, bell |
| plain | `ui_init 0`: `PLAIN=1`, stdout not a terminal, `TERM=dumb` | step banners, tool output streaming and tee'd into the same logs, the same summary and links; a bell only when stdout is a terminal |
| dry-run | `ui_init` not called | `ui_begin` prints banners, `capture` runs the command and nothing is logged, `ui_finish` does nothing; print `ui_links_preview` yourself |

`ui_init 1` while stdout is not a terminal also works (frames to a file); use `ui_want_live`.

### A function under `capture` and `set -e`

`capture` can run a shell function, but **a function with several commands behaves differently in live and plain
mode**. Live mode runs it in a background subshell, where `set -e` is on: the first failing command stops it. Plain
mode runs it in a pipeline (`... | tee`) inside `|| rc=$?`, a context where bash ignores `set -e` for the whole
function (setting it again inside, or wrapping the body in a `( set -e; ... )` subshell, does not help): it carries
on past the failure and only the last command's status counts. A deploy that passes live can then hide a failure in
plain mode (or the reverse).

**Recommended: chain with `|| return`** (`cmd1 || return; cmd2 || return; cmd3`), which stops at the same place in
every mode and returns the failing command's status. The alternative is to put the commands in a script file and
`capture ./that-script.sh`, whose own `set -e` is a normal one. `tests/run.sh` (`test_capture_chain`) pins both
behaviours.

## Vendoring and the drift check

```
deploy-ui/bin/vendor <checkout>                       # writes <checkout>/bin/lib/deploy-ui.sh, gitignores /deploy.log
deploy-ui/bin/vendor --check <checkout> [<checkout>...]  # exit 1 on a hand edit; says current or outdated
```

The copy starts with three header lines and then the core, byte for byte:

```
# Vendored from terje-web-tools/deploy-ui 1.1.0. Do not edit this copy: change deploy-ui and run deploy-ui/bin/vendor <checkout>.
# deploy-ui-sha256: <64 hex digits>
# ---
# shellcheck shell=bash
...
```

The hash is the sha256 of everything **after the first line that is exactly `# ---`** (the third line). Each project
carries a small test that recomputes it, so a hand edit fails CI and the fix is a change here plus a re-vendor.

Shell:

```bash
f=bin/lib/deploy-ui.sh
want=$(sed -n 's/^# deploy-ui-sha256: //p' "$f")
got=$(awk 'f{print} /^# ---$/ && !f{f=1}' "$f" | (sha256sum 2>/dev/null || shasum -a 256) | cut -d' ' -f1)
[ "$want" = "$got" ] || { echo "bin/lib/deploy-ui.sh was edited by hand" >&2; exit 1; }
```

PHP (Pest):

```php
test('the vendored deploy-ui is untouched', function () {
    $file = file_get_contents(base_path('bin/lib/deploy-ui.sh'));
    preg_match('/^# deploy-ui-sha256: ([0-9a-f]{64})$/m', $file, $m);
    $body = substr($file, strpos($file, "\n# ---\n") + strlen("\n# ---\n"));
    expect(hash('sha256', $body))->toBe($m[1]);
});
```

Rust (`tests/`, no crate needed; `sha256sum` on Linux, `shasum` on macOS):

```rust
#[test]
fn vendored_deploy_ui_is_untouched() {
    let script = r#"f=bin/lib/deploy-ui.sh
want=$(sed -n 's/^# deploy-ui-sha256: //p' "$f")
got=$(awk 'f{print} /^# ---$/ && !f{f=1}' "$f" | (sha256sum 2>/dev/null || shasum -a 256) | cut -d' ' -f1)
[ -n "$want" ] && [ "$want" = "$got" ]"#;
    let status = std::process::Command::new("sh").args(["-c", script]).status().unwrap();
    assert!(status.success(), "bin/lib/deploy-ui.sh was edited by hand: change terje-web-tools/deploy-ui and re-vendor");
}
```

`--check` also tells whether a copy is the current version (`ok ...: current` or `ok ...: outdated (vendored 1.0.0,
current 1.1.0)`); an outdated but untouched copy is not an error.

Releasing a change: bump `UI_VERSION` in `lib/deploy-ui.sh`, run both test suites, merge, tag `deploy-ui-vX.Y.Z`, then
`deploy-ui/bin/vendor <checkout>` in each project and run that project's deploy tests.

## The rules the core is written under

The deploy scripts run under macOS's `/bin/bash` 3.2 and BSD userland as well as bash 5 and GNU tools, and under the
caller's `set -euo pipefail`. `tests/run.sh` greps the core for these:

- no associative arrays, no `declare`/`local -g` or `-n`, no `mapfile`/`readarray`, no `${x,,}`/`${x^^}`, no `${x@Q}`,
  no negative array indexes, no `;;&`, no `[[ -v ]]`, no `wait -n`, no `coproc`, no `printf '%(...)T'`;
- no `&>>` or `|&`; no GNU `sed '\|'`, `sed -i`, `grep -P`, `readlink -f`; no `date +%N`-style sub-second `date`
  (bash 5's `EPOCHREALTIME`, then GNU `date +%s%N`, then perl, then whole seconds);
- no `"${a[@]}"` of an array that can be empty (3.2 calls it unbound under `set -u`): write `${a[@]+"${a[@]}"}`;
- no `\~` in a substitution replacement (3.2 keeps the backslash) and no nested `${v:-/...}` inside a substitution
  pattern (3.2: "bad substitution"): put both parts in variables first;
- no `[ ... ] && cmd` as the last statement of a function (it returns 1 under `set -e`);
- every OSC ends in ST, the bell is written once, in `ui_close`.

## Tests

```
/bin/bash deploy-ui/tests/run.sh              # macOS: bash 3.2, BSD script and tools
deploy-ui/tests/run-linux.sh                  # Debian in Docker: bash 5, util-linux script, GNU tools
/bin/bash deploy-ui/tests/run.sh vendor       # only the tests whose name contains "vendor"
```

No dependencies besides `script`, `awk`, `sed`, `grep` and `perl` or GNU `date`. The suite runs the example project
in `tests/fixtures/example/` and the scenarios in `tests/fixtures/features.sh` under a pty (it detects BSD
`script -q /dev/null cmd` and util-linux `script -qec "cmd" /dev/null`) and checks the terminal's bytes: one BEL and
it is last, on success, failure and Ctrl-C; no tool bytes reach the terminal; every OSC ends in ST; no Links after a
failure; plain mode; skip, suspend/resume, wait, pause, the counter, the 99% cap, the exit hooks, the trailer
order; the summarisers on sample logs; the bash 3.2 greps; `bin/vendor` and `--check`.
