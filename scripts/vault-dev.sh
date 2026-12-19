#!/usr/bin/env bash
set -euo pipefail

# -----------------------------------------------------------------------------
# vault-dev.sh
#
# Ephemeral HashiCorp Vault dev-mode helper for local Minikube + External
# Secrets Operator (ESO) testing.
#
# Assumptions:
#   - Target cluster has External Secrets Operator (ESO) v3.x installed and
#     serving external-secrets.io/v1 CRDs (ClusterSecretStore, ExternalSecret),
#     unless --skip-eso / SKIP_ESO=true is passed.
#   - Vault runs in-memory in dev mode (no PVC/persistence); data is wiped on
#     pod restart or Minikube shutdown.
#   - Intended strictly for local dev/GitOps smoke tests—never use default
#     tokens or passwords outside an isolated local cluster.
#   - Matches the MySQL StatefulSet secret contract:
#       MYSQL_ROOT_PASSWORD, MYSQL_DATABASE, MYSQL_USER, MYSQL_PASSWORD
#
# Example overrides:
#   MYSQL_ROOT_PASSWORD='changeme-root' \
#   MYSQL_PASSWORD='changeme-app' \
#   MYSQL_DATABASE='webapp' \
#   ./vault-dev.sh install
#
#   # Run Vault in isolation without ESO CRDs, token secret, or ClusterSecretStore:
#   MYSQL_ROOT_PASSWORD='changeme-root' \
#   MYSQL_PASSWORD='changeme-app' \
#   ./vault-dev.sh install --skip-eso
#
#   ./vault-dev.sh status --skip-eso
#   ./vault-dev.sh uninstall --skip-eso
#
#   VAULT_TOKEN='dev-root-token' KV_PATH='secret/database/dev/mysql' \
#   ./vault-dev.sh seed
# -----------------------------------------------------------------------------

VAULT_NAMESPACE="${VAULT_NAMESPACE:-vault}"               # Dedicated namespace for ephemeral Vault
VAULT_POD="${VAULT_POD:-vault-dev}"                       # Pod name used by kubectl exec/wait
VAULT_SERVICE="${VAULT_SERVICE:-vault}"                   # ClusterIP service name ESO reaches
VAULT_IMAGE="${VAULT_IMAGE:-hashicorp/vault:1.17}"        # Pinned dev image for reproducible runs
VAULT_TOKEN="${VAULT_TOKEN:-dev-root-token}"              # Example root token (dev mode only)
ESO_NAMESPACE="${ESO_NAMESPACE:-external-secrets}"        # Namespace where ESO controller/token live
TOKEN_SECRET_NAME="${TOKEN_SECRET_NAME:-vault-dev-token}" # Secret referenced by ClusterSecretStore
STORE_NAME="${STORE_NAME:-dev-secret-store}"              # Cluster-scoped store referenced by apps
KV_PATH="${KV_PATH:-secret/database/dev/mysql}"           # KV v2 path (mount 'secret' + key path)
SKIP_ESO="${SKIP_ESO:-false}"                             # Set to true (or pass --skip-eso) to skip ESO wiring

MYSQL_ROOT_PASSWORD="${MYSQL_ROOT_PASSWORD:-dev-root-password}" # Example root password
MYSQL_DATABASE="${MYSQL_DATABASE:-webapp}"                      # Example initial database name
MYSQL_USER="${MYSQL_USER:-webapp}"                              # Example app DB username
MYSQL_PASSWORD="${MYSQL_PASSWORD:-dev-app-password}"            # Example app DB password

usage() {
  cat <<EOF
Usage: $(basename "$0") <install|uninstall|status|seed> [--skip-eso]

Commands:
  install    Create Vault dev pod/service, wait for HTTP listener, seed KV v2, and configure ESO
  seed       Wait for Vault and write/overwrite MySQL credentials at ${KV_PATH}
  uninstall  Remove ClusterSecretStore, ESO token secret, and Vault namespace
  status     Show Vault pod/service, ESO token secret, and ClusterSecretStore readiness

Options:
  --skip-eso  Skip creating/deleting/checking the ESO token secret and ClusterSecretStore

Examples:
  MYSQL_ROOT_PASSWORD='changeme-root' MYSQL_PASSWORD='changeme-app' $(basename "$0") install
  MYSQL_ROOT_PASSWORD='changeme-root' MYSQL_PASSWORD='changeme-app' $(basename "$0") install --skip-eso
EOF
}

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Error: required command '$1' not found in PATH" >&2
    exit 1
  fi
}

wait_for_vault() {
  local attempt=1
  local max_attempts=20

  # Poll until Vault's local HTTP listener answers; silence stderr to avoid noisy exec messages.
  until kubectl -n "$VAULT_NAMESPACE" exec "$VAULT_POD" -- sh -c "
    export VAULT_ADDR=http://127.0.0.1:8200
    export VAULT_TOKEN='${VAULT_TOKEN}'
    vault status >/dev/null 2>&1
  " >/dev/null 2>&1; do
    if [ "$attempt" -ge "$max_attempts" ]; then
      echo "Error: Vault HTTP listener did not become ready after ${max_attempts} attempts." >&2
      kubectl -n "$VAULT_NAMESPACE" logs "$VAULT_POD" --tail=30 >&2 || true
      return 1
    fi
    attempt=$((attempt + 1))
    sleep 2
  done
}

seed_secret() {
  wait_for_vault

  # Vault dev mode mounts KV v2 at 'secret/' automatically; keys map 1:1 to MySQL env vars.
  kubectl -n "$VAULT_NAMESPACE" exec "$VAULT_POD" -- sh -c "
    export VAULT_ADDR=http://127.0.0.1:8200
    export VAULT_TOKEN='${VAULT_TOKEN}'
    vault kv put '${KV_PATH}' \
      MYSQL_ROOT_PASSWORD='${MYSQL_ROOT_PASSWORD}' \
      MYSQL_DATABASE='${MYSQL_DATABASE}' \
      MYSQL_USER='${MYSQL_USER}' \
      MYSQL_PASSWORD='${MYSQL_PASSWORD}'
  " >/dev/null
}

configure_eso() {
  kubectl create namespace "$ESO_NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -
  kubectl -n "$ESO_NAMESPACE" create secret generic "$TOKEN_SECRET_NAME" \
    --from-literal="token=${VAULT_TOKEN}" \
    --dry-run=client -o yaml | kubectl apply -f -

  # Recreate to avoid CRD union/provider-swap validation errors when switching backends.
  kubectl delete clustersecretstore "$STORE_NAME" --ignore-not-found
  cat <<EOF | kubectl apply -f -
apiVersion: external-secrets.io/v1
kind: ClusterSecretStore
metadata:
  name: ${STORE_NAME}
spec:
  provider:
    vault:
      server: http://${VAULT_SERVICE}.${VAULT_NAMESPACE}.svc:8200
      path: secret
      version: v2
      auth:
        tokenSecretRef:
          name: ${TOKEN_SECRET_NAME}
          namespace: ${ESO_NAMESPACE}
          key: token
EOF

  kubectl wait --for=condition=Ready "clustersecretstore/${STORE_NAME}" --timeout=60s
  echo "Vault dev store '${STORE_NAME}' is ready."
}

install_vault() {
  kubectl create namespace "$VAULT_NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -

  if ! kubectl -n "$VAULT_NAMESPACE" get pod "$VAULT_POD" >/dev/null 2>&1; then
    kubectl -n "$VAULT_NAMESPACE" run "$VAULT_POD" \
      --image="$VAULT_IMAGE" \
      --env="VAULT_DEV_ROOT_TOKEN_ID=${VAULT_TOKEN}" \
      --env="VAULT_DEV_LISTEN_ADDRESS=0.0.0.0:8200" \
      --port=8200 \
      --restart=Always
  fi

  kubectl -n "$VAULT_NAMESPACE" expose pod "$VAULT_POD" \
    --port=8200 \
    --target-port=8200 \
    --name="$VAULT_SERVICE" \
    --dry-run=client -o yaml | kubectl apply -f -

  kubectl -n "$VAULT_NAMESPACE" wait --for=condition=Ready "pod/${VAULT_POD}" --timeout=120s

  seed_secret

  if [ "$SKIP_ESO" = "true" ]; then
    echo "Vault dev pod/service seeded at ${KV_PATH} (--skip-eso enabled; ESO wiring skipped)."
    return 0
  fi

  configure_eso
}

uninstall_vault() {
  if [ "$SKIP_ESO" != "true" ]; then
    kubectl delete clustersecretstore "$STORE_NAME" --ignore-not-found
    kubectl -n "$ESO_NAMESPACE" delete secret "$TOKEN_SECRET_NAME" --ignore-not-found
  fi
  kubectl delete namespace "$VAULT_NAMESPACE" --ignore-not-found --wait=true
  if [ "$SKIP_ESO" = "true" ]; then
    echo "Removed namespace '${VAULT_NAMESPACE}' (--skip-eso enabled; ESO resources untouched)."
  else
    echo "Removed '${STORE_NAME}', '${TOKEN_SECRET_NAME}', and namespace '${VAULT_NAMESPACE}'."
  fi
}

status_vault() {
  echo "=== Vault Namespace ==="
  kubectl -n "$VAULT_NAMESPACE" get pod,svc 2>/dev/null || echo "Namespace ${VAULT_NAMESPACE} not found"
  if [ "$SKIP_ESO" = "true" ]; then
    echo "=== ESO Wiring ==="
    echo "Skipped (--skip-eso)"
    return 0
  fi
  echo "=== ESO Token Secret ==="
  kubectl -n "$ESO_NAMESPACE" get secret "$TOKEN_SECRET_NAME" 2>/dev/null || echo "Secret ${TOKEN_SECRET_NAME} not found"
  echo "=== ClusterSecretStore ==="
  kubectl get clustersecretstore "$STORE_NAME" 2>/dev/null || echo "ClusterSecretStore ${STORE_NAME} not found"
}

require_cmd kubectl

COMMAND="${1:-}"
shift || true

while [ "$#" -gt 0 ]; do
  case "$1" in
    --skip-eso)
      SKIP_ESO="true"
      ;;
    *)
      echo "Error: unknown option '$1'" >&2
      usage
      exit 1
      ;;
  esac
  shift
done

case "$COMMAND" in
  install)
    install_vault
    ;;
  seed)
    seed_secret
    echo "Seeded ${KV_PATH} in ${VAULT_NAMESPACE}/${VAULT_POD}."
    ;;
  uninstall)
    uninstall_vault
    ;;
  status)
    status_vault
    ;;
  *)
    usage
    exit 1
    ;;
esac