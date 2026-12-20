#!/usr/bin/env bash
set -euo pipefail

# -----------------------------------------------------------------------------
# minikube-monitoring-setup.sh
#
# Installs, inspects, and removes kube-prometheus-stack (Prometheus + Grafana
# + Prometheus Operator) in a dedicated namespace for local Minikube testing.
# -----------------------------------------------------------------------------

NAMESPACE="${NAMESPACE:-monitoring}"
RELEASE_NAME="${RELEASE_NAME:-kube-prometheus-stack}"
CHART_REPO_NAME="${CHART_REPO_NAME:-prometheus-community}"
CHART_REPO_URL="${CHART_REPO_URL:-https://prometheus-community.github.io/helm-charts}"
CHART_NAME="${CHART_NAME:-${CHART_REPO_NAME}/kube-prometheus-stack}"
GRAFANA_ADMIN_PASSWORD="${GRAFANA_ADMIN_PASSWORD:-admin-dev-password}"
PROMETHEUS_RETENTION="${PROMETHEUS_RETENTION:-24h}"
ENABLE_ALERTMANAGER="${ENABLE_ALERTMANAGER:-false}"
HELM_TIMEOUT="${HELM_TIMEOUT:-5m}"

usage() {
  cat <<EOF
Usage: $(basename "$0") <install|uninstall|status|port-forward> [-h|--help]

Commands:
  install       Add Helm repo (if needed) and install/upgrade kube-prometheus-stack
  status        Show pods, services, ServiceMonitors, and Grafana admin secret
  port-forward  Print/run local port-forwards for Grafana (3000) and Prometheus (9090)
  uninstall     Uninstall Helm release and optionally delete the monitoring namespace

Environment overrides:
  NAMESPACE              Target namespace (default: monitoring)
  RELEASE_NAME           Helm release name (default: kube-prometheus-stack)
  GRAFANA_ADMIN_PASSWORD Grafana admin password (default: admin-dev-password)
  PROMETHEUS_RETENTION   Local TSDB retention (default: 24h)
  ENABLE_ALERTMANAGER    Enable Alertmanager pod (default: false, saves Minikube RAM)

Examples:
  NAMESPACE=obs-dev RELEASE_NAME=prom-stack GRAFANA_ADMIN_PASSWORD='changeme-admin' \\
  PROMETHEUS_RETENTION=72h ENABLE_ALERTMANAGER=true \\
  $(basename "$0") install

  NAMESPACE=obs-dev RELEASE_NAME=prom-stack $(basename "$0") status
  NAMESPACE=obs-dev RELEASE_NAME=prom-stack $(basename "$0") uninstall
EOF
}

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Error: required command '$1' not found in PATH" >&2
    exit 1
  fi
}

install_stack() {
  helm repo add "$CHART_REPO_NAME" "$CHART_REPO_URL" >/dev/null 2>&1 || true
  helm repo update "$CHART_REPO_NAME" >/dev/null

  kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -

  # Allow Prometheus Operator to discover ServiceMonitor/PodMonitor objects in any namespace
  # (useful when scraping FastAPI or MySQL exporters from separate app namespaces).
  helm upgrade --install "$RELEASE_NAME" "$CHART_NAME" \
    --namespace "$NAMESPACE" \
    --timeout "$HELM_TIMEOUT" \
    --wait \
    --set "grafana.adminPassword=${GRAFANA_ADMIN_PASSWORD}" \
    --set "alertmanager.enabled=${ENABLE_ALERTMANAGER}" \
    --set "prometheus.prometheusSpec.retention=${PROMETHEUS_RETENTION}" \
    --set "prometheus.prometheusSpec.serviceMonitorSelectorNilUsesHelmValues=false" \
    --set "prometheus.prometheusSpec.podMonitorSelectorNilUsesHelmValues=false"

  echo "Monitoring stack '${RELEASE_NAME}' is ready in namespace '${NAMESPACE}'."
}

status_stack() {
  echo "=== Pods & Services (${NAMESPACE}) ==="
  kubectl -n "$NAMESPACE" get pods,svc

  echo "=== Helm Release ==="
  helm status "$RELEASE_NAME" -n "$NAMESPACE" 2>/dev/null || echo "Release ${RELEASE_NAME} not found"

  echo "=== Grafana Credentials ==="
  echo "Username: admin"
  echo "Secret:   ${RELEASE_NAME}-grafana (key: admin-password)"
}

uninstall_stack() {
  echo "Uninstalling Helm release '${RELEASE_NAME}' in namespace '${NAMESPACE}'..."
  helm uninstall "$RELEASE_NAME" -n "$NAMESPACE" --ignore-not-found || true

  # Remove webhooks that can block cleanup after operator removal
  kubectl delete validatingwebhookconfiguration,mutatingwebhookconfigurations \
    -l "app.kubernetes.io/instance=${RELEASE_NAME}" --ignore-not-found 2>/dev/null || true

  if kubectl get namespace "$NAMESPACE" >/dev/null 2>&1; then
    echo "Deleting namespace '${NAMESPACE}'..."
    kubectl delete namespace "$NAMESPACE" --ignore-not-found --wait=false || true

    # Clear finalizers on lingering monitoring.coreos.com CRs (e.g., status-cleanup)
    local crd_types=(
      prometheuses.monitoring.coreos.com
      alertmanagers.monitoring.coreos.com
      thanosrulers.monitoring.coreos.com
      servicemonitors.monitoring.coreos.com
      podmonitors.monitoring.coreos.com
      prometheusrules.monitoring.coreos.com
    )
    local crd name
    for crd in "${crd_types[@]}"; do
      if kubectl get crd "$crd" >/dev/null 2>&1; then
        while IFS= read -r name; do
          [[ -z "$name" ]] && continue
          kubectl -n "$NAMESPACE" patch "$crd" "$name" \
            --type=merge -p '{"metadata":{"finalizers":null}}' 2>/dev/null || true
        done < <(kubectl -n "$NAMESPACE" get "$crd" -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null || true)
      fi
    done

    # Wait briefly for normal controller-driven termination
    local i
    for i in $(seq 1 15); do
      if ! kubectl get namespace "$NAMESPACE" >/dev/null 2>&1; then
        echo "Removed release '${RELEASE_NAME}' and namespace '${NAMESPACE}'."
        return 0
      fi
      sleep 2
    done

    # Last-resort fallback if the namespace itself is still stuck in Terminating
    echo "Namespace '${NAMESPACE}' still terminating; clearing namespace finalizers..."
    kubectl get namespace "$NAMESPACE" -o json \
      | tr -d '\n' \
      | sed 's/"finalizers": \[[^]]*\]/"finalizers": []/' \
      | kubectl replace --raw "/api/v1/namespaces/${NAMESPACE}/finalize" -f - >/dev/null 2>&1 || true

    kubectl wait --for=delete "namespace/${NAMESPACE}" --timeout=30s 2>/dev/null || true
  fi

  echo "Removed release '${RELEASE_NAME}' and namespace '${NAMESPACE}'."
}

port_forward_stack() {
  echo "Starting Grafana on http://127.0.0.1:3000 and Prometheus on http://127.0.0.1:9090 (Ctrl+C to stop)"
  kubectl -n "$NAMESPACE" port-forward "svc/${RELEASE_NAME}-grafana" 3000:80 &
  PF_GRAFANA=$!
  kubectl -n "$NAMESPACE" port-forward "svc/${RELEASE_NAME}-kube-p-prometheus" 9090:9090 &
  PF_PROM=$!
  trap 'kill "$PF_GRAFANA" "$PF_PROM" 2>/dev/null || true' EXIT INT TERM
  wait
}

require_cmd kubectl
require_cmd helm

case "${1:-}" in
  install)
    install_stack
    ;;
  status)
    status_stack
    ;;
  port-forward)
    port_forward_stack
    ;;
  uninstall)
    uninstall_stack
    ;;
  -h|--help|"")
    usage
    ;;
  *)
    echo "Error: unknown command '$1'" >&2
    usage
    exit 1
    ;;
esac
