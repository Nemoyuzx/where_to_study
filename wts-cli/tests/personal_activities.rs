use serde_json::{json, Value};
use std::fs;
use std::path::PathBuf;
use std::process::{Command, Output};

struct Sandbox(PathBuf);

impl Sandbox {
    fn new() -> Self {
        let mut nonce = [0_u8; 16];
        getrandom::fill(&mut nonce).unwrap();
        let root =
            std::env::temp_dir().join(format!("wts-cli-activities-{}", u128::from_ne_bytes(nonce)));
        fs::create_dir(&root).unwrap();
        Self(root)
    }

    fn activity(&self, args: &[&str]) -> Output {
        Command::new(env!("CARGO_BIN_EXE_where-to-study-cli"))
            .arg("activity")
            .args(args)
            .env("HOME", &self.0)
            .env("LOCALAPPDATA", &self.0)
            .env("XDG_CONFIG_HOME", &self.0)
            .env("HTTPS_PROXY", "http://127.0.0.1:9")
            .env("NO_PROXY", "")
            .output()
            .unwrap()
    }
}

impl Drop for Sandbox {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn success(output: Output) -> Output {
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    output
}

fn as_json(output: Output) -> Value {
    serde_json::from_slice(&success(output).stdout).unwrap()
}

#[test]
fn activity_workflow_survives_process_restarts_without_credentials() {
    let dir = Sandbox::new();
    assert_eq!(as_json(dir.activity(&["list", "--json"])), json!([]));
    assert!(!dir
        .activity(&[
            "add",
            "--title",
            "无效时间",
            "--date",
            "2026-12-27",
            "--start",
            "09:00"
        ])
        .status
        .success());
    let added = as_json(dir.activity(&[
        "add",
        "--title",
        "读书会",
        "--date",
        "2026-12-27",
        "--start",
        "15:00",
        "--end",
        "16:30",
        "--location",
        "图书馆",
        "--notes",
        "带书",
        "--json",
    ]));
    let id = added["id"].as_str().unwrap();
    assert_eq!(as_json(dir.activity(&["show", id, "--json"])), added);
    assert_eq!(
        as_json(dir.activity(&["list", "--date", "2026-12-28", "--json"])),
        json!([])
    );
    assert_eq!(
        as_json(dir.activity(&["list", "--date", "2026-12-27", "--json"])),
        json!([added])
    );

    let edited = as_json(dir.activity(&[
        "edit",
        id,
        "--title",
        "改期活动",
        "--date",
        "2026-12-28",
        "--all-day",
        "--location",
        "",
        "--json",
    ]));
    assert_eq!(
        edited,
        json!({"id": id, "title": "改期活动", "date": "2026-12-28", "start": null, "end": null, "notes": "带书", "location": null})
    );
    assert!(!dir.activity(&["delete", id]).status.success());
    assert!(!dir.activity(&["clear"]).status.success());
    assert_eq!(as_json(dir.activity(&["show", id, "--json"])), edited);
    success(dir.activity(&["delete", id, "--yes"]));
    assert!(!dir.activity(&["show", id]).status.success());

    success(dir.activity(&["add", "--title", "全天活动", "--date", "2027-01-01"]));
    success(dir.activity(&["clear", "--yes"]));
    assert_eq!(as_json(dir.activity(&["list", "--json"])), json!([]));
}
