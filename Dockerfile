ARG NODE_IMAGE=node:24-alpine3.24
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
BUILD

FROM ${NODE_IMAGE}
# hadolint ignore=DL3018
RUN apk upgrade --no-cache && apk add --no-cache tini ca-certificates \
    && rm -rf /usr/local/lib/node_modules /opt/yarn-* \
    && rm -f /usr/local/bin/npm /usr/local/bin/npx /usr/local/bin/yarn /usr/local/bin/yarnpkg

ENV NODE_ENV=production VCAP_APP_HOST=0.0.0.0 ME_CONFIG_MONGODB_ENABLE_ADMIN=true
WORKDIR /opt/mongo-express
COPY --from=build /opt/mongo-express/node_modules ./node_modules
COPY --from=build /opt/mongo-express/build ./build
COPY --from=build /opt/mongo-express/public ./public
COPY --from=build /opt/mongo-express/lib ./lib
COPY --from=build /opt/mongo-express/app.js /opt/mongo-express/config.default.js /opt/mongo-express/package.json /opt/mongo-express/build-assets.json /opt/mongo-express/LICENSE.md ./

USER node
EXPOSE 8081
ENTRYPOINT ["/sbin/tini", "--"]
CMD ["node", "app.js"]
