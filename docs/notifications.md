# Notifications

Problems in the cluster are reported to **Telegram**. One bot, one chat:

| Source                | Reports                                        | Resolved message |
|-----------------------|------------------------------------------------|------------------|
| Argo CD notifications | Failed syncs, degraded Applications            | no               |
| Alertmanager          | Prometheus alerts (e.g. expiring certificates) | yes              |

Only failures are reported. A message always means: look at it.

Both use the same bot, but each has its own Sealed Secret: a Sealed Secret only decrypts in the
namespace it was sealed for (`argocd` and `monitoring`).

---

## Argo CD

The `argocd-notifications-controller` watches every Application. It is configured in
`notifications:` in `infrastructure/controllers/argocd/values.yaml`, which the chart renders
into the ConfigMap `argocd-notifications-cm`.

| Part             | Purpose                                              | Where                                   |
|------------------|------------------------------------------------------|-----------------------------------------|
| **Notifier**     | Where to send: `service.telegram` with the bot token | `notifications.notifiers` + Secret      |
| **Trigger**      | When to send: a condition on the Application status  | `notifications.triggers`                |
| **Template**     | What to send: the message, as a Go template          | `notifications.templates`               |
| **Subscription** | Which trigger goes to which recipient                | `notifications.subscriptions` (global)  |

The chart ships no triggers or templates – all of them are defined in `values.yaml`.

### Triggers

| Trigger                  | Fires when                                          |
|--------------------------|-----------------------------------------------------|
| `on-sync-failed`         | A sync ends in `Error` or `Failed`                  |
| `on-health-degraded`     | The Application health becomes `Degraded`           |
| `on-sync-status-unknown` | The sync status becomes `Unknown` (e.g. a render error) |

- A trigger fires when its condition changes from `false` to `true`. An Application that stays
  `Degraded` is reported once.
- There are no success triggers on purpose: every layer follows `main`, so each merge would
  send one message per layer.
- A degraded layer also makes `root` degraded (Application health check), so one failure can
  send two messages.

### Subscription

One global subscription covers every Application, including future layers and apps. The
recipient is `telegram:<chat-id>`. The chat ID is not a credential – without the token nobody
can send to the chat.

### Bot token

The token is the Sealed Secret `argocd-notifications-secret` (key `telegram-token`) in
`infrastructure/configs/argocd-notifications/`. `service.telegram` references it as
`$telegram-token`. Why it does not live next to the Argo CD chart:
[secrets.md](secrets.md#conventions).

Until `infra-configs` (wave 1) is synced, the controller runs without the Secret and cannot
send. It reads the Secret through the API when sending, so nothing needs a restart.

---

## Alertmanager

Prometheus evaluates alert rules and sends firing alerts to Alertmanager, which groups them and
sends them to Telegram. It is configured in `alertmanager:` in
`monitoring/controllers/kube-prometheus-stack/values.yaml`.

```
PrometheusRule ──► Prometheus ──firing alerts──► Alertmanager ──► Telegram
```

### Routing

| Alerts                         | Receiver   |
|--------------------------------|------------|
| `severity` `warning`/`critical` | `telegram` |
| everything else                | `"null"` (dropped) |

- The default receiver is `"null"`: only alerts that are explicitly matched reach Telegram.
  The chart ships two alerts that fire all the time – `Watchdog` (proves the pipeline works)
  and `InfoInhibitor` – both with `severity: none`.
- `send_resolved: true`: an alert stays active as long as its condition holds and is repeated
  every 12h (`repeat_interval`). The resolved message tells you when it is over.
- Alerts are grouped by `namespace`: several alerts from one namespace arrive as one message.
- Helm replaces lists instead of merging them. `routes` and `receivers` in `values.yaml`
  replace the chart defaults completely, so the `"null"` receiver must stay in the list.
  `inhibit_rules` are not set, so the chart defaults apply (a `critical` alert mutes the
  `warning` with the same name).

### Bot token

The Sealed Secret `alertmanager-telegram` (key `telegram-token`) lives next to the chart in
`monitoring/controllers/kube-prometheus-stack/`. `alertmanagerSpec.secrets` mounts it into the
pod, and `bot_token_file` reads it from
`/etc/alertmanager/secrets/alertmanager-telegram/telegram-token`. The token never appears in the
rendered config. `chat_id` must be an integer, not a string.

### Alert rules

The chart ships default rules for the cluster (nodes, pods, kubelet, Prometheus itself). Own
rules are `PrometheusRule` resources in `monitoring/configs/alerts/`, one file per topic.
Prometheus picks up every `PrometheusRule` in the cluster (`ruleSelectorNilUsesHelmValues:
false`), no extra labels needed.

**Validation:** `promtool` only reads plain rule files (`groups: …`), not Kubernetes resources.
`scripts/check-prometheus-rules.sh` therefore extracts `.spec` of every `PrometheusRule` with
`yq` and checks it with `promtool check rules --lint=all --lint-fatal`. It runs as pre-commit
hook and as CI job `prometheus-rules`. The CI pins `promtool` to the Prometheus version of
kube-prometheus-stack (`PROMETHEUS_VERSION` in `validate.yaml`) – keep both in line on an
upgrade.

| Alert                     | File               | Fires when                                         | Severity   |
|---------------------------|--------------------|----------------------------------------------------|------------|
| `CertificateExpiringSoon` | `cert-manager.yaml` | A certificate expires in less than 14 days (1h)    | `warning`  |
| `CertificateNotReady`     | `cert-manager.yaml` | A certificate is not `Ready` (15m)                 | `critical` |
| `FritzboxExporterDown`    | `fritzbox.yaml`    | Prometheus cannot scrape the exporter (5m)         | `warning`  |
| `FritzboxUnreachable`     | `fritzbox.yaml`    | The box does not answer TR-064 (10m)               | `warning`  |
| `FritzboxCollectorFailing` | `fritzbox.yaml`   | A collector fails while the box is reachable (15m) | `warning`  |
| `FritzboxReconnected`     | `fritzbox.yaml`    | The internet is back for less than 15 minutes      | `warning`  |

cert-manager renews 30 days before expiry – below 14 days, renewal has been failing for two
weeks. The certificate's namespace is in the label `exported_namespace`: the cert-manager
`ServiceMonitor` does not honor labels, so Prometheus sets `namespace` to the scraped pod
(`cert-manager`) and renames the metric's own label.

**Alerts about the internet connection** cannot be sent while it is down – the home network
and Telegram are on opposite sides of it. `FritzboxReconnected` therefore reports the outage
once the connection is back. Details: [fritzbox-exporter.md](fritzbox-exporter.md#alerts).

**Adding a rule:**

1. Write the query in Prometheus (Graph) until it returns exactly the broken series.
2. Add it to a `PrometheusRule` with `for`, a `severity` label (`warning` or `critical`, or it
   is dropped) and a `summary` annotation – annotations are the message text, labels are for
   routing.
3. Commit: pre-commit and CI run `promtool check rules` on it (PromQL syntax, templates in
   annotations, duplicate rules). Locally: `scripts/check-prometheus-rules.sh <file>`.
4. After the sync, check it under Prometheus → Alerts.

---

## Telegram setup

1. Message **@BotFather**, run `/newbot` and store the token in the password manager.
2. Send the new bot any message (e.g. `/start`) – a bot may only write to chats that contacted
   it first.
3. Read the chat ID (the leading space keeps the commands out of the zsh history):

   ```bash
    read -s TG_TOKEN
    curl -s "https://api.telegram.org/bot${TG_TOKEN}/getUpdates" | yq -p json '.result[].message.chat.id'
   ```

   Private chats have a positive ID, groups a negative one.
4. Seal the token twice as described in [secrets.md](secrets.md#create-a-new-secret), then
   `unset TG_TOKEN`:

   | Secret                        | Namespace    | Key              |
   |-------------------------------|--------------|------------------|
   | `argocd-notifications-secret` | `argocd`     | `telegram-token` |
   | `alertmanager-telegram`       | `monitoring` | `telegram-token` |

   Seal with the final name – renaming a Sealed Secret afterwards breaks decryption.

To rotate the token: `/revoke` at BotFather, seal the new token for both Secrets, overwrite both
`.sealed.yaml` files.

---

## Changing notifications

New Alertmanager alerts: see [Alert rules](#alert-rules). For Argo CD:

- **New trigger:** add a `trigger.<name>` and its `template.<name>`, then list the trigger in the
  subscription. The trigger condition can use any field of the Application
  (`kubectl get application <name> -n argocd -o yaml`).
- **Only some Applications:** add another subscription with a `selector` on Application labels,
  or annotate a single Application with
  `notifications.argoproj.io/subscribe.<trigger>.telegram: <chat-id>`.

### Sending a test message

**Argo CD** – without breaking anything, from the controller pod:

```bash
kubectl -n argocd exec deploy/argocd-notifications-controller -- \
  argocd admin notifications template notify app-sync-failed root --recipient telegram:<chat-id>
```

**Alertmanager** – send a fake alert through the API (resolves on its own after 5 minutes):

```bash
kubectl -n monitoring exec alertmanager-kube-prometheus-stack-alertmanager-0 -c alertmanager -- \
  amtool alert add TestAlert severity=warning namespace=test \
  --annotation=summary="Test alert, please ignore" \
  --alertmanager.url=http://localhost:9093
```

---

## Troubleshooting

| Symptom                                        | Cause / fix                                                                                   |
|------------------------------------------------|-----------------------------------------------------------------------------------------------|
| No message at all                              | Check `kubectl -n argocd logs deploy/argocd-notifications-controller`.                        |
| Log: `secret "argocd-notifications-secret" not found` | `infra-configs` is not synced yet, or the Sealed Secret was not decrypted ([secrets.md](secrets.md#troubleshooting)). |
| Log: `Unauthorized` from Telegram              | Wrong or revoked token – seal the current token again.                                        |
| Log: `chat not found`                          | Wrong chat ID, or the bot was never messaged first.                                           |
| Message for `root` and a layer                 | Expected: `root` inherits the health of its layers.                                           |
| Log: `trigger ... is not configured`           | The subscription lists a trigger that has no `trigger.<name>` entry.                          |
| Alertmanager pod stuck in `ContainerCreating`  | The Secret `alertmanager-telegram` does not exist – check the SealedSecret status (`kubectl -n monitoring get sealedsecret`). |
| Alert firing in Prometheus, no message         | Check its `severity` label (only `warning`/`critical` are sent) and `kubectl -n monitoring logs alertmanager-kube-prometheus-stack-alertmanager-0`. |
| Alertmanager rejects the config                | Look at the operator logs (`kubectl -n monitoring logs deploy/kube-prometheus-stack-operator`); e.g. `chat_id` given as a string. |
| Rule missing under Prometheus → Rules          | The file is not listed in `monitoring/configs/alerts/kustomization.yaml`, or the PromQL is invalid (operator logs). |
