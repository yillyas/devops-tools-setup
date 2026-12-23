#!/usr/bin/env bash
set -euo pipefail

# -----------------------------------------------------------------------------
# k8s-monitoring-setup.sh
#
# Installs, inspects, port-forwards, and removes kube-prometheus-stack
# (Prometheus + Grafana + Prometheus Operator + optional Alertmanager)
# across Minikube and dev Kubernetes clusters (e.g., AWS t3.medium).
# -----------------------------------------------------------------------------

NAMESPACE="${NAMESPACE:-monitoring}"
RELEASE_NAME="${RELEASE_NAME:-kube-prometheus-stack}"
CHART_REPO_NAME="${CHART_REPO_NAME:-prometheus-community}"
CHART_REPO_URL="${CHART_REPO_URL:-https://prometheus-community.github.io/helm-charts}"
CHART_NAME="${CHART_NAME:-${CHART_REPO_NAME}/kube-prometheus-stack}"
CHART_VERSION="${CHART_VERSION:-}"
VALUES_FILE="${VALUES_FILE:-}"

PROFILE="${PROFILE:-auto}" # auto | minikube | aws-dev | none
GRAFANA_ADMIN_PASSWORD="${GRAFANA_ADMIN_PASSWORD:-admin-dev-password}"
PROMETHEUS_RETENTION="${PROMETHEUS_RETENTION:-}"
PROMETHEUS_RETENTION_SIZE="${PROMETHEUS_RETENTION_SIZE:-}"
ENABLE_ALERTMANAGER="${ENABLE_ALERTMANAGER:-false}"
HELM_TIMEOUT="${HELM_TIMEOUT:-5m}"
KEEP_NAMESPACE="${KEEP_NAMESPACE:-false}"

GRAFANA_LOCAL_PORT="${GRAFANA_LOCAL_PORT:-3000}"
PROM_LOCAL_PORT="${PROM_LOCAL_PORT:-9090}"
AM_LOCAL_PORT="${AM_LOCAL_PORT:-9093}"

DRY_RUN="false"
AUTO_YES="false"
ACTION=""

# -----------------------------------------------------------------------------
# Logging helpers
# -----------------------------------------------------------------------------
log_info()  { printf '[INFO]  %s\n' "$*"; }
log_warn()  { printf '[WARN]  %s\n' "$*" >&2; }
log_error() { printf '[ERROR] %s\n' "$*" >&2; }

show_help() {
  cat <<EOF
Usage: $(basename "$0") <install|status|port-forward|uninstall> [options]

Commands:
  install       Add/update Helm repo and install/upgrade kube-prometheus-stack
  status        Show pods, services, PVCs, ServiceMonitors/Rules, and credentials
  port-forward  Run local port-forwards for Grafana, Prometheus, and Alertmanager
  uninstall     Uninstall Helm release, webhooks, and (optionally) namespace

Options:
  -n, --namespace <ns>        Target namespace (default: ${NAMESPACE})
  -r, --release <name>        Helm release name (default: ${RELEASE_NAME})
  -p, --profile <profile>     Sizing preset: auto, minikube, aws-dev, none (default: ${PROFILE})
  -f, --values <path>         Custom values.yaml file (applied after profile defaults)
  --chart-version <ver>       Pin a specific Helm chart version
  --keep-namespace            On uninstall, keep the namespace (only remove release)
  --dry-run                   Preview actions and run helm --dry-run
  -y, --yes                   Skip confirmation prompt on uninstall
  -h, --help                  Show this help and exit

Environment overrides:
  NAMESPACE, RELEASE_NAME, CHART_VERSION, VALUES_FILE, PROFILE
  GRAFANA_ADMIN_PASSWORD, PROMETHEUS_RETENTION, PROMETHEUS_RETENTION_SIZE
  ENABLE_ALERTMANAGER, HELM_TIMEOUT, KEEP_NAMESPACE
  GRAFANA_LOCAL_PORT, PROM_LOCAL_PORT, AM_LOCAL_PORT

Examples:
  # Local Minikube (lightweight defaults, Alertmanager off)
  ./$(basename "$0") install --profile minikube

  # AWS dev (t3.medium guardrails + pinned chart version)
  ./$(basename "$0") install --profile aws-dev --chart-version 67.4.0

  # AWS dev with a tracked values.yaml override
  ./$(basename "$0") install --profile aws-dev --chart-version 67.4.0 \\
    -f monitoring/helm/kube-prometheus-stack-values.yaml

  # Inspect cluster state & ServiceMonitors
  ./$(basename "$0") status

  # Port-forward UIs
  ./$(basename "$0") port-forward

  # Clean uninstall
  ./$(basename "$0") uninstall --yes
EOF
}

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    log_error "Required command '$1' not found in PATH."
    exit 1
  fi
}

detect_profile() {
  if [[ "$PROFILE" != "auto" ]]; then
    return 0
  fi

  local ctx
  ctx="$(kubectl config current-context 2>/dev/null || true)"
  if [[ "$ctx" == *minikube* ]]; then
    PROFILE="minikube"
  else
    PROFILE="aws-dev"
  fi
}

apply_profile_defaults() {
  detect_profile

  case "$PROFILE" in
    minikube)
      : "${PROMETHEUS_RETENTION:=24h}"
      : "${PROMETHEUS_RETENTION_SIZE:=6GB}"
      G_REQ_CPU="25m";  G_REQ_MEM="96Mi";  G_LIM_CPU="200m"; G_LIM_MEM="256Mi"
      P_REQ_CPU="100m"; P_REQ_MEM="512Mi"; P_LIM_CPU="500m"; P_LIM_MEM="1024Mi"
      A_REQ_CPU="25m";  A_REQ_MEM="64Mi";  A_LIM_CPU="100m"; A_LIM_MEM="128Mi"
      ;;
    aws-dev)
      : "${PROMETHEUS_RETENTION:=72h}"
      : "${PROMETHEUS_RETENTION_SIZE:=12GB}"
      G_REQ_CPU="50m";  G_REQ_MEM="128Mi"; G_LIM_CPU="250m"; G_LIM_MEM="384Mi"
      P_REQ_CPU="200m"; P_REQ_MEM="768Mi"; P_LIM_CPU="800m"; P_LIM_MEM="1536Mi"
      A_REQ_CPU="25m";  A_REQ_MEM="64Mi";  A_LIM_CPU="100m"; A_LIM_MEM="128Mi"
      ;;
    none)
      : "${PROMETHEUS_RETENTION:=24h}"
      : "${PROMETHEUS_RETENTION_SIZE:=12GB}"
      ;;
    *)
      log_error "Invalid profile '${PROFILE}'. Expected: auto, minikube, aws-dev, none."
      exit 1
      ;;
  esac
}

parse_args() {
  if [[ $# -eq 0 ]]; then
    show_help
    exit 0
  fi

  while [[ $# -gt 0 ]]; do
    case "$1" in
      install|status|port-forward|uninstall)
        if [[ -n "$ACTION" ]]; then
          log_error "Multiple commands specified: '$ACTION' and '$1'."
          exit 1
        fi
        ACTION="$1"
        shift
        ;;
      -n|--namespace)
        [[ $# -lt 2 ]] && { log_error "Missing value for $1"; exit 1; }
        NAMESPACE="$2"; shift 2 ;;
      -r|--release)
        [[ $# -lt 2 ]] && { log_error "Missing value for $1"; exit 1; }
        RELEASE_NAME="$2"; shift 2 ;;
      -p|--profile)
        [[ $# -lt 2 ]] && { log_error "Missing value for $1"; exit 1; }
        PROFILE="$2"; shift 2 ;;
      -f|--values)
        [[ $# -lt 2 ]] && { log_error "Missing value for $1"; exit 1; }
        VALUES_FILE="$2"; shift 2 ;;
      --chart-version)
        [[ $# -lt 2 ]] && { log_error "Missing value for $1"; exit 1; }
        CHART_VERSION="$2"; shift 2 ;;
      --keep-namespace)
        KEEP_NAMESPACE="true"; shift ;;
      --dry-run)
        DRY_RUN="true"; shift ;;
      -y|--yes)
        AUTO_YES="true"; shift ;;
      -h|--help)
        show_help; exit 0 ;;
      *)
        log_error "Unknown argument: '$1'"
        show_help
        exit 1
        ;;
    esac
  done

  if [[ -z "$ACTION" ]]; then
    log_error "No command specified."
    show_help
    exit 1
  fi

  if [[ -n "$VALUES_FILE" && ! -f "$VALUES_FILE" ]]; then
    log_error "Values file not found: '$VALUES_FILE'"
    exit 1
  fi
}

print_access_info() {
  local grafana_svc="${RELEASE_NAME}-grafana"
  local prom_svc="${RELEASE_NAME}-kube-p-prometheus"

  cat <<EOF

=== Grafana & Prometheus Access ===
URL (Grafana):    http://127.0.0.1:${GRAFANA_LOCAL_PORT}
URL (Prometheus): http://127.0.0.1:${PROM_LOCAL_PORT}
Username:         admin

Get Grafana password:
  kubectl -n ${NAMESPACE} get secret ${grafana_svc} -o jsonpath='{.data.admin-password}' | base64 -d; echo

Start port-forward:
  ./$(basename "$0") port-forward -n ${NAMESPACE} -r ${RELEASE_NAME}

Direct kubectl port-forward:
  kubectl -n ${NAMESPACE} port-forward svc/${grafana_svc} ${GRAFANA_LOCAL_PORT}:80
  kubectl -n ${NAMESPACE} port-forward svc/${prom_svc} ${PROM_LOCAL_PORT}:9090
EOF
}

install_stack() {
  apply_profile_defaults
  log_info "Using profile='${PROFILE}', namespace='${NAMESPACE}', retention='${PROMETHEUS_RETENTION}'."

  if [[ "$DRY_RUN" == "true" ]]; then
    log_info "[dry-run] helm repo add ${CHART_REPO_NAME} ${CHART_REPO_URL}"
    log_info "[dry-run] helm repo update ${CHART_REPO_NAME}"
    log_info "[dry-run] kubectl create namespace ${NAMESPACE} --dry-run=client -o yaml | kubectl apply -f -"
  else
    helm repo add "$CHART_REPO_NAME" "$CHART_REPO_URL" >/dev/null 2>&1 || true
    helm repo update "$CHART_REPO_NAME" >/dev/null
    kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -
  fi

  local helm_args=(
    upgrade --install "$RELEASE_NAME" "$CHART_NAME"
    --namespace "$NAMESPACE"
    --timeout "$HELM_TIMEOUT"
    --wait
    --set "grafana.adminPassword=${GRAFANA_ADMIN_PASSWORD}"
    --set "alertmanager.enabled=${ENABLE_ALERTMANAGER}"
    --set "prometheus.prometheusSpec.retention=${PROMETHEUS_RETENTION}"
    --set "prometheus.prometheusSpec.retentionSize=${PROMETHEUS_RETENTION_SIZE}"
    --set "prometheus.prometheusSpec.serviceMonitorSelectorNilUsesHelmValues=false"
    --set "prometheus.prometheusSpec.podMonitorSelectorNilUsesHelmValues=false"
    --set "prometheus.prometheusSpec.ruleSelectorNilUsesHelmValues=false"
  )

  if [[ "$PROFILE" != "none" ]]; then
    helm_args+=(
      --set "grafana.resources.requests.cpu=${G_REQ_CPU}"
      --set "grafana.resources.requests.memory=${G_REQ_MEM}"
      --set "grafana.resources.limits.cpu=${G_LIM_CPU}"
      --set "grafana.resources.limits.memory=${G_LIM_MEM}"
      --set "prometheus.prometheusSpec.resources.requests.cpu=${P_REQ_CPU}"
      --set "prometheus.prometheusSpec.resources.requests.memory=${P_REQ_MEM}"
      --set "prometheus.prometheusSpec.resources.limits.cpu=${P_LIM_CPU}"
      --set "prometheus.prometheusSpec.resources.limits.memory=${P_LIM_MEM}"
      --set "alertmanager.alertmanagerSpec.resources.requests.cpu=${A_REQ_CPU}"
      --set "alertmanager.alertmanagerSpec.resources.requests.memory=${A_REQ_MEM}"
      --set "alertmanager.alertmanagerSpec.resources.limits.cpu=${A_LIM_CPU}"
      --set "alertmanager.alertmanagerSpec.resources.limits.memory=${A_LIM_MEM}"
    )
  fi

  if [[ -n "$CHART_VERSION" ]]; then
    helm_args+=(--version "$CHART_VERSION")
  fi

  if [[ -n "$VALUES_FILE" ]]; then
    log_info "Applying custom values file: ${VALUES_FILE}"
    helm_args+=(-f "$VALUES_FILE")
  fi

  if [[ "$DRY_RUN" == "true" ]]; then
    helm_args+=(--dry-run)
  fi

  log_info "Deploying '${RELEASE_NAME}' in namespace '${NAMESPACE}'..."
  helm "${helm_args[@]}"

  if [[ "$DRY_RUN" == "true" ]]; then
    log_info "Dry-run complete; no cluster changes were applied."
  else
    log_info "Monitoring stack '${RELEASE_NAME}' is ready in '${NAMESPACE}'."
    print_access_info
  fi
}

status_stack() {
  log_info "=== Pods, Services & PVCs (${NAMESPACE}) ==="
  kubectl -n "$NAMESPACE" get pods,svc,pvc -o wide 2>/dev/null || kubectl -n "$NAMESPACE" get pods,svc -o wide

  log_info "=== Helm Release ==="
  helm status "$RELEASE_NAME" -n "$NAMESPACE" 2>/dev/null || log_warn "Release '${RELEASE_NAME}' not found."

  log_info "=== Monitoring CRs (all namespaces) ==="
  kubectl get servicemonitors,podmonitors,prometheusrules -A 2>/dev/null || log_warn "No monitoring CRDs/resources found."

  log_info "=== Grafana Credentials ==="
  echo "Username: admin"
  echo "Secret:   ${RELEASE_NAME}-grafana (key: admin-password)"
  echo "Decode:   kubectl -n ${NAMESPACE} get secret ${RELEASE_NAME}-grafana -o jsonpath='{.data.admin-password}' | base64 -d; echo"
}

uninstall_stack() {
  if [[ "$DRY_RUN" == "true" ]]; then
    log_info "[dry-run] Would uninstall '${RELEASE_NAME}' (keep_namespace=${KEEP_NAMESPACE}) in '${NAMESPACE}'."
    return 0
  fi

  if [[ "$AUTO_YES" != "true" && -t 0 ]]; then
    read -r -p "Uninstall '${RELEASE_NAME}' in '${NAMESPACE}' (keep_namespace=${KEEP_NAMESPACE})? [y/N]: " confirm
    if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
      log_info "Uninstall cancelled."
      exit 0
    fi
  fi

  log_info "Uninstalling Helm release '${RELEASE_NAME}' in namespace '${NAMESPACE}'..."
  helm uninstall "$RELEASE_NAME" -n "$NAMESPACE" --ignore-not-found || true

  kubectl delete validatingwebhookconfiguration,mutatingwebhookconfigurations \
    -l "app.kubernetes.io/instance=${RELEASE_NAME}" --ignore-not-found 2>/dev/null || true

  if [[ "$KEEP_NAMESPACE" == "true" ]]; then
    log_info "Kept namespace '${NAMESPACE}' as requested."
    return 0
  fi

  if kubectl get namespace "$NAMESPACE" >/dev/null 2>&1; then
    log_info "Deleting namespace '${NAMESPACE}'..."
    kubectl delete namespace "$NAMESPACE" --ignore-not-found --wait=false || true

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

    local i
    for i in $(seq 1 15); do
      if ! kubectl get namespace "$NAMESPACE" >/dev/null 2>&1; then
        log_info "Removed release '${RELEASE_NAME}' and namespace '${NAMESPACE}'."
        return 0
      fi
      sleep 2
    done

    log_warn "Namespace '${NAMESPACE}' still terminating; clearing finalizers..."
    if command -v jq >/dev/null 2>&1; then
      kubectl get namespace "$NAMESPACE" -o json \
        | jq '.spec.finalizers = []' \
        | kubectl replace --raw "/api/v1/namespaces/${NAMESPACE}/finalize" -f - >/dev/null 2>&1 || true
    else
      kubectl get namespace "$NAMESPACE" -o json \
        | tr -d '\n' \
        | sed 's/"finalizers": \[[^]]*\]/"finalizers": []/' \
        | kubectl replace --raw "/api/v1/namespaces/${NAMESPACE}/finalize" -f - >/dev/null 2>&1 || true
    fi

    kubectl wait --for=delete "namespace/${NAMESPACE}" --timeout=30s 2>/dev/null || true
  fi

  log_info "Removed release '${RELEASE_NAME}' and namespace '${NAMESPACE}'."
}

port_forward_stack() {
  if [[ "$DRY_RUN" == "true" ]]; then
    log_info "[dry-run] Would port-forward Grafana (${GRAFANA_LOCAL_PORT}:80) and Prometheus (${PROM_LOCAL_PORT}:9090)."
    return 0
  fi

  local pids=()
  trap 'for pid in "${pids[@]:-}"; do kill "$pid" 2>/dev/null || true; done' EXIT INT TERM

  log_info "Forwarding Grafana:    http://127.0.0.1:${GRAFANA_LOCAL_PORT}"
  kubectl -n "$NAMESPACE" port-forward "svc/${RELEASE_NAME}-grafana" "${GRAFANA_LOCAL_PORT}:80" &
  pids+=("$!")

  log_info "Forwarding Prometheus: http://127.0.0.1:${PROM_LOCAL_PORT}"
  kubectl -n "$NAMESPACE" port-forward "svc/${RELEASE_NAME}-kube-p-prometheus" "${PROM_LOCAL_PORT}:9090" &
  pids+=("$!")

  if kubectl -n "$NAMESPACE" get svc "${RELEASE_NAME}-kube-p-alertmanager" >/dev/null 2>&1; then
    log_info "Forwarding Alertmanager: http://127.0.0.1:${AM_LOCAL_PORT}"
    kubectl -n "$NAMESPACE" port-forward "svc/${RELEASE_NAME}-kube-p-alertmanager" "${AM_LOCAL_PORT}:9093" &
    pids+=("$!")
  fi

  log_info "Press Ctrl+C to stop port-forwards."
  wait
}

parse_args "$@"
require_cmd kubectl
require_cmd helm

case "$ACTION" in
  install)      install_stack ;;
  status)       status_stack ;;
  port-forward) port_forward_stack ;;
  uninstall)    uninstall_stack ;;
esac
