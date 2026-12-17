# terje-web-tools

Tools shared by the web projects on Terje's Mac (nesthus_2026, vestfold-info, turlink-web, huskeapp and the
ones to come).

| folder | what |
|---|---|
| [`mailpit/`](mailpit/README.md) | One Mailpit that catches the mail of every local Docker project: http://localhost:8025/mailpit/, SMTP `host.docker.internal:1025`. `cd mailpit && make up` |
| `deploy-ui/` | *Being built.* One deploy live view for every project (phase tabs, one progress bar, the links for the profile it ran on, one bell at the very end), vendored into each project's `bin/lib/`. Plan: [`plans/SharedDeployUi.md`](plans/SharedDeployUi.md) |
