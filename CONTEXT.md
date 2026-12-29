# caesarlabs

A single-node homelab cluster managed entirely through GitOps: this repository is the single source of truth, and Argo CD makes the cluster match it.

## Structure

**Cluster**:
The one Kubernetes cluster this repository describes, named `caesarlabs`.
_Avoid_: Server, node, environment

**Entry point**:
The cluster's folder under `clusters/`, the only place Argo CD is pointed at by hand; everything else is reached from there.
_Avoid_: Bootstrap folder, cluster config

**Root Application**:
The single Argo CD Application applied by hand that deploys all Layers (the "app of apps").
_Avoid_: Bootstrap app, parent app

**Layer**:
A group of Components that is deployed together and only after the previous Layer is healthy, in the order infra-controllers, infra-configs, monitoring, apps.
_Avoid_: Stage, tier, wave, Kustomization

**Component**:
One folder inside a Layer that deploys exactly one thing, such as traefik, cert-manager or a cluster issuer.
_Avoid_: Module, service, package

**Controller**:
A Component that installs software running in the cluster and usually brings its own CRDs, such as Traefik or cert-manager.
_Avoid_: Operator, addon

**Config**:
A Component that only configures a Controller using its CRDs, such as a ClusterIssuer, a Middleware or an IngressRoute.
_Avoid_: Settings, custom resources

**App**:
A self-hosted application in its own namespace under `apps/`, as opposed to cluster infrastructure.
_Avoid_: Workload, service

**Public App**:
An App that is meant for the internet, whether or not it is already reachable from there.
_Avoid_: External app, website

**Internal App**:
An App that is only ever used from the home network.
_Avoid_: Private app, lab app

**Database**:
The PostgreSQL instance that belongs to exactly one App; CloudNativePG calls it a `Cluster`, which here always means the Kubernetes cluster.
_Avoid_: Cluster, Postgres cluster

## Secrets

**Sealed Secret**:
A Secret encrypted for this Cluster that is safe to commit and can only be decrypted inside the Cluster.
_Avoid_: Encrypted secret, SOPS file

**Sealing key**:
The key pair the Cluster uses to decrypt Sealed Secrets; its public half is used to seal, its private half never enters the repository.
_Avoid_: Master key, age key

**Plain Secret**:
A Kubernetes Secret in readable form; it must never be committed.
_Avoid_: Raw secret, unsealed secret
