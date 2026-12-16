#![no_main]

use libfuzzer_sys::fuzz_target;
use zigbee_apiarist::zspec::zcl::utils::CustomClusters;
use zigbee_apiarist::zspec::zcl::zcl_frame::try_from_buffer;
use zigbee_apiarist::zspec::zcl::zcl_header::Header;

const CLUSTERS: &[u16] = &[
    0x0000, 0x0001, 0x0003, 0x0004, 0x0006, 0x0008, 0x0019, 0x0021, 0x0101, 0x0201, 0x0202,
    0x0204, 0x0300, 0x0400, 0x0401, 0x0402, 0x0403, 0x0405, 0x0406, 0x0500, 0x0702, 0x0b01,
    0x0b04, 0x0b05, 0x1000, 0xef00, 0xfc00, 0xfc01, 0xfc02, 0xfc03, 0xfc04, 0xffff,
];

fuzz_target!(|data: &[u8]| {
    if data.is_empty() {
        return;
    }
    let (cluster_id, buffer) = if data[0] == 0xff && data.len() >= 4 {
        (u16::from_le_bytes([data[1], data[2]]), &data[3..])
    } else {
        (
            CLUSTERS[usize::from(data[0]) % CLUSTERS.len()],
            &data[1..],
        )
    };
    let custom = CustomClusters::empty();
    if let Some(header) = Header::from_buffer(buffer) {
        // try_from_buffer returns typed errors and must never panic on
        // arbitrary bytes (including unknown commands, truncation, arrays and
        // structured selectors).
        if let Ok(frame) = try_from_buffer(cluster_id, Some(header), buffer, &custom) {
            // Successfully decoded frames should round-trip encoding without
            // panicking.
            let encoded = frame.to_buffer();
            let _ = try_from_buffer(cluster_id, Some(frame.header), &encoded, &custom);
        }
    } else {
        let _ = try_from_buffer(cluster_id, None, buffer, &custom);
    }
});
