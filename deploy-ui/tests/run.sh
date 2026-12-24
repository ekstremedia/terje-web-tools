#!/usr/bin/env bash
# deploy-ui's tests: a dependency-free runner, no bats needed.
#
#   /bin/bash tests/run.sh            all tests (bash 3.2 on a Mac, which is the point)
#   bash tests/run.sh live            only the tests whose name contains "live"
#   tests/run-linux.sh                the same suite in Docker (bash 5, util-linux `script`)
#
# The live view only switches on for a terminal, so most tests run the example
# project under a pty made by `script`. BSD `script` (macOS) and util-linux
# `script` (Linux) take different arguments; the harness below detects which one
# it has. The fixtures run under the same bash that runs this file.
#
# Written for bash 3.2 like everything else here: no associative arrays, no
# mapfile, no ${x,,}.

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
LIB=$ROOT/lib/deploy-ui.sh
VENDOR=$ROOT/bin/vendor
FIX=$ROOT/tests/fixtures
TMP=$(mktemp -d "${TMPDIR:-/tmp}/deploy-ui-tests.XXXXXX")
TMP=$(cd "$TMP" && pwd -P)
trap 'rm -rf "$TMP"' EXIT
: >"$TMP/.pass"
: >"$TMP/.fail"
CUR=''

case "$(uname -s)" in
Darwin) UTF8=en_US.UTF-8 ;;
*) UTF8=C.UTF-8 ;;
esac

# --- assertions -------------------------------------------------------------

_pass() { echo . >>"$TMP/.pass"; }
_fail() {
	echo "$CUR: $*" >>"$TMP/.fail"
	printf '    FAIL  %s\n' "$*"
}

# assert_eq WHAT EXPECTED ACTUAL
assert_eq() {
	if [ "$2" = "$3" ]; then
		_pass
	else
		_fail "$1: expected [$2], got [$3]"
	fi
}

# assert_has FILE NEEDLE [WHAT] - FILE contains the literal NEEDLE.
assert_has() {
	if LC_ALL=C grep -aqF -- "$2" "$1"; then
		_pass
	else
		_fail "${3:-$2}: not found in $(basename "$1")"
	fi
}

assert_lacks() {
	if LC_ALL=C grep -aqF -- "$2" "$1"; then
		_fail "${3:-$2}: found in $(basename "$1")"
	else
		_pass
	fi
}

# assert_true WHAT cmd... - the command succeeds.
assert_true() {
	local what=$1
	shift
	if "$@"; then
		_pass
	else
		_fail "$what"
	fi
}

# count_byte FILE OCTAL - how many times that byte occurs.
count_byte() {
	LC_ALL=C tr -cd "$2" <"$1" | wc -c | tr -d ' '
}

last_byte() {
	tail -c 1 "$1" | od -An -tx1 | tr -d ' \n'
}

# offset FILE NEEDLE - byte offset of the first occurrence, or -1.
offset() {
	local o
	o=$(LC_ALL=C grep -abo -F -- "$2" "$1" | head -n 1 | cut -d: -f1)
	echo "${o:--1}"
}

# --- the pty harness ----------------------------------------------------------

PTY=''
if script --version 2>&1 | grep -q util-linux; then
	PTY=util
elif script -q /dev/null true >/dev/null 2>&1 </dev/null; then
	PTY=bsd
fi

# run_to SECONDS OUT cmd... - run with a time limit; the status is in RC.
RC=0
run_to() {
	local limit=$1 out=$2 pid wd i
	shift 2
	# Job control on, so the background job keeps SIGINT: a plain `&` in a script
	# starts it with SIGINT ignored, and the shell under test could not trap it.
	set -m
	"$@" >"$out" 2>&1 </dev/null &
	pid=$!
	set +m
	(
		i=0
		while [ "$i" -lt "$limit" ] && kill -0 "$pid" 2>/dev/null; do
			sleep 1
			i=$((i + 1))
		done
		kill -9 "$pid" 2>/dev/null
	) >/dev/null 2>&1 </dev/null &
	wd=$!
	RC=0
	wait "$pid" 2>/dev/null || RC=$?
	kill "$wd" 2>/dev/null
	wait "$wd" 2>/dev/null
	return 0
}

# run_pty OUT cmd... - run under a pty; OUT gets everything the terminal received.
run_pty() {
	local out=$1
	shift
	case "$PTY" in
	bsd) run_to 60 "$out" script -q /dev/null "$@" ;;
	util) run_to 60 "$out" script -qec "$(printf '%q ' "$@")" /dev/null ;;
	*)
		echo "no usable \`script\` for a pty" >&2
		return 1
		;;
	esac
}

# The environment every fixture run gets, in a fresh directory per call:
#   new_run NAME  -> RUN (the directory), with home/, state/, out/, work/<name>
new_run() {
	RUN="$TMP/$CUR.$1.$$.$RANDOM"
	mkdir -p "$RUN/home" "$RUN/state" "$RUN/out" "$RUN/work/$1"
}

# example_env - the environment, as arguments for env.
envs() {
	printf '%s\n' "HOME=$RUN/home" "XDG_STATE_HOME=$RUN/state" "TERM=xterm-256color" \
		"LC_ALL=$UTF8" "DEPLOY_UI_LIB=${LIB_UNDER_TEST:-$LIB}" "EX_OUT=$RUN/out" "BASH_ENV="
}

# ex_pty OUT NAME SCRIPT [VAR=value]... -- args... - run a fixture script under a pty.
ex_pty() {
	local out=$1 name=$2 script=$3 extra=() args=()
	shift 3
	while [ $# -gt 0 ] && [ "$1" != -- ]; do
		extra+=("$1")
		shift
	done
	if [ "${1:-}" = -- ]; then
		shift
	fi
	args=("$@")
	local e=()
	while IFS= read -r line; do e+=("$line"); done < <(envs)
	(
		cd "$RUN/work/$name" &&
			run_pty "$out" env "${e[@]}" ${extra[@]+"${extra[@]}"} "$BASH" "$script" ${args[@]+"${args[@]}"}
		echo "$RC" >"$RUN/rc"
	)
	RC=$(cat "$RUN/rc")
}

# ex_plain OUT NAME SCRIPT [VAR=value]... -- args... - the same, without a terminal.
ex_plain() {
	local out=$1 name=$2 script=$3 extra=() args=()
	shift 3
	while [ $# -gt 0 ] && [ "$1" != -- ]; do
		extra+=("$1")
		shift
	done
	if [ "${1:-}" = -- ]; then
		shift
	fi
	args=("$@")
	local e=()
	while IFS= read -r line; do e+=("$line"); done < <(envs)
	(
		cd "$RUN/work/$name" &&
			run_to 60 "$out" env "${e[@]}" ${extra[@]+"${extra[@]}"} "$BASH" "$script" ${args[@]+"${args[@]}"}
		echo "$RC" >"$RUN/rc"
	)
	RC=$(cat "$RUN/rc")
}

# The tests that need a terminal; without a usable `script` they are skipped, and
# test_pty_available says so loudly.
PTY_TESTS="test_live_success test_live_notify_on test_live_failure test_live_sigint test_ascii_fallback
	test_live_unicode_and_colour test_plain_on_a_terminal test_skip test_suspend_resume test_wait
	test_pause test_counter test_exit_hooks test_summary_extras test_vendor test_skip_active test_step_failed
	test_failure_errors_far test_failure_errors_near test_failure_errors_many test_failure_errors_none
	test_failure_errors_script test_failure_errors_pattern
	test_capture_chain test_root_log_success test_root_log_failure test_root_log_sigint test_root_log_unwritable"

EXAMPLE=$FIX/example/deploy.sh
FEATURES=$FIX/features.sh

# one_bell_last FILE - exactly one BEL, and it is the last byte.
one_bell_last() {
	assert_eq "BEL count" 1 "$(count_byte "$1" '\007')"
	assert_eq "last byte is BEL" 07 "$(last_byte "$1")"
}

# osc_ends_in_st FILE - at least one OSC was sent, and each ends in ESC \, none in BEL.
osc_ends_in_st() {
	local opened closed bad
	opened=$(LC_ALL=C grep -ao $'\033\\]' "$1" | wc -l | tr -d ' ')
	closed=$(LC_ALL=C grep -ao $'\033\\][^\a\033]*\033\\\\' "$1" | wc -l | tr -d ' ')
	bad=$(LC_ALL=C grep -ac $'\033\\][^\033\a]*\a' "$1" || true)
	assert_true "some OSC sent" test "$opened" -gt 0
	assert_eq "OSC opened vs closed with ST" "$opened" "$closed"
	assert_eq "OSC ended by BEL" 0 "$bad"
}

state_dir_of() { # the one run directory of the example project in this run
	local d
	for d in "$RUN"/state/*-deploy/*/20*; do
		if [ -d "$d" ]; then
			echo "$d"
			return 0
		fi
	done
	return 1
}

# --- tests: the live view ---------------------------------------------------------

test_pty_available() {
	assert_true "a pty harness works (script flavour: ${PTY:-none})" test -n "$PTY"
}

test_live_success() {
	new_run example
	ex_pty "$RUN/o" example "$EXAMPLE" PROFILE=docker
	assert_eq "exit code" 0 "$RC"
	assert_true "the footer says when it ran" grep -aqE 'ran  [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]{8} to [0-9:]{8} ' "$RUN/o"
	one_bell_last "$RUN/o"
	assert_has "$RUN/o" Backend
	assert_has "$RUN/o" Frontend
	assert_has "$RUN/o" "Go live"
	assert_has "$RUN/o" "Deployed example.test"
	assert_has "$RUN/o" "nothing to install" "composer summary"
	assert_has "$RUN/o" "1 restarted" "workers summary"
	assert_has "$RUN/o" Links
	assert_has "$RUN/o" http://localhost:8100
	assert_has "$RUN/o" http://localhost:8025/mailpit/
	assert_has "$RUN/o" "shared inbox"
	assert_has "$RUN/o" 127.0.0.1:5433
	assert_lacks "$RUN/o" Empty "a link without a URL is dropped"
	assert_lacks "$RUN/o" "from a tool" "a tool's OSC title"
	assert_lacks "$RUN/o" "title two" "a tool's ST-ended title"
	assert_lacks "$RUN/o" $'\033]777;' "desktop notification is off by default"
	osc_ends_in_st "$RUN/o"
	# The block order: summary, then Links, then the bell.
	local a b c
	a=$(offset "$RUN/o" "Deployed example.test")
	b=$(offset "$RUN/o" "Links")
	c=$(offset "$RUN/o" "http://localhost:8100")
	assert_true "Links after the summary" test "$b" -gt "$a"
	assert_true "URL after the Links heading" test "$c" -gt "$b"
	# The tool's output is in the step logs, not on the terminal.
	local d
	d=$(state_dir_of)
	assert_has "$d/pull.log" "Already up to date."
	assert_has "$d/composer.log" "Nothing to install"
	assert_true "timings were written" test -s "$RUN/state/example-deploy/example/timings"
}

test_live_notify_on() {
	new_run example
	ex_pty "$RUN/o" example "$EXAMPLE" UI_NOTIFY=1
	assert_eq "exit code" 0 "$RC"
	assert_has "$RUN/o" $'\033]777;notify;example;' "OSC 777 with UI_NOTIFY=1"
	osc_ends_in_st "$RUN/o"
	one_bell_last "$RUN/o"
}

test_live_failure() {
	new_run example
	ex_pty "$RUN/o" example "$EXAMPLE" PROFILE=docker EX_FAIL=3
	assert_eq "exit code is the failing step's" 3 "$RC"
	assert_has "$RUN/o" "Deploy failed"
	assert_has "$RUN/o" "Building frontend assets"
	assert_has "$RUN/o" "building client" "log tail"
	assert_lacks "$RUN/o" "Deployed example.test"
	assert_lacks "$RUN/o" Links "no Links block after a failure"
	assert_lacks "$RUN/o" http://localhost:8100
	assert_true "the footer says when it ran" grep -aqE 'ran  [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]{8} to [0-9:]{8} ' "$RUN/o"
	one_bell_last "$RUN/o"
	osc_ends_in_st "$RUN/o"
}

test_live_sigint() {
	new_run example
	ex_pty "$RUN/o" example "$EXAMPLE" EX_SIGINT=1 EX_PIDFILE="$RUN/out/pid"
	assert_eq "exit code" 130 "$RC"
	assert_has "$RUN/o" "Deploy aborted"
	assert_lacks "$RUN/o" Links
	one_bell_last "$RUN/o"
	local pid sleeper
	sleep 1
	pid=$(cat "$RUN/out/pid" 2>/dev/null || echo 0)
	sleeper=$(cat "$RUN/out/pid.sleep" 2>/dev/null || echo 0)
	assert_true "the step's process is gone" test "$pid" != 0
	assert_true "the step's process is killed" bash -c '! kill -0 "$1" 2>/dev/null' _ "$pid"
	assert_true "the step's child is killed" bash -c '! kill -0 "$1" 2>/dev/null' _ "$sleeper"
}

test_ascii_fallback() {
	new_run example
	ex_pty "$RUN/o" example "$EXAMPLE" PROFILE=docker LC_ALL=C
	assert_eq "exit code" 0 "$RC"
	assert_eq "bytes above 127" 0 "$(LC_ALL=C grep -ac $'[\x80-\xff]' "$RUN/o" || true)"
	assert_has "$RUN/o" "Deployed example.test"
	assert_has "$RUN/o" Links
	one_bell_last "$RUN/o"

	new_run example
	ex_pty "$RUN/o" example "$EXAMPLE" PROFILE=docker NO_COLOR=1
	assert_eq "exit code (NO_COLOR)" 0 "$RC"
	assert_eq "bytes above 127 (NO_COLOR)" 0 "$(LC_ALL=C grep -ac $'[\x80-\xff]' "$RUN/o" || true)"
	assert_eq "colour sequences (NO_COLOR)" 0 "$(LC_ALL=C grep -ac $'\033\\[[0-9;]*m' "$RUN/o" || true)"
	assert_has "$RUN/o" "Deployed example.test"
	one_bell_last "$RUN/o"
}

test_live_unicode_and_colour() {
	new_run example
	ex_pty "$RUN/o" example "$EXAMPLE" PROFILE=docker
	assert_has "$RUN/o" "✓" "unicode check mark"
	assert_has "$RUN/o" "●" "links bullet"
	assert_has "$RUN/o" $'\033[34;4mhttp://localhost:8100' "underlined blue URL"
}

# --- tests: plain mode and dry runs --------------------------------------------------

test_plain_not_a_terminal() {
	new_run example
	# Plain mode streams a tool's output as it is (a tool's own escape codes and bell are
	# its business there; only the live view guarantees one bell), so the tools are quiet.
	ex_plain "$RUN/o" example "$EXAMPLE" PROFILE=docker EX_PULL=stub-composer
	assert_eq "exit code" 0 "$RC"
	assert_eq "escape bytes" 0 "$(count_byte "$RUN/o" '\033')"
	assert_eq "BEL bytes" 0 "$(count_byte "$RUN/o" '\007')"
	assert_has "$RUN/o" "▸ Pulling latest code" "step banner"
	assert_has "$RUN/o" "Nothing to install, update or remove" "streamed tool output"
	assert_has "$RUN/o" "Deployed example.test"
	assert_has "$RUN/o" "nothing to install"
	assert_has "$RUN/o" Links
	assert_has "$RUN/o" "Mailpit"
	assert_has "$RUN/o" "http://localhost:8025/mailpit/"
	# The step logs hold the output, as in live mode.
	assert_has "$(state_dir_of)/build.log" "building client"
}

test_plain_on_a_terminal() {
	new_run example
	ex_pty "$RUN/o" example "$EXAMPLE" PROFILE=host-prod EX_PULL=stub-composer -- --plain
	assert_eq "exit code" 0 "$RC"
	assert_has "$RUN/o" "▸" "step banner"
	assert_has "$RUN/o" "Building frontend assets"
	assert_has "$RUN/o" "building client" "streamed tool output"
	assert_lacks "$RUN/o" $'\033[?2026h' "no redrawn block"
	assert_has "$RUN/o" "https://example.test"
	assert_has "$RUN/o" "health: /up"
	one_bell_last "$RUN/o"
	new_run example
	ex_pty "$RUN/o" example "$EXAMPLE" TERM=dumb EX_PULL=stub-composer
	assert_eq "exit code (TERM=dumb)" 0 "$RC"
	assert_lacks "$RUN/o" $'\033[?2026h' "TERM=dumb is plain"
	assert_eq "no escape bytes (TERM=dumb)" 0 "$(count_byte "$RUN/o" '\033')"
	one_bell_last "$RUN/o"
}

test_plain_failure() {
	new_run example
	ex_plain "$RUN/o" example "$EXAMPLE" EX_FAIL=5 EX_PULL=stub-composer
	assert_eq "exit code" 5 "$RC"
	assert_has "$RUN/o" "Deploy failed at Building frontend assets"
	assert_lacks "$RUN/o" Links
	assert_eq "BEL bytes" 0 "$(count_byte "$RUN/o" '\007')"
}

test_dry_run() {
	new_run example
	ex_plain "$RUN/o" example "$EXAMPLE" PROFILE=docker -- --dry-run
	assert_eq "exit code" 0 "$RC"
	assert_has "$RUN/o" "[dry-run]"
	assert_has "$RUN/o" "Links:"
	assert_has "$RUN/o" "http://localhost:8100"
	assert_eq "escape bytes" 0 "$(count_byte "$RUN/o" '\033')"
	assert_true "no state directory in a dry run" test ! -d "$RUN/state/example-deploy"
	assert_true "no root log in a dry run" test ! -e "$RUN/work/example/deploy.log"
	new_run example
	ex_plain "$RUN/o" example "$FEATURES" EX_DRY=1 -- skip
	assert_eq "exit code (steps without ui_init)" 0 "$RC"
	assert_has "$RUN/o" "dry-run capture ran"
}

test_links_per_profile() {
	new_run example
	ex_plain "$RUN/o" example "$EXAMPLE" PROFILE=host-prod
	assert_has "$RUN/o" "https://example.test"
	assert_lacks "$RUN/o" "localhost:8025" "production prints no local links"
	assert_lacks "$RUN/o" "127.0.0.1:5433"
	new_run example
	ex_plain "$RUN/o" example "$EXAMPLE" PROFILE=host-dev
	assert_has "$RUN/o" "http://example.test:8000"
	assert_lacks "$RUN/o" "https://example.test"
}

# --- tests: the added features ----------------------------------------------------------

test_skip() {
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" -- skip
	assert_eq "exit code" 0 "$RC"
	assert_has "$RUN/o" "no database here" "the reason is in the summary"
	assert_has "$RUN/o" "↷" "skip glyph"
	assert_has "$RUN/o" "Beta"
	one_bell_last "$RUN/o"
	# A skipped step is not timed: its id is not in the timings file.
	assert_lacks "$RUN/state/features-deploy/features/timings" "b "
	assert_has "$RUN/state/features-deploy/features/timings" "a "

	new_run features
	ex_plain "$RUN/o" features "$FEATURES" EX_LIVE=0 -- skip
	assert_has "$RUN/o" "skipped: no database here"
}

test_suspend_resume() {
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" -- suspend
	assert_eq "exit code" 0 "$RC"
	assert_has "$RUN/o" PROMPT-OUT "stdout while suspended reaches the terminal"
	assert_has "$RUN/o" PROMPT-ERR "stderr while suspended reaches the terminal"
	assert_lacks "$RUN/o" HIDDEN-OUT "stdout after resume goes to the log"
	assert_lacks "$RUN/o" HIDDEN-ERR "stderr after resume goes to the log"
	assert_has "$(state_dir_of)/deploy.log" HIDDEN-OUT
	assert_has "$(state_dir_of)/deploy.log" HIDDEN-ERR
	one_bell_last "$RUN/o"
	osc_ends_in_st "$RUN/o"
}

test_wait() {
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" -- wait
	assert_eq "exit code" 0 "$RC"
	assert_eq "stdout passes through" probe-ok "$(cat "$RUN/out/wait-result")"
	assert_eq "status passes through" 7 "$(cat "$RUN/out/wait-rc")"
	assert_lacks "$RUN/o" probe-ok "the probe's stdout never reaches the terminal"
	assert_lacks "$RUN/o" probe-err
	assert_has "$(state_dir_of)/deploy.log" probe-err "stderr goes to the log"
	local frames
	frames=$(LC_ALL=C grep -ao $'\033\\[?2026h' "$RUN/o" | wc -l | tr -d ' ')
	assert_true "the view kept drawing while waiting ($frames frames)" test "$frames" -ge 8
	one_bell_last "$RUN/o"

	new_run features
	ex_plain "$RUN/o" features "$FEATURES" EX_LIVE=0 -- wait
	assert_eq "plain: stdout passes through" probe-ok "$(cat "$RUN/out/wait-result")"
	assert_eq "plain: status passes through" 7 "$(cat "$RUN/out/wait-rc")"
}

test_pause() {
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" -- pause
	assert_eq "exit code" 0 "$RC"
	local frames
	frames=$(LC_ALL=C grep -ao $'\033\\[?2026h' "$RUN/o" | wc -l | tr -d ' ')
	assert_true "ui_pause 1 redraws ($frames frames)" test "$frames" -ge 9
	one_bell_last "$RUN/o"
}

test_counter() {
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" -- counter
	assert_eq "exit code" 0 "$RC"
	assert_has "$RUN/o" "[1/3] Alpha"
	assert_has "$RUN/o" "[3/3] Gamma"
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" -- skip
	assert_lacks "$RUN/o" "[1/3]" "no counter unless UI_COUNTER=1"
}

test_exit_hooks() {
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" -- skip
	assert_has "$RUN/out/exit-ran" ran "ui_on_exit_add ran on success"
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" -- fail
	assert_eq "exit code" 4 "$RC"
	assert_has "$RUN/out/exit-ran" ran "ui_on_exit_add ran on failure"
	assert_has "$RUN/o" "boom on stderr" "the failing step's log tail"
	assert_eq "ran once" 1 "$(wc -l <"$RUN/out/exit-ran" | tr -d ' ')"
}

test_summary_extras() {
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" -- summary
	assert_eq "exit code" 0 "$RC"
	assert_has "$RUN/o" "Workers restarted features.test" "UI_LABEL in the title"
	assert_has "$RUN/o" "abc123" "ui_summary_line value"
	assert_has "$RUN/o" "Nuxt id" "ui_summary_line key"
	local s l t
	s=$(offset "$RUN/o" "Workers restarted features.test")
	l=$(offset "$RUN/o" "http://features.test")
	t=$(offset "$RUN/o" "TRAILER-LINE")
	assert_true "links after the summary" test "$l" -gt "$s"
	assert_true "trailer after the links" test "$t" -gt "$l"
	one_bell_last "$RUN/o"
	assert_true "the bell comes after the trailer" test "$(offset "$RUN/o" $'\a')" -gt "$t"
}

# --- tests: units ---------------------------------------------------------------------------

# in_lib 'script' - run a snippet with the core sourced, in a fresh bash, strict mode on.
in_lib() {
	"$BASH" -c 'set -euo pipefail; . "$1"; shift; eval "$1"' _ "${LIB_UNDER_TEST:-$LIB}" "$1"
}

test_bar_capped_at_99() {
	assert_eq "all steps done, not finished" 99 "$(in_lib '
		ui_plan a Code A 2; ui_plan b Code B 3
		ui_set STATE a done; ui_set STATE b done
		ui_clock; ui_progress; echo $UI_PCT')"
	assert_eq "all steps done, finished" 100 "$(in_lib '
		ui_plan a Code A 2; ui_plan b Code B 3
		ui_set STATE a done; ui_set STATE b done
		UI_FINAL=1; ui_clock; ui_progress; echo $UI_PCT')"
	assert_eq "half done" 40 "$(in_lib '
		ui_plan a Code A 2; ui_plan b Code B 3
		ui_set STATE a done
		ui_clock; ui_progress; echo $UI_PCT')"
	assert_eq "never backwards" 99 "$(in_lib '
		ui_plan a Code A 2; ui_plan b Code B 3
		ui_set STATE a done; ui_set STATE b done
		ui_clock; ui_progress; ui_set STATE b pending; ui_progress; echo $UI_PCT')"
	assert_eq "a skipped step takes no time" 99 "$(in_lib '
		ui_plan a Code A 2; ui_plan b Code B 30
		ui_set STATE a done; ui_set STATE b skip
		ui_clock; ui_progress; echo $UI_PCT')"
	assert_eq "no steps" 0 "$(in_lib 'ui_clock; ui_progress; echo $UI_PCT')"
}

test_step_ids() {
	assert_eq "a bad id is refused" refused "$(in_lib 'ui_plan Bad-id Code X 1 2>/dev/null || echo refused')"
	assert_eq "the state dir needs UI_NAME" refused "$(in_lib 'UI_NAME=; (ui_init 0 h p x) >/dev/null 2>&1 || echo refused')"
}

test_skip_active() {
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" -- skip_active
	assert_eq "exit code" 0 "$RC"
	assert_has "$RUN/o" "nothing to do" "the reason is in the summary"
	assert_has "$RUN/o" $'\033[2m↷' "the running step ended as skipped, not done"
	assert_has "$RUN/o" $'\033[2m↷\033[0m Beta' "the row is Beta, skipped, not overwritten by done"
	one_bell_last "$RUN/o"
	assert_lacks "$RUN/state/features-deploy/features/timings" "b " "a skipped step is not timed"
	assert_has "$RUN/state/features-deploy/features/timings" "c " "the step after it still ran"

	new_run features
	ex_plain "$RUN/o" features "$FEATURES" EX_LIVE=0 -- skip_active
	assert_has "$RUN/o" "skipped: nothing to do"
	assert_has "$RUN/o" "nothing to do" "the summary row"
	assert_lacks "$RUN/state/features-deploy/features/timings" "b "
}

test_step_failed() {
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" -- problem
	assert_eq "exit code is 1" 1 "$RC"
	assert_has "$RUN/o" "Deployed features.test in" "the success summary"
	assert_has "$RUN/o" ", 1 problem" "the title names the problem"
	assert_lacks "$RUN/o" "Deploy failed" "it is not a fatal failure"
	assert_has "$RUN/o" "restart failed (exit 3)" "the row's detail"
	local reds
	reds=$(LC_ALL=C grep -ao $'\033\\[31m✗\033\\[0m' "$RUN/o" | wc -l | tr -d ' ')
	assert_true "a red x on the title and on the row ($reds)" test "$reds" -ge 2
	assert_has "$RUN/o" "✗ Backend" "the tab shows x"
	assert_has "$RUN/o" "Gamma" "the next step still ran"
	assert_has "$RUN/state/features-deploy/features/timings" "c " "the next step was timed"
	assert_has "$RUN/o" Links "links are still printed"
	assert_has "$RUN/o" http://features.test
	assert_has "$RUN/o" TRAILER-LINE "the trailer is still printed"
	local t l r
	t=$(offset "$RUN/o" "Deployed features.test in")
	l=$(offset "$RUN/o" "http://features.test")
	r=$(offset "$RUN/o" "TRAILER-LINE")
	assert_true "links after the summary" test "$l" -gt "$t"
	assert_true "trailer after the links" test "$r" -gt "$l"
	one_bell_last "$RUN/o"
	osc_ends_in_st "$RUN/o"
	assert_eq "exit hooks ran once" 1 "$(wc -l <"$RUN/out/exit-ran" | tr -d ' ')"
	assert_lacks "$RUN/state/features-deploy/features/timings" "b " "a failed step is not timed"

	new_run features
	ex_plain "$RUN/o" features "$FEATURES" EX_LIVE=0 -- problem
	assert_eq "plain: exit code is 1" 1 "$RC"
	assert_has "$RUN/o" ", 1 problem"
	assert_has "$RUN/o" "restart failed (exit 3)"
	assert_has "$RUN/o" http://features.test
	assert_has "$RUN/o" TRAILER-LINE
}

test_show_commits() {
	new_run features
	ex_plain "$RUN/o" features "$FEATURES" EX_LIVE=0 -- summary
	assert_has "$RUN/o" "2222bbbb, no new commits" "the default head line"
	new_run features
	ex_plain "$RUN/o" features "$FEATURES" EX_LIVE=0 EX_HEAD= -- nocommits
	assert_eq "exit code" 0 "$RC"
	assert_lacks "$RUN/o" "no new commits" "UI_SHOW_COMMITS=0 hides the head line"
	assert_has "$RUN/o" "Deployed features.test"
	assert_has "$RUN/o" "Alpha" "the rest of the summary is there"
	new_run features
	ex_plain "$RUN/o" features "$FEATURES" EX_LIVE=0 EX_HEAD=2222bbbb -- newcommits
	assert_has "$RUN/o" "2222bbbb → 3333cccc, 2 new commits" "real commits are still shown"
}

test_capture_chain() {
	# A multi-command function under `capture`: in plain mode it runs where bash ignores
	# `set -e` (the README says to chain with `|| return`), in live mode `set -e` applies.
	# `a || return` behaves the same in both: the function stops, capture fails, the script stops.
	new_run features
	ex_plain "$RUN/o" features "$FEATURES" EX_LIVE=0 -- chain
	assert_eq "plain, || return: exit code" 1 "$RC"
	assert_true "plain, || return: the function stopped" test ! -e "$RUN/out/chain"
	assert_true "plain, || return: the script stopped" test ! -e "$RUN/out/after"
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" -- chain
	assert_eq "live, || return: exit code" 1 "$RC"
	assert_true "live, || return: the function stopped" test ! -e "$RUN/out/chain"
	assert_true "live, || return: the script stopped" test ! -e "$RUN/out/after"
	# Without it, plain mode carries on and live mode stops: the divergence the README warns about.
	new_run features
	ex_plain "$RUN/o" features "$FEATURES" EX_LIVE=0 -- naive
	assert_eq "plain, bare: exit code" 0 "$RC"
	assert_true "plain, bare: carries on past the failing command" test -e "$RUN/out/naive"
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" -- naive
	assert_eq "live, bare: exit code" 1 "$RC"
	assert_true "live, bare: stops at the failing command" test ! -e "$RUN/out/naive"
}

# --- tests: the error lines in the failure view ---------------------------------------------

# fail_part FILE - from the failure title to the end, in FILE.fail (what the view shows after a failure).
fail_part() {
	LC_ALL=C sed -n '/Deploy failed/,$p' "$1" >"$1.fail"
}

# occurrences FILE NEEDLE
occurrences() {
	LC_ALL=C grep -aoF -- "$2" "$1" | wc -l | tr -d ' '
}

CAUSE="E: Could not connect to deb.debian.org:80 - connect (110: Connection timed out)"

test_failure_errors_far() {
	new_run features
	local rl=$RUN/work/features/deploy.log
	ex_pty "$RUN/o" features "$FEATURES" -- err apt
	assert_eq "exit code" 1 "$RC"
	fail_part "$RUN/o"
	assert_has "$RUN/o.fail" "Deploy failed"
	assert_has "$RUN/o.fail" "the error" "the heading"
	assert_eq "the cause is on screen once" 1 "$(occurrences "$RUN/o.fail" "$CAUSE")"
	assert_has "$RUN/o.fail" $'\033[31m'"$CAUSE" "in red, whole line"
	assert_has "$RUN/o.fail" "noise line 60" "the tail is still there"
	assert_true "the error block is before the tail" test "$(offset "$RUN/o.fail" "the error")" -lt "$(offset "$RUN/o.fail" "noise line 60")"
	assert_true "the block is after the tabs" test "$(offset "$RUN/o.fail" "the error")" -gt "$(offset "$RUN/o.fail" "Backend")"
	assert_lacks "$RUN/o.fail" "more in the log" "no count when everything fits"
	assert_lacks "$RUN/o.fail" Links
	one_bell_last "$RUN/o"
	# The root log has the same lines as an errors: block right above the result line.
	assert_has "$rl" "errors: (lines of a.log that look like errors)"
	assert_eq "the cause in the errors block" 1 "$(grep -c "^  $CAUSE" "$rl")"
	assert_true "errors: above RESULT:" test "$(offset "$rl" "errors:")" -lt "$(offset "$rl" "RESULT:")"
	assert_eq "RESULT is the last line" RESULT "$(tail -n 1 "$rl" | cut -c1-6)"
	rl_clean "$rl"

	# Plain mode: the same block after the title (the stream before it had the line already).
	new_run features
	ex_plain "$RUN/o" features "$FEATURES" EX_LIVE=0 -- err apt
	assert_eq "plain: exit code" 1 "$RC"
	fail_part "$RUN/o"
	assert_has "$RUN/o.fail" "the error"
	assert_eq "plain: the cause once after the title" 1 "$(occurrences "$RUN/o.fail" "$CAUSE")"
	assert_eq "plain: no escape bytes" 0 "$(count_byte "$RUN/o" '\033')"
}

test_failure_errors_near() {
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" -- err near
	assert_eq "exit code" 1 "$RC"
	fail_part "$RUN/o"
	assert_lacks "$RUN/o.fail" "the error" "no block when the cause is in the tail"
	assert_eq "the cause once" 1 "$(occurrences "$RUN/o.fail" "$CAUSE")"
	assert_has "$RUN/o.fail" $'\033[31m    '"$CAUSE" "it is red inside the tail"
	one_bell_last "$RUN/o"
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" NO_COLOR=1 -- err near
	fail_part "$RUN/o"
	assert_lacks "$RUN/o.fail" "the error" "NO_COLOR: no block either"
	assert_eq "NO_COLOR: the cause once" 1 "$(occurrences "$RUN/o.fail" "$CAUSE")"
	assert_eq "NO_COLOR: no colour" 0 "$(LC_ALL=C grep -ac $'\033\\[[0-9;]*m' "$RUN/o.fail" || true)"
}

test_failure_errors_many() {
	new_run features
	local rl=$RUN/work/features/deploy.log
	ex_pty "$RUN/o" features "$FEATURES" -- err many
	assert_eq "exit code" 1 "$RC"
	fail_part "$RUN/o"
	assert_has "$RUN/o.fail" "the error"
	assert_eq "8 error lines shown" 8 "$(occurrences "$RUN/o.fail" "error: item ")"
	assert_has "$RUN/o.fail" "error: item 1 failed to build" "the first ones"
	assert_has "$RUN/o.fail" "error: item 8 failed to build"
	assert_lacks "$RUN/o.fail" "error: item 9 failed" "not the ninth"
	assert_has "$RUN/o.fail" "and 12 more in the log"
	one_bell_last "$RUN/o"
	assert_has "$rl" "  ... and 12 more in the log" "the root log says it too"
	assert_eq "8 lines in the errors block" 8 "$(grep -c '^  error: item ' "$rl")"
	rl_clean "$rl"
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" UI_ERROR_LINES=3 -- err many
	fail_part "$RUN/o"
	assert_eq "UI_ERROR_LINES=3" 3 "$(occurrences "$RUN/o.fail" "error: item ")"
	assert_has "$RUN/o.fail" "and 17 more in the log"
}

test_failure_errors_none() {
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" -- err none
	assert_eq "exit code" 1 "$RC"
	fail_part "$RUN/o"
	assert_lacks "$RUN/o.fail" "the error" "no match: no block"
	assert_has "$RUN/o.fail" "noise line 60" "the tail as before"
	assert_has "$RUN/o.fail" "a.log" "the tail's heading as before"
	assert_lacks "$RUN/o.fail" $'\033[31m    ' "nothing red in the tail"
	assert_lacks "$RUN/work/features/deploy.log" "errors:" "no errors: block in the root log"
	one_bell_last "$RUN/o"
}

test_failure_errors_script() {
	# A deploy.sh `die` message lands in the run's deploy.log, not in the step log.
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" EX_AFTER=40 -- errdie
	assert_eq "exit code" 5 "$RC"
	fail_part "$RUN/o"
	assert_has "$RUN/o.fail" "the error (script output)"
	assert_has "$RUN/o.fail" "fatal: DEPLOY_ENV is not set, cannot continue"
	assert_eq "once" 1 "$(occurrences "$RUN/o.fail" "fatal: DEPLOY_ENV")"
	assert_has "$RUN/work/features/deploy.log" "errors: (lines of deploy.log that look like errors)"
	one_bell_last "$RUN/o"
	# Within the last 25 lines of the script output: no block, red in the tail.
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" EX_AFTER=3 -- errdie
	assert_eq "near: exit code" 5 "$RC"
	fail_part "$RUN/o"
	assert_lacks "$RUN/o.fail" "the error"
	assert_eq "near: once" 1 "$(occurrences "$RUN/o.fail" "fatal: DEPLOY_ENV")"
	assert_has "$RUN/o.fail" $'\033[31m    fatal: DEPLOY_ENV' "red in the tail"
	one_bell_last "$RUN/o"
}

test_failure_errors_pattern() {
	# Replaced, to something that matches the cause only.
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" UI_ERROR_PATTERN="Connection timed" -- err apt
	assert_eq "exit code" 1 "$RC"
	fail_part "$RUN/o"
	assert_has "$RUN/o.fail" "the error"
	assert_eq "the cause once" 1 "$(occurrences "$RUN/o.fail" "$CAUSE")"
	one_bell_last "$RUN/o"
	# Extended: the default plus a project word.
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" UI_ERROR_PATTERN="noise line 7|$("$BASH" -c '. "$1"; echo "$UI_ERROR_PATTERN_DEFAULT"' _ "$LIB")" -- err apt
	fail_part "$RUN/o"
	assert_has "$RUN/o.fail" "the error"
	assert_eq "default part still matches" 1 "$(occurrences "$RUN/o.fail" "$CAUSE")"
	# Matches nothing: no block.
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" UI_ERROR_PATTERN="zzzzz" -- err apt
	assert_eq "exit code (no match)" 1 "$RC"
	fail_part "$RUN/o"
	assert_lacks "$RUN/o.fail" "the error"
	assert_lacks "$RUN/o.fail" $'\033[31m    ' "no red lines"
	one_bell_last "$RUN/o"
	# Empty: switched off.
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" UI_ERROR_PATTERN= -- err apt
	fail_part "$RUN/o"
	assert_lacks "$RUN/o.fail" "the error"
	# Invalid regex: no block, the failure view is the same, exit code and bell untouched.
	new_run features
	ex_pty "$RUN/o" features "$FEATURES" UI_ERROR_PATTERN="(" -- err apt
	assert_eq "exit code (invalid pattern)" 1 "$RC"
	fail_part "$RUN/o"
	assert_has "$RUN/o.fail" "Deploy failed"
	assert_lacks "$RUN/o.fail" "the error"
	assert_has "$RUN/o.fail" "noise line 60" "the tail is there"
	assert_lacks "$RUN/o.fail" "grep:" "no grep complaint on the terminal"
	one_bell_last "$RUN/o"
}

# --- tests: the root log (UI_ROOT_LOG, deploy.log in the checkout root) ----------------

# rl_clean FILE - plain text: no ESC, no BEL, no CR.
rl_clean() {
	assert_eq "ESC bytes in $(basename "$1")" 0 "$(count_byte "$1" '\033')"
	assert_eq "BEL bytes in $(basename "$1")" 0 "$(count_byte "$1" '\007')"
	assert_eq "CR bytes in $(basename "$1")" 0 "$(count_byte "$1" '\r')"
}

test_root_log_success() {
	new_run example
	local rl=$RUN/work/example/deploy.log
	ex_pty "$RUN/o" example "$EXAMPLE" PROFILE=docker
	assert_eq "exit code" 0 "$RC"
	assert_true "the file exists" test -f "$rl"
	assert_eq "mode 600" "-rw-------" "$(ls -l "$rl" | cut -c1-10)"
	assert_has "$rl" "name:        example" "header: name"
	assert_has "$rl" "host:        example.test" "header: host"
	assert_has "$rl" "profile:     docker" "header: profile"
	assert_has "$rl" "head before: 1111aaaa" "header: head"
	assert_has "$rl" "started:     20" "header: start time with date"
	assert_has "$rl" "run dir:     $RUN/state/example-deploy/example/20" "header: the run directory"
	assert_has "$rl" "mode:        live" "header: mode"
	local a b c d
	a=$(offset "$rl" "[1/4] Pull (pull)")
	b=$(offset "$rl" "[2/4] PHP deps (composer)")
	c=$(offset "$rl" "[3/4] Build (build)")
	d=$(offset "$rl" "[4/4] Workers (workers)")
	assert_true "section 1 exists" test "$a" -gt 0
	assert_true "section 2 after 1" test "$b" -gt "$a"
	assert_true "section 3 after 2" test "$c" -gt "$b"
	assert_true "section 4 after 3" test "$d" -gt "$c"
	assert_has "$rl" "| Backend | done |" "heading: tab and state"
	assert_has "$rl" "Already up to date." "tool output"
	assert_has "$rl" "building client" "tool output"
	assert_has "$rl" "summary: nothing to install" "the summariser's line"
	assert_lacks "$rl" "from a tool" "a tool's OSC title is stripped"
	assert_lacks "$rl" "title two"
	assert_has "$rl" "Links:" "links on success"
	assert_has "$rl" "http://localhost:8100"
	assert_has "$rl" "RESULT: Deployed | exit 0 | took " "result line"
	assert_eq "the result line is the last line" RESULT "$(tail -n 1 "$rl" | cut -c1-6)"
	rl_clean "$rl"
	# The footer names it, under the state-dir line.
	assert_has "$RUN/o" "./deploy.log" "footer"
	assert_true "footer is after the state-dir line" test "$(offset "$RUN/o" "./deploy.log")" -gt "$(offset "$RUN/o" "example-deploy/example/")"
	one_bell_last "$RUN/o"
}

test_root_log_failure() {
	new_run example
	local rl=$RUN/work/example/deploy.log
	ex_pty "$RUN/o" example "$EXAMPLE" PROFILE=docker EX_FAIL=3
	assert_eq "exit code" 3 "$RC"
	assert_has "$rl" "Already up to date." "finished steps"
	assert_has "$rl" "[3/4] Build (build)" "the failing step's section"
	assert_has "$rl" "| failed |" "its state"
	assert_has "$rl" "building client" "the failing tool's output"
	assert_has "$rl" "RESULT: Deploy failed at Building frontend assets | exit 3 | took " "result line"
	assert_lacks "$rl" "Workers (workers)" "no section for a step that never ran"
	assert_lacks "$rl" "Links:" "no links after a failure"
	rl_clean "$rl"
	assert_has "$RUN/o" "./deploy.log" "footer on failure"
	one_bell_last "$RUN/o"

	# The script's own output (what it printed itself, in live mode kept off the terminal) is in the file too.
	new_run features
	rl=$RUN/work/features/deploy.log
	ex_pty "$RUN/o" features "$FEATURES" -- fail
	assert_eq "exit code" 4 "$RC"
	assert_has "$rl" "--- script output" "the script's own output section"
	assert_has "$rl" "SCRIPT-SAYS before the step"
	assert_has "$rl" "boom on stderr" "the step's output"
	assert_has "$rl" "RESULT: Deploy failed at Alpha | exit 4"
	rl_clean "$rl"
}

test_root_log_sigint() {
	new_run example
	local rl=$RUN/work/example/deploy.log
	ex_pty "$RUN/o" example "$EXAMPLE" EX_SIGINT=1 EX_PIDFILE="$RUN/out/pid"
	assert_eq "exit code" 130 "$RC"
	assert_has "$rl" "[1/4] Pull (pull)" "finished steps are there"
	assert_has "$rl" "[2/4] PHP deps (composer)"
	assert_has "$rl" "[3/4] Build (build)" "the running step is appended"
	assert_has "$rl" "| aborted |" "its state"
	assert_has "$rl" "building client" "its output so far"
	assert_has "$rl" "RESULT: Deploy aborted at Building frontend assets | exit 130 | took " "result line"
	rl_clean "$rl"
	assert_has "$RUN/o" "./deploy.log" "footer on Ctrl-C"
	one_bell_last "$RUN/o"
}

test_root_log_plain() {
	new_run example
	local rl=$RUN/work/example/deploy.log
	ex_plain "$RUN/o" example "$EXAMPLE" PROFILE=docker EX_PULL=stub-composer
	assert_eq "exit code" 0 "$RC"
	assert_has "$rl" "mode:        plain"
	assert_has "$rl" "[3/4] Build (build)"
	assert_has "$rl" "building client"
	assert_has "$rl" "RESULT: Deployed | exit 0"
	assert_has "$rl" "http://localhost:8025/mailpit/"
	assert_eq "mode 600" "-rw-------" "$(ls -l "$rl" | cut -c1-10)"
	rl_clean "$rl"
	assert_has "$RUN/o" "./deploy.log" "footer in plain mode"

	new_run example
	rl=$RUN/work/example/deploy.log
	ex_plain "$RUN/o" example "$EXAMPLE" EX_FAIL=5 EX_PULL=stub-composer
	assert_eq "plain failure: exit code" 5 "$RC"
	assert_has "$rl" "RESULT: Deploy failed at Building frontend assets | exit 5"
	assert_has "$RUN/o" "./deploy.log" "footer on a plain failure"
}

test_root_log_replaced() {
	new_run example
	local rl=$RUN/work/example/deploy.log
	ex_plain "$RUN/o" example "$EXAMPLE" EX_FAIL=3 EX_PULL=stub-composer
	assert_has "$rl" "failed at" "run one failed"
	chmod 644 "$rl"
	ex_plain "$RUN/o" example "$EXAMPLE" PROFILE=host-prod EX_PULL=stub-composer
	assert_eq "run two: exit code" 0 "$RC"
	assert_lacks "$rl" "failed at" "nothing is left over from run one"
	assert_lacks "$rl" "profile:     host-dev" "the first header is gone"
	assert_has "$rl" "profile:     host-prod"
	assert_eq "one header" 1 "$(grep -c '^deploy-ui .* log of the last run' "$rl")"
	assert_eq "an existing wider mode is tightened to 600" "-rw-------" "$(ls -l "$rl" | cut -c1-10)"
}

test_root_log_killed() {
	new_run features
	local rl=$RUN/work/features/deploy.log
	ex_plain "$RUN/o" features "$FEATURES" EX_LIVE=0 -- kill9
	assert_true "SIGKILL: a non-zero exit" test "$RC" -ne 0
	assert_has "$rl" "[1/3] Alpha (a)" "steps finished before the kill are in the file"
	assert_has "$rl" "[2/3] Beta (b)"
	assert_lacks "$rl" "Gamma (c)" "the step that was running is not (it never ended)"
	assert_lacks "$rl" "RESULT:" "no result line"
}

test_root_log_off() {
	new_run example
	ex_plain "$RUN/o" example "$EXAMPLE" UI_ROOT_LOG= EX_PULL=stub-composer
	assert_eq "exit code" 0 "$RC"
	assert_true "UI_ROOT_LOG= writes nothing" test ! -e "$RUN/work/example/deploy.log"
	assert_lacks "$RUN/o" "deploy.log" "no footer line"
	new_run example
	ex_plain "$RUN/o" example "$EXAMPLE" UI_ROOT_LOG=logs-last.txt EX_PULL=stub-composer
	assert_true "a custom name" test -f "$RUN/work/example/logs-last.txt"
	assert_true "the default name is not used then" test ! -e "$RUN/work/example/deploy.log"
	assert_has "$RUN/o" "./logs-last.txt" "the footer names the custom path"
	new_run example
	ex_plain "$RUN/o" example "$EXAMPLE" UI_ROOT_LOG="$RUN/abs.log" EX_PULL=stub-composer
	assert_true "an absolute path" test -f "$RUN/abs.log"
	assert_has "$RUN/o" "$RUN/abs.log" "the footer names the absolute path"
}

test_root_log_unwritable() {
	# A directory named deploy.log, and a missing parent directory: no file, no error, same exit
	# code, the bell still last. (A read-only checkout cannot be tested as root, in the container.)
	new_run example
	mkdir "$RUN/work/example/deploy.log"
	ex_pty "$RUN/o" example "$EXAMPLE" PROFILE=docker
	assert_eq "exit code (a directory in the way)" 0 "$RC"
	assert_true "the directory is left alone" test -d "$RUN/work/example/deploy.log"
	assert_has "$RUN/o" "Deployed example.test"
	assert_lacks "$RUN/o" "Is a directory"
	assert_lacks "$RUN/o" "./deploy.log" "no footer line when nothing was written"
	one_bell_last "$RUN/o"
	new_run example
	ex_pty "$RUN/o" example "$EXAMPLE" PROFILE=docker UI_ROOT_LOG="$RUN/no/such/dir/deploy.log"
	assert_eq "exit code (missing directory)" 0 "$RC"
	assert_has "$RUN/o" "Deployed example.test"
	assert_lacks "$RUN/o" "No such file"
	assert_lacks "$RUN/o" "no/such/dir"
	one_bell_last "$RUN/o"
	if [ "$(id -u)" != 0 ]; then
		new_run example
		chmod 555 "$RUN/work/example"
		ex_pty "$RUN/o" example "$EXAMPLE" PROFILE=docker
		chmod 755 "$RUN/work/example"
		assert_eq "exit code (read-only checkout)" 0 "$RC"
		assert_has "$RUN/o" "Deployed example.test"
		assert_lacks "$RUN/o" "Permission denied"
		assert_lacks "$RUN/o" "./deploy.log"
		one_bell_last "$RUN/o"
	fi
	new_run example
	mkdir "$RUN/work/example/deploy.log"
	ex_plain "$RUN/o" example "$EXAMPLE" EX_FAIL=4 EX_PULL=stub-composer
	assert_eq "failing run, directory in the way: the step's exit code" 4 "$RC"
	assert_lacks "$RUN/o" "Is a directory"
}

test_sanitize_log() {
	assert_eq "CR progress, escapes, bell" $'final\nxred end\nplain\ttab' "$(printf 'a\rb\rfinal\nx\a\033[31mred\033[0m\033]2;t\a end\r\nplain\ttab\n' | in_lib ui_sanitize_log)"
	assert_eq "OSC ended by ST" "ab" "$(printf 'a\033]0;title\033\\b\n' | in_lib ui_sanitize_log)"
}

test_vendor_gitignore() {
	new_run vendor
	local proj=$RUN/proj
	mkdir -p "$proj"
	git init -q "$proj"
	printf 'vendor/\nnode_modules' >"$proj/.gitignore"
	"$VENDOR" --check "$proj" >"$RUN/c.out" 2>&1
	"$VENDOR" "$proj" >"$RUN/v.out" 2>&1
	assert_has "$RUN/v.out" "added /deploy.log"
	assert_eq "the line is added once, on its own line" 1 "$(grep -cx '/deploy.log' "$proj/.gitignore")"
	assert_has "$proj/.gitignore" "# deploy-ui:" "with a comment"
	assert_has "$proj/.gitignore" "node_modules" "the old content stays"
	assert_eq "git now ignores it" 0 "$(git -C "$proj" check-ignore -q deploy.log; echo $?)"
	"$VENDOR" "$proj" >"$RUN/v.out" 2>&1
	assert_lacks "$RUN/v.out" "added /deploy.log" "idempotent"
	assert_eq "still once" 1 "$(grep -cx '/deploy.log' "$proj/.gitignore")"
	"$VENDOR" --check "$proj" >"$RUN/c.out" 2>&1
	assert_eq "no note once ignored" 0 "$(grep -c 'not gitignored' "$RUN/c.out")"

	# A project that already ignores it by another pattern is left alone.
	local proj2=$RUN/proj2
	mkdir -p "$proj2"
	git init -q "$proj2"
	printf '*.log\n' >"$proj2/.gitignore"
	"$VENDOR" "$proj2" >"$RUN/v.out" 2>&1
	assert_lacks "$RUN/v.out" "added /deploy.log"
	assert_eq ".gitignore untouched" "*.log" "$(cat "$proj2/.gitignore")"

	# --check notes a project where it is not ignored, and does not fail.
	local proj3=$RUN/proj3
	mkdir -p "$proj3/bin/lib"
	git init -q "$proj3"
	"$VENDOR" "$proj3" >/dev/null 2>&1
	: >"$proj3/.gitignore"
	"$VENDOR" --check "$proj3" >"$RUN/c.out" 2>&1
	assert_eq "the check still passes" 0 "$?"
	assert_has "$RUN/c.out" "deploy.log is not gitignored" "the note"
}

test_links_bare() {
	assert_eq "--bare leaves out the heading" "  A           http://a
  Long label  http://b  a note" "$(in_lib 'ui_link A http://a; ui_link "Long label" http://b "a note"; ui_links_preview --bare')"
	assert_eq "--bare with a profile, either order" "  Only  http://x/prod" "$(in_lib 'ui_links() { ui_link Only "http://x/$UI_PROFILE"; }; ui_links_preview --bare prod')"
	assert_eq "profile then --bare" "  Only  http://x/prod" "$(in_lib 'ui_links() { ui_link Only "http://x/$UI_PROFILE"; }; ui_links_preview prod --bare')"
	assert_eq "no links, no output" "" "$(in_lib 'ui_links_preview --bare')"
}

test_links_api() {
	assert_eq "ui_link and the preview" "Links:
  A           http://a
  Long label  http://b  a note" "$(in_lib 'ui_link A http://a; ui_link "Long label" http://b "a note"; ui_link Skipped ""; ui_links_preview')"
	assert_eq "ui_links runs once, with the profile" "Links:
  Only  http://x/prod" "$(in_lib 'ui_links() { ui_link Only "http://x/$UI_PROFILE"; }; ui_links_preview prod >/dev/null; ui_links_preview prod2')"
}

test_summarisers() {
	f() { printf '%s' "$2" | in_lib "ui_summarise_$1"; }
	assert_eq "composer, nothing" "nothing to install" "$(f composer $'Installing dependencies\nNothing to install, update or remove\n')"
	assert_eq "composer, operations" "1 install, 2 updates, 0 removals" "$(f composer $'Package operations: 1 install, 2 updates, 0 removals\n  - Upgrading x/y\n')"
	assert_eq "composer, unknown" done "$(f composer $'something unrecognised\n')"
	assert_eq "yarn, up to date" "up to date" "$(f yarn $'success Already up-to-date.\nDone in 0.52s.\n')"
	assert_eq "yarn, installed" "packages installed" "$(f yarn $'[4/5] Linking dependencies...\nDone in 9.1s.\n')"
	assert_eq "npm, added" "212 packages" "$(f npm $'added 212 packages, and audited 213 packages in 4s\n')"
	assert_eq "npm, unknown" done "$(f npm $'whatever\n')"
	assert_eq "migrate, laravel nothing" "none pending" "$(f migrate $'\n   INFO  Nothing to migrate.\n')"
	assert_eq "migrate, laravel ran" "2 ran" "$(f migrate $'  2026_12_01_x ........ 12.40ms DONE\n  2026_12_02_y ........ 3.10ms DONE\n')"
	assert_eq "migrate, sqlx nothing" "none pending" "$(f migrate $'No pending migrations\n')"
	assert_eq "migrate, sqlx ran" "3 ran" "$(f migrate $'applied: 3 migrations ran\n')"
	assert_eq "migrate, unknown" done "$(f migrate $'x\n')"
	assert_eq "cargo, up to date" "up to date" "$(f cargo $'    Finished release [optimized] target(s) in 0.2s\n')"
	assert_eq "cargo, compiled" "2 crates compiled in 1m 12s" "$(f cargo $'   Compiling a v1\n   Compiling b v2\n    Finished release [optimized] target(s) in 1m 12s\n')"
	assert_eq "cargo, one" "1 crate compiled in 3s" "$(f cargo $'   Compiling a v1\n    Finished dev target(s) in 3s\n')"
	assert_eq "vite, client + SSR" "client + SSR, 4566 modules" "$(f vite $'vite building client environment\n✓ 4566 modules transformed.\nvite building ssr environment\n✓ 1166 modules transformed.\n')"
	assert_eq "vite, client" "client, 17 modules" "$(f vite $'building client environment\n✓ 17 modules transformed.\n')"
	assert_eq "supervisor" "2 restarted, 1 signalled" "$(f supervisor $'a: stopped\na:a_00: started\na:a_01: started\nb: signalled\n')"
	assert_eq "supervisor update: added" "2 restarted" "$(f supervisor $'web: added process group\nq: added process group\n')"
	assert_eq "supervisor update: updated and restarted" "3 restarted" "$(f supervisor $'web: stopped\nweb: updated process group\nq: added process group\nq:q_00: started\n')"
	assert_eq "supervisor update: removed only" "nothing restarted" "$(f supervisor $'old: stopped\nold: removed process group\n')"
	assert_eq "supervisor, nothing" "nothing restarted" "$(f supervisor $'nothing\n')"
}

# --- tests: bash 3.2 and static rules ------------------------------------------------------------

# code_of FILE - the file without comment lines (the header names what it must not use).
code_of() {
	sed -e '/^[[:space:]]*#/d' "$1"
}

# forbid FILE WHAT ERE
forbid() {
	local hits
	hits=$(code_of "$1" | LC_ALL=C grep -nE -- "$3" || true)
	if [ -z "$hits" ]; then
		_pass
	else
		_fail "$(basename "$1"): $2: $hits"
	fi
}

check_bash32_rules() {
	local f=$1
	forbid "$f" "associative array or declare/local -g/-n" '(declare|local|typeset)[[:space:]]+-[a-zA-Z]*[Agn]'
	forbid "$f" "mapfile/readarray" '(^|[^a-zA-Z_])(mapfile|readarray)([^a-zA-Z_]|$)'
	forbid "$f" 'case-changing expansion' '\$\{[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?(,,?|\^\^?)[^}]*\}'
	forbid "$f" 'GNU sed alternation \|' 'sed.*\\\|'
	forbid "$f" '&>> or |&' '&>>|\|&'
	forbid "$f" 'date %3N' '%3N'
	forbid "$f" '\~ in a replacement (bash 3.2 keeps the backslash)' '/\\~[}/]'
	forbid "$f" 'nested ${v:-/..} inside a substitution pattern' '\$\{[A-Za-z_][A-Za-z0-9_]*/[^}]*\$\{[^}]*:-'
	forbid "$f" 'printf %(..)T (bash 4.2)' "%\\([^)]*\\)T"
	forbid "$f" '${v@Q} transformations (bash 4.4)' '\$\{[A-Za-z_][A-Za-z0-9_]*@[QEPAa]\}'
	forbid "$f" 'case fall-through ;;& (bash 4)' ';;&'
	forbid "$f" '[[ -v ]] (bash 4.2)' '\[\[ +-v '
	forbid "$f" 'wait -n (bash 4.3)' 'wait +-n'
	forbid "$f" 'negative array index (bash 4.2)' '\[-[0-9]+\]'
	forbid "$f" 'coproc' '(^|[^a-zA-Z_])coproc([^a-zA-Z_]|$)'
	forbid "$f" 'sed -i (BSD needs an argument)' 'sed +-i'
	forbid "$f" 'readlink -f' 'readlink +-f'
	forbid "$f" 'grep -P' '(^|[^a-z])grep +(-[a-zA-Z]*)?P'
}

test_bash32_rules_lib() { check_bash32_rules "$LIB"; }
test_bash32_rules_vendor() { check_bash32_rules "$VENDOR"; }

test_syntax() {
	local f
	for f in "$LIB" "$VENDOR" "$ROOT/tests/run.sh" "$ROOT/tests/run-linux.sh" "$FIX/example/deploy.sh" "$FIX/example/deploy-ui.project.sh" "$FIX/features.sh"; do
		assert_true "$BASH -n $(basename "$f")" "$BASH" -n "$f"
	done
	if [ -x /bin/bash ]; then
		assert_true "/bin/bash -n deploy-ui.sh" /bin/bash -n "$LIB"
	fi
}

test_version() {
	assert_true "UI_VERSION is semver" in_lib '[[ "$UI_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]'
}

# --- tests: bin/vendor ----------------------------------------------------------------------------

test_vendor() {
	new_run vendor
	local proj=$RUN/proj copy
	mkdir -p "$proj"
	copy=$proj/bin/lib/deploy-ui.sh
	"$VENDOR" "$proj" >"$RUN/v.out" 2>&1
	assert_eq "vendor exit code" 0 "$?"
	assert_true "the copy exists" test -f "$copy"
	assert_has "$copy" "# Vendored from terje-web-tools/deploy-ui $(in_lib 'echo $UI_VERSION'). Do not edit this copy: change deploy-ui and run deploy-ui/bin/vendor <checkout>."
	assert_eq "line 1 of the header" "# Vendored from" "$(sed -n 1p "$copy" | cut -c1-15)"
	assert_eq "line 3 of the header" "# ---" "$(sed -n 3p "$copy")"
	# The recipe the READMEs give a project's test: sha256 of everything after the first "# ---" line.
	local want got
	want=$(sed -n 's/^# deploy-ui-sha256: //p' "$copy")
	got=$(awk 'f{print} /^# ---$/ && !f{f=1}' "$copy" | shasum_of)
	assert_eq "recorded hash is the body's" "$want" "$got"
	assert_eq "the body is the core, byte for byte" "$(shasum_of <"$LIB")" "$want"
	assert_true "check passes" "$VENDOR" --check "$proj" >/dev/null
	"$VENDOR" --check "$proj" >"$RUN/c.out" 2>&1
	assert_has "$RUN/c.out" "current" "the check says it is current"

	# The vendored copy works like the core.
	LIB_UNDER_TEST=$copy
	ex_pty "$RUN/o" vendor "$EXAMPLE" PROFILE=docker
	assert_eq "the vendored copy runs the example" 0 "$RC"
	assert_has "$RUN/o" "Deployed example.test"
	assert_has "$RUN/o" Links
	LIB_UNDER_TEST=''

	# One byte changed in the body: the check fails and says so.
	sed 's/ui_summarise_yarn/ui_summarise_yarm/' "$copy" >"$copy.new"
	mv "$copy.new" "$copy"
	"$VENDOR" --check "$proj" >"$RUN/c.out" 2>&1
	assert_true "check fails after a hand edit" test "$?" -ne 0
	assert_has "$RUN/c.out" "EDITED" "the check names the problem"

	# Re-vendoring heals it, and a second project is checked in the same call.
	"$VENDOR" "$proj" >/dev/null 2>&1
	mkdir -p "$RUN/proj2"
	"$VENDOR" "$RUN/proj2" >/dev/null 2>&1
	assert_true "check of two projects" "$VENDOR" --check "$proj" "$RUN/proj2" >/dev/null
	# One bad one among good ones fails the whole call.
	printf '\n# extra\n' >>"$RUN/proj2/bin/lib/deploy-ui.sh"
	"$VENDOR" --check "$proj" "$RUN/proj2" >"$RUN/c.out" 2>&1
	assert_true "one edited copy fails the call" test "$?" -ne 0
	# A missing copy fails too.
	"$VENDOR" --check "$RUN/nowhere" >"$RUN/c.out" 2>&1
	assert_true "a missing copy fails" test "$?" -ne 0
}

test_vendor_outdated() {
	new_run vendor
	local proj=$RUN/proj copy
	mkdir -p "$proj"
	"$VENDOR" "$proj" >/dev/null 2>&1
	copy=$proj/bin/lib/deploy-ui.sh
	# A copy that is intact but made from an older core: not an error, but reported.
	local body hash
	body=$RUN/body
	awk 'f{print} /^# ---$/ && !f{f=1}' "$copy" | sed 's/^UI_VERSION="[^"]*"/UI_VERSION="0.0.1"/' >"$body"
	hash=$(shasum_of <"$body")
	{
		echo "# Vendored from terje-web-tools/deploy-ui 0.0.1. Do not edit this copy: change deploy-ui and run deploy-ui/bin/vendor <checkout>."
		echo "# deploy-ui-sha256: $hash"
		echo "# ---"
		cat "$body"
	} >"$copy"
	"$VENDOR" --check "$proj" >"$RUN/c.out" 2>&1
	assert_eq "an outdated but intact copy passes" 0 "$?"
	assert_has "$RUN/c.out" "outdated" "reported as outdated"
}

shasum_of() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum | cut -d' ' -f1
	else
		shasum -a 256 | cut -d' ' -f1
	fi
}

# --- the driver ----------------------------------------------------------------------------------------

main() {
	local filter=${1:-} t n=0 total
	echo "deploy-ui tests: $BASH ($BASH_VERSION), pty: ${PTY:-none}, $(uname -s)"
	for t in $(declare -F | sed 's/^declare -f //' | grep '^test_' | sort); do
		if [ -n "$filter" ] && [[ "$t" != *"$filter"* ]]; then
			continue
		fi
		case " $PTY_TESTS " in
		*" $t "*)
			if [ -z "$PTY" ]; then
				printf '  skip  %s (no pty)\n' "$t"
				continue
			fi
			;;
		esac
		n=$((n + 1))
		CUR=$t
		printf '  run   %s\n' "$t"
		(
			"$t"
		) || _fail "the test function itself failed (exit $?)"
	done
	total=$(wc -l <"$TMP/.pass" | tr -d ' ')
	local failed
	failed=$(wc -l <"$TMP/.fail" | tr -d ' ')
	echo
	echo "$n tests, $total assertions passed, $failed failed"
	if [ "$failed" != 0 ]; then
		cat "$TMP/.fail"
		return 1
	fi
	return 0
}

main "$@"
