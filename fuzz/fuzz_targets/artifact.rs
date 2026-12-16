#![no_main]

use libfuzzer_sys::fuzz_target;
use converter_artifact::{from_binary, from_json, parse_database, Manifest};

fuzz_target!(|data: &[u8]| {
    if data.is_empty() {
        return;
    }
    match data[0] % 4 {
        0 => {
            let _ = from_binary(data);
        }
        1 => {
            let _ = from_json(data);
        }
        2 => {
            let _ = Manifest::parse(data);
        }
        _ => {
            let _ = parse_database(&String::from_utf8_lossy(data));
        }
    }
});
