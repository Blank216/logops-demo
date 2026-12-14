#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname -- "${BASH_SOURCE[0]}")"
source conf/common.sh
usage() { echo '用法：./deploy.sh [--sample] [--no-cron]'; }
sample=0
schedule=1
for arg in "$@"; do
  case "$arg" in
    --help) usage; exit 0 ;;
    --sample) sample=1 ;;
    --no-cron) schedule=0 ;;
    *) usage >&2; exit 2 ;;
  esac
done
load_config
mkdir -p out data/logs
exec 9>out/.deploy.lock
flock 9
log "[1/6] 预检 $COMPOSE_PROJECT_NAME，端口 $WEB_PORT"
if (( schedule )); then
  cron_ready || die '定时服务不可用，请联系老师。允许跳过定时任务时可加 --no-cron'
fi
ids=$(docker ps -aq --filter "label=com.docker.compose.project=$COMPOSE_PROJECT_NAME")
for cid in $ids; do
  owner=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$cid")
  [[ $owner == "$(pwd -P)" ]] || die '该项目名已被其他目录使用，请核对分组'
done
if [[ -z $ids ]]; then
  listeners=$(ss -H -ltn "sport = :$WEB_PORT")
  [[ -z $listeners ]] || die "端口 $WEB_PORT 已占用，请联系老师"
  if docker image inspect "$COMPOSE_PROJECT_NAME-web:1.0" >/dev/null 2>&1; then
    origin=$(docker image inspect -f '{{index .Config.Labels "logops.directory"}}' "$COMPOSE_PROJECT_NAME-web:1.0")
    [[ $origin == "$(pwd -P)" ]] || die '已存在未知来源的同名镜像，停止部署'
  fi
fi
journal=$(mktemp -d out/.deploy.XXXXXX)
changed=0 previous='' old_image='' old_state=''
image="$COMPOSE_PROJECT_NAME-web:1.0"
rollback_image="$COMPOSE_PROJECT_NAME-web:rollback-$$"
rollback() {
  local status=$?
  if (( status && changed )); then
    set +e
    log '部署失败，开始回滚' >&2
    compose logs --tail 20 web >&2
    if [[ $old_image ]]; then
      local restored=0
      if docker image tag "$old_image" "$image"; then
        docker compose --project-directory "$PWD" -f "$journal/previous.yml" up -d --no-build --force-recreate --wait --wait-timeout 45 web || restored=1
      else
        restored=1
      fi
      if [[ $old_state != running ]]; then
        docker compose --project-directory "$PWD" -f "$journal/previous.yml" stop web || restored=1
      fi
      if (( restored )); then log '回滚失败，请检查 Docker 服务和最近一次部署配置' >&2; fi
    else
      compose rm -s -f web || log '回滚失败，请检查 web 容器' >&2
      if [[ $previous ]]; then docker image tag "$previous" "$image"; fi
    fi
  fi
  if [[ $old_image ]]; then docker image rm "$rollback_image" >/dev/null 2>&1 || true; fi
  rm -rf -- "$journal"
}
trap rollback EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

compose config > "$journal/current.yml"
old_container=$(compose ps -aq web)
previous=$(docker image inspect -f '{{.Id}}' "$image" 2>/dev/null || true)
if [[ $old_container ]]; then
  old_image=$(docker inspect -f '{{.Image}}' "$old_container")
  old_state=$(docker inspect -f '{{.State.Status}}' "$old_container")
  # 给旧版加标签，保留上次成功部署的解析后端口及挂载配置。
  docker image tag "$old_image" "$rollback_image"
  old_config="$journal/current.yml"
  if [[ -f out/.last-compose.yml ]]; then old_config=out/.last-compose.yml; fi
  cp -- "$old_config" "$journal/previous.yml"
fi

# Nginx 只需写访问日志文件，宿主机项目用户保留目录的管理权。
docker image inspect "$BASE_IMAGE" >/dev/null 2>&1 ||
  die "缺少本机基础镜像 $BASE_IMAGE，请先用 docker load 导入"
nginx_ids=$(docker run --rm --pull=never --entrypoint sh "$BASE_IMAGE" -c 'printf "%s:%s" "$(id -u nginx)" "$(id -g nginx)"')
if [[ ! $nginx_ids =~ ^[0-9]+:[0-9]+$ || $nginx_ids == 0:* ]]; then
  die '基础镜像缺少非 root nginx 用户'
fi
if [[ ! -e data/logs/access.log ]]; then (set -o noclobber; : > data/logs/access.log); fi
[[ -f data/logs/access.log && ! -L data/logs/access.log ]] || die 'access.log 必须是普通文件'
if [[ $(stat -c '%u:%g:%a' data/logs/access.log) != "$nginx_ids:644" ]]; then
  docker run --rm --pull=never --user 0 --entrypoint sh \
    --mount "type=bind,src=$PWD/data/logs/access.log,dst=/logops-access.log" \
    "$BASE_IMAGE" -c 'chown "$1" /logops-access.log && chmod 644 /logops-access.log' sh "$nginx_ids"
fi
log '[2/6] 构建 Web 镜像'
# Docker 24/29 的经典构建器直接使用本机已导入的基础镜像。
COMPOSE_BAKE=false DOCKER_BUILDKIT=0 compose build web
changed=1
log '[3/6] 启动 Web 并等待健康检查'
compose up -d --no-build --wait --wait-timeout 90 web
log "[4/6] 验证 http://127.0.0.1:$WEB_PORT/healthz"
curl --noproxy '*' -fsS --max-time 5 "http://127.0.0.1:$WEB_PORT/healthz" >/dev/null
input=data/logs/access.log
if (( sample )) || [[ ! -s $input ]]; then input=data/logs/sample.log; fi
log "[5/6] 分析 $input"
./analyze.sh --log "$input" --out "$journal"
if (( schedule )); then
  log '[6/6] 配置定时任务'
  ./deliver.sh --install-cron
else
  log '[6/6] 按参数跳过定时任务，已有任务不变'
fi
exec 8>out/.analyze.lock
flock 8
mv -f -- "$journal/report.md" "$journal/summary.csv" out/
archive_reports
mv -f -- "$journal/current.yml" out/.last-compose.yml
changed=0
log "部署完成，访问地址：http://$PUBLIC_HOST:$WEB_PORT/"
