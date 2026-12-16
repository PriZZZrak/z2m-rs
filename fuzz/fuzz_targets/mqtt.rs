#![no_main]

use libfuzzer_sys::fuzz_target;
use z2m_rs::extension::publish::{parse_topic_match, ParsedTopic, Publish};

fuzz_target!(|data: &[u8]| {
    // Input layout: base_topic NUL topic NUL message. Missing separators
    // default to the usual Zigbee2MQTT base topic and empty values.
    let mut parts = data.splitn(3, |byte| *byte == 0);
    let base_topic_bytes = parts.next().unwrap_or(b"zigbee2mqtt");
    let topic_bytes = parts.next().unwrap_or(base_topic_bytes);
    let message_bytes = parts.next().unwrap_or(b"");
    let base_topic = String::from_utf8_lossy(base_topic_bytes);
    let topic = String::from_utf8_lossy(topic_bytes);
    let message = String::from_utf8_lossy(message_bytes);

    if let Some(matched) = parse_topic_match(&base_topic, &topic) {
        let parsed = ParsedTopic {
            id: matched.entity,
            endpoint: None,
            attribute: matched.attribute,
            r#type: matched.r#type,
        };
        let _ = Publish::parse_message(&parsed, &message);
        let _ = Publish::parse_message(
            &ParsedTopic {
                id: "device".to_string(),
                endpoint: None,
                attribute: Some("state".to_string()),
                r#type: "set".to_string(),
            },
            &message,
        );
    }
    // Also always exercise the fixed default topic matcher and message parser.
    if let Some(matched) = parse_topic_match("zigbee2mqtt", &topic) {
        let parsed = ParsedTopic {
            id: matched.entity,
            endpoint: None,
            attribute: matched.attribute,
            r#type: matched.r#type,
        };
        let _ = Publish::parse_message(&parsed, &message);
    } else {
        let parsed = ParsedTopic {
            id: "device".to_string(),
            endpoint: None,
            attribute: None,
            r#type: "set".to_string(),
        };
        let _ = Publish::parse_message(&parsed, &message);
    }
});
