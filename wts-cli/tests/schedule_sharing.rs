use std::fs::{self, OpenOptions};
use std::io::Write;
use std::process::{Command, Stdio};

#[test]
fn export_reads_a_personal_snapshot_without_a_login_or_network() {
    let mut child = Command::new(env!("CARGO_BIN_EXE_where-to-study-cli"))
        .args(["share", "export", "--from", "-", "--course", "数学"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    let mut pipe = child.stdin.take().unwrap();
    let snapshot = serde_json::json!({
        "term_id": "2026-2027-1", "term_start_date": "2026-09-07", "fetched_at": "2026-09-07T00:00:00+08:00",
        "account":"private-account", "courses": [
            {"id":"internal-course-id","name":"数学","week_numbers":[1,3],"weekday":1,"start_slot":0,"end_slot":1},
            {"id":"other-course-id","name":"编程","week_numbers":[1],"weekday":2,"start_slot":2,"end_slot":3},
        ],
    });
    pipe.write_all(snapshot.to_string().as_bytes()).unwrap();
    drop(pipe);
    let output = child.wait_with_output().unwrap();
    assert!(output.status.success());
    let text = std::str::from_utf8(&output.stdout).unwrap();
    let payload: serde_json::Value =
        serde_json::from_str(text.strip_prefix("WTS1:").unwrap()).unwrap();
    assert_eq!(payload["courses"].as_array().unwrap().len(), 1);
    assert_eq!(payload["courses"][0]["n"], "数学");
    for forbidden in ["private-account", "internal-course-id", "编程"] {
        assert!(!text.contains(forbidden));
    }
}

#[test]
fn list_and_show_keep_hidden_imports_out_until_explicitly_enabled() {
    let mut nonce = [0_u8; 16];
    getrandom::fill(&mut nonce).unwrap();
    let root = std::env::temp_dir().join(format!("wts-share-cli-{}", u128::from_ne_bytes(nonce)));
    let config = if cfg!(target_os = "macos") {
        root.join("Library").join("Application Support")
    } else {
        root.clone()
    };
    let directory = config.join("where-to-study");
    fs::create_dir_all(&directory).unwrap();
    let mut options = OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let text = include_str!("../../contracts/v1/fixtures/schedule-share-v1.txt").trim();
    let state = serde_json::json!({ "version": 1, "entries": [{"name": "小林", "enabled": false, "text": text}] });
    options
        .open(directory.join("shared-timetables-v1.json"))
        .unwrap()
        .write_all(state.to_string().as_bytes())
        .unwrap();

    let run = |args: &[&str]| -> String {
        let output = Command::new(env!("CARGO_BIN_EXE_where-to-study-cli"))
            .arg("share")
            .args(args)
            .env("HOME", &root)
            .env("LOCALAPPDATA", &root)
            .env("XDG_CONFIG_HOME", &root)
            .output()
            .unwrap();
        assert!(
            output.status.success(),
            "{}",
            String::from_utf8_lossy(&output.stderr)
        );
        String::from_utf8(output.stdout).unwrap()
    };
    let rows = || -> serde_json::Value {
        serde_json::from_str::<serde_json::Value>(&run(&["show", "--date", "2026-09-21", "--json"]))
            .unwrap()["shared_courses"]
            .clone()
    };
    assert!(run(&["list"]).contains("小林 · 隐藏"));
    assert_eq!(rows(), serde_json::json!([]));
    run(&["enable", "小林"]);
    assert!(run(&["list"]).contains("小林 · 显示"));
    assert_eq!(rows()[0]["source"], "小林");
    run(&["disable", "小林"]);
    assert_eq!(rows(), serde_json::json!([]));
    fs::remove_dir_all(root).unwrap();
}
