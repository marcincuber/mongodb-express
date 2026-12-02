#!/usr/bin/env bash
set -euo pipefail

project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
image="${1:-mongo-express:local}"
source_tag="${MONGO_EXPRESS_TAG:-v1.1.0-rc-4}"
builder_image=node:24-alpine

build_dir="$(mktemp -d)"
trap 'rm -rf -- "$build_dir"' EXIT
build_context="$build_dir/context"
mkdir "$build_context"
cp "$project_dir/Dockerfile" "$project_dir/.dockerignore" "$build_context/"

run_options=(--rm --interactive --pull=always --user node:node)
build_options=(--load --pull --no-cache --tag "$image")
if [[ -n "${PLATFORM:-}" ]]; then
  run_options+=(--platform "$PLATFORM")
  build_options+=(--platform "$PLATFORM")
fi
if [[ -n "${BUILD_CA_FILE:-}" ]]; then
  cp -- "$BUILD_CA_FILE" "$build_dir/ca.pem"
  chmod 644 "$build_dir/ca.pem"
  run_options+=(--mount "type=bind,source=$build_dir/ca.pem,target=/tmp/build-ca.pem,readonly"
                --env NODE_EXTRA_CA_CERTS=/tmp/build-ca.pem)
fi

docker run "${run_options[@]}" "$builder_image" sh -s -- "$source_tag" > "$build_context/app.tar.gz" <<'BUILD'
set -eu
# Keep build output visible and write only the app archive to stdout.
exec 3>&1 1>&2
cd "$(mktemp -d)"
printf 'Downloading mongo-express %s over HTTPS\n' "$1"
NODE_USE_ENV_PROXY=1 node --input-type=module - "$1" <<'JS'
import { createWriteStream } from 'node:fs';
import { pipeline } from 'node:stream/promises';
import { getCACertificates } from 'node:tls';

if (process.env.NODE_EXTRA_CA_CERTS && getCACertificates('extra').length === 0) {
  throw new Error('BUILD_CA_FILE must contain a valid PEM certificate');
}

const tag = encodeURIComponent(process.argv[2]);
const url = 'https://codeload.github.com/mongo-express/mongo-express/tar.gz/refs/tags/' + tag;
const response = await fetch(url, { redirect: 'error', signal: AbortSignal.timeout(60_000) });
if (!response.ok) throw new Error(`Source download failed: HTTP ${response.status}`);
await pipeline(response.body, createWriteStream('source.tar.gz'));
JS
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
