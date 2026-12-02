ARG ALPINE_VERSION=3.24
ARG NODE_IMAGE=node:24-alpine${ALPINE_VERSION}
FROM ${NODE_IMAGE} AS build
ARG MONGO_EXPRESS_TAG=v1.1.0-rc-4

WORKDIR /opt/mongo-express
ADD https://codeload.github.com/mongo-express/mongo-express/tar.gz/refs/tags/${MONGO_EXPRESS_TAG} /tmp/source.tar.gz

RUN <<'BUILD'
set -eu
tar -xzf /tmp/source.tar.gz --strip-components=1
# Keep npm from using the upstream Yarn lockfile as a fallback.
rm -f yarn.lock

# Pin security fixes before resolving dependencies with npm.
npm pkg set \
    'dependencies.@fastify/busboy=3.2.1' \
    'dependencies.body-parser=2.4.0' \
    'overrides.express.body-parser=1.20.9' \
    'overrides.cross-spawn=7.1.0' \
    'overrides.joi=17.13.9' \
    'overrides.lodash=4.18.1' \
    'overrides.path-to-regexp=0.1.13' \
    'overrides.proxy-addr=2.0.8'

# Skip dependency install scripts and build the frontend explicitly.
npm install --ignore-scripts --no-audit --fetch-retries=3 --maxsockets=8
npm run build
npm prune --omit=dev --ignore-scripts --offline --no-audit
rm -rf lib/scripts node_modules/.cache
mkdir /app
mv app.js config.default.js package.json build-assets.json LICENSE.md build lib public node_modules /app/
BUILD

FROM alpine:${ALPINE_VERSION}
# hadolint ignore=DL3018
RUN apk upgrade --no-cache && apk add --no-cache ca-certificates libstdc++ tini \
    && addgroup -g 1000 node && adduser -D -u 1000 -G node node

ENV NODE_ENV=production VCAP_APP_HOST=0.0.0.0 ME_CONFIG_MONGODB_ENABLE_ADMIN=true
WORKDIR /opt/mongo-express
COPY --from=build /usr/local/bin/node /usr/local/bin/
COPY --from=build /app/ ./

USER node
EXPOSE 8081
ENTRYPOINT ["/sbin/tini", "--"]
CMD ["node", "app.js"]
