ARG NODE_RUNTIME_IMAGE=alpine-runtime

FROM node:24-alpine AS alpine-runtime
# hadolint ignore=DL3018
RUN apk upgrade --no-cache \
    && apk add --no-cache ca-certificates tini \
    && rm -rf /usr/local/lib/node_modules /opt/yarn-* \
    && rm -f /usr/local/bin/npm /usr/local/bin/npx /usr/local/bin/yarn /usr/local/bin/yarnpkg
ENTRYPOINT ["/sbin/tini", "--", "docker-entrypoint.sh"]

FROM ${NODE_RUNTIME_IMAGE}
ENV NODE_ENV=production VCAP_APP_HOST=0.0.0.0 ME_CONFIG_MONGODB_ENABLE_ADMIN=true
WORKDIR /opt/mongo-express
ADD --chown=0:0 app.tar.gz ./

USER 1000:1000
EXPOSE 8081
CMD ["app.js"]
