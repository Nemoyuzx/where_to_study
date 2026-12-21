use chrono::NaiveDate;
use clap::Subcommand;
use std::fs::File;
use std::io::{self, IsTerminal, Read};
use std::path::PathBuf;
use where_to_study_lib::error::{ServiceError, ServiceResult};
use where_to_study_lib::models::ScheduleResponse;
use where_to_study_lib::schedule_share::{read_text, SharedTimetable};
use where_to_study_lib::shared_timetables::{
    courses_on, normalize_name, SharedOccurrence, SharedTimetableStore,
};

#[derive(Subcommand)]
pub enum ShareCommands {
    /// 离线导出本人可见课程。课表和文件内容为明文
    Export {
        /// 本人的 `courses --json` 快照路径，- 表示 stdin
        #[arg(long)]
        from: PathBuf,
        /// 精确课程名，可重复。保留所选课程的每段排课；省略则导出整学期
        #[arg(long)]
        course: Vec<String>,
    },
    /// 从 stdin 读取 WTS1、WTSZ1 或 WTSZ2 文本，预览后在终端确认，默认隐藏
    Import {
        /// 本地备注，用来区分来源
        #[arg(long)]
        name: String,
    },
    /// 查看本地好友课表和显示状态
    List,
    /// 查看启用的好友在指定日期的课程，与本人课表分开
    Show {
        /// 北京日期 YYYY-MM-DD，默认今天，不受本人学期限制
        #[arg(long)]
        date: Option<String>,
        #[arg(long)]
        json: bool,
    },
    /// 显示指定备注的好友课表
    Enable { name: String },
    /// 隐藏指定备注的好友课表
    Disable { name: String },
    /// 删除指定备注的本地好友课表
    Remove { name: String },
    /// 清除所有本地好友课表，需要在终端确认
    Clear,
}

pub fn run(command: ShareCommands) -> ServiceResult<()> {
    match command {
        ShareCommands::Export { from, course } => {
            let source: Box<dyn Read> =
                if from.as_os_str() == "-" {
                    Box::new(io::stdin().lock())
                } else {
                    Box::new(File::open(from).map_err(|error| {
                        ServiceError::new(format!("无法打开个人课表快照：{error}"))
                    })?)
                };
            let text = read_text(source, 4 * 1024 * 1024)?;
            let snapshot: ScheduleResponse = serde_json::from_str(&text)
                .map_err(|_| ServiceError::new("请使用本人的 courses --json 课表快照。"))?;
            println!(
                "{}",
                SharedTimetable::from_schedule(&snapshot, &course)?.encode()?
            );
        }
        ShareCommands::Import { name } => {
            let name = normalize_name(&name)?;
            let timetable = read_import()?;
            eprintln!(
                "待导入好友课表：{name} · 第一周周一 {} · {} 条排课",
                timetable.start(),
                timetable.courses().len()
            );
            for course in timetable.courses().iter().take(12) {
                let (start, end) = course.time_range();
                eprintln!(
                    "  {} · 周{} {start}–{end} · {} · 周次 {:?}",
                    course.name,
                    course.weekday,
                    course.room,
                    course.weeks()
                );
            }
            if timetable.courses().len() > 12 {
                eprintln!("  另有 {} 条排课", timetable.courses().len() - 12);
            }
            if confirmed("导入这份好友课表？")? {
                SharedTimetableStore::open()?.add(name, timetable)?;
                println!("好友课表已导入：{name}（默认隐藏）。使用 share enable <备注> 启用叠加。");
            }
        }
        ShareCommands::List => {
            let entries = SharedTimetableStore::open()?.load()?;
            if entries.is_empty() {
                println!("尚未导入好友课表。");
            }
            for entry in entries {
                println!(
                    "{} · {} · {} · {} 条排课",
                    entry.name,
                    if entry.enabled { "显示" } else { "隐藏" },
                    entry.timetable.start(),
                    entry.timetable.courses().len()
                );
            }
        }
        ShareCommands::Show { date, json } => {
            let date = crate::commands::parse_date(date.as_deref())?;
            let entries = SharedTimetableStore::open()?.load()?;
            let rows = courses_on(&entries, date);
            if json {
                println!(
                    "{}",
                    serde_json::json!({ "date": date.to_string(), "shared_courses": rows })
                );
            } else {
                print_day(date, &rows);
            }
        }
        ShareCommands::Enable { name } => {
            SharedTimetableStore::open()?.set_enabled(&name, true)?;
            println!("已显示好友课表：{name}");
        }
        ShareCommands::Disable { name } => {
            SharedTimetableStore::open()?.set_enabled(&name, false)?;
            println!("已隐藏好友课表：{name}");
        }
        ShareCommands::Remove { name } => {
            SharedTimetableStore::open()?.remove(&name)?;
            println!("已删除好友课表：{name}");
        }
        ShareCommands::Clear => {
            if confirmed("删除全部本地好友课表？")? {
                SharedTimetableStore::open()?.clear()?;
                println!("已清除全部本地好友课表。");
            }
        }
    }
    Ok(())
}

pub(crate) fn print_day(date: NaiveDate, rows: &[SharedOccurrence<'_>]) {
    println!("{date} · 好友课表 · {} 条排课", rows.len());
    for row in rows {
        let (start, end) = row.course.time_range();
        println!(
            "  {start}–{end} · {} · {} · {}",
            row.source, row.course.name, row.course.room
        );
    }
}

fn read_import() -> ServiceResult<SharedTimetable> {
    let stdin = io::stdin().lock();
    if stdin.is_terminal() {
        eprintln!("请粘贴完整的一行 WTS1、WTSZ1 或 WTSZ2 文本，按 Enter 后再按 Ctrl+D 结束输入。");
    }
    SharedTimetable::read(stdin)
}

fn confirmed(prompt: &str) -> ServiceResult<bool> {
    eprint!("{prompt} 输入 y 确认，其它输入取消：");
    // Confirmation is read from the controlling terminal, never from the imported pipe.
    let response = rpassword::read_password()
        .map_err(|_| ServiceError::new("确认需要交互式终端，未写入好友课表。"))?;
    let accepted = response.trim().eq_ignore_ascii_case("y");
    if !accepted {
        eprintln!("已取消。");
    }
    Ok(accepted)
}
