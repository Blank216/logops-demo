#!/bin/sh
set -eu
source_template=/etc/logops/nginx.conf.template
if [ ! -f "$source_template" ]; then
    source_template=/opt/logops/default.conf.template
fi
echo "Nginx 配置模板: $source_template"
# shellcheck disable=SC2016
envsubst '$CONTAINER_PORT' < "$source_template" > /tmp/logops-nginx.conf
exec nginx -c /tmp/logops-nginx.conf -g 'daemon off;'
