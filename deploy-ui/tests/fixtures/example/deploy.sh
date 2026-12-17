#!/usr/bin/env bash
# A small example project for deploy-ui's tests (and a sketch for the README): four steps,
# the profile from $PROFILE, the core from $DEPLOY_UI_LIB. Knobs for the tests: EX_FAIL (the
# build's exit status), EX_PIDFILE + EX_SIGINT (the build hangs, and the script interrupts itself).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
PATH="$here/../bin:$PATH"

. "${DEPLOY_UI_LIB:?set DEPLOY_UI_LIB to the deploy-ui.sh to test}"
. "$here/deploy-ui.project.sh"

PROFILE=${PROFILE:-host-dev}
DRY_RUN=0
for arg in "$@"; do
	case "$arg" in
	--dry-run) DRY_RUN=1 ;;
	--plain) PLAIN=1 ;;
	esac
done

ui_plan pull Code "Pull" 1
ui_plan composer Backend "PHP deps" 1
ui_plan build Frontend "Build" 1
ui_plan workers "Go live" "Workers" 1

if [ "$DRY_RUN" = 1 ]; then
	echo "[dry-run] pull, composer, build, workers"
	ui_links_preview "$PROFILE"
	exit 0
fi

if ui_want_live; then
	ui_init 1 example.test "$PROFILE" 1111aaaa
else
	ui_init 0 example.test "$PROFILE" 1111aaaa
fi

ui_begin pull "Pulling latest code"
capture "${EX_PULL:-stub-noisy}"
ui_begin composer "Installing PHP dependencies"
capture stub-composer
ui_begin build "Building frontend assets"
if [ "${EX_SIGINT:-0}" = 1 ]; then
	(
		sleep 1
		kill -INT $$
	) &
fi
capture stub-build
ui_begin workers "Restarting workers"
capture stub-workers
ui_finish
