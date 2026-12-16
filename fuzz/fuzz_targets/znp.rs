#![no_main]

use libfuzzer_sys::fuzz_target;
use zigbee_apiarist::adapter::z_stack::unpi::frame::Frame;
use zigbee_apiarist::adapter::z_stack::znp::znp::{next_unpi_frame, skip_to_sof};
use zigbee_apiarist::adapter::z_stack::znp::zpi_object::ZpiObject;

fuzz_target!(|data: &[u8]| {
    // Drive the real UNPI stream resynchronization/framing loop, then the
    // checksum/frame parser and fallible ZpiObject decoder.
    let mut input = data.to_vec();
    skip_to_sof(&mut input);
    let mut frames = 0usize;
    while let Some(raw) = next_unpi_frame(&mut input) {
        frames += 1;
        if frames > 1024 {
            break;
        }
        if let Some(frame) = Frame::from_buffer(raw.data_length, raw.fcs_position, &raw.bytes) {
            let _ = frame.to_buffer();
            let _ = ZpiObject::try_from_unpi_frame(&frame);
        }
        skip_to_sof(&mut input);
    }

    // Also feed the raw bytes directly through Frame::from_buffer with all
    // plausible length/fcs positions to exercise the parser boundary.
    if data.len() >= 4 {
        let length = data[0];
        let fcs_position = usize::from(data[1]) % (data.len() + 1);
        let _ = Frame::from_buffer(length, fcs_position, data);
    }
});
