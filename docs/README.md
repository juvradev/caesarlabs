# Documentation

| I want to …                                        | Read                                             |
|----------------------------------------------------|--------------------------------------------------|
| **install, reinstall or move the whole cluster**   | **[install.md](install.md)**                     |
| change something in the cluster                    | [workflows.md](workflows.md)                     |
| add or remove an App                               | [apps.md](apps.md)                               |
| put an App on the internet                         | [public-access.md](public-access.md)             |
| add or change a secret                             | [secrets.md](secrets.md)                         |
| back up or restore a database                      | [backup.md](backup.md)                           |
| update k3s, reboot or change the server            | [server.md](server.md)                           |
| understand an alert or add one                     | [notifications.md](notifications.md)             |
| search logs                                        | [logging.md](logging.md)                         |
| add a Grafana dashboard                            | [dashboards.md](dashboards.md)                   |
| fix a certificate                                  | [certificates.md](certificates.md)               |

**Look something up:** [directory structure](directory-structure.md) ·
[naming](naming-convention.md) · [GitHub settings](github-settings.md) ·
[FRITZ!Box exporter](fritzbox-exporter.md) · [glossary](../CONTEXT.md) · [decisions](adr/)

## Regular tasks

| When              | What                                                                                     |
|-------------------|------------------------------------------------------------------------------------------|
| A message arrives | Look at it: only problems are reported                                                    |
| Weekly            | Review the Renovate PRs ([workflows.md](workflows.md#renovate-pull-requests))             |
| Monthly           | Check if the server needs a reboot ([server.md](server.md#reboot))                       |
| Every few months  | Update k3s ([server.md](server.md#update-k3s))                                           |
| From time to time | Check what is public ([public-access.md](public-access.md#regular-check))                |
