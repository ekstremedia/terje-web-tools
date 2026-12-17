# deploy-ui

One deploy live view for every project: phase tabs, one progress bar, the running step and its last log
line, a short summary, the links for the profile it ran on, and one terminal bell as the very last byte.

Each project vendors `lib/deploy-ui.sh` into its own `bin/lib/` (it must deploy on its own on the VPS and the
NUC) and adds a `bin/lib/deploy-ui.project.sh` with its steps' tabs, summarisers and links.

Status: being built. The plan is `plans/SharedDeployUi.md`.
