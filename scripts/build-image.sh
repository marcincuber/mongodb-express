#!/usr/bin/env bash
set -euo pipefail

project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
image="${1:-mongo-express:local}"
source_tag="${MONGO_EXPRESS_TAG:-v1.1.0-rc-4}"
builder_image=node:24-alpine

build_context="$(mktemp -d)"
trap 'rm -rf -- "$build_context"' EXIT
cp "$project_dir/Dockerfile" "$project_dir/.dockerignore" "$build_context/"

run_options=(--rm --interactive --pull=always --user node:node)
build_options=(--load --pull --no-cache --tag "$image")
if [[ -n "${PLATFORM:-}" ]]; then
  run_options+=(--platform "$PLATFORM")
  build_options+=(--platform "$PLATFORM")
fi

docker run "${run_options[@]}" "$builder_image" sh -s -- "$source_tag" > "$build_context/app.tar.gz" <<'BUILD'
set -eu
# Keep build output visible and write only the app archive to stdout.
exec 3>&1 1>&2
cd "$(mktemp -d)"
wget -O source.tar.gz "https://codeload.github.com/mongo-express/mongo-express/tar.gz/refs/tags/$1"
tar -xzf source.tar.gz --strip-components=1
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

npm install --ignore-scripts --no-audit --fetch-retries=3 --maxsockets=8
npm run build
npm prune --omit=dev --ignore-scripts --offline --no-audit
rm -rf lib/scripts node_modules/.cache
tar -czf - app.js config.default.js package.json build-assets.json LICENSE.md build lib public node_modules >&3
BUILD

tar -tzf "$build_context/app.tar.gz" > /dev/null
docker buildx build "${build_options[@]}" "$build_context"
