#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source "$ROOT/conf/common.sh"

usage() { printf '用法：./analyze.sh --log 日志文件 [--top 正整数] [--out 目录]\n'; }
bad_args() { printf '%s\n' "$*" >&2; usage >&2; exit 2; }

input='' top=10 output="$ROOT/out"
while (( $# )); do
  case "$1" in
    --help) usage; exit 0 ;;
    --log|--top|--out)
      [[ ${2-} && $2 != --* ]] || bad_args "$1 缺少值"
      case "$1" in
        --log) input=$2 ;;
        --top) top=$2 ;;
        --out) output=$2 ;;
      esac
      shift 2 ;;
    *) bad_args "未知参数 $1" ;;
  esac
done
[[ $input ]] || bad_args '必须提供 --log'
[[ $top =~ ^[1-9][0-9]{0,8}$ ]] || bad_args '--top 必须为 1 至 999999999'
[[ -f $input && -r $input ]] || die "无法读取日志文件 $input"

export LC_ALL=C
mkdir -p -- "$output"
stage=$(mktemp -d -- "$output/.analyze.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
exec 8>"$output/.analyze.lock"
flock 8

# 支持 nginx combined/common。以引号定位请求，从而允许请求中的空格。
LOGOPS_STAGE=$stage awk -F '"' '
BEGIN {dir = ENVIRON["LOGOPS_STAGE"]}
{
  split($1, prefix, " ")
  split($2, request, " ")
  split($3, response, " ")
  if (NF < 3 || prefix[1] == "" ||
      !match($1, /\[[0-9][0-9]\/[A-Za-z][A-Za-z][A-Za-z]\/[0-9]+:[0-2][0-9]:[0-5][0-9]:[0-5][0-9] /) ||
      response[1] !~ /^[1-5][0-9][0-9]$/) { invalid++; next }
  timestamp = substr($1, RSTART + 1, RLENGTH - 2)
  split(timestamp, parts, ":")
  hour = parts[2] + 0
  if (hour > 23) { invalid++; next }
  url = request[2] == "" ? "-" : request[2]
  code = response[1]
  total++
  ip[prefix[1]]++
  status[code]++
  hours[hour]++
  print url > (dir "/urls")
  if (code ~ /^5/) {
    failures++
    print NR "\t" timestamp "\t" prefix[1] "\t" code "\t" url > (dir "/errors")
  }
}
END {
  for (key in ip) unique++
  printf "%d %d %d %d\n", total, unique, failures, invalid > (dir "/totals")
  for (code in status) print code, status[code] > (dir "/status")
  for (i=0; i<24; i++) printf "%02d %d\n", i, hours[i] > (dir "/hours")
}' "$input"
touch "$stage/urls" "$stage/status" "$stage/errors"
read -r total unique failures invalid < "$stage/totals"
sort "$stage/urls" | uniq -c | sort -k1,1nr -k2 | awk -v n="$top" 'NR <= n' > "$stage/top"
sort -n "$stage/status" > "$stage/status_sorted"

md_escape() {
  local value=$1
  value=${value//&/&amp;}
  value=${value//</&lt;}
  value=${value//>/&gt;}
  value=${value//|/&#124;}
  printf '%s' "$value"
}
csv() {
  local category=$1 value=$2
  shift 2
  value=${value//\"/\"\"}
  # Excel 对以特定字符起始的文本可能执行公式。
  case "$value" in [=+@-]*) value="'$value" ;; esac
  printf '%s,"%s",%s\r\n' "$category" "$value" "$1"
}

{
  printf '# 访问日志分析报告\n\n生成时间：%s\n\n' "$(date -Iseconds)"
  printf '## 1 请求总量与有效性\n\n| 指标 | 数值 |\n|---|---:|\n| 总请求数 | %s |\n| 跳过的无效行 | %s |\n\n## 2 独立 IP\n\n| 指标 | 数值 |\n|---|---:|\n| 独立 IP 数 | %s |\n' "$total" "$invalid" "$unique"
  printf '\n## 3 TOP %s URL\n\n| URL | 请求数 |\n|---|---:|\n' "$top"
  while read -r count url; do printf '| %s | %s |\n' "$(md_escape "$url")" "$count"; done < "$stage/top"
  printf '\n## 4 HTTP 状态码分布\n\n| 状态码 | 请求数 |\n|---|---:|\n'
  while read -r code count; do printf '| %s | %s |\n' "$code" "$count"; done < "$stage/status_sorted"
  printf '\n## 5 5xx 请求明细\n\n5xx 总量为 %s。\n\n| 日志行号 | 时间 | IP | 状态码 | URL |\n|---:|---|---|---:|---|\n' "$failures"
  awk -F '\t' '{
    for(i=3;i<=5;i++) {
      gsub(/&/, "\\&amp;", $i); gsub(/</, "\\&lt;", $i)
      gsub(/>/, "\\&gt;", $i); gsub(/\|/, "\\&#124;", $i)
    }
    printf "| %s | %s | %s | %s | %s |\n", $1,$2,$3,$4,$5
  }' "$stage/errors"
  printf '\n## 6 按小时请求趋势\n\n| 日志当地小时 | 请求数 |\n|---|---:|\n'
  while read -r hour count; do printf '| %s:00 | %s |\n' "$hour" "$count"; done < "$stage/hours"
} > "$stage/report.md"

{
  printf '\357\273\277category,key,count\r\n'
  csv metric total_requests "$total"
  csv metric unique_ips "$unique"
  csv metric errors_5xx "$failures"
  csv metric invalid_lines "$invalid"
  while read -r count url; do csv top_url "$url" "$count"; done < "$stage/top"
  while read -r code count; do csv status "$code" "$count"; done < "$stage/status_sorted"
  while IFS=$'\t' read -r line stamp ip code url; do
    csv error_5xx "$line $stamp $ip $code $url" 1
  done < "$stage/errors"
  while read -r hour count; do csv hour "$hour:00" "$count"; done < "$stage/hours"
} > "$stage/summary.csv"
chmod 644 "$stage/report.md" "$stage/summary.csv"
mv -f -- "$stage/report.md" "$stage/summary.csv" "$output/"
# 只归档已部署项目的正式输出。部署临时目录和其他自定义目录不归档。
if [[ $output -ef "$ROOT/out" && -f "$ROOT/out/.last-compose.yml" ]]; then
  (
    cd "$ROOT"
    load_config
    id=$(compose ps -q web) || exit 1
    [[ -n $id ]] || die 'Web 未运行，无法归档'
    owner=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$id")
    [[ $owner == "$(pwd -P)" ]] || die '项目目录不匹配，拒绝归档'
    archive_reports
  ) || log '警告：本次报表已保存在 out/，历史归档失败，请检查 Web 容器和挂载。' >&2
fi
if (( invalid )); then log "跳过 $invalid 行无效日志" >&2; fi
log "报表已生成：$output/report.md、$output/summary.csv"
