# zigbee2mqtt-rs

[English](README.md) | [Русский](README.ru.md)

> [!NOTE]
> Разработка продолжается в [founek2/zigbee2mqtt-rs](https://github.com/founek2/zigbee2mqtt-rs), который поддерживает EmberZNet, Z-Stack и deCONZ и более 4 500 устройств. Для OpenWrt установите его из фида [zigbee2mqtt-rs-openwrt](https://github.com/PriZZZrak/zigbee2mqtt-rs-openwrt).

Мост Zigbee–MQTT на Rust. Сохраняет контракты Node.js Zigbee2MQTT для MQTT, Home Assistant и Windfront, а закреплённые JavaScript-конвертеры устройств исполняет встроенный движок.

Целевая версия upstream: **Zigbee2MQTT 2.14.4** (`zigbee-herdsman` 11.3.0, `zigbee-herdsman-converters` 26.139.0, Windfront 2.15.5).

Проект полностью написан ИИ под руководством и наставничеством человека.

Объём: адаптеры TI Z-Stack (ZNP через последовательный порт или TCP), включая пути Z-Stack 1.2 / CC2531, покрытые кодом и офлайн-тестами. Вне объёма: другие семейства адаптеров, прошивка OTA на оборудовании (реализована только offline), исчерпывающий паритет каталога устройств / Home Assistant / Windfront и произвольные внешние JS-расширения. Подробнее: [статус и ограничения](docs/STATUS.md#limitations).

## Быстрый старт

### Сборка из исходников: Linux и Windows

Нужны стабильный Rust (`rustup`), Git и копия репозитория. В Windows установите Visual Studio Build Tools с рабочей нагрузкой C++ для стандартного toolchain MSVC (или используйте GNU toolchain с MinGW).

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

Создайте `configuration.yaml` в каталоге данных, как показано ниже. Чтобы
использовать закреплённые конвертеры устройств из сборки из исходников,
укажите `Z2M_CONVERTER_ARTIFACT_DIR` на артефакт конвертеров, а
`Z2M_CONVERTER_HERDSMAN_DIR` — на `zigbee-herdsman` (см.
[конфигурация и сервис](docs/openwrt-packaging.md#data-and-procd)).

### Репозиторий пакетов OpenWrt

Двоичные пакеты публикуются в [подписанном opkg-фиде](https://prizzzrak.github.io/z2m-rs/feed/Packages) для `aarch64_cortex-a53`; Windfront UI — отдельный пакет. Убедитесь, что `usign -F -p` выводит отпечаток ключа фида `70a94d533b5a96a5`, прежде чем импортировать ключ:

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

Не отключайте проверку подписей и заранее проверьте свободное место в overlay. Если Node.js Zigbee2MQTT уже установлен, сделайте резервную копию каталога данных и остановите старый сервис; процедура миграции в [руководстве по установке](docs/openwrt-packaging.md) описывает резервные копии, свободное место, эксклюзивный доступ к координатору и откат.

Создайте `/etc/zigbee2mqtt/configuration.yaml` минимум с такими полями:

```yaml
mqtt:
  server: mqtt://192.168.1.10:1883
  base_topic: zigbee2mqtt
serial:
  port: /dev/ttyUSB0
```

При эксклюзивном доступе к координатору запустите сервис:

```sh
/etc/init.d/zigbee2mqtt-rs start
/etc/init.d/zigbee2mqtt-rs enable
```

Модули конвертеров скачиваются по запросу из закреплённого Release и проверяются до активации. `/etc/zigbee2mqtt-rs/mode` задаёт `on-demand` (по умолчанию) или `offline`. Каталог данных, ограничения сервиса, режимы конвертеров, внешние конвертеры и полная схема настроек: [конфигурация и сервис](docs/openwrt-packaging.md#data-and-procd).

### Docker

Готовые мультиархитектурные образы (`linux/amd64`, `linux/arm64`) публикуются в GitHub Container Registry как `ghcr.io/prizzzrak/zigbee2mqtt-rs` с тегами `latest` (из `main`), версий и SHA коммита. Образ содержит telemetry-free статический musl-бинарник на Alpine, Windfront UI (соответствующий `packaging/windfront.version`), том `/data` и порт `8080`. В репозитории также есть многоступенчатый `Dockerfile`, собирающий тот же образ из исходников.

Скачайте опубликованный образ и запустите его со смонтированными каталогом данных и устройством координатора:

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

Для локальной сборки вместо этого выполните `docker build -t zigbee2mqtt-rs .` и используйте `zigbee2mqtt-rs` как имя образа в команде `docker run`.

Положите `configuration.yaml` (и, если используются, `state.json`, `database.db` и `external_converters`) в `data/`; для TCP-координаторов ZNP уберите `--device` и настройте сетевой доступ и `serial.port`. Образ хранит данные в `/data` и открывает порт `8080`; он работает от root, чтобы открывать последовательное устройство. Ассеты Windfront UI включены в `/usr/share/zigbee2mqtt/windfront`; чтобы запускать закреплённые конвертеры устройств из образа, смонтируйте artifact конвертеров и дерево `zigbee-herdsman` и задайте переменные `Z2M_CONVERTER_*`, описанные выше. `docker/docker-compose.example.yml` — пример compose-файла для старта.

CI workflow `.github/workflows/docker.yml` собирает образы `linux/amd64` и `linux/arm64` на pull request; push в `main` и теги `v*` публикуют образы в GHCR, а ручной запуск публикует при включённом `push`.

## Разработка

Выполните из корня репозитория со стабильной версией Rust:

```sh
cargo build --locked -p z2m-rs
cargo test --locked --workspace
cargo clippy --locked --workspace --all-targets
```

Node.js и tsx используются только для офлайн-сравнений с oracle/replay и сборки артефактов; в production-развёртывании их нет.

## Лицензии

Порт на Rust распространяется по [GPL-3.0-only](LICENSE). Компоненты upstream сохраняют свои лицензии: в частности, MIT у herdsman и каталога конвертеров, GPL-3.0-or-later у Windfront. См. [уведомления о сторонних компонентах и их происхождении](THIRD_PARTY_NOTICES.md).

## Благодарности

Репозиторий был создан как форк проекта Криса Ауманна [chr4/zigbee2mqtt-rs](https://github.com/chr4/zigbee2mqtt-rs) и теперь развивается самостоятельно. Спасибо Коэну Кантерсу и участникам [Zigbee2MQTT](https://github.com/Koenkk/zigbee2mqtt) за эталон поведения; проектам [zigbee-herdsman](https://github.com/Koenkk/zigbee-herdsman) и [zigbee-herdsman-converters](https://github.com/Koenkk/zigbee-herdsman-converters) за протоколы Zigbee и конвертеры устройств; участникам [quickjs-oxide](https://github.com/pocket-nexus/quickjs-oxide) и [Windfront](https://github.com/Nerivec/zigbee2mqtt-windfront).
