#!/bin/sh
set -eu
source_template=/opt/logops/default.conf.template
envsubst '$CONTAINER_PORT' < "$source_template" > /tmp/logops-nginx.conf
exec nginx -c /tmp/logops-nginx.conf -g 'daemon off;'
