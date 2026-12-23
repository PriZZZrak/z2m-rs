# zigbee2mqtt-rs

[English](README.md) | [Русский](README.ru.md)

> [!NOTE]
> Development continues in [founek2/zigbee2mqtt-rs](https://github.com/founek2/zigbee2mqtt-rs), which supports EmberZNet, Z-Stack and deCONZ and 4,500+ devices. For OpenWrt, install it from the [zigbee2mqtt-rs-openwrt](https://github.com/PriZZZrak/zigbee2mqtt-rs-openwrt) feed.

A Zigbee-to-MQTT bridge written in Rust. It preserves the MQTT, Home Assistant and Windfront contracts of Node.js Zigbee2MQTT and runs the pinned upstream JavaScript device converters in an embedded engine.

Upstream target: **Zigbee2MQTT 2.14.4** (`zigbee-herdsman` 11.3.0, `zigbee-herdsman-converters` 26.139.0, Windfront 2.15.5).

The project is written entirely by AI under human guidance and supervision.

Scope: TI Z-Stack adapters (ZNP over serial or TCP), including the Z-Stack 1.2 / CC2531 paths covered by code and offline tests. Not in scope: other adapter families, OTA flashing on hardware (implemented offline only), exhaustive device-catalog / Home Assistant / Windfront parity, and arbitrary external JS extensions. See [status and limitations](docs/STATUS.md#limitations).

## Quick start

### Build from source: Linux and Windows

Prerequisites: a stable Rust toolchain (`rustup`), Git and a checkout of this repository. On Windows, install the Visual Studio Build Tools with the C++ desktop workload for the default MSVC toolchain (or use the GNU toolchain with MinGW).

Linux:

```sh
cargo build --locked --release -p z2m-rs
ZIGBEE2MQTT_DATA="$PWD/data" ./target/release/z2m-rs
```

Windows (PowerShell):

```powershell
cargo build --locked --release -p z2m-rs
$env:ZIGBEE2MQTT_DATA = "$PWD\data"
.\target\release\z2m-rs.exe
```

Create `configuration.yaml` in the data directory as shown below. To run the
pinned device converters from a source build, point `Z2M_CONVERTER_ARTIFACT_DIR`
at the converter artifact and `Z2M_CONVERTER_HERDSMAN_DIR` at
`zigbee-herdsman` (see [configuration and service](docs/openwrt-packaging.md#data-and-procd)).

### OpenWrt package repository

Binary packages are published in the [signed opkg feed](https://prizzzrak.github.io/z2m-rs/feed/Packages) for `aarch64_cortex-a53`; the Windfront UI is a separate package. Verify that `usign -F -p` prints the feed key fingerprint `70a94d533b5a96a5` before importing the key:

```sh
wget -O /tmp/z2m-feed.pub https://prizzzrak.github.io/z2m-rs/feed/public.key
usign -F -p /tmp/z2m-feed.pub
opkg-key add /tmp/z2m-feed.pub
printf '\nsrc/gz z2m_rs https://prizzzrak.github.io/z2m-rs/feed\n' >> /etc/opkg/customfeeds.conf
opkg update
opkg install zigbee2mqtt-rs
# optional UI
opkg install zigbee2mqtt-windfront
```

Keep signature verification enabled and check free overlay space first. If Node.js Zigbee2MQTT is already installed, back up the data directory and stop the old service; the migration procedure in the [installation guide](docs/openwrt-packaging.md) covers backups, free space, exclusive coordinator access and rollback.

Create `/etc/zigbee2mqtt/configuration.yaml` with at least:

```yaml
mqtt:
  server: mqtt://192.168.1.10:1883
  base_topic: zigbee2mqtt
serial:
  port: /dev/ttyUSB0
```

With exclusive access to the coordinator, start the service:

```sh
/etc/init.d/zigbee2mqtt-rs start
/etc/init.d/zigbee2mqtt-rs enable
```

Converter modules are downloaded on demand from the pinned Release and verified before activation. `/etc/zigbee2mqtt-rs/mode` selects `on-demand` (default) or `offline`. Data directory, service limits, converter modes, external converters and the full settings schema: [configuration and service](docs/openwrt-packaging.md#data-and-procd).

### Docker

Prebuilt multi-architecture images (`linux/amd64`, `linux/arm64`) are published to GitHub Container Registry as `ghcr.io/prizzzrak/zigbee2mqtt-rs` with `latest` (from `main`), version tags and commit SHA tags. The image contains the telemetry-free static musl product binary on Alpine, the Windfront UI (matching `packaging/windfront.version`), the `/data` volume and port `8080`. The repository also contains the multi-stage `Dockerfile`, which builds the same image from source.

Pull the published image and run it with the data directory and coordinator device mounted:

```sh
docker pull ghcr.io/prizzzrak/zigbee2mqtt-rs:latest
```

```sh
docker run --rm -it \
  --device /dev/ttyUSB0:/dev/ttyUSB0 \
  -v "$PWD/data:/data" \
  -p 8080:8080 \
  ghcr.io/prizzzrak/zigbee2mqtt-rs:latest
```

To build locally instead, run `docker build -t zigbee2mqtt-rs .` and use `zigbee2mqtt-rs` as the image name in the `docker run` command.

Place `configuration.yaml` (and, if used, `state.json`, `database.db` and `external_converters`) in `data/`; for TCP ZNP coordinators omit `--device` and configure network access and `serial.port` accordingly. The image stores data in `/data` and exposes port `8080`; it runs as root so it can open the serial device. Windfront UI assets are included at `/usr/share/zigbee2mqtt/windfront`; to run pinned device converters from the image, mount a converter artifact and `zigbee-herdsman` tree and set the `Z2M_CONVERTER_*` variables described above. `docker/docker-compose.example.yml` is a starting compose file.

The CI workflow `.github/workflows/docker.yml` builds `linux/amd64` and `linux/arm64` images on pull requests; pushes to `main` and `v*` tags publish images to GHCR, and a manual dispatch publishes when `push` is enabled.

## Development

```sh
cargo build --locked -p z2m-rs
cargo test --locked --workspace
cargo clippy --locked --workspace --all-targets
```

Node.js and tsx are used only for offline oracle/replay comparisons and artifact builds; they are not part of the production deployment.

## License

The Rust port is licensed under [GPL-3.0-only](LICENSE). Upstream components retain their own licenses, including MIT for herdsman and the converter catalog and GPL-3.0-or-later for Windfront. See [third-party notices and provenance](THIRD_PARTY_NOTICES.md).

## Acknowledgements

This repository originated as a fork of Chris Aumann's [chr4/zigbee2mqtt-rs](https://github.com/chr4/zigbee2mqtt-rs) and is now developed independently. Thanks to Koen Kanters and contributors to [Zigbee2MQTT](https://github.com/Koenkk/zigbee2mqtt), the behavioral reference; [zigbee-herdsman](https://github.com/Koenkk/zigbee-herdsman) and [zigbee-herdsman-converters](https://github.com/Koenkk/zigbee-herdsman-converters) for Zigbee protocols and device converters; and the [quickjs-oxide](https://github.com/pocket-nexus/quickjs-oxide) and [Windfront](https://github.com/Nerivec/zigbee2mqtt-windfront) contributors.
