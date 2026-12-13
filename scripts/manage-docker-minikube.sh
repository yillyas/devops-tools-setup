#!/usr/bin/env bash
set -euo pipefail

CPUS="${CPUS:-2}"
MEMORY_MB="${MEMORY_MB:-4096}"
DRIVER="${DRIVER:-docker}"

log() {
  printf "\n==> %s\n" "$1"
}

require_macos() {
  if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "This script is designed for macOS." >&2
    exit 1
  fi
}

require_brew() {
  if ! command -v brew >/dev/null 2>&1; then
    echo "Homebrew is required. Install it from https://brew.sh first." >&2
    exit 1
  fi
}

wait_for_docker() {
  local attempts=60
  local count=0
  printf "Waiting for Docker daemon to start"
  until docker info >/dev/null 2>&1; do
    count=$((count + 1))
    if (( count >= attempts )); then
      echo ""
      echo "Docker daemon did not become ready in time. Open Docker Desktop manually and check its status." >&2
      exit 1
    fi
    printf "."
    sleep 2
  done
  echo " ready."
}

install_stack() {
  require_macos
  require_brew

  log "Updating Homebrew"
  brew update

  log "Installing Docker Desktop, minikube, and kubectl"
  brew install --cask docker
  brew install minikube kubectl

  log "Starting Docker Desktop"
  open -a Docker
  wait_for_docker

  log "Starting minikube (driver=${DRIVER}, cpus=${CPUS}, memory=${MEMORY_MB}MB)"
  minikube start --driver="${DRIVER}" --cpus="${CPUS}" --memory="${MEMORY_MB}"

  verify_stack
}

verify_stack() {
  log "Verifying CLI binaries"
  command -v brew && brew --version
  command -v docker && docker --version
  command -v minikube && minikube version
  command -v kubectl && kubectl version --client --output=yaml | head -n 5

  log "Verifying Docker daemon"
  docker info --format 'Server Version: {{.ServerVersion}} | CPUs: {{.NCPU}} | Memory (bytes): {{.MemTotal}}'

  log "Verifying minikube status and Kubernetes cluster"
  minikube status
  kubectl config current-context
  kubectl get nodes -o wide
  kubectl get pods -A
}

uninstall_stack() {
  require_macos

  log "Stopping and deleting minikube clusters"
  if command -v minikube >/dev/null 2>&1; then
    minikube stop >/dev/null 2>&1 || true
    minikube delete --all --purge >/dev/null 2>&1 || true
  fi

  if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    local stray_containers
    stray_containers="$(docker ps -aq --filter "name=minikube" || true)"
    if [[ -n "${stray_containers}" ]]; then
      docker rm -f ${stray_containers} >/dev/null 2>&1 || true
    fi
  fi

  log "Removing minikube local state and kubeconfig entries"
  rm -rf "${HOME}/.minikube"
  if command -v kubectl >/dev/null 2>&1; then
    kubectl config delete-context minikube >/dev/null 2>&1 || true
    kubectl config delete-cluster minikube >/dev/null 2>&1 || true
    kubectl config unset users.minikube >/dev/null 2>&1 || true
  fi

  log "Quitting and uninstalling Docker Desktop"
  osascript -e 'quit app "Docker"' >/dev/null 2>&1 || true
  sleep 2
  if command -v brew >/dev/null 2>&1; then
    brew uninstall --cask docker >/dev/null 2>&1 || true
    brew uninstall minikube >/dev/null 2>&1 || true
  fi
  if [[ -d "/Applications/Docker.app" ]]; then
    sudo rm -rf /Applications/Docker.app
  fi

  log "Verifying uninstall"
  docker info >/dev/null 2>&1 && echo "Warning: docker daemon still responding" || echo "Docker daemon stopped/removed."
  command -v minikube >/dev/null 2>&1 && echo "Warning: minikube binary still in PATH" || echo "minikube binary removed."
  [[ -d "${HOME}/.minikube" ]] && echo "Warning: ~/.minikube still exists" || echo "~/.minikube removed."
}

usage() {
  local exit_code="${1:-1}"
  cat <<'EOF'
Usage:
  ./manage-docker-minikube.sh install [--cpus <n>] [--memory <mb>]
  ./manage-docker-minikube.sh <verify|uninstall>
  ./manage-docker-minikube.sh -h | --help

Commands:
  install     Updates Homebrew, installs Docker Desktop, minikube, and kubectl via
              Homebrew, launches Docker Desktop, waits until the daemon is ready,
              starts minikube with the configured driver/CPUs/memory, and runs
              verification checks.

  verify      Checks that brew, docker, minikube, and kubectl are installed,
              prints Docker server/CPU/memory info, and displays minikube status,
              active kubectl context, nodes, and cluster-wide pods.

  uninstall   Stops and purges all minikube clusters, removes stray minikube
              containers, deletes ~/.minikube and minikube kubeconfig entries,
              quits Docker Desktop, uninstalls Docker Desktop and minikube via
              Homebrew, removes /Applications/Docker.app if present, and
              verifies cleanup.

  -h, --help  Display this help message and exit without making changes.

Optional Flags (for 'install'):
  -c, --cpus <n>      Number of CPUs to allocate to minikube (default: 2)
  -m, --memory <mb>   Memory in MB to allocate to minikube (default: 4096)

Environment Variables (optional overrides):
  CPUS        Default CPU count when --cpus is not passed (default: 2)
  MEMORY_MB   Default memory in MB when --memory is not passed (default: 4096)
  DRIVER      minikube driver to use (default: docker)

Examples:
  ./manage-docker-minikube.sh --help
  ./manage-docker-minikube.sh install
  ./manage-docker-minikube.sh install --cpus 4 --memory 8192
  ./manage-docker-minikube.sh install -c 4 -m 8192
  ./manage-docker-minikube.sh verify
  ./manage-docker-minikube.sh uninstall
EOF
  exit "${exit_code}"
}

COMMAND="${1:-}"
case "${COMMAND}" in
  ""|-h|--help)
    usage 0
    ;;
  install)
    shift
    while [[ $# -gt 0 ]]; do
      case "$1" in
        -c|--cpus)
          if [[ -z "${2:-}" || "${2:-}" == -* ]]; then
            echo "Error: $1 requires a numeric value." >&2
            usage 1
          fi
          CPUS="$2"
          shift 2
          ;;
        --cpus=*)
          CPUS="${1#*=}"
          shift
          ;;
        -m|--memory)
          if [[ -z "${2:-}" || "${2:-}" == -* ]]; then
            echo "Error: $1 requires a numeric value in MB." >&2
            usage 1
          fi
          MEMORY_MB="$2"
          shift 2
          ;;
        --memory=*)
          MEMORY_MB="${1#*=}"
          shift
          ;;
        -h|--help)
          usage 0
          ;;
        *)
          echo "Error: Unknown option '$1' for install." >&2
          usage 1
          ;;
      esac
    done
    install_stack
    ;;
  verify)
    if [[ $# -gt 1 ]]; then
      echo "Error: 'verify' does not take extra arguments." >&2
      usage 1
    fi
    verify_stack
    ;;
  uninstall)
    if [[ $# -gt 1 ]]; then
      echo "Error: 'uninstall' does not take extra arguments." >&2
      usage 1
    fi
    uninstall_stack
    ;;
  *)
    echo "Error: Unknown command '${COMMAND}'." >&2
    usage 1
    ;;
esac
