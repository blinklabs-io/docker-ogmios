# docker-ogmios

Builds [Ogmios](https://github.com/IntersectMBO/ogmios) from source on
Debian. This follows the same general pattern as
[docker-cardano-node](https://github.com/blinklabs-io/docker-cardano-node):
a Blink Haskell build image compiles the upstream release, then a slim runtime
image carries the executable and shared runtime libraries.

The default build targets [Ogmios v6.15.0](https://github.com/IntersectMBO/ogmios/releases/tag/v6.15.0)
and requires cardano-node 10.7.0 or newer.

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
