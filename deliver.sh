#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname -- "${BASH_SOURCE[0]}")"
ROOT=$PWD
source conf/common.sh
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export LC_ALL=C.UTF-8

usage() { printf '用法：./deliver.sh [--install-cron | --remove-cron | --check | --report | --help]\n'; }

update_cron() (
  action=$1
  mkdir -p out
  exec 7>"$HOME/.logops-cron.lock"
  flock 7
  tmp=$(mktemp -d)
  trap 'rm -rf -- "$tmp"' EXIT
  if ! LC_ALL=C crontab -l > "$tmp/current" 2>"$tmp/error"; then
    grep -q '^no crontab for ' "$tmp/error" || { cat "$tmp/error" >&2; die '无法读取用户 crontab'; }
  fi
  read -r key _ < <(printf '%s' "$ROOT" | sha256sum)
  awk -v key="$key" '
    $0 == "# BEGIN LOGOPS " key {skip=1; next}
    $0 == "# END LOGOPS " key {skip=0; next}
    !skip {print}
    END {if (skip) exit 1}
  ' "$tmp/current" > "$tmp/next"
  if [[ $action == install ]]; then
    # cron 用 /bin/sh 解释命令，并在 shell 之前处理百分号。
    command="'${ROOT//\'/\'\\\'\'}/deliver.sh'"
    output="'${ROOT//\'/\'\\\'\'}/out/cron.log'"
    command=${command//%/\\%}
    output=${output//%/\\%}
    LOGOPS_CRON_COMMAND=$command LOGOPS_CRON_LOG=$output awk -v key="$key" '
      BEGIN {cmd=ENVIRON["LOGOPS_CRON_COMMAND"]; out=ENVIRON["LOGOPS_CRON_LOG"]}
      {
        while (match($0, /@KEY@|@COMMAND@|@LOG@/)) {
          marker=substr($0,RSTART,RLENGTH)
          printf "%s%s", substr($0,1,RSTART-1), (marker=="@KEY@" ? key : marker=="@COMMAND@" ? cmd : out)
          $0=substr($0,RSTART+RLENGTH)
        }
        print
      }
    ' conf/crontab.template >> "$tmp/next"
  fi
  if ! cmp -s "$tmp/current" "$tmp/next"; then crontab "$tmp/next"; fi
  if [[ $action == install ]]; then
    log '已配置每 5 分钟巡检和每天 01:10 出报告（Ubuntu 本地时间）'
  else
    log '已移除本目录的 LogOps cron 任务'
  fi
)

(( $# <= 1 )) || { usage >&2; exit 2; }
case "${1-}" in
  '') ./init.sh; exec ./deploy.sh ;;
  --check) exec ./check.sh ;;
  --report)
    input=data/logs/access.log
    if [[ ! -s $input ]]; then input=data/logs/sample.log; fi
    exec ./analyze.sh --log "$input" --out out ;;
  --install-cron)
    systemctl is-active --quiet cron || die 'cron 服务未运行，请启动 cron 后重试'
    update_cron install ;;
  --remove-cron) update_cron remove ;;
  --help) usage ;;
  *) usage >&2; exit 2 ;;
esac
