#!/usr/bin/env bash
set -euo pipefail

project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
image="${1:-mongo-express:local}"
source_tag="${MONGO_EXPRESS_TAG:-v1.1.0-rc-4}"

build_dir="$(mktemp -d)"
trap 'rm -rf -- "$build_dir"' EXIT
build_context="$build_dir/context"
mkdir "$build_context"
cp "$project_dir/Dockerfile" "$project_dir/.dockerignore" "$build_context/"

curl_bin=curl
if [[ "$(uname -s)" == Darwin ]]; then
  curl_bin=/usr/bin/curl
fi
# Escape URL delimiters that can appear in a Git tag.
source_ref="${source_tag//%/%25}"
source_ref="${source_ref//#/%23}"
printf 'Downloading mongo-express %s over HTTPS\n' "$source_tag"
"$curl_bin" --disable --fail --silent --show-error --location --globoff \
  --proto '=https' --proto-redir '=https' --max-time 60 \
  --output "$build_dir/source.tar.gz" \
  "https://codeload.github.com/mongo-express/mongo-express/tar.gz/refs/tags/$source_ref"

run_options=(--rm --interactive --pull=always --user node:node --entrypoint /bin/sh)
build_options=(--load --pull --no-cache --tag "$image")
builder_image=node:24-alpine
if [[ -n "${NODE_RUNTIME_IMAGE:-}" ]]; then
  build_options+=(--build-arg "NODE_RUNTIME_IMAGE=$NODE_RUNTIME_IMAGE")
  builder_image=node:24
fi
builder_image="${NODE_BUILD_IMAGE:-$builder_image}"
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

build_commands="$(cat <<'BUILD'
set -eu
# Keep build output visible and write only the app archive to stdout.
exec 3>&1 1>&2
cd "$(mktemp -d)"
if [ -n "${NODE_EXTRA_CA_CERTS:-}" ]; then
  node -e '
    if (require("node:tls").getCACertificates("extra").length === 0) {
      throw new Error("BUILD_CA_FILE must contain a valid PEM certificate");
    }
  '
fi
tar -xzf - --strip-components=1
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
)"

docker run "${run_options[@]}" "$builder_image" -c "$build_commands" \
  < "$build_dir/source.tar.gz" > "$build_context/app.tar.gz"
tar -tzf "$build_context/app.tar.gz" > /dev/null
docker buildx build "${build_options[@]}" "$build_context"
