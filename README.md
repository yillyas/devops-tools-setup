# devops-tools-setup

Automation scripts, shell configurations, Terraform modules, and reproducible setup guides for building and maintaining a macOS DevOps, Kubernetes, and Infrastructure-as-Code workstation—including fast local clusters, ephemeral secret-testing helpers, and cloud Kubernetes sandbox environments on AWS and GCP.

---

## Repository Structure

This repository is structured to host local CLI scripts, shell dotfiles, and cloud Terraform sandboxes as the toolkit grows:

```text
devops-tools-setup/
├── README.md
├── scripts/
│   ├── manage-docker-minikube.sh   # Install, verify, and cleanly uninstall Docker Desktop + minikube + kubectl
│   └── vault-dev.sh                # Ephemeral Vault dev server + ESO ClusterSecretStore helper for local testing
├── terraform/
│   ├── aws-k8s-sandbox/            # (Upcoming) Terraform config to spin up an AWS Kubernetes sandbox
│   └── gcp-k8s-sandbox/            # (Upcoming) Terraform config to spin up a GCP Kubernetes sandbox
├── configs/                        # (Upcoming) Zsh, Starship, aliases, and CLI configuration templates
└── docs/                           # (Upcoming) Troubleshooting notes, lab guides, and cost/teardown notes
```

---

## Prerequisites

* **macOS** (Apple Silicon or Intel) for local workstation scripts
* **[Homebrew](https://brew.sh/)** installed and available in your `PATH`
* **`kubectl`** configured against your target cluster (for example, `minikube`)
* **[Helm](https://helm.sh/)** *(optional)* if installing External Secrets Operator (ESO) manually
* **External Secrets Operator (ESO) v3.x** (`external-secrets.io/v1` CRDs) when using the default `vault-dev.sh` ESO wiring (optional if passing `--skip-eso`)
* **[Terraform](https://developer.hashicorp.com/terraform)** and authenticated cloud CLI credentials (`aws` / `gcloud`) when provisioning AWS or GCP sandboxes
* Administrative (`sudo`) access when installing or removing macOS applications via Homebrew Cask

---

## Quick Start

```bash
git clone https://github.com/yillyas/devops-tools-setup.git
cd devops-tools-setup
```

---

## Available Scripts & Tooling

### 1. Local Cluster Lifecycle (`scripts/manage-docker-minikube.sh`)

Automates installing, verifying, and removing **Docker Desktop**, **minikube**, and **kubectl** on macOS, with optional CPU and memory sizing for local Kubernetes development and Ingress testing.

```bash
chmod +x scripts/manage-docker-minikube.sh
./scripts/manage-docker-minikube.sh --help
```

#### Commands & Options

| Command / Flag | Description |
| :--- | :--- |
| `install` | Updates Homebrew, installs Docker Desktop (`--cask docker`), `minikube`, and `kubectl`, launches Docker Desktop, waits for the daemon to become ready, starts `minikube`, and runs `verify`. |
| `-c`, `--cpus <n>` | *(Optional with `install`)* Number of CPUs allocated to `minikube` (default: `2`). |
| `-m`, `--memory <mb>` | *(Optional with `install`)* Memory in MB allocated to `minikube` (default: `4096`). |
| `verify` | Checks installed CLI versions, Docker daemon resources, `minikube status`, active `kubectl` context, node readiness, and cluster-wide pods. |
| `uninstall` | Stops and purges all `minikube` clusters (`--all --purge`), removes stray containers, deletes `~/.minikube` and `minikube` `kubeconfig` entries, quits Docker Desktop, and uninstalls Docker Desktop and `minikube`. |
| `-h`, `--help` | Displays usage instructions, flags, environment overrides, and examples. |

#### Usage Examples

```bash
# Install with default resources (2 CPUs, 4096 MB RAM)
./scripts/manage-docker-minikube.sh install

# Install with custom CPU and memory allocation
./scripts/manage-docker-minikube.sh install --cpus 4 --memory 8192

# Short-flag equivalent
./scripts/manage-docker-minikube.sh install -c 4 -m 8192

# Run health and version checks
./scripts/manage-docker-minikube.sh verify

# Cleanly remove minikube and Docker Desktop
./scripts/manage-docker-minikube.sh uninstall
```

### 2. Ephemeral Vault Dev Helper (`scripts/vault-dev.sh`)

Spins up an in-memory **HashiCorp Vault** (`hashicorp/vault:1.17`) dev pod and `ClusterIP` service in the `vault` namespace, waits for the HTTP listener, seeds KV v2 credentials (`secret/database/dev/mysql`), and wires ESO (`vault-dev-token` in `external-secrets` + `ClusterSecretStore/dev-secret-store`) for local GitOps testing.

```bash
chmod +x scripts/vault-dev.sh
./scripts/vault-dev.sh
```

#### Assumptions & Caveats

* **Local smoke tests only:** Vault runs in dev mode with no PVC/persistence; pod restarts or Minikube shutdowns wipe in-memory KV entries.
* **ESO control-plane wiring:** By default, `install`, `status`, and `uninstall` manage `vault-dev-token` and `ClusterSecretStore/dev-secret-store`. Use `--skip-eso` (or `SKIP_ESO=true`) to run Vault in isolation.
* **Secret contract:** Seeds `MYSQL_ROOT_PASSWORD`, `MYSQL_DATABASE`, `MYSQL_USER`, and `MYSQL_PASSWORD` to match the MySQL `StatefulSet` `ExternalSecret` mapping.

#### Installing External Secrets Operator (ESO) with Helm

If your cluster does not already have ESO v3.x installed, install it via Helm before running `vault-dev.sh install`:

```bash
helm repo add external-secrets https://charts.external-secrets.io
helm repo update

helm upgrade --install external-secrets external-secrets/external-secrets \
  --namespace external-secrets \
  --create-namespace \
  --version 3.0.0 \
  --set installCRDs=true \
  --wait
```

To verify the ESO controller and CRDs are ready:

```bash
kubectl -n external-secrets get pods
kubectl get crd clustersecretstores.external-secrets.io externalsecrets.external-secrets.io
```

#### Usage Examples

```bash
# Install Vault, seed KV v2, create ESO token secret, and configure ClusterSecretStore
MYSQL_ROOT_PASSWORD='changeme-root' \
MYSQL_PASSWORD='changeme-app' \
./scripts/vault-dev.sh install

# Install and run Vault in isolation without ESO wiring
MYSQL_ROOT_PASSWORD='changeme-root' \
MYSQL_PASSWORD='changeme-app' \
./scripts/vault-dev.sh install --skip-eso

# Seed or overwrite KV v2 credentials
MYSQL_DATABASE='webapp' ./scripts/vault-dev.sh seed

# Inspect status or tear down
./scripts/vault-dev.sh status
./scripts/vault-dev.sh uninstall
./scripts/vault-dev.sh uninstall --skip-eso
```

#### Verification & Secret Testing (`kubectl`)

```bash
# 1. Verify Vault pod/service, ESO token secret, and ClusterSecretStore readiness
kubectl -n vault get pods,svc
kubectl -n external-secrets get secret vault-dev-token
kubectl get clustersecretstore dev-secret-store

# 2. Read back seeded KV v2 secrets directly from Vault
kubectl -n vault exec vault-dev -- sh -c \
  'VAULT_ADDR=http://127.0.0.1:8200 VAULT_TOKEN=dev-root-token vault kv get secret/database/dev/mysql'

# 3. Verify ESO sync status for a workload ExternalSecret (e.g., MySQL dev)
kubectl -n database-dev get externalsecret mysql-credentials
kubectl -n database-dev describe externalsecret mysql-credentials

# 4. Confirm the synced Kubernetes Secret exists and check key names (avoid printing raw values)
kubectl -n database-dev get secret mysql-credentials -o jsonpath='{.data}' | jq -r 'keys[]'
```

### 3. Cloud Kubernetes Sandboxes (`terraform/aws-k8s-sandbox` & `terraform/gcp-k8s-sandbox`)

Planned Terraform configurations to quickly spin up and tear down ephemeral Kubernetes sandbox environments for testing deployments, Ingress/Gateway API routing, and controllers:

* **`terraform/aws-k8s-sandbox/`:** Provisions a lightweight AWS Kubernetes sandbox environment and outputs `kubeconfig` / connection details for rapid experimentation.
* **`terraform/gcp-k8s-sandbox/`:** Provisions a lightweight GCP Kubernetes sandbox environment and outputs cluster credentials/connection commands.

---

## Resource Sizing Guidelines (macOS + Docker Driver)

* **Minimum baseline:** `2` CPUs, `2 GB` free memory, and `20 GB` free disk space.
* **Recommended for Ingress, Gateway API, and multi-pod workloads:** `4` CPUs and `4096–8192 MB` RAM, leaving enough headroom on your Mac for macOS and Docker Desktop's underlying Linux VM.

---

## Roadmap & Upcoming Additions

* **AWS & GCP Kubernetes Sandbox Terraform:** Reproducible `main.tf`, `variables.tf`, `outputs.tf`, and teardown instructions to spin up sandboxes quickly and destroy billable cloud resources when finished.
* **Terraform & CLI Setup (`scripts/setup-terraform.sh`):** Automated Homebrew installation, Zsh tab-completion (`compinit` + `bashcompinit`), and shell workflow helpers.
* **Shell & Prompt Configuration (`configs/`):**
  * `~/.config/starship.toml` presets with Kubernetes context and Terraform workspace indicators.
  * Curated Zsh aliases for `kubectl`, `terraform`, `docker`, `git`, and macOS system/network tasks.

---

## Adding New Scripts & Modules (Convention)

When adding new automation scripts or Terraform sandboxes:

1. Use `#!/usr/bin/env bash` with `set -euo pipefail` for shell scripts.
2. Provide a `-h` / `--help` flag documenting all options, defaults, and destructive actions.
3. Include clear verification and teardown (`terraform destroy` / cleanup) steps.
4. Update this `README.md` with the new path and usage examples.

---

## Safety & Repository Hygiene

* **Destroy sandboxes when done:** Cloud Kubernetes sandboxes incur ongoing compute, networking, and storage charges while running—always run `terraform destroy` when finished testing.
* **Destructive local commands:** `manage-docker-minikube.sh uninstall` purges local clusters, volumes, and `~/.minikube`. Back up any local manifests or data beforehand.
* **Dev-only Vault credentials:** Never use default `vault-dev.sh` tokens or example passwords outside an isolated local cluster.
* **No secrets in Git:** Never commit cloud credentials, service account keys, `.tfvars` secrets, `.env` files, or sensitive `kubeconfig` files to this public repository.

---

## License

This project is open source. Add a `LICENSE` file (such as [MIT](https://opensource.org/licenses/MIT)) to specify reuse terms.