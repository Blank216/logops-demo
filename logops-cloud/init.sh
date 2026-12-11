#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname -- "${BASH_SOURCE[0]}")"
source conf/common.sh

usage() { printf '用法：./init.sh [--help]\n'; }
case "${1-}" in
  --help) usage; exit 0 ;;
  '') ;;
  *) usage >&2; exit 2 ;;
esac
(( $# == 0 )) || { usage >&2; exit 2; }

log '[1/4] 检查依赖和 Docker 权限'
for tool in bash docker awk sed grep sort uniq cut od tr flock curl df free ss; do
  command -v "$tool" >/dev/null || die "缺少依赖 $tool"
done
docker compose version >/dev/null || die '缺少 Docker Compose v2'
docker info >/dev/null || die '当前账号无法访问 Docker，请联系老师'
log '[2/4] 准备目录和样例'
mkdir -p data/logs out conf
chmod 755 data/logs out
if [[ ! -s data/logs/sample.log ]]; then
  sample=$(mktemp data/logs/.sample.XXXXXX)
  trap 'rm -f -- "$sample"' EXIT
  awk -f conf/generate-sample.awk > "$sample"
  chmod 644 "$sample"
  mv -f -- "$sample" data/logs/sample.log
  log '已生成 100000 行样例日志'
fi
log '[3/4] 核对本组配置'
if [[ -f .env ]]; then
  log '.env 已存在，跳过'
else
  if [[ -z ${COMPOSE_PROJECT_NAME:-} ]]; then read -rp '老师分配的项目名：' COMPOSE_PROJECT_NAME || die '缺少项目名'; fi
  if [[ -z ${WEB_PORT:-} ]]; then read -rp '老师分配的端口：' WEB_PORT || die '缺少端口'; fi
  [[ $COMPOSE_PROJECT_NAME =~ ^[a-z0-9][a-z0-9_-]*$ ]] || die '项目名无效'
  valid_port "$WEB_PORT" || die '端口无效'
  base=nginx:alpine
  if ! docker image inspect "$base" >/dev/null 2>&1 && docker image inspect nginx:1.25-alpine >/dev/null 2>&1; then
    base=nginx:1.25-alpine
  fi
  umask 077
  tmp=$(mktemp .env.XXXXXX)
  trap 'rm -f -- "$tmp"' EXIT
  password=$(od -An -N24 -tx1 /dev/urandom | tr -d '[:space:]')
  sed -e "s/^COMPOSE_PROJECT_NAME=.*/COMPOSE_PROJECT_NAME=$COMPOSE_PROJECT_NAME/" -e "s/^WEB_PORT=.*/WEB_PORT=$WEB_PORT/" -e "s/^BASE_IMAGE=.*/BASE_IMAGE=$base/" -e "s/^APP_PASSWORD=GENERATE_ME$/APP_PASSWORD=$password/" .env.example > "$tmp"
  if ln -T -- "$tmp" .env 2>/dev/null; then
    log '.env 已生成'
  elif [[ -f .env ]]; then
    log '.env 已存在，跳过'
  else
    die '无法创建 .env'
  fi
fi
load_config
log "[4/4] 项目 $COMPOSE_PROJECT_NAME | 端口 $WEB_PORT | 基础镜像 $BASE_IMAGE"
docker image inspect "$BASE_IMAGE" >/dev/null 2>&1 || die "缺少 $BASE_IMAGE，请联系老师确认预装镜像，修改 .env 中 BASE_IMAGE 后重试"
compose config -q
log '初始化完成'
