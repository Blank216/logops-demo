#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname -- "${BASH_SOURCE[0]}")"
source conf/common.sh
usage() { printf '用法：./check.sh [--disk 百分比] [--mem 百分比] [--help]\n'; }
bad_args() { usage >&2; exit 2; }

export LC_ALL=C
disk_limit=80 mem_limit=90
while (( $# )); do
  case "$1" in
    --help) usage; exit 0 ;;
    --disk|--mem)
      [[ ${2-} =~ ^(0|[1-9][0-9]?|100)$ ]] || bad_args
      if [[ $1 == --disk ]]; then disk_limit=$2; else mem_limit=$2; fi
      shift 2 ;;
    *) bad_args ;;
  esac
done

mkdir -p out
result=0
alert() {
  log "告警 $*" | tee -a out/alert.log >&2
  result=1
}

if disk=$(df -P / | awk 'NR == 2 {sub(/%$/, "", $5); print $5}') &&
   [[ $disk =~ ^[0-9]+$ ]]; then
  log "磁盘使用率 ${disk}%"
  if (( disk > disk_limit )); then alert "磁盘 ${disk}% 超过 ${disk_limit}%"; fi
else
  alert '无法读取根分区磁盘使用率'
fi
if mem=$(free -b | awk '/^Mem:/ && $2 > 0 {printf "%.4f", ($2 - $7) * 100 / $2}') &&
   [[ $mem =~ ^[0-9]+\.[0-9]+$ ]]; then
  log "内存使用率 ${mem}%"
  if awk -v current="$mem" -v limit="$mem_limit" 'BEGIN {exit !(current > limit)}'; then
    alert "内存 ${mem}% 超过 ${mem_limit}%"
  fi
else
  alert '无法读取内存使用率'
fi

load_config
if id=$(compose ps -aq web) && [[ $id ]] &&
   state=$(docker inspect -f '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$id"); then
  read -r running health <<< "$state"
  if [[ $running != running ]]; then
    alert "web 容器非 running（$running）"
  elif [[ $health != healthy ]]; then
    alert "web 容器健康状态为 $health"
  else
    log 'web 容器 running / healthy'
  fi
else
  alert '无法读取 web 容器状态或容器不存在'
fi
if ! listeners=$(ss -H -ltn "sport = :$WEB_PORT"); then
  alert "无法检查端口 $WEB_PORT"
else
  if [[ $listeners ]]; then log "TCP $WEB_PORT 有监听"; fi
  if curl --noproxy '*' -fsS --max-time 3 "http://127.0.0.1:$WEB_PORT/healthz" >/dev/null; then
    log "TCP $WEB_PORT 的健康端点可访问"
  else
    alert "端口 $WEB_PORT 的健康端点不可访问"
  fi
fi
exit "$result"
