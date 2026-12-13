# devops-tools-setup

Automation scripts, shell configurations, Terraform modules, and reproducible setup guides for building and maintaining a macOS DevOps, Kubernetes, and Infrastructure-as-Code workstation—including fast local clusters and cloud Kubernetes sandbox environments on AWS and GCP.

---

## Repository Structure

This repository is structured to host local CLI scripts, shell dotfiles, and cloud Terraform sandboxes as the toolkit grows:

```text
devops-tools-setup/
├── README.md
├── scripts/
│   └── manage-docker-minikube.sh   # Install, verify, and cleanly uninstall Docker Desktop + minikube + kubectl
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

### 2. Cloud Kubernetes Sandboxes (`terraform/aws-k8s-sandbox` & `terraform/gcp-k8s-sandbox`)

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
* **No secrets in Git:** Never commit cloud credentials, service account keys, `.tfvars` secrets, `.env` files, or sensitive `kubeconfig` files to this public repository.

---

## License

This project is open source. Add a `LICENSE` file (such as [MIT](https://opensource.org/licenses/MIT)) to specify reuse terms.