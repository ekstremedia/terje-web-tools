# shellcheck shell=bash
# The project's part of the deploy view: sourced by deploy.sh after the core.

UI_NAME=example
UI_TABS=(Code Backend Frontend "Go live")

summarise_composer() { ui_summarise_composer; }
summarise_workers() { ui_summarise_supervisor; }

# One function chooses the links for the profile the run used.
ui_links() {
	case "$UI_PROFILE" in
	docker)
		ui_link App http://localhost:8100
		ui_link Mailpit http://localhost:8025/mailpit/ "shared inbox"
		ui_link Postgres 127.0.0.1:5433 "db=example"
		ui_link Empty ""
		;;
	host-prod) ui_link Live https://example.test "health: /up" ;;
	*) ui_link App http://example.test:8000 ;;
	esac
}
