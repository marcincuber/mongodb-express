ARG NODE_IMAGE=node:24-alpine3.24
FROM ${NODE_IMAGE} AS build
ARG MONGO_EXPRESS_TAG=v1.1.0-rc-4

WORKDIR /opt/mongo-express
ADD https://codeload.github.com/mongo-express/mongo-express/tar.gz/refs/tags/${MONGO_EXPRESS_TAG} /tmp/source.tar.gz

# Skip test tooling downloads and keep Yarn's internal HTTP retries off (Got #1995).
ENV CYPRESS_INSTALL_BINARY=0 MONGOMS_DISABLE_POSTINSTALL=1 HUSKY=0 DEDUPED=yes \
    YARN_NETWORK_CONCURRENCY=8 YARN_HTTP_RETRY=0
RUN <<'BUILD'
set -eu
tar -xzf /tmp/source.tar.gz --strip-components=1

# Apply security fixes to the upstream lockfile before installing.
npm pkg set \
    'dependencies.body-parser=2.4.0' \
    'resolutions.express/body-parser=1.20.9' \
    'resolutions.@fastify/busboy=3.2.1' \
    'resolutions.cross-spawn=7.1.0' \
    'resolutions.joi=17.13.9' \
    'resolutions.lodash=4.18.0' \
    'resolutions.path-to-regexp=0.1.13' \
    'resolutions.proxy-addr=2.0.8'

yarn install || (sleep 5 && yarn install) || (sleep 10 && yarn install)
yarn build
YARN_ENABLE_NETWORK=0 yarn workspaces focus --production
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
