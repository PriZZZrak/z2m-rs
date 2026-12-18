#![allow(non_snake_case)]
#![allow(clippy::module_inception)]

/// Upstream zigbee-herdsman compatibility version used by the z2m-rs bridge
/// for the `Starting zigbee-herdsman (<version>)` log line (`lib/zigbee.ts:33`)
/// and `bridge/info.zigbee_herdsman.version`. Keep in sync with
/// `packaging/converter-release.json` (`zigbeeHerdsman`).
pub const VERSION: &str = "11.3.0";

pub mod adapter;
pub mod buffalo;
pub mod controller;
pub mod models;
pub mod utils;
pub mod zspec;
