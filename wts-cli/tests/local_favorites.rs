use std::fs;
use std::process::Command;

#[test]
fn removing_the_last_favorite_completes_without_remote_data() {
    let mut nonce = [0_u8; 16];
    getrandom::fill(&mut nonce).unwrap();
    let root = std::env::temp_dir().join(format!("wts-cli-test-{}", u128::from_ne_bytes(nonce)));
    fs::create_dir(&root).unwrap();
    let config = if cfg!(target_os = "macos") {
        root.join("Library").join("Application Support")
    } else {
        root.clone()
    };
    let directory = config.join("where-to-study");
    fs::create_dir_all(&directory).unwrap();
    let favorites = directory.join("favorite-events.json");
    fs::write(
        &favorites,
        r#"{"version":1,"updated_at":"2026-12-14T00:00:00Z","items":[{"id":"local-test","name":"本地测试","event_type":"competition","source_type":"contest_ddl","primary_deadline":"2026-12-31T00:00:00Z"}]}"#,
    )
    .unwrap();
    let output = Command::new(env!("CARGO_BIN_EXE_where-to-study-cli"))
        .args(["events", "--unfavorite", "contest_ddl:local-test", "--json"])
        .env("HOME", &root)
        .env("LOCALAPPDATA", &root)
        .env("XDG_CONFIG_HOME", &root)
        .env("HTTPS_PROXY", "http://127.0.0.1:9")
        .env("NO_PROXY", "")
        .output();
    let file = fs::read(&favorites);
    fs::remove_dir_all(&root).unwrap();

    let output = output.unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    let result: serde_json::Value = serde_json::from_slice(&output.stdout).unwrap();
    let stored: serde_json::Value = serde_json::from_slice(&file.unwrap()).unwrap();
    assert_eq!(stored["items"], serde_json::json!([]));
    assert_eq!(result["items"], serde_json::json!([]));
    assert_eq!(result["action"], "已取消收藏 contest_ddl:local-test");
    assert!(result["remote_error"].is_null());
}
