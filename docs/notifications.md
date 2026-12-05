# Notifications

Problems in the cluster are reported to **Telegram**. One bot, one chat:

| Source                     | Reports                                   | Status   |
|----------------------------|-------------------------------------------|----------|
| Argo CD notifications      | Failed syncs, degraded Applications       | active   |
| Alertmanager               | Prometheus alerts (e.g. expiring certificates) | planned (`feat/monitoring-alerts`) |

Only failures are reported. A message always means: look at it.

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
4. Seal the token as described in [secrets.md](secrets.md#create-a-new-secret), then
   `unset TG_TOKEN`.

To rotate the token: `/revoke` at BotFather, seal the new token, overwrite the `.sealed.yaml`.

---

## Changing notifications

- **New trigger:** add a `trigger.<name>` and its `template.<name>`, then list the trigger in the
  subscription. The trigger condition can use any field of the Application
  (`kubectl get application <name> -n argocd -o yaml`).
- **Only some Applications:** add another subscription with a `selector` on Application labels,
  or annotate a single Application with
  `notifications.argoproj.io/subscribe.<trigger>.telegram: <chat-id>`.

### Sending a test message

Without breaking anything, from the controller pod:

```bash
kubectl -n argocd exec deploy/argocd-notifications-controller -- \
  argocd admin notifications template notify app-sync-failed root --recipient telegram:<chat-id>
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
