# Backup

Everything in Git comes back on its own. The databases do not, so they are saved every night.

```
CronJob postgres-backup, 3:00  →  pg_dump in every database Pod  →  /srv/caesarlabs/backups on the server
```

| What                         | Backup                                                              |
|------------------------------|---------------------------------------------------------------------|
| PostgreSQL databases         | Every night, this page                                              |
| Manifests, configuration     | Git                                                                 |
| Private sealing key          | Password manager ([secrets.md](secrets.md#sealing-key))             |
| Metrics and logs             | None on purpose, they start empty after a rebuild                   |
| Other volumes (PVCs)         | None. An App that stores files outside its database needs its own solution |

⚠️ **The backups are on the same disk as the databases.** They help against a mistake, a broken
update or a deleted database, not against a broken disk. Before a reinstall,
[copy them away](#copy-the-backups-to-the-laptop).

---

## How it works

| File in `infrastructure/configs/postgres-backup/` | Purpose                                             |
|---------------------------------------------------|-----------------------------------------------------|
| `cronjob.yaml`                                    | Schedule, image and the folder on the server        |
| `backup.sh`                                       | The script that runs in the CronJob                 |
| `rbac.yaml`                                       | Allows it to find the databases and run `pg_dump` in their Pods |

- **New databases are included automatically.** The script looks up every CloudNativePG `Cluster`.
  It saves the one database that `bootstrap.initdb` creates in it.
- **Every dump is checked:** it is read completely once before it counts.
- **One broken database does not stop the others.** The Job still ends as failed.
- **The folder must exist.** `server/setup.sh` creates it ([server.md](server.md)).

The dumps are named after the namespace, the database and the time in **UTC**:

```
/srv/caesarlabs/backups/mental/mental-db-2027-01-15T020003Z.dump
```

Only root can read them. They contain everything the App stores, so treat a copy like a password.

### Retention

Dumps are kept for **30 days** (`KEEP_DAYS` in `backup.sh`), then the next backup deletes them.

- Old dumps are only deleted after a new dump of the **same** database was written and checked. If
  the backup fails for weeks, the old ones stay.
- The dumps of a removed App stay forever. Delete its folder by hand when you no longer need it.

### Alerts

| Alert                   | Meaning                                                    |
|-------------------------|------------------------------------------------------------|
| `PostgresBackupMissing` | No complete backup of all databases for more than 26 hours |
| `KubeJobFailed`         | A single run failed (comes with kube-prometheus-stack)     |

---

## Run a backup now

Useful before a risky change, e.g. a big update of an App:

```bash
JOB=backup-$(date +%H%M%S)
kubectl -n cnpg-system create job --from=cronjob/postgres-backup $JOB
kubectl -n cnpg-system wait job/$JOB --for=condition=Complete --timeout=5m
kubectl -n cnpg-system logs job/$JOB
```

The log shows one line with `OK` per database. The files on the server:

```bash
sudo find /srv/caesarlabs/backups -name '*.dump' -exec ls -lh {} +
```

---

## Restore a database

The dump goes into a **new** database first. Only when that worked, the two are swapped. Until then
the App keeps running and its data is not touched.

Everything here runs **on the server** in one root shell, because only root can read the dumps.

1. Open the shell and choose the database:

   ```bash
   sudo -i
   ```

   ```bash
   k() { /usr/local/bin/k3s kubectl "$@"; }
   NS=mental
   DB=mental-db
   ls -lh /srv/caesarlabs/backups/$NS/
   ```

2. Choose the dump. After a rebuild, take one from **before** the rebuild: newer ones only contain
   the empty database.

   ```bash
   FILE=/srv/caesarlabs/backups/$NS/<file>.dump
   POD=$(k -n $NS get clusters.postgresql.cnpg.io $DB -o jsonpath='{.status.currentPrimary}')
   echo $POD
   ```

   The Pod name must appear, e.g. `mental-db-1`.

3. Load the dump into the new database `restored`:

   ```bash
   k -n $NS exec $POD -c postgres -- createdb --owner=app restored
   k -n $NS exec -i $POD -c postgres -- pg_restore --exit-on-error --dbname=restored < $FILE && echo OK
   ```

   ⚠️ Only continue if it prints `OK`. Otherwise nothing has changed for the App. Remove the attempt
   with `k -n $NS exec $POD -c postgres -- dropdb restored` and try another dump.

4. Swap the databases. The App loses its connection for a moment:

   ```bash
   k -n $NS exec -i $POD -c postgres -- psql -v ON_ERROR_STOP=1 <<'SQL'
   ALTER DATABASE app ALLOW_CONNECTIONS false;
   SELECT count(pg_terminate_backend(pid)) AS closed FROM pg_stat_activity WHERE datname = 'app';
   ALTER DATABASE app RENAME TO app_old;
   ALTER DATABASE restored RENAME TO app;
   SQL
   ```

5. Restart the App, so that it can adapt an older dump to its current version:

   ```bash
   k -n $NS rollout restart deployment
   ```

6. **Check the App in the browser.** If the data is right, delete the old database:

   ```bash
   k -n $NS exec $POD -c postgres -- dropdb app_old
   ```

The commands expect the database and its owner to be called `app`. That is the default of
CloudNativePG. If an App sets other names under `bootstrap.initdb`, replace them.

### Undo the swap

Only possible as long as `app_old` still exists:

```bash
k -n $NS exec -i $POD -c postgres -- psql -v ON_ERROR_STOP=1 <<'SQL'
ALTER DATABASE app ALLOW_CONNECTIONS false;
SELECT count(pg_terminate_backend(pid)) AS closed FROM pg_stat_activity WHERE datname = 'app';
ALTER DATABASE app RENAME TO restored;
ALTER DATABASE app_old RENAME TO app;
ALTER DATABASE app ALLOW_CONNECTIONS true;
SQL
k -n $NS rollout restart deployment
k -n $NS exec $POD -c postgres -- dropdb restored
```

---

## Reinstall or move the server

### Copy the backups to the laptop

Do this **before** the reinstall. [Run a backup](#run-a-backup-now) first, so that nothing is missing.

1. On the server:

   ```bash
   sudo tar -C /srv/caesarlabs -cf ~/backups.tar backups
   sudo chown $USER ~/backups.tar
   ```

2. On the laptop. The last command lists the dumps, compare them with the server:

   ```bash
   scp caesarlabs:backups.tar .
   ssh caesarlabs rm backups.tar
   tar -tvf backups.tar
   ```

### Bring them back

Once the new cluster runs and the databases exist ([server.md](server.md#3-follow-up)):

1. On the laptop:

   ```bash
   scp backups.tar caesarlabs:
   ```

2. On the server:

   ```bash
   sudo tar -C /srv/caesarlabs -xpf ~/backups.tar
   sudo restorecon -R /srv/caesarlabs/backups
   rm ~/backups.tar
   ```

3. [Restore](#restore-a-database) every database.

Do not wait with step 3: the dumps keep their old date and are deleted after 30 days as usual. Keep
the copy on the laptop until every App is checked, then delete it.

---

## Troubleshooting

| Symptom                                       | Cause / fix                                                                          |
|-----------------------------------------------|--------------------------------------------------------------------------------------|
| Pod of the Job stuck in `ContainerCreating`   | `/srv/caesarlabs/backups` does not exist on the server. Run `server/setup.sh`, or create it with `sudo install -d -m 0700 /srv/caesarlabs/backups`. |
| `Permission denied` on `/backups`             | Wrong SELinux label. `sudo restorecon -Rv /srv/caesarlabs`, then look at `sudo ausearch -m avc -ts recent`. |
| `ERROR: no databases found`                   | No `Cluster` exists, or CloudNativePG is not running: `kubectl get clusters.postgresql.cnpg.io -A`. |
| `ERROR: backup of … failed`                   | The line above it shows the reason. Often the database Pod was not running.           |
| `createdb: … already exists` during a restore | Left over from an earlier attempt: `dropdb restored`, as in step 3.                  |
| Swap fails with `is being accessed by other users` | A client connected again in between. Run the block from step 4 once more.       |
