# KubeLab — Java App CI/CD Demo

A local demo project showing a complete GitOps-style CI/CD pipeline running on Kubernetes (minikube).
The application is a minimal Quarkus REST API. The pipeline is built with Tekton and follows the
GitOps pattern: source code and deployment configuration live in separate repositories.

---

## What this demo covers

| Area | Technology |
|------|-----------|
| Application | Quarkus 3 (Java 21, REST, Health) |
| Container build | Kaniko (in-cluster, no Docker daemon) |
| CI pipeline | Tekton Pipelines |
| Container registry | Local `registry:2` in minikube |
| GitOps config update | Tekton task commits new image tag to a separate config repo |
| Webhook trigger | Tekton Triggers + GitHub interceptor (optional) |

---

## Architecture

```
Developer
    │
    │  git push
    ▼
GitHub (akeblom/java-app)
    │
    │  webhook (optional)  ──OR──  manual kubectl create
    ▼
Tekton EventListener
    │
    ▼
┌─────────────────────────────────────────────────────┐
│  Pipeline: java-build-push                          │
│                                                     │
│  1. maven-build ──► clone repo + mvn package        │
│          │                                          │
│  2. kaniko ──────► build image + push to registry   │
│          │          localhost:5000/java-app:<sha>    │
│          │                                          │
│  3. git-update-image-tag                            │
│          └──────► commit new tag to config repo     │
└─────────────────────────────────────────────────────┘
                              │
                              │  ArgoCD / Flux watches config repo
                              ▼
                    Kubernetes deployment updated
```

---

## Project structure

```
java-app/
├── src/
│   └── main/java/com/example/
│       └── GreetingResource.java     # GET /hello — returns env-aware greeting
├── pom.xml                           # Quarkus 3.34, Java 21, Maven
├── src/main/docker/
│   └── Dockerfile.jvm               # UBI9 OpenJDK 21 runtime image
├── Makefile                          # Common commands (setup, run, logs, clean)
└── tekton/
    ├── pipeline.yaml                 # Pipeline: build → image → update config
    ├── pipelinerun.yaml              # Manual trigger reference (use make run)
    ├── source-pvc.yaml               # Shared PVC between pipeline tasks
    ├── local-registry.yaml           # registry:2 + socat DaemonSet in minikube
    ├── tasks/
    │   ├── build.yaml                # maven-build: git clone + mvn package
    │   ├── test.yaml                 # maven-test: git clone + mvn test
    │   ├── push-image.yaml           # kaniko: build + push container image
    │   └── update-config.yaml        # git-update-image-tag: update config repo
    └── triggers/
        └── github-trigger.yaml       # EventListener, TriggerBinding, TriggerTemplate
```

---

## The application

A single REST endpoint built with Quarkus:

```
GET /hello  →  "Hello from Quarkus! [<env>]"
```

The `env` value is injected via the `app.env` config property (defaults to `local`).
Health endpoints are available at `/q/health` via SmallRye Health.

---

## Prerequisites

- minikube
- kubectl
- tkn (Tekton CLI)
- Tekton Pipelines installed in cluster
- Tekton Triggers installed in cluster (for webhook trigger)
- A GitHub personal access token stored as `github-credentials` secret

---

## First-time setup

```bash
make setup
```

This applies the local registry, PVC, all tasks, and the pipeline.
Afterwards, store your GitHub token:

```bash
kubectl create secret generic github-credentials \
  --from-literal=token="<your-github-token>"
```

---

## Running the pipeline

After a `git push`, start the pipeline with the current commit SHA as image tag:

```bash
make run
```

Follow the logs live:

```bash
make logs
```

Check status of all runs:

```bash
make status
```

---

## Pipeline steps in detail

### 1. `maven-build` (build.yaml)
Clones the repository at the given revision and runs `mvn package` to produce an uber-jar.

### 2. `kaniko` (push-image.yaml)
Builds a container image from `Dockerfile.jvm` inside the cluster using Kaniko (no Docker daemon required)
and pushes it to the local registry as `localhost:5000/java-app:<commit-sha>`.

The `hostNetwork: true` setting on this task is required so that Kaniko can reach the local registry
via the socat proxy that forwards `localhost:5000` on each node.

### 3. `git-update-image-tag` (update-config.yaml)
Clones the separate config repository (`akeblom/java-app-config`), updates the image tag in
`charts/java-app/values.yaml`, and pushes the commit back. This is the GitOps step —
a CD tool (ArgoCD, Flux) watching the config repo will then deploy the new version.

---

## Local registry

The registry runs as a `Deployment` in `kube-system`. A `DaemonSet` running `socat` proxies
`localhost:5000` on every node to the registry `ClusterIP`, making `localhost:5000` a usable
insecure registry for both Kaniko and `kubelet`.

---

## GitHub webhook trigger (optional)

The trigger setup in `tekton/triggers/github-trigger.yaml` provides automatic pipeline starts
on push events. It includes:

- **EventListener** — HTTP server that receives the webhook
- **TriggerBinding** — extracts `repo-url`, `revision`, `repo-name` from the GitHub payload
- **TriggerTemplate** — creates a `PipelineRun` from the extracted values
- **CEL interceptor** — filters on `refs/heads/main` only
- **GitHub interceptor** — validates the webhook signature

For local use with minikube, expose the EventListener using ngrok:

```bash
make trigger-setup

export NODE_PORT=$(kubectl get svc el-github-listener \
  -o jsonpath='{.spec.ports[0].nodePort}')
ngrok http $(minikube ip):$NODE_PORT
```

Then add the ngrok URL as a webhook in GitHub under **Settings → Webhooks**.
