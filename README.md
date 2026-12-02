# mongo-express container

Build [mongo-express](https://github.com/mongo-express/mongo-express) directly from its source, with its original application and environment-variable handling. There is no custom configuration wrapper. The default source is GitHub tag [`v1.1.0-rc-4`](https://github.com/mongo-express/mongo-express/releases/tag/v1.1.0-rc-4), a prerelease.

[scripts/build-image.sh](scripts/build-image.sh) builds the tagged source with npm as the `node` user in a temporary container. The [Dockerfile](Dockerfile) packages the compiled app and its production dependencies. The app runs as UID/GID 1000 and defaults to a `node:24-alpine` runtime with `tini`.

## Build and run

Requires Bash, curl, Docker with Buildx, and access to GitHub, Docker Hub, the Alpine package repositories, and the npm registry. The build script prepares the archive that the Dockerfile needs and loads the finished image into Docker. Run commands from this directory:

```sh
./scripts/build-image.sh
cp .env.example .env
```

Edit `.env`: set the MongoDB URI, web login password, and two independent secrets (generate each with `openssl rand -hex 32`). Then start the container:

```sh
docker run --rm --name mongo-express \
  --env-file .env \
  -p 127.0.0.1:8081:8081 \
  mongo-express:local
```

Open <http://localhost:8081>. The sample URI uses `host.docker.internal`, which Docker Desktop provides for reaching a database on the host. On Linux, add `--add-host=host.docker.internal:host-gateway`, or use your database's reachable hostname. For another container, attach both to the same Docker network and use its service name.

### Build with a Chainguard Node 24 runtime

Set `NODE_RUNTIME_IMAGE` to the full image reference for your proxy:

```sh
NODE_RUNTIME_IMAGE=registry.example.com/chainguard-image-proxy/node:24 ./scripts/build-image.sh
```

The resulting image uses Chainguard's Node entrypoint to start `app.js`. The npm build uses Docker Hub's glibc-based `node:24` by default. If your proxy also serves `node:24-dev`, set `NODE_BUILD_IMAGE` to that image's full reference to use it for the npm build.

### Build behind a corporate TLS proxy

The script downloads the GitHub archive with curl on the host. On macOS it uses `/usr/bin/curl`, which can use the certificates already trusted by macOS. If npm in the builder reports an untrusted certificate, pass your organization's PEM CA bundle to the temporary container:

```sh
BUILD_CA_FILE=/path/to/company-ca.pem ./scripts/build-image.sh
```

This adds the CA to Node's trust store for npm requests. TLS verification stays enabled, and the CA stays out of the final image.

### Run with environment variables only

After building `mongo-express:local`, configure it directly with Docker's `-e` options. This example connects to an existing MongoDB instance and requires no `.env` file or custom `config.js`:

```sh
docker run --rm --name mongo-express \
  -p 127.0.0.1:8081:8081 \
  -e ME_CONFIG_MONGODB_URL='mongodb://DB_USER:ENCODED_DB_PASSWORD@host.docker.internal:27017/?authSource=admin' \
  -e ME_CONFIG_MONGODB_ENABLE_ADMIN=true \
  -e ME_CONFIG_BASICAUTH_ENABLED=true \
  -e ME_CONFIG_BASICAUTH_USERNAME=mongo-express \
  -e ME_CONFIG_BASICAUTH_PASSWORD='REPLACE_WITH_A_STRONG_WEB_PASSWORD' \
  -e ME_CONFIG_SITE_COOKIESECRET="$(openssl rand -hex 32)" \
  -e ME_CONFIG_SITE_SESSIONSECRET="$(openssl rand -hex 32)" \
  -e VCAP_APP_HOST=0.0.0.0 \
  -e PORT=8081 \
  mongo-express:local
```

Replace the MongoDB URI and web password before running. Percent-encode the database username and password in the URI; these are separate from the web login credentials. For a database without authentication, use `mongodb://host.docker.internal:27017/`. The two OpenSSL commands generate independent cookie and session secrets. Apply the networking guidance above, then open <http://localhost:8081> and sign in with the web credentials.

### Run MongoDB and mongo-express together with Docker CLI

For a single-command setup, run:

```sh
./scripts/run-local.sh
```

The script builds the mongo-express image, creates a shared network and persistent MongoDB volume, generates credentials, starts both containers, and waits for their health checks. It prints the browser URL and web login details when ready. It requires Docker and OpenSSL and can be executed from any working directory.

Credentials are saved with permissions `600` in the Git-ignored `.env.mongo-express-local` file. Rerunning the script reuses those credentials and the database volume, starts MongoDB if it was stopped, and recreates the UI container using the latest local build. Keep the credentials file while retaining database data.

To use another browser port or create a separate demo:

```sh
DEMO_PORT=8082 ./scripts/run-local.sh
DEMO_NAME=my-mongo-demo DEMO_PORT=8083 ./scripts/run-local.sh
```

The default containers are `mongo-express-local-db` and `mongo-express-local-ui`; the network is `mongo-express-local` and the volume is `mongo-express-local-data`. The script refuses to replace resources it did not create. To stop its default containers while retaining data and credentials:

```sh
docker stop mongo-express-local-ui mongo-express-local-db
```

The following commands show the equivalent manual setup with separate `mongo-express-demo` resource names.

After building `mongo-express:local`, run this local development example in one shell session. It creates an authenticated MongoDB 8.0 container, a persistent data volume, and a shared network. Passwords are generated as hexadecimal strings so the database password can be used directly in the connection URI.

```sh
export DEMO_MONGO_USER=mongoexpress
export DEMO_MONGO_PASSWORD="$(openssl rand -hex 24)"
export DEMO_WEB_USER=admin
export DEMO_WEB_PASSWORD="$(openssl rand -hex 24)"

docker network create mongo-express-demo
docker volume create mongo-express-demo-data

docker run -d --name mongo-express-demo-db \
  --network mongo-express-demo --network-alias mongo \
  --mount type=volume,source=mongo-express-demo-data,target=/data/db \
  -e MONGO_INITDB_ROOT_USERNAME="$DEMO_MONGO_USER" \
  -e MONGO_INITDB_ROOT_PASSWORD="$DEMO_MONGO_PASSWORD" \
  --health-cmd='mongosh --quiet --host mongo --username "$MONGO_INITDB_ROOT_USERNAME" --password "$MONGO_INITDB_ROOT_PASSWORD" --authenticationDatabase admin --eval "quit(db.adminCommand({ ping: 1 }).ok ? 0 : 1)"' \
  --health-interval=2s --health-timeout=5s --health-retries=30 \
  mongo:8.0
```

Wait up to approximately one minute for authenticated database access, then start mongo-express on the same network:

```sh
for attempt in {1..30}; do
  mongo_health="$(docker inspect --format '{{.State.Health.Status}}' mongo-express-demo-db)"
  [ "$mongo_health" = healthy ] && break
  sleep 2
done

[ "$mongo_health" = healthy ] &&
docker run -d --name mongo-express-demo-ui \
  --network mongo-express-demo \
  -p 127.0.0.1:8081:8081 \
  -e ME_CONFIG_MONGODB_URL="mongodb://${DEMO_MONGO_USER}:${DEMO_MONGO_PASSWORD}@mongo:27017/?authSource=admin" \
  -e ME_CONFIG_MONGODB_ENABLE_ADMIN=true \
  -e ME_CONFIG_BASICAUTH_ENABLED=true \
  -e ME_CONFIG_BASICAUTH_USERNAME="$DEMO_WEB_USER" \
  -e ME_CONFIG_BASICAUTH_PASSWORD="$DEMO_WEB_PASSWORD" \
  -e ME_CONFIG_SITE_COOKIESECRET="$(openssl rand -hex 32)" \
  -e ME_CONFIG_SITE_SESSIONSECRET="$(openssl rand -hex 32)" \
  mongo-express:local
```

Open <http://localhost:8081>. Display the web login credentials with:

```sh
printf 'Web username: %s\nWeb password: %s\n' "$DEMO_WEB_USER" "$DEMO_WEB_PASSWORD"
```

MongoDB is reachable as `mongo:27017` inside the shared Docker network. Only the UI port is published to the host, so this works on Docker Desktop and Linux without `host.docker.internal`. If startup fails, inspect `docker logs mongo-express-demo-db` and `docker logs mongo-express-demo-ui`.

The [official MongoDB image](https://github.com/docker-library/docs/blob/master/mongo/README.md#environment-variables) creates the root account only when the data directory is empty. Retain the original database credentials when reusing the volume; changing the initialization variables does not change an existing account's password.

Remove the demo containers and network when finished:

```sh
docker rm -f mongo-express-demo-ui mongo-express-demo-db
docker network rm mongo-express-demo
```

To also delete the demo database's stored data:

```sh
docker volume rm mongo-express-demo-data
```

## Environment variables

For web access, set `ME_CONFIG_BASICAUTH_ENABLED=true`, `ME_CONFIG_BASICAUTH_USERNAME`, and `ME_CONFIG_BASICAUTH_PASSWORD` at runtime. The image supports Basic Auth and omits the optional OIDC package. [.env.example](.env.example) lists settings for Basic Auth, MongoDB, and the UI. See the upstream [configuration](https://github.com/mongo-express/mongo-express/blob/v1.1.0-rc-4/config.default.js) and [README](https://github.com/mongo-express/mongo-express/blob/v1.1.0-rc-4/README.md#usage-docker) for details.

This tag predates the previous `master` snapshot. `ME_CONFIG_AUTH_STRATEGY` (including form login), `ME_CONFIG_MONGODB_TLS_CRL_FILE`, and `ME_CONFIG_OPTIONS_NO_RAW_COMMAND` are not implemented by this tag.

Pass variables using `--env-file`, `-e`, or Kubernetes `env`/`envFrom`. Mount referenced files read-only and ensure UID 1000 can read them. Only variables with upstream `_FILE` support accept that suffix. File values take precedence over direct values. The image listens on `0.0.0.0:8081` by default and sets `ME_CONFIG_MONGODB_ENABLE_ADMIN=true` and `NODE_ENV=production`. Supply `ME_CONFIG_MONGODB_URL` or `ME_CONFIG_MONGODB_URL_FILE` yourself.

`ME_CONFIG_MONGODB_TLS_ALLOW_CERTS` maps to the driver's **`tlsAllowInvalidCertificates`** option: set it to **`false` to validate certificates**. Upstream's default is `true`. `ME_CONFIG_SITE_SSL_*` controls browser-facing HTTPS separately from database TLS. If you change the port, base URL, health path, or site HTTPS setting in Kubernetes, update the Service and probes accordingly. `ME_CONFIG_REQUEST_SIZE` accepts a size such as `50mb`.

For settings only available through upstream `config.js`, mount that file at `/opt/mongo-express/config.js`.

## Container vulnerability scanning

[Container security](.github/workflows/container-scan.yml) builds and scans fresh Linux amd64 and arm64 images on pull requests, pushes to `main`, daily at 06:23 UTC, and manual runs. It uses a version- and digest-pinned Trivy scanner with an updated vulnerability database. Any HIGH or CRITICAL finding fails the job, including findings without a fix. There are no vulnerability exceptions or ignore lists. Scanner/database failures also fail the job.

Run the same gate locally after building:

```sh
bash scripts/scan-image.sh mongo-express:local
```

The scanner reads an archive of the local image without access to the Docker socket. JSON and SARIF reports include every severity; the text report shows HIGH/CRITICAL findings. Reports are written to `reports/security/` and uploaded as GitHub Actions artifacts even when the gate fails. A passing result means no HIGH/CRITICAL vulnerabilities known to the scanner's database at scan time.

Configure both `HIGH/CRITICAL scan (amd64)` and `HIGH/CRITICAL scan (arm64)` as required checks in GitHub branch protection to block merges on failed scans. Review and update the scanner pin regularly. The daily run catches newly disclosed vulnerabilities in a fresh rebuild; it does not rescan images already deployed to EKS.

## Build, tag, and push to Amazon ECR

Requires Docker with Buildx, OpenSSL, AWS CLI v2, and AWS credentials with permission to authenticate to ECR and push images. Creating a repository also requires `ecr:CreateRepository`; updating an existing repository's tag policy requires `ecr:PutImageTagMutability`. Run these commands from this project directory in the same shell session. See [AWS's ECR push instructions](https://docs.aws.amazon.com/AmazonECR/latest/userguide/docker-push-ecr-image.html) for the required access setup.

Set the target account, region, repository, image tag, and platform:

```sh
export AWS_REGION=eu-west-2
export ECR_REPOSITORY=mongo-express
export IMAGE_TAG="1.1.0-rc-4-$(date -u +%Y%m%dT%H%M%SZ)-$(openssl rand -hex 6)"
export PLATFORM=linux/amd64
export AWS_ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
export ECR_REGISTRY="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
export LOCAL_IMAGE="mongo-express:${IMAGE_TAG}"
export IMAGE_URI="${ECR_REGISTRY}/${ECR_REPOSITORY}:${IMAGE_TAG}"
```

The example targets x86 EKS nodes, including when building on an Apple Silicon laptop. Set `PLATFORM=linux/arm64` for Graviton nodes. These steps publish one platform; a mixed-architecture cluster requires a multi-platform image with each architecture scanned before publishing. `IMAGE_TAG` labels the image. The build script reads `MONGO_EXPRESS_TAG` to select the upstream source.

Generate a new `IMAGE_TAG` for every build, including rebuilds of the same upstream release. The UTC timestamp and random suffix distinguish images containing different base-image updates or dependency patches. Rerun the variable block before each build. CI uses the commit, run ID, attempt, and architecture to distinguish its image tags.

Create the ECR repository once with [immutable tags](https://docs.aws.amazon.com/AmazonECR/latest/userguide/image-tag-mutability.html), so an existing image tag cannot be overwritten:

```sh
aws ecr create-repository \
  --repository-name "$ECR_REPOSITORY" \
  --image-tag-mutability IMMUTABLE \
  --region "$AWS_REGION"
```

If the repository already exists, use this command instead to enable immutability:

```sh
aws ecr put-image-tag-mutability \
  --repository-name "$ECR_REPOSITORY" \
  --image-tag-mutability IMMUTABLE \
  --region "$AWS_REGION"
```

Authenticate Docker to the target registry:

```sh
aws ecr get-login-password --region "$AWS_REGION" |
  docker login --username AWS --password-stdin "$ECR_REGISTRY"
```

Build and load the image locally, scan it, apply the ECR tag, and push. The `&&` operators stop the sequence if any step fails, so a failed security scan prevents the push:

```sh
./scripts/build-image.sh "$LOCAL_IMAGE" &&
bash scripts/scan-image.sh "$LOCAL_IMAGE" &&
docker tag "$LOCAL_IMAGE" "$IMAGE_URI" &&
docker push "$IMAGE_URI"
```

Confirm the pushed image is present and print the URI to use in Kubernetes:

```sh
aws ecr describe-images \
  --repository-name "$ECR_REPOSITORY" \
  --image-ids "imageTag=${IMAGE_TAG}" \
  --region "$AWS_REGION" \
  --query 'imageDetails[0].{Tags:imageTags,Digest:imageDigest}'
printf '%s\n' "$IMAGE_URI"
```

## EKS deployment examples

Both examples deploy the ECR image and connect to an existing instance-based DocumentDB cluster with validated TLS. Each directory contains complete, independent YAML manifests, a credentials template, and deployment instructions. Run commands from the project root.

| Example | Browser access | Application namespace |
| --- | --- | --- |
| [Port-forward](examples/port-forward/README.md) | Private Service through `kubectl port-forward` | `mongo-express` |
| [Istio](examples/istio/README.md) | HTTPS Gateway and VirtualService | `mongo-express-istio` |

The examples use separate namespaces and credentials, so they can be deployed and removed independently. Follow the selected example's README to create its CA ConfigMap and Secret before deploying. Neither example provisions AWS infrastructure.

### EKS prerequisites

- Configure AWS CLI credentials and `kubectl` for the intended EKS cluster.
- Use an existing DocumentDB cluster with TLS enabled. Pods must resolve and reach the cluster and discovered instance endpoints on TCP 27017. Configure VPC routing, security groups, network ACLs, and any Kubernetes network policies for the actual node or pod traffic source.
- Ensure EKS node roles, or the Fargate execution role, can pull the unique image from ECR. This username/password database example needs no application IAM role.
- Use a database account with the required permissions. Admin mode lists all databases; disable it and include a database name in the URI to limit access to one database.

Both examples follow [AWS's DocumentDB connection guidance](https://docs.aws.amazon.com/documentdb/latest/developerguide/connect_programmatically.html). They mount the public AWS CA bundle and explicitly set `ME_CONFIG_MONGODB_TLS_ALLOW_CERTS=false` to validate certificates. DocumentDB compatibility mode is experimental; not every MongoDB administrative operation is supported.

The examples use upstream's `/status` endpoint to check that the web process responds. Confirm database connectivity by signing in and checking the database list. CI checks Basic Auth against a temporary MongoDB container.

## Updating upstream

Set the `MONGO_EXPRESS_TAG` environment variable to build a specific GitHub tag. For example:

```sh
MONGO_EXPRESS_TAG=v1.1.0-rc-4 ./scripts/build-image.sh mongo-express:1.1.0-rc-4
```

Review upstream configuration changes, the security overrides in [scripts/build-image.sh](scripts/build-image.sh), and `.env.example` when updating. To change the Node.js major version, update the image tags in the build script and the Dockerfile. Publish a new unique image tag and update the EKS example's `image:` value for every build.
