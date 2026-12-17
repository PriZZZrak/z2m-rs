#!/bin/sh
set -eu

DATA_DIR="${ZIGBEE2MQTT_DATA:-/data}"
mkdir -p "$DATA_DIR"
echo "Using '$DATA_DIR' as data directory"

exec "$@"
