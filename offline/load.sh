#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname -- "$0")"
tag=nginx:alpine
expected=sha256:62d1c420c34ae91f7bffd349903cd6846806b835129c8b7ba2da28b3be323cd1
sha256sum -c SHA256SUMS
mapfile -t parts < <(awk '{print $2}' SHA256SUMS)
docker info >/dev/null
current=$(docker image ls --no-trunc -q "$tag")
if [[ $current == "$expected" ]]; then
  echo "$tag 已导入，跳过"
  exit 0
fi
if [[ -n $current ]]; then
  echo "$tag 已有其他版本，保留原镜像，不覆盖。请确认可用后再部署。" >&2
  exit 1
fi
cat -- "${parts[@]}" | gzip -dc | docker load
[[ $(docker image inspect -f '{{.Id}}' "$tag") == "$expected" ]] || { echo '镜像 ID 校验失败' >&2; exit 1; }
echo "$tag 导入并验证成功"
