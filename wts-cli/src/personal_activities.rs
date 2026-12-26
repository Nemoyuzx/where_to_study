use crate::commands::print_json;
use clap::{Args, Subcommand};
use std::io::{self, IsTerminal};
use where_to_study_lib::error::{ServiceError, ServiceResult};
use where_to_study_lib::personal_activities::{
    parse_date, ActivityFields, PersonalActivity, PersonalActivityStore,
};

#[derive(Subcommand)]
pub enum ActivityCommands {
    /// 新增活动
    Add {
        #[arg(long)]
        title: String,
        /// 日期 YYYY-MM-DD
        #[arg(long)]
        date: String,
        #[command(flatten)]
        optional: OptionalFields,
        #[arg(long)]
        json: bool,
    },
    /// 列出活动，按日期与时间排序
    List {
        /// 只列出指定日期 YYYY-MM-DD
        #[arg(long)]
        date: Option<String>,
        #[arg(long)]
        json: bool,
    },
    /// 按编号查看活动详情
    Show {
        id: String,
        #[arg(long)]
        json: bool,
    },
    /// 按编号修改活动，省略的字段保留原值
    Edit {
        id: String,
        #[arg(long)]
        title: Option<String>,
        #[arg(long)]
        date: Option<String>,
        #[command(flatten)]
        optional: OptionalFields,
        /// 清除开始及结束时间，改为全天
        #[arg(long, conflicts_with_all = ["start", "end"])]
        all_day: bool,
        #[arg(long)]
        json: bool,
    },
    /// 删除一个本地活动
    Delete {
        id: String,
        /// 确认删除
        #[arg(long)]
        yes: bool,
    },
    /// 清除本机的全部个人活动
    Clear {
        /// 确认清除
        #[arg(long)]
        yes: bool,
    },
}

#[derive(Args)]
pub struct OptionalFields {
    /// 开始时间 HH:mm（北京时间），须与结束时间同时填写
    #[arg(long, requires = "end")]
    start: Option<String>,
    /// 结束时间 HH:mm（北京时间）
    #[arg(long, requires = "start")]
    end: Option<String>,
    /// 地点，传入空字符串可清除
    #[arg(long)]
    location: Option<String>,
    /// 备注，传入空字符串可清除
    #[arg(long)]
    notes: Option<String>,
}

pub fn run(command: ActivityCommands) -> ServiceResult<()> {
    let store = PersonalActivityStore::open()?;
    match command {
        ActivityCommands::Add {
            title,
            date,
            optional,
            json,
        } => {
            let (entry, _) = store.add(ActivityFields {
                title,
                date,
                start: optional.start,
                end: optional.end,
                location: optional.location,
                notes: optional.notes,
            })?;
            display(&entry, json)
        }
        ActivityCommands::List { date, json } => {
            let date = date
                .map(|date| parse_date(&date).map(|date| date.to_string()))
                .transpose()?;
            let mut entries = store.load()?;
            if let Some(date) = date {
                entries.retain(|entry| entry.fields.date == date);
            }
            if json {
                return print_json(&entries);
            }
            if entries.is_empty() {
                println!("暂无个人活动。");
            }
            for entry in entries {
                print_summary(&entry);
            }
            Ok(())
        }
        ActivityCommands::Show { id, json } => display(&find(&store, &id)?, json),
        ActivityCommands::Edit {
            id,
            title,
            date,
            optional,
            all_day,
            json,
        } => {
            let entry = find(&store, &id)?;
            let fields = &entry.fields;
            let (start, end) = if all_day {
                (None, None)
            } else {
                (
                    optional.start.or_else(|| fields.start.clone()),
                    optional.end.or_else(|| fields.end.clone()),
                )
            };
            let (updated, _) = store.edit_confirmed(
                &entry,
                ActivityFields {
                    title: title.unwrap_or_else(|| fields.title.clone()),
                    date: date.unwrap_or_else(|| fields.date.clone()),
                    start,
                    end,
                    location: optional.location.or_else(|| fields.location.clone()),
                    notes: optional.notes.or_else(|| fields.notes.clone()),
                },
            )?;
            display(&updated, json)
        }
        ActivityCommands::Delete { id, yes } => {
            let entry = find(&store, &id)?;
            if confirm(
                yes,
                &format!(
                    "删除 {} 的个人活动「{}」？",
                    entry.fields.date, entry.fields.title
                ),
            )? {
                store.remove_confirmed(&entry)?;
                println!("已删除个人活动。");
            }
            Ok(())
        }
        ActivityCommands::Clear { yes } => {
            match store.load() {
                Ok(entries) => {
                    if confirm(
                        yes,
                        &format!("清除本机的全部个人活动（{} 项）？", entries.len()),
                    )? {
                        store.clear_confirmed(&entries)?;
                        println!("已清除本机个人活动。");
                    }
                }
                Err(error) => {
                    eprintln!("{}", error.message);
                    if confirm(yes, "清除无法读取的本地个人活动文件？")? {
                        store.clear_unreadable_confirmed()?;
                        println!("已清除本机个人活动。");
                    }
                }
            }
            Ok(())
        }
    }
}

fn find(store: &PersonalActivityStore, id: &str) -> ServiceResult<PersonalActivity> {
    store
        .load()?
        .into_iter()
        .find(|entry| entry.id == id)
        .ok_or_else(|| ServiceError::new("没有找到该编号的个人活动。"))
}

fn print_summary(entry: &PersonalActivity) {
    let fields = &entry.fields;
    println!(
        "{} {} · {} · {}",
        fields.date,
        fields.time_label(),
        fields.title,
        entry.id
    );
}

fn display(entry: &PersonalActivity, json: bool) -> ServiceResult<()> {
    if json {
        return print_json(entry);
    }
    print_summary(entry);
    if let Some(location) = &entry.fields.location {
        println!("地点：{location}");
    }
    if let Some(notes) = &entry.fields.notes {
        println!("备注：{notes}");
    }
    Ok(())
}

fn confirm(yes: bool, prompt: &str) -> ServiceResult<bool> {
    if yes {
        return Ok(true);
    }
    if !io::stdin().is_terminal() {
        return Err(ServiceError::new("请在交互终端中确认，或传入 --yes。"));
    }
    eprint!("{prompt} 输入 y 确认：");
    let mut response = String::new();
    io::stdin()
        .read_line(&mut response)
        .map_err(|_| ServiceError::new("无法读取确认输入。"))?;
    let accepted = response.trim().eq_ignore_ascii_case("y");
    if !accepted {
        eprintln!("已取消。");
    }
    Ok(accepted)
}
