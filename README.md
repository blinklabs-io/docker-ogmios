# docker-ogmios

Builds [Ogmios](https://github.com/IntersectMBO/ogmios) from source on
Debian. This follows the same general pattern as
[docker-cardano-node](https://github.com/blinklabs-io/docker-cardano-node):
a Blink Haskell build image compiles the upstream release, then a slim runtime
image carries the executable and shared runtime libraries.

The default build targets [Ogmios v6.16.0](https://github.com/IntersectMBO/ogmios/releases/tag/v6.16.0)
and requires cardano-node 11.3.0. It is incompatible with cardano-node 11.2.x.
Upstream supports the v6.16.0 and cardano-node 11.3.0 pairing on preprod only,
because the 11.3.0 mainnet images are pre-release node builds. For mainnet,
build `OGMIOS_VERSION=v6.15.0` and run it with cardano-node 11.2.3.

For `v6.15.0`, the build applies a [session metrics patch](config/patches/ogmios-v6.15.0-session-gauge.patch)
so failed or cancelled sessions release their active connection count.
Other upstream tags skip this patch. The binary still reports its upstream
version. Use the image tag or digest to identify the Blink Labs revision.

The patched image exports these gauges on `/metrics` for each Ogmios process.

| Gauge | What it counts |
| --- | --- |
| `ogmios_active_connections` | Accepted WebSocket sessions still open, including idle sessions. |
| `ogmios_busy_connections` | Sessions waiting for at least one response, including time waiting for the node. |
| `ogmios_idle_connections` | Open sessions with no unanswered requests. These still hold resources. |
| `ogmios_in_flight_requests` | Messages received but awaiting a response. One busy session can have several. |
| `ogmios_backend_connections` | Negotiated node connections serving sessions. Excludes the health client. |

Busy plus idle equals active. Closing a session removes its outstanding
requests. TCP sockets in `TIME_WAIT` do not count as sessions.

## Building

```bash
docker build -t ghcr.io/blinklabs-io/ogmios .
```

To build a different upstream tag:

```bash
docker build \
  --build-arg OGMIOS_VERSION=v6.14.0.2 \
  -t ghcr.io/blinklabs-io/ogmios:v6.14.0.2 .
```

## Running

Ogmios needs access to a running `cardano-node` socket. The image includes
the Blink `cardano-configs` files under `/opt/cardano/config`.

```bash
docker run --rm \
  --name ogmios \
  -e NETWORK=preprod \
  -v node-ipc:/ipc \
  -p 1337:1337 \
  ghcr.io/blinklabs-io/ogmios
```

The entrypoint defaults to:

- `NETWORK=mainnet`
- `CARDANO_CONFIG=/opt/cardano/config/${NETWORK}/config.json`
- `CARDANO_SOCKET_PATH=/ipc/node.socket`
- `OGMIOS_HOST=0.0.0.0`
- `OGMIOS_PORT=1337`

These can be overridden with environment variables:

```bash
docker run --rm \
  --name ogmios \
  -e CARDANO_CONFIG=/config/config.json \
  -e CARDANO_SOCKET_PATH=/ipc/node.socket \
  -e OGMIOS_PORT=1338 \
  -v ./config:/config:ro \
  -v ./ipc:/ipc \
  -p 1338:1338 \
  ghcr.io/blinklabs-io/ogmios
```

Additional Ogmios flags can be passed after `run`:

```bash
docker run --rm \
  -v node-ipc:/ipc \
  -p 1337:1337 \
  ghcr.io/blinklabs-io/ogmios run --log-level Info --include-cbor
```

Direct Ogmios subcommands are also available:

```bash
docker run --rm ghcr.io/blinklabs-io/ogmios version
docker run --rm ghcr.io/blinklabs-io/ogmios health-check --port 1337
```

## Building an exact maintained upstream revision

`OGMIOS_REF` selects an explicit IntersectMBO/ogmios revision instead of the
`OGMIOS_VERSION` tag. Use a full commit identifier for reproducible compatibility
builds. An explicit ref builds unmodified upstream source; the tag-specific
session-gauge patch applies only to a v6.15.0 tag build.

For example, the maintained upstream revision below updates its Cardano
libraries for Dijkstra block decoding. It is a source revision, not an Ogmios
release or a replacement for the separate version 7 API contract.

```bash
docker build --target ogmios \
  --build-arg OGMIOS_REF=6163162af6c718be09ad17133f0bfb8b2cae82aa \
  --build-arg OGMIOS_BUILD_BASE=ogmios-node12-toolchain \
  -t ogmios:intersect-6163162a .
```

Keep the existing socket, node configuration and API settings when validating a
compatibility build. Require continuing chain-sync progress and successful
ledger-state queries; an initial connected health tick alone does not establish
that the next block can be decoded.

The maintained Node12 source uses `ogmios-node12-toolchain`, which pairs GCC 15
with its assembler and the pinned Haskell compiler. Dependency sources and global
CPU feature flags are unchanged. The `ogmios-legacy-toolchain` target preserves
the release build. Its session-gauge unit check runs only for a v6.15.0 build
with an empty `OGMIOS_REF`. `CABAL_JOBS` controls compiler
parallelism and defaults to two. Architecture-specific locked caches keep
concurrent builds separate.

Both toolchains produce the existing Bookworm runtime, which executes the binary
during the image build. The resolved upstream commit is retained in
`/usr/local/share/ogmios/source-revision`; OCI labels record the selected source
ref and toolchain.

The `6163162a` compatibility build is for Preview Node12. Its consensus decoder
does not support Node11 Conway debug-state queries; do not use it as a shared
network image pin.

## Preview Node12 with the version 7 API

`Dockerfile.v7-node12` builds the genuine CardanoSolutions v7.0.0 source at
`b3a830a1bf2fbfd0ce1fd0fb238aee2d73d7cdbe` with the checked compatibility patch in
`config/patches/ogmios-v7.0.0-node12.patch`. Its Cardano library and adapter changes
come from the maintained IntersectMBO revisions listed in
`config/ogmios-v7-node12.json`. The upstream source and patch retain MPL-2.0;
`config/patches/LICENSE.ogmios` contains that license.

This separate ARM64 image preserves the version 7 API and reports v7.0.0. It is
for Preview Node12 only. The updated consensus library cannot decode Node11
Conway debug-state responses used by the nonces and operational-certificate
queries. Do not select this image for other networks or replace the default
version 6 build with it.

Build with an immutable source revision label:

```bash
docker buildx build --platform linux/arm64 \
  --file Dockerfile.v7-node12 --target ogmios-v7-node12 \
  --build-arg VCS_REF="$(git rev-parse HEAD)" \
  --tag ogmios:v7-node12-preview .
```

The compiler image uses GCC 15 and its matching assembler for the unchanged
ARM64 dependency sources, without global CPU feature flags. The runtime checks
the binary version and records the source revision and patch checksum in its OCI
labels. The source provenance is also available at
`/usr/local/share/ogmios/source-provenance.json` inside the image.

This image runs `ogmios` directly. Supply the public node configuration and UNIX
socket explicitly; it does not include network configuration or select a network
by default. It does not use
`bin/entrypoint`, so `OGMIOS_HOST` and `OGMIOS_PORT` have no effect: `ogmios`
listens on `127.0.0.1:1337` unless told otherwise, and a published container port
is unreachable until you pass `--host 0.0.0.0`. The built-in health check probes
port 1337; if you pass a different `--port`, override the check with
`--health-cmd "/usr/local/bin/ogmios health-check --port <port>"`. Existing version 7 flags, including `--include-cbor` and
`--metadata-detailed-schema`, remain available. Require fresh Dijkstra blocks,
representative ledger queries and mempool calls before widening a rollout.
