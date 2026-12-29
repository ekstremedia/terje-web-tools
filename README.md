# terje-web-tools

Tools shared by the web projects on Terje's Mac (nesthus_2026, vestfold-info, turlink-web, huskeapp and the
ones to come).

| folder | what |
|---|---|
| [`mailpit/`](mailpit/README.md) | One Mailpit that catches the mail of every local Docker project: http://localhost:8025/mailpit/, SMTP `host.docker.internal:1025`. `cd mailpit && make up` |
| [`deploy-ui/`](deploy-ui/README.md) | One deploy live view for every project: phase tabs, one progress bar, the links for the profile it ran on, one bell as the very last byte, `deploy.log` in the checkout root with the last run's plain-text log, and a failure view that shows the line naming the error even when it scrolled far above the tail. `deploy-ui/bin/vendor <checkout>` copies it into a project's `bin/lib/` with a hash header and gitignores `/deploy.log`; `/bin/bash deploy-ui/tests/run.sh` and `deploy-ui/tests/run-linux.sh` test it. Plan: [`plans/SharedDeployUi.md`](plans/SharedDeployUi.md) |

## Licence

[MIT](LICENSE)
