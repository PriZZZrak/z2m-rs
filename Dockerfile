# syntax=docker/dockerfile:1.7

# Build the telemetry-free product binary on the build platform and cross-compile
# for the requested target architecture (linux/amd64 and linux/arm64).
ARG RUST_VERSION=1.99
FROM --platform=$BUILDPLATFORM rust:${RUST_VERSION}-bookworm AS builder

ARG TARGETARCH
WORKDIR /src

# Keep this list limited to the files required by the z2m-rs build (the
# workspace manifest also declares tools/hil-runner, and frontend.rs embeds
# packaging/windfront.version).
COPY Cargo.toml Cargo.lock ./
COPY crates ./crates
COPY tools/hil-runner ./tools/hil-runner
COPY packaging/windfront.version ./packaging/windfront.version

RUN --mount=type=cache,target=/usr/local/cargo/registry \
    set -eux; \
    case "$TARGETARCH" in \
      amd64) \
        rust_target=x86_64-unknown-linux-gnu; \
        linker_env=CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER; \
        linker=cc; \
        ;; \
      arm64) \
        apt-get update; \
        apt-get install -y --no-install-recommends gcc-aarch64-linux-gnu libc6-dev-arm64-cross; \
        rm -rf /var/lib/apt/lists/*; \
        rustup target add aarch64-unknown-linux-gnu; \
        rust_target=aarch64-unknown-linux-gnu; \
        linker_env=CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER; \
        linker=aarch64-linux-gnu-gcc; \
        ;; \
      *) \
        echo "unsupported TARGETARCH=$TARGETARCH" >&2; \
        exit 1; \
        ;; \
    esac; \
    env "$linker_env=$linker" cargo build --locked --release -p z2m-rs --target "$rust_target"; \
    mkdir -p /out; \
    cp "target/$rust_target/release/z2m-rs" /out/z2m-rs

FROM debian:bookworm-slim

ARG VERSION=dev
ARG COMMIT=unknown

LABEL org.opencontainers.image.title="zigbee2mqtt-rs" \
      org.opencontainers.image.description="Pure-Rust Zigbee to MQTT bridge" \
      org.opencontainers.image.url="https://github.com/PriZZZrak/zigbee2mqtt-rs" \
      org.opencontainers.image.source="https://github.com/PriZZZrak/zigbee2mqtt-rs" \
      org.opencontainers.image.documentation="https://github.com/PriZZZrak/zigbee2mqtt-rs#readme" \
      org.opencontainers.image.licenses="GPL-3.0-only" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${COMMIT}"

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates tzdata tini \
    && rm -rf /var/lib/apt/lists/*

COPY --from=builder /out/z2m-rs /usr/local/bin/z2m-rs
COPY docker/docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
COPY LICENSE THIRD_PARTY_NOTICES.md /usr/share/zigbee2mqtt-rs/
COPY licenses /usr/share/zigbee2mqtt-rs/licenses

RUN chmod 0755 /usr/local/bin/z2m-rs /usr/local/bin/docker-entrypoint.sh \
    && mkdir -p /data

ENV ZIGBEE2MQTT_DATA=/data

VOLUME ["/data"]
EXPOSE 8080

ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/docker-entrypoint.sh"]
CMD ["/usr/local/bin/z2m-rs"]
