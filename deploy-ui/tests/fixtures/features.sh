#!/usr/bin/env bash
# One scenario per argument, for the parts of deploy-ui the example project does not use.
# Results the test reads back from the state of the run go to $EX_OUT.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
PATH="$here/bin:$PATH"
. "${DEPLOY_UI_LIB:?set DEPLOY_UI_LIB}"

UI_NAME=features
UI_TABS=(Code Backend Frontend)
scenario=${1:?scenario}

mark_exit() { echo ran >>"$EX_OUT/exit-ran"; }
trailer() { printf '  TRAILER-LINE\n'; }

ui_plan a Code "Alpha" 1
ui_plan b Backend "Beta" 1
ui_plan c Frontend "Gamma" 1

if [ "${EX_DRY:-0}" = 1 ]; then
	ui_begin a "Alpha"
	capture echo "dry-run capture ran"
	ui_finish
	exit 0
fi

ui_init "${EX_LIVE:-1}" features.test host-dev "${EX_HEAD-2222bbbb}"
ui_on_exit_add mark_exit

case "$scenario" in
skip)
	ui_begin a "Alpha"
	capture sleep 0.3
	ui_skip b "no database here"
	ui_begin c "Gamma"
	capture sleep 0.3
	;;
suspend)
	ui_begin a "Alpha"
	capture sleep 0.3
	ui_suspend
	echo "PROMPT-OUT"
	echo "PROMPT-ERR" >&2
	ui_resume
	echo "HIDDEN-OUT"
	echo "HIDDEN-ERR" >&2
	capture sleep 0.3
	;;
wait)
	ui_begin a "Alpha"
	got=$(ui_wait stub-out)
	echo "$got" >"$EX_OUT/wait-result"
	rc=0
	EX_FAIL=7 ui_wait stub-out >/dev/null || rc=$?
	echo "$rc" >"$EX_OUT/wait-rc"
	;;
pause)
	ui_begin a "Alpha"
	ui_pause 1
	;;
counter)
	UI_COUNTER=1
	ui_begin a "Alpha"
	capture sleep 0.3
	ui_skip b "not needed"
	ui_begin c "Gamma"
	capture sleep 0.3
	;;
kill9)
	ui_begin a "Alpha"
	capture sleep 0.3
	ui_begin b "Beta"
	capture sleep 0.3
	ui_begin c "Gamma"
	kill -KILL $$
	;;
summary)
	UI_LABEL="Workers restarted"
	ui_summary_line Build abc123
	ui_summary_line "Nuxt id" 9f8e7d
	UI_TRAILER=trailer
	ui_link App http://features.test
	ui_begin a "Alpha"
	capture sleep 0.3
	;;
skip_active)
	ui_begin a "Alpha"
	capture sleep 0.3
	ui_begin b "Beta"
	ui_skip b "nothing to do"
	ui_begin c "Gamma"
	capture sleep 0.3
	;;
problem)
	UI_TRAILER=trailer
	ui_link App http://features.test
	ui_begin a "Alpha"
	capture sleep 0.3
	ui_begin b "Beta"
	capture sleep 0.3
	ui_step_failed b "restart failed (exit 3)"
	ui_begin c "Gamma"
	capture sleep 0.3
	;;
nocommits)
	UI_SHOW_COMMITS=0
	ui_begin a "Alpha"
	capture sleep 0.3
	;;
newcommits)
	UI_SHOW_COMMITS=0
	UI_HEAD_AFTER=3333cccc
	UI_COMMITS=2
	ui_begin a "Alpha"
	capture sleep 0.3
	;;
chain)
	chain() {
		false || return
		echo ran >"$EX_OUT/chain"
	}
	ui_begin a "Alpha"
	capture chain
	echo ok >"$EX_OUT/after"
	;;
naive)
	naive() {
		false
		echo ran >"$EX_OUT/naive"
	}
	ui_begin a "Alpha"
	capture naive
	echo ok >"$EX_OUT/after"
	;;
err)
	ui_begin a "Alpha"
	capture stub-err "${2:-apt}"
	;;
errdie)
	ui_begin a "Alpha"
	capture stub-err none || true
	echo "fatal: DEPLOY_ENV is not set, cannot continue" >&2
	i=0
	while [ "$i" -lt "${EX_AFTER:-0}" ]; do
		echo "script line $i"
		i=$((i + 1))
	done
	exit 5
	;;
fail)
	echo "SCRIPT-SAYS before the step"
	ui_begin a "Alpha"
	capture sh -c 'echo "boom on stderr" >&2; exit 4'
	;;
esac
ui_finish
