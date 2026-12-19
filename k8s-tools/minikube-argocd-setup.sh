#!/usr/bin/env bash
set -euo pipefail

# -----------------------------------------------------------------------------
# minikube-argocd-setup.sh
#
# Installs, upgrades, verifies, port-forwards, and uninstalls Argo CD on a
# local Minikube cluster via Helm, and installs the argocd CLI via Homebrew
# only when missing.
# -----------------------------------------------------------------------------

NAMESPACE="${NAMESPACE:-argocd}"
RELEASE_NAME="${RELEASE_NAME:-argocd}"
CHART_REPO_NAME="${CHART_REPO_NAME:-argo}"
CHART_REPO_URL="${CHART_REPO_URL:-https://argoproj.github.io/argo-helm}"
CHART_NAME="${CHART_NAME:-${CHART_REPO_NAME}/argo-cd}"
HELM_TIMEOUT="${HELM_TIMEOUT:-5m}"
CHART_VERSION="${CHART_VERSION:-}"

VERSION_ARGS=()

usage() {
  cat <<EOF
Usage: $(basename "$0") <install|upgrade|verify|uninstall|port-forward> [--version <ver>] [-h|--help]

Commands:
  install       Install Argo CD via Helm (and brew install argocd if missing)
  upgrade       Upgrade Argo CD via Helm (latest unless --version is set)
  verify        Check pods, Helm release, rollout status, CLI version, and admin secret
  port-forward  Forward argocd-server to http://127.0.0.1:8080
  uninstall     Uninstall Helm release and delete the namespace

Options:
  --version <ver>  Optional Helm chart version (default: latest)
  -h, --help       Show this help message

Environment overrides:
  NAMESPACE        Target namespace (default: argocd)
  RELEASE_NAME     Helm release name (default: argocd)
  CHART_REPO_NAME  Helm repo alias (default: argo)
  CHART_REPO_URL   Helm repo URL (default: https://argoproj.github.io/argo-helm)
  CHART_VERSION    Optional chart version (same as --version)
  HELM_TIMEOUT     Helm timeout (default: 5m)

Examples:
  $(basename "$0") install
  $(basename "$0") install --version 7.7.16
  $(basename "$0") upgrade --version 8.0.0
  $(basename "$0") verify
  $(basename "$0") port-forward
  $(basename "$0") uninstall
EOF
}

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Error: required command '$1' not found in PATH" >&2
    exit 1
  fi
}

ensure_argocd_cli() {
  if command -v argocd >/dev/null 2>&1; then
    echo "argocd CLI already installed: $(argocd version --client --short 2>/dev/null || true)"
    return
  fi

  require_cmd brew
  echo "argocd CLI not found; installing via Homebrew..."
  brew install argocd
}

ensure_helm_repo() {
  helm repo add "$CHART_REPO_NAME" "$CHART_REPO_URL" >/dev/null 2>&1 || true
  helm repo update "$CHART_REPO_NAME" >/dev/null
}

build_version_args() {
  VERSION_ARGS=()
  if [[ -n "$CHART_VERSION" ]]; then
    VERSION_ARGS=(--version "$CHART_VERSION")
  fi
}

helm_install_argocd() {
  ensure_argocd_cli
  ensure_helm_repo
  build_version_args

  helm install "$RELEASE_NAME" "$CHART_NAME" \
    --create-namespace \
    --namespace "$NAMESPACE" \
    --wait \
    --timeout "$HELM_TIMEOUT" \
    ${VERSION_ARGS[@]+"${VERSION_ARGS[@]}"} \
    --set configs.params."server\.insecure"=true
}

helm_upgrade_argocd() {
  ensure_argocd_cli
  ensure_helm_repo
  build_version_args

  helm upgrade "$RELEASE_NAME" "$CHART_NAME" \
    --namespace "$NAMESPACE" \
    --wait \
    --timeout "$HELM_TIMEOUT" \
    ${VERSION_ARGS[@]+"${VERSION_ARGS[@]}"} \
    --set configs.params."server\.insecure"=true
}

verify_argocd() {
  echo "=== Helm Release ==="
  helm status "$RELEASE_NAME" -n "$NAMESPACE"

  echo "=== Pods & Services (${NAMESPACE}) ==="
  kubectl -n "$NAMESPACE" get pods,svc

  echo "=== Rollout Status ==="
  kubectl -n "$NAMESPACE" rollout status "deploy/${RELEASE_NAME}-server" --timeout=120s
  kubectl -n "$NAMESPACE" rollout status "deploy/${RELEASE_NAME}-repo-server" --timeout=120s

  echo "=== CLI Check ==="
  if command -v argocd >/dev/null 2>&1; then
    argocd version --client --short || true
  else
    echo "argocd CLI not installed"
  fi

  echo "=== Initial Admin Secret ==="
  if kubectl -n "$NAMESPACE" get secret argocd-initial-admin-secret >/dev/null 2>&1; then
    echo "Secret argocd-initial-admin-secret exists (username: admin)"
  else
    echo "Secret argocd-initial-admin-secret not found (may have been rotated/deleted)"
  fi
}

uninstall_argocd() {
  helm uninstall "$RELEASE_NAME" -n "$NAMESPACE" --ignore-not-found || true
  kubectl delete namespace "$NAMESPACE" --ignore-not-found --wait=true
  echo "Removed release '${RELEASE_NAME}' and namespace '${NAMESPACE}'."
}

port_forward_argocd() {
  echo "Forwarding ${RELEASE_NAME}-server to http://127.0.0.1:8080 (Ctrl+C to stop)"
  kubectl -n "$NAMESPACE" port-forward "svc/${RELEASE_NAME}-server" 8080:80
}

require_cmd kubectl
require_cmd helm

CMD=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    install|upgrade|verify|uninstall|port-forward)
      if [[ -n "$CMD" ]]; then
        echo "Error: multiple commands specified ('$CMD' and '$1')" >&2
        exit 1
      fi
      CMD="$1"
      shift
      ;;
    --version)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "Error: --version requires a value" >&2
        exit 1
      fi
      CHART_VERSION="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: unknown argument '$1'" >&2
      usage
      exit 1
      ;;
  esac
done

case "$CMD" in
  install)
    helm_install_argocd
    verify_argocd
    ;;
  upgrade)
    helm_upgrade_argocd
    verify_argocd
    ;;
  verify)
    verify_argocd
    ;;
  uninstall)
    uninstall_argocd
    ;;
  port-forward)
    port_forward_argocd
    ;;
  "")
    usage
    exit 1
    ;;
esac