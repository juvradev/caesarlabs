# Workflow

How changes get from my laptop into the cluster.

---

## Principles

- **`main` is the truth.** It always reflects the desired state of the cluster. Argo CD only reads `main`.
- **No manual changes in the cluster.** No `kubectl apply`, `kubectl edit` or `helm install` by hand –
  Argo CD reverts them anyway (`selfHeal`). `kubectl` / `k9s --readonly` / the Argo CD UI are for
  **reading and debugging** only. The one exception is the bootstrap, see [bootstrap.md](bootstrap.md).
- **Environments are folders, not branches.** Each cluster has its own folder in `clusters/`.
  There are no `develop` / `staging` branches.
- **Every change goes through a pull request** and must pass all CI checks before merging.

```
main ───●──────────●──────────●──────────●──────►   (only long-lived branch)
         \        /  \        /  \        /
         feat/traefik  feat/cert-manager  fix/grafana-ingress
         (short-lived, deleted after merge)
```

---

## Branch naming

`<type>/<short-description>`

| Prefix      | Use for                                        | Example                       |
|-------------|------------------------------------------------|-------------------------------|
| `feat/`     | New component or app                           | `feat/loki-alloy`             |
| `fix/`      | Repairing something broken                     | `fix/grafana-ingress-host`    |
| `chore/`    | Maintenance, versions, housekeeping            | `chore/renovate-group-gitleaks` |
| `ci/`       | Changes to GitHub Actions workflows            | `ci/add-argocd-diff`          |
| `docs/`     | Documentation only                             | `docs/network`                |
| `refactor/` | Restructuring without changing cluster state   | `refactor/split-monitoring`   |
| `renovate/` | Created automatically by Renovate              | –                             |

---

## Commit messages

[Conventional Commits](https://www.conventionalcommits.org), written in the **imperative**
("add", not "added") – a message completes the sentence *"This commit will …"*.

```
feat: add letsencrypt cluster issuers (staging + prod)
fix(monitoring): correct grafana ingress host
chore: bump kubeconform to 0.8.0
docs: add secrets documentation
```

The optional scope in parentheses names the area (`monitoring`, `infrastructure`, `ci`, …).

---

## Step by step

### 1. Start from an up-to-date `main`

```bash
git switch main && git pull && git switch -c feat/<name>
```

### 2. Make the change

- One topic per branch, keep PRs small.
- Add a component **and** register it in the parent `kustomization.yaml` in the same PR.
- Update documentation in the same PR as the change it describes.
- Validate locally before pushing:

```bash
./scripts/validate.sh
```

### 3. Commit

```bash
git add . && git commit -m "feat: add traefik"
```

pre-commit runs automatically (whitespace, yamllint, gitleaks, plain Secret check, `promtool` for
alert rules and their unit tests, dashboard check, …).

- If a hook **modified files** ("files were modified by this hook"): `git add .` and commit again.
- If a hook **failed**: fix the reported line and commit again.
- The very first run takes longer – pre-commit downloads its hook environments once.

### 4. Push and open a pull request

```bash
git push -u origin feat/<name>
gh pr create --fill
```

`--fill` takes title and description from the commit(s).

### 5. CI checks

| Check            | Workflow       | What it does                                              |
|------------------|----------------|-----------------------------------------------------------|
| `yamllint`       | validate       | YAML syntax and formatting (`--strict`: warnings fail)    |
| `kubeconform`    | validate       | `kustomize build --enable-helm` + schema validation of all manifests, including rendered Helm charts |
| `prometheus-rules` | validate     | `promtool check rules` on every `PrometheusRule` (`scripts/check-prometheus-rules.sh`) and the rule unit tests (`scripts/test-prometheus-rules.sh`) |
| `dashboards`     | validate       | Grafana dashboards are valid JSON with a unique `uid` (`scripts/check-dashboards.sh`) |
| `public-routes`  | validate       | No route outside `apps/public/` uses the `public` entry point (`scripts/check-public-routes.sh`) |
| `gitleaks`       | security       | Secret scan over the full Git history                     |
| `no-plain-secrets` | security     | No tracked YAML file contains a plain `kind: Secret`      |

```bash
gh pr checks        # status in the terminal
gh pr view --web    # open the PR in the browser
```

Merging is blocked until all required checks are green.

### 6. Review and merge

- Read the diff on GitHub (self-review).
- Merge with **squash** – one PR becomes exactly one commit on `main`.

```bash
gh pr merge --squash --delete-branch
```

### 7. Clean up locally

```bash
git switch main && git pull && git fetch --prune
git branch -D feat/<name>
```

`-D` (capital) is required after a squash merge: Git does not recognise the squash commit
as a merge of the branch, so `-d` refuses.

Tip – prune automatically on every fetch/pull:

```bash
git config --global fetch.prune true
```

### 8. Argo CD applies the change

Argo CD polls `main` (every ~3 minutes) and syncs the layers in wave order, then each App on its own. Status:
the UI at `https://argocd.lab.caesarlabs.org`, or on the command line:

```bash
kubectl get applications -n argocd
argocd app get infra-controllers            # details incl. resource health
argocd app sync infra-controllers           # sync now instead of waiting
```

The `argocd` CLI needs a login first: `argocd login argocd.lab.caesarlabs.org --grpc-web`.

**Exception:** changes in `server/` are not applied by Argo CD. Run the script on the server after the
merge ([server.md](server.md#change-a-setting)).

---

## Rollback

Never fix a broken cluster by hand. Revert the PR instead – the revert goes through
the same pipeline:

```bash
git switch main && git pull && git switch -c fix/revert-<name>
git revert <commit-sha-of-the-squash-merge>
git push -u origin fix/revert-<name>
gh pr create --fill
```

Small, single-topic PRs make reverts clean.

---

## Updating a branch when `main` has moved

```bash
git fetch && git rebase origin/main
git push --force-with-lease
```

- Force-pushing is **fine on your own feature branch** after a rebase.
- `--force-with-lease` only overwrites if nobody else pushed in the meantime.
- Force-pushing to `main` is blocked by the ruleset – and that is intended.

---

## Abandoning a branch

```bash
git switch main
gh pr close <branch> --delete-branch
```

If the PR was already closed, delete the branch manually:

```bash
git push origin --delete <branch>   # on GitHub
git branch -D <branch>              # locally
git fetch --prune
```

> ⚠️ Closed PRs and their commits stay visible on GitHub. If a **real** secret was ever pushed,
> revoke it at the provider immediately – see [secrets.md](secrets.md).

---

## Renovate pull requests

Renovate opens PRs for new versions of Helm charts, images, GitHub Actions, pre-commit hooks
and CI tools. They run through the same checks.

| Update type                                     | Handling                                   |
|-------------------------------------------------|--------------------------------------------|
| CI tooling (actions, pre-commit, CI tool versions) – minor / patch / digest | **Automerged** once all checks are green |
| Everything else (Helm charts, images, major updates) | Reviewed and merged manually         |

Overview of all dependencies and open updates: the pinned **Dependency Dashboard** issue.

---

## Cheat sheet

| Task                              | Command                                    |
|-----------------------------------|--------------------------------------------|
| New branch                        | `git switch main && git pull && git switch -c <type>/<name>` |
| Open PR                           | `gh pr create --fill`                      |
| List PRs                          | `gh pr list`                               |
| Check status                      | `gh pr checks`                             |
| Squash merge                      | `gh pr merge --squash --delete-branch`     |
| All branches (local + remote)     | `git branch -a`                            |
| Clean up after merge              | `git switch main && git pull && git fetch --prune && git branch -D <branch>` |

---

## Common pitfalls

| Symptom                                                  | Cause / fix                                                                 |
|----------------------------------------------------------|-----------------------------------------------------------------------------|
| Shell shows continuation lines (`•`) after `git commit`  | Missing closing `"` in the commit message – `Ctrl+C` and retype.           |
| `error: src refspec <branch> does not match any`         | The branch has no commit yet – usually a pre-commit hook aborted the commit. Check `git log --oneline`. |
| pre-commit passes, CI `yamllint` fails                   | pre-commit must run yamllint with `--strict` too (`args: [--strict]`).      |
| `promtool check rules` fails, the line number does not match | The script checks only the extracted `spec` of the `PrometheusRule`, so line numbers are off. Search for the rule name in the message instead. |
| `promtool test rules` fails after changing a rule's text | `exp_annotations` must match the rendered message exactly – update the test together with the rule. |
| A new `*.test.yaml` is not run                            | The script finds tests via `git ls-files` – `git add` the file first. |
| A hook passes on one laptop and fails on another          | `language: script` hooks use local tools – install `yq`, `jq` and `prometheus` (for `promtool`), see the [README](../README.md) (*Local setup*). |
| `missing starting space in comment`                      | Write `# comment`, not `#comment`.                                          |
| A branch with an odd name appears (e.g. `delete`)        | `git branch <name>` **creates** a branch. Delete with `git branch -D <name>`. |
