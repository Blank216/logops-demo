#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname -- "${BASH_SOURCE[0]}")"
source conf/common.sh
usage() { printf '用法：./deploy.sh [--help]\n'; }
case "${1-}" in
  --help) usage; exit 0 ;;
  '') ;;
  *) usage >&2; exit 2 ;;
esac
(( $# == 0 )) || { usage >&2; exit 2; }

load_config
mkdir -p out data/logs
exec 9>out/.deploy.lock
flock 9
journal=$(mktemp -d out/.deploy.XXXXXX)
changed=0 previous='' old_image='' old_state=''
export LOGOPS_IMAGE=logops-web:1.0
rollback_image="${COMPOSE_PROJECT_NAME}-web:rollback"
rollback() {
  local status=$?
  if (( status && changed )); then
    set +e
    log '部署失败，开始回滚' >&2
    compose logs --tail 20 web >&2
    if [[ $old_image ]]; then
      docker image tag "$old_image" "$LOGOPS_IMAGE"
      docker compose -f "$journal/previous.yml" up -d --no-build --force-recreate --wait --wait-timeout 45 web
      local restored=$?
      if [[ $old_state != running ]]; then
        docker compose -f "$journal/previous.yml" stop web || restored=1
      fi
      if (( restored )); then log '回滚失败，请检查 Docker 服务和最近一次部署配置' >&2; fi
    else
      compose rm -s -f web || log '回滚失败，请检查 web 容器' >&2
      if [[ $previous ]]; then docker image tag "$previous" "$LOGOPS_IMAGE"; fi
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
previous=$(docker image inspect -f '{{.Id}}' "$LOGOPS_IMAGE" 2>/dev/null || true)
if [[ $old_container ]]; then
  old_image=$(docker inspect -f '{{.Image}}' "$old_container")
  old_state=$(docker inspect -f '{{.State.Status}}' "$old_container")
  # 给旧版加标签，保留上次成功部署的解析后端口及挂载配置。
  docker image tag "$old_image" "$rollback_image"
  old_config="$journal/current.yml"
  if [[ -f out/.last-compose.yml ]]; then old_config=out/.last-compose.yml; fi
  sed "s|^    image: $LOGOPS_IMAGE$|    image: $rollback_image|" "$old_config" > "$journal/previous.yml"
  grep -Fq "image: $rollback_image" "$journal/previous.yml" || die '无法准备回滚镜像配置'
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
log '构建 Web 镜像'
# Docker 24/29 的经典构建器直接使用本机已导入的基础镜像。
COMPOSE_BAKE=false DOCKER_BUILDKIT=0 compose build web
changed=1
log '启动 Web 并等待健康检查'
compose up -d --no-build --wait --wait-timeout 90 web
curl --noproxy '*' -fsS --max-time 5 "http://127.0.0.1:$WEB_PORT/healthz" >/dev/null
input=data/logs/access.log
if [[ ! -s $input ]]; then input=data/logs/sample.log; fi
./analyze.sh --log "$input" --out "$journal"
./deliver.sh --install-cron
exec 8>out/.analyze.lock
flock 8
mv -f -- "$journal/report.md" "$journal/summary.csv" out/
mv -f -- "$journal/current.yml" out/.last-compose.yml
changed=0
log "部署完成，访问 http://localhost:$WEB_PORT/"
