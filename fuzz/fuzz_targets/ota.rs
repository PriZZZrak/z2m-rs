#![no_main]

use libfuzzer_sys::fuzz_target;
use serde_json::Value;
use zigbee_apiarist::controller::helpers::ota::{
    parse_ota_header, parse_ota_image, parse_ota_index, parse_ota_sub_element,
};

fuzz_target!(|data: &[u8]| {
    let _ = parse_ota_header(data);
    let _ = parse_ota_image(data);
    if data.len() >= 8 {
        let position = usize::from_le_bytes([
            data[0], data[1], data[2], data[3], data[4], data[5], data[6], data[7],
        ]);
        let _ = parse_ota_sub_element(data, position);
        let small_position = usize::from(u16::from_le_bytes([data[0], data[1]]));
        let _ = parse_ota_sub_element(data, small_position);
    }
    if let Ok(value) = serde_json::from_slice::<Value>(data) {
        let _ = parse_ota_index(&value);
    }
});
