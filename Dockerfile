# syntax=docker/dockerfile:1
ARG OGMIOS_BUILD_BASE=ogmios-node12-toolchain
ARG OGMIOS_VERSION=v6.16.0
ARG OGMIOS_REF=
# The release unit checks require Bookworm's PCRE3 development package.
FROM ghcr.io/blinklabs-io/haskell:9.6.7-3.12.1.0-4@sha256:767e9fea59fb2bca95515bb813910964871b272f899d9e0fc2949d9e6a815804 AS ogmios-legacy-toolchain
# Keep the compiler and assembler together for ARM64 target attributes.
FROM gcc:15-trixie@sha256:3a120d6c620cdd4d7d7a1e431383f78b33ceba3750b181343309219504f12bab AS ogmios-node12-toolchain
COPY --from=ogmios-legacy-toolchain /usr/local/ /usr/local/
COPY --from=ogmios-legacy-toolchain /root/.local/bin/cabal /usr/local/bin/cabal
ENV GHC_VERSION=9.6.7
ENV LD_LIBRARY_PATH=/usr/local/lib:/usr/local/lib64
ENV PKG_CONFIG_PATH=/usr/local/lib/pkgconfig
RUN apt-get update -qq \
    && apt-get install -y --no-install-recommends libffi8 libnuma1 libtinfo6 libgmp-dev zlib1g-dev pkg-config \
    && rm -rf /var/lib/apt/lists/* \
    && settings="$(ghc --print-libdir)/settings" \
    && sed -i 's/-fuse-ld=gold/-fuse-ld=bfd/g; s/"ld.gold"/"ld.bfd"/g' "$settings" \
    && cabal user-config init \
    && sed -i 's|url: http://hackage.haskell.org/|url: https://hackage.haskell.org/|' /root/.config/cabal/config
FROM ${OGMIOS_BUILD_BASE} AS ogmios-build
ARG OGMIOS_BUILD_BASE
ARG TARGETARCH
ARG CABAL_JOBS=2
# Install ogmios
ARG OGMIOS_VERSION
ARG OGMIOS_REF
ENV OGMIOS_VERSION=${OGMIOS_VERSION}
COPY config/patches/ogmios-v6.15.0-session-gauge.patch /tmp/session-gauge.patch
RUN --mount=type=cache,id=ogmios-cabal-packages-${TARGETARCH},sharing=locked,target=/root/.cache/cabal/packages \
    --mount=type=cache,id=ogmios-cabal-store-${TARGETARCH}-ghc967-${OGMIOS_BUILD_BASE},sharing=locked,target=/root/.local/state/cabal/store \
    --mount=type=cache,id=ogmios-v6-dist-${TARGETARCH}-ghc967-${OGMIOS_BUILD_BASE},sharing=locked,target=/ogmios-dist \
    OGMIOS_SOURCE_REF="${OGMIOS_REF:-tags/${OGMIOS_VERSION}}" \
    && echo "Building ${OGMIOS_SOURCE_REF}..." \
    && echo "${OGMIOS_SOURCE_REF}" > /OGMIOS_BRANCH \
    && git clone https://github.com/IntersectMBO/ogmios.git \
    && cd ogmios \
    && git fetch --all --recurse-submodules --tags \
    && git checkout "${OGMIOS_SOURCE_REF}" \
    && git rev-parse HEAD > /OGMIOS_SOURCE_REVISION \
    && if [ -z "$OGMIOS_REF" ] && [ "$OGMIOS_VERSION" = "v6.15.0" ]; then \
         git apply --check /tmp/session-gauge.patch && git apply /tmp/session-gauge.patch; \
       fi \
    && git submodule update --init --recursive \
    && cd server \
    && echo "with-compiler: ghc-${GHC_VERSION}" >> cabal.project.local \
    && cabal update \
    && cabal build exe:ogmios --jobs="$CABAL_JOBS" --builddir=/ogmios-dist \
    && mkdir -p /root/.local/bin/ \
    && cp -p "$(cabal list-bin exe:ogmios --builddir=/ogmios-dist)" /root/.local/bin/ \
    && if [ -z "$OGMIOS_REF" ] && [ "$OGMIOS_VERSION" = "v6.15.0" ]; then \
         apt-get update -qq \
         && apt-get install -y --no-install-recommends libpcre3-dev \
         && cabal test ogmios:test:unit --jobs="$CABAL_JOBS" --builddir=/ogmios-dist --test-options="--match recordSession --fail-on=empty"; \
       fi \
    && rm -rf /root/.cabal/packages \
    && rm -rf /usr/local/lib/ghc-${GHC_VERSION}/ /usr/local/share/doc/ghc-${GHC_VERSION}/ \
    && rm -rf /code/ogmios/server/dist-newstyle/ \
    && rm -rf /root/.cabal/store/ghc-${GHC_VERSION}

FROM ghcr.io/blinklabs-io/cardano-configs:20261216-1 AS cardano-configs

FROM debian:bookworm-slim AS ogmios
ARG OGMIOS_VERSION
ARG OGMIOS_REF
ARG OGMIOS_BUILD_BASE
LABEL io.blinklabs.ogmios.source-ref="${OGMIOS_REF:-tags/${OGMIOS_VERSION}}" \
      io.blinklabs.ogmios.build-base="${OGMIOS_BUILD_BASE}"
ENV LD_LIBRARY_PATH="/usr/local/lib"
ENV PKG_CONFIG_PATH="/usr/local/lib/pkgconfig"
COPY --from=ogmios-build /usr/local/lib/ /usr/local/lib/
COPY --from=ogmios-build /usr/local/include/ /usr/local/include/
COPY --from=ogmios-build /root/.local/bin/ogmios /usr/local/bin/
COPY --from=ogmios-build /OGMIOS_SOURCE_REVISION /usr/local/share/ogmios/source-revision
COPY --from=cardano-configs /config/ /opt/cardano/config/
COPY bin/ /usr/local/bin/
RUN apt-get update -y && \
  apt-get install -y \
    ca-certificates \
    curl \
    libffi8 \
    libgmp10 \
    liblmdb0 \
    libncursesw5 \
    libnuma1 \
    libsnappy1v5 \
    libssl3 \
    libsystemd0 \
    libtinfo6 \
    liburing2 \
    llvm-14-runtime \
    pkg-config \
    zlib1g && \
  rm -rf /var/lib/apt/lists/* && \
  chmod +x /usr/local/bin/* && \
  /usr/local/bin/ogmios --version
EXPOSE 1337
HEALTHCHECK --interval=10s --timeout=5s --retries=3 CMD /usr/local/bin/ogmios health-check --port "${OGMIOS_PORT:-1337}"
STOPSIGNAL SIGINT
ENTRYPOINT ["/usr/local/bin/entrypoint"]
