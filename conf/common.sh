#!/usr/bin/env bash
log() { printf '[%s] %s\n' "$(date '+%F %T %z')" "$*"; }
die() { log "$*" >&2; exit 1; }
report_error() { log "$2 第 $3 行失败（退出码 $1）" >&2; }
trap 'report_error "$?" "${BASH_SOURCE[0]}" "$LINENO"' ERR

compose() { docker compose --env-file .env -f compose.yml "$@"; }

load_config() {
  [[ -f .env ]] || die '缺少 .env，请先运行 ./init.sh'
  local key value
  local host_hint=${PUBLIC_HOST:-}
  PUBLIC_HOST='<公网地址>'
  local project_hint=${COMPOSE_PROJECT_NAME:-} port_hint=${WEB_PORT:-}
  unset COMPOSE_PROJECT_NAME WEB_PORT CONTAINER_PORT BASE_IMAGE
  while IFS='=' read -r key value; do
    case "$key" in
      PUBLIC_HOST) [[ -z $value ]] || PUBLIC_HOST=$value ;;
      COMPOSE_PROJECT_NAME|WEB_PORT|CONTAINER_PORT|BASE_IMAGE) printf -v "$key" '%s' "$value" ;;
    esac
  done < .env
  if [[ -n $host_hint ]]; then PUBLIC_HOST=$host_hint; fi
  [[ ${COMPOSE_PROJECT_NAME-} =~ ^[a-z0-9][a-z0-9_-]*$ ]] || die '.env 中的 COMPOSE_PROJECT_NAME 无效'
  [[ -n ${BASE_IMAGE-} ]] || die '.env 缺少 BASE_IMAGE'
  valid_port "${WEB_PORT-}" || die '.env 中的 WEB_PORT 无效'
  if ! valid_port "${CONTAINER_PORT-}" || (( CONTAINER_PORT < 1024 )); then
    die '.env 中的 CONTAINER_PORT 应为 1024–65535'
  fi
  [[ -z $project_hint || $project_hint == "$COMPOSE_PROJECT_NAME" ]] || die '环境项目名与 .env 不一致，请核对本组配置'
  [[ -z $port_hint || $port_hint == "$WEB_PORT" ]] || die '环境端口与 .env 不一致，请核对本组配置'
  export COMPOSE_PROJECT_NAME WEB_PORT CONTAINER_PORT BASE_IMAGE
}

valid_port() { [[ $1 =~ ^[1-9][0-9]{0,4}$ ]] && (( $1 <= 65535 )); }

# 调用者持有 out/.analyze.lock，确保同一次归档的两个文件来自同一批次。
archive_reports() {
  compose exec -T web sh -ec '
    cd /var/lib/logops/history
    src=/usr/share/nginx/html/report
    tmp=$(mktemp -d .pending.XXXXXX)
    trap "rm -rf -- $tmp" EXIT
    cp "$src/report.md" "$src/summary.csv" "$tmp/"
    name="$(date -u +%Y%m%dT%H%M%SZ)-${tmp##*.}"
    mv "$tmp" "$name"
    trap - EXIT
    echo "历史报表已归档：$name"
  '
}

cron_ready() {
  command -v crontab >/dev/null && (systemctl is-active --quiet crond || systemctl is-active --quiet cron)
}
