# syntax=docker/dockerfile:1.7

# Build static musl product binaries on the build platform (no QEMU Rust
# compilation) and run the telemetry-free binary on a small Alpine image.
ARG RUST_VERSION=1.99
ARG ZIG_VERSION=0.14.1
ARG CARGO_ZIGBUILD_VERSION=0.24.0
ARG NODE_VERSION=22

FROM --platform=$BUILDPLATFORM node:${NODE_VERSION}-bookworm-slim AS windfront
WORKDIR /windfront
COPY packaging/windfront.version ./windfront.version
RUN --mount=type=cache,target=/root/.npm \
    set -eux; \
    version="$(tr -d '[:space:]' < windfront.version)"; \
    apt-get update; \
    apt-get install -y --no-install-recommends ca-certificates curl; \
    rm -rf /var/lib/apt/lists/*; \
    curl -fsSL "https://registry.npmjs.org/zigbee2mqtt-windfront/-/zigbee2mqtt-windfront-${version}.tgz" -o /tmp/windfront.tgz; \
    tar -xzf /tmp/windfront.tgz -C /windfront --strip-components=1; \
    rm /tmp/windfront.tgz; \
    WINDFRONT_VERSION="$version" node -e 'const p=require("/windfront/package.json"); if (p.name !== "zigbee2mqtt-windfront" || p.version !== process.env.WINDFRONT_VERSION) throw new Error(`unexpected package ${p.name}@${p.version}`);'; \
    test -f /windfront/dist/index.html; \
    test -f /windfront/LICENSE

FROM --platform=$BUILDPLATFORM rust:${RUST_VERSION}-bookworm AS builder

ARG TARGETARCH
ARG ZIG_VERSION
ARG CARGO_ZIGBUILD_VERSION
WORKDIR /src

RUN --mount=type=cache,target=/usr/local/cargo/registry \
    set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends ca-certificates curl xz-utils; \
    rm -rf /var/lib/apt/lists/*; \
    case "$(dpkg --print-architecture)" in \
      amd64) zig_arch=x86_64; zigbuild_arch=x86_64-unknown-linux-gnu ;; \
      arm64) zig_arch=aarch64; zigbuild_arch=aarch64-unknown-linux-gnu ;; \
      *) echo "unsupported build architecture" >&2; exit 1 ;; \
    esac; \
    curl -fsSL "https://ziglang.org/download/${ZIG_VERSION}/zig-${zig_arch}-linux-${ZIG_VERSION}.tar.xz" -o /tmp/zig.tar.xz; \
    tar -C /usr/local -xJf /tmp/zig.tar.xz; \
    ln -s "/usr/local/zig-${zig_arch}-linux-${ZIG_VERSION}/zig" /usr/local/bin/zig; \
    rm /tmp/zig.tar.xz; \
    curl -fsSL "https://github.com/rust-cross/cargo-zigbuild/releases/download/v${CARGO_ZIGBUILD_VERSION}/cargo-zigbuild-${zigbuild_arch}.tar.xz" -o /tmp/cargo-zigbuild.tar.xz; \
    mkdir -p /tmp/cargo-zigbuild; \
    tar -xJf /tmp/cargo-zigbuild.tar.xz -C /tmp/cargo-zigbuild; \
    install -m 0755 "$(find /tmp/cargo-zigbuild -type f -name cargo-zigbuild | head -n 1)" /usr/local/bin/cargo-zigbuild; \
    rm -rf /tmp/cargo-zigbuild /tmp/cargo-zigbuild.tar.xz; \
    zig version; \
    cargo-zigbuild --version

# Keep this list limited to the files required by the z2m-rs build (the
# workspace manifest also declares tools/hil-runner, and frontend.rs embeds
# packaging/windfront.version).
COPY Cargo.toml Cargo.lock ./
COPY crates ./crates
COPY tools/hil-runner ./tools/hil-runner
COPY packaging/windfront.version ./packaging/windfront.version

RUN --mount=type=cache,target=/usr/local/cargo/registry,sharing=locked \
    --mount=type=cache,target=/src/target,sharing=locked \
    set -eux; \
    case "$TARGETARCH" in \
      amd64) rust_target=x86_64-unknown-linux-musl ;; \
      arm64) rust_target=aarch64-unknown-linux-musl ;; \
      *) echo "unsupported TARGETARCH=$TARGETARCH" >&2; exit 1 ;; \
    esac; \
    rustup target add "$rust_target"; \
    cargo zigbuild --locked --release -p z2m-rs --target "$rust_target"; \
    mkdir -p /out; \
    cp "target/$rust_target/release/z2m-rs" /out/z2m-rs

FROM alpine:3.24

ARG VERSION=dev
ARG COMMIT=unknown

LABEL org.opencontainers.image.title="zigbee2mqtt-rs" \
      org.opencontainers.image.description="Pure-Rust Zigbee to MQTT bridge" \
      org.opencontainers.image.url="https://github.com/PriZZZrak/z2m-rs" \
      org.opencontainers.image.source="https://github.com/PriZZZrak/z2m-rs" \
      org.opencontainers.image.documentation="https://github.com/PriZZZrak/z2m-rs#readme" \
      org.opencontainers.image.licenses="GPL-3.0-only" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${COMMIT}"

RUN apk add --no-cache ca-certificates tzdata tini

COPY --from=builder /out/z2m-rs /usr/local/bin/z2m-rs
COPY --from=windfront /windfront/dist/ /usr/share/zigbee2mqtt/windfront/
COPY --from=windfront /windfront/package.json /usr/share/zigbee2mqtt/windfront/package.json
COPY --from=windfront /windfront/LICENSE /usr/share/zigbee2mqtt/windfront/LICENSE
COPY docker/docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
COPY LICENSE THIRD_PARTY_NOTICES.md /usr/share/zigbee2mqtt-rs/
COPY licenses /usr/share/zigbee2mqtt-rs/licenses

RUN chmod 0755 /usr/local/bin/z2m-rs /usr/local/bin/docker-entrypoint.sh \
    && mkdir -p /data

ENV ZIGBEE2MQTT_DATA=/data

VOLUME ["/data"]
EXPOSE 8080

ENTRYPOINT ["/sbin/tini", "--", "/usr/local/bin/docker-entrypoint.sh"]
CMD ["/usr/local/bin/z2m-rs"]
