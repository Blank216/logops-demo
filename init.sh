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

for tool in bash docker awk sed grep sort uniq cut od tr flock curl df free ss crontab; do
  command -v "$tool" >/dev/null || die "缺少依赖 $tool"
done
docker compose version >/dev/null || die '缺少 Docker Compose v2'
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
if [[ -f .env ]]; then
  log '.env 已存在，跳过'
else
  umask 077
  tmp=$(mktemp .env.XXXXXX)
  trap 'rm -f -- "$tmp"' EXIT
  password=$(od -An -N24 -tx1 /dev/urandom | tr -d '[:space:]')
  sed "s/^APP_PASSWORD=GENERATE_ME$/APP_PASSWORD=$password/" .env.example > "$tmp"
  if ln -T -- "$tmp" .env 2>/dev/null; then
    log '.env 已生成'
  elif [[ -f .env ]]; then
    log '.env 已存在，跳过'
  else
    die '无法创建 .env'
  fi
fi
log '初始化完成'
