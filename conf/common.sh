#!/usr/bin/env bash
log() { printf '[%s] %s\n' "$(date '+%F %T %z')" "$*"; }
die() { log "$*" >&2; exit 1; }
report_error() { log "$2 第 $3 行失败（退出码 $1）" >&2; }
trap 'report_error "$?" "${BASH_SOURCE[0]}" "$LINENO"' ERR

compose() { docker compose --env-file .env -f compose.yml "$@"; }

load_config() {
  [[ -f .env ]] || die '缺少 .env，请先运行 ./init.sh'
  local key value
  while IFS='=' read -r key value; do
    case "$key" in
      COMPOSE_PROJECT_NAME|WEB_PORT|CONTAINER_PORT|BASE_IMAGE) printf -v "$key" '%s' "$value" ;;
    esac
  done < .env
  [[ ${COMPOSE_PROJECT_NAME-} =~ ^[a-z0-9][a-z0-9_-]*$ ]] || die '.env 中的 COMPOSE_PROJECT_NAME 无效'
  [[ -n ${BASE_IMAGE-} ]] || die '.env 缺少 BASE_IMAGE'
  valid_port "${WEB_PORT-}" || die '.env 中的 WEB_PORT 无效'
  if ! valid_port "${CONTAINER_PORT-}" || (( CONTAINER_PORT < 1024 )); then
    die '.env 中的 CONTAINER_PORT 应为 1024–65535'
  fi
  export COMPOSE_PROJECT_NAME WEB_PORT CONTAINER_PORT BASE_IMAGE
}

valid_port() { [[ $1 =~ ^[1-9][0-9]{0,4}$ ]] && (( $1 <= 65535 )); }
