ARG BASE_IMAGE
FROM ${BASE_IMAGE}
COPY --chown=nginx:nginx conf/nginx.conf.template /opt/logops/default.conf.template
COPY --chown=nginx:nginx conf/entrypoint.sh /opt/logops/start
COPY --chown=nginx:nginx conf/index.html /usr/share/nginx/html/index.html
RUN chmod 755 /opt/logops/start && command -v wget && command -v envsubst
USER nginx
ARG CONTAINER_PORT
ENV CONTAINER_PORT=${CONTAINER_PORT}
EXPOSE ${CONTAINER_PORT}
HEALTHCHECK --interval=5s --timeout=3s --start-period=5s --retries=5 \
  CMD wget -q -O /dev/null "http://127.0.0.1:$CONTAINER_PORT/healthz" || exit 1
ENTRYPOINT ["/opt/logops/start"]
