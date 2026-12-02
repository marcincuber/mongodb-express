ARG NODE_BUILD_IMAGE=node:24
ARG NODE_RUNTIME_IMAGE=node:24

FROM ${NODE_BUILD_IMAGE} AS build
ARG MONGO_EXPRESS_TAG=v1.1.0-rc-4

USER node:node
RUN mkdir /tmp/mongo-express-source
WORKDIR /tmp/mongo-express-source
ADD --chown=node:node https://codeload.github.com/mongo-express/mongo-express/tar.gz/refs/tags/${MONGO_EXPRESS_TAG} /tmp/source.tar.gz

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
mkdir /tmp/mongo-express-app
mv app.js config.default.js package.json build-assets.json LICENSE.md build lib public node_modules /tmp/mongo-express-app/
BUILD

FROM ${NODE_RUNTIME_IMAGE} AS runtime
ENV NODE_ENV=production VCAP_APP_HOST=0.0.0.0 ME_CONFIG_MONGODB_ENABLE_ADMIN=true
WORKDIR /opt/mongo-express
COPY --from=build --chown=0:0 /tmp/mongo-express-app/ ./
EXPOSE 8081

FROM runtime AS chainguard
USER node
ENTRYPOINT ["node"]
CMD ["app.js"]

FROM runtime AS debian
# Apply available Debian updates before installing tini.
# hadolint ignore=DL3005,DL3008
RUN apt-get update \
    && apt-get upgrade -y \
    && apt-get install -y --no-install-recommends tini \
    && rm -rf /var/lib/apt/lists/* /usr/local/lib/node_modules /opt/yarn-* \
    && rm -f /usr/local/bin/npm /usr/local/bin/npx /usr/local/bin/yarn /usr/local/bin/yarnpkg

USER node
ENTRYPOINT ["/usr/bin/tini", "--"]
CMD ["node", "app.js"]
