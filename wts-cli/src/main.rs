use clap::{Parser, Subcommand};

mod campus;
mod commands;
mod credentials;
mod output;
mod personal_activities;
mod sharing;

#[derive(Parser)]
#[command(
    name = "where-to-study-cli",
    version,
    about = "Where To Study 命令行客户端 - 北邮课表与空教室查询",
    long_about = "Where To Study 命令行客户端

支持个人课表、考试、成绩、课程作业、指定日期空教室、校园服务开放时间、节假日、班车与重要事件查询。
支持 macOS 与 Linux，账号密码保存在当前用户专属的本地配置文件中。"
)]
struct Cli {
    #[command(subcommand)]
    command: Commands,
}

#[derive(Subcommand)]
enum Commands {
    /// 管理本机的个人活动（无需登录）
    Activity {
        #[command(subcommand)]
        command: personal_activities::ActivityCommands,
    },
    /// 查询教学云当前课程和课程作业
    CloudCatalogue {
        #[arg(long)]
        json: bool,
    },
    /// 读取 WTS_CUSTOM_SCHEDULE_URL 指定的公开自定义日程
    CustomCalendar {
        /// 起始日期，YYYY-MM-DD
        #[arg(long)]
        from: String,
        /// 截止日期，YYYY-MM-DD
        #[arg(long)]
        to: String,
        #[arg(long)]
        json: bool,
    },
    /// 读取 WTS_QMPLUS_SNAPSHOT 指定的本地 QMplus 课程及作业快照
    Qmplus {
        /// 同时列出其它学期的课程
        #[arg(long)]
        include_other: bool,
        #[arg(long)]
        json: bool,
    },
    /// 离线分享个人课表或管理本地好友课表
    Share {
        #[command(subcommand)]
        command: sharing::ShareCommands,
    },
    /// 保存教务账号（交互输入密码），已保存时留空密码保持不变
    Login {
        /// 教务学号；省略时在终端中隐藏输入
        account: Option<String>,
        /// 删除独立教学云密码，恢复使用教务密码（密码始终交互输入）
        #[arg(long)]
        use_academic_password: bool,
    },
    /// 清除已保存的教务凭据
    Logout,
    /// 列出本学期可见课程及其 ID，供删除命令选择
    Courses {
        #[arg(long)]
        json: bool,
    },
    /// 仅删除本地课程；必须选择单次日期或本学期整门课程
    CourseDelete {
        course_id: String,
        #[arg(
            long,
            conflicts_with = "all_semester",
            required_unless_present = "all_semester"
        )]
        date: Option<String>,
        #[arg(long)]
        all_semester: bool,
        /// 确认执行本地删除；不提供时终端交互确认
        #[arg(long)]
        yes: bool,
    },
    /// 列出当前账号的课程删除记录（含恢复所需 ID）
    CourseDeletions {
        #[arg(long)]
        json: bool,
    },
    /// 恢复一条本地课程删除记录
    CourseRestore { deletion_id: String },
    /// 使用教学云平台密码查询指定日期的作业 DDL
    Assignments {
        #[arg(long)]
        date: Option<String>,
        #[arg(long)]
        json: bool,
    },
    /// 查询教学云全部课程作业 DDL（按截止时间排序）
    AssignmentList {
        #[arg(long)]
        json: bool,
    },
    /// 查询学校公布的可选成绩学期
    GradeTerms {
        #[arg(long)]
        json: bool,
    },
    /// 查询成绩（默认学校当前学期、最好成绩；不缓存到磁盘）
    Grades {
        /// 学期 ID，可先通过 grade-terms 查询；省略为学校当前学期
        #[arg(long, conflicts_with = "all_terms")]
        term: Option<String>,
        /// 查询全部学期
        #[arg(long)]
        all_terms: bool,
        /// 最好、首次或全部记录
        #[arg(long, default_value = "best", value_parser = ["best", "first", "all"])]
        records: String,
        #[arg(long)]
        json: bool,
    },
    /// 查询真实考试安排（包括未提供日期或时间的记录）
    Exams {
        #[arg(long)]
        json: bool,
    },
    /// 显示某天的课程（默认今天）
    Schedule {
        /// 目标日期 yyyy-MM-dd（默认今天，按北京时间）
        #[arg(long)]
        date: Option<String>,
        /// 以 JSON 输出
        #[arg(long)]
        json: bool,
        /// 在个人课程之后单独显示已启用的好友课程
        #[arg(long)]
        with_shared: bool,
    },
    /// 显示本周课程
    Week {
        /// 周内任意日期 yyyy-MM-dd（默认今天）
        #[arg(long)]
        date: Option<String>,
        /// 以 JSON 输出
        #[arg(long)]
        json: bool,
        /// 在个人周课表之后单独显示已启用的好友课程
        #[arg(long)]
        with_shared: bool,
    },
    /// 查询当天空教室（无需登录）
    Classrooms {
        /// 校区编号：01 西土城 / 04 沙河
        #[arg(long, default_value = "01", value_parser = ["01", "04"])]
        campus: String,
        /// 教学楼名称（如 教1、综合教学楼N），可重复指定
        #[arg(long)]
        building: Vec<String>,
        /// 节次筛选，如 1-3,5（默认全部空闲节次）
        #[arg(long)]
        slots: Option<String>,
        /// 排除今天北京时间已经结束的节次
        #[arg(long)]
        skip_past: bool,
        /// 以 JSON 输出
        #[arg(long)]
        json: bool,
    },
    /// 查询食堂和校园服务开放时间（常规安排参考，无需登录）
    #[command(name = "service-hours", visible_alias = "dining")]
    ServiceHours {
        /// 校区：01 西土城 / 04 沙河
        #[arg(long, default_value = "01", value_parser = ["01", "04", "西土城", "沙河"])]
        campus: String,
        /// 北京日期 YYYY-MM-DD（今天至未来第 6 天）
        #[arg(long)]
        date: Option<String>,
        /// 北京时间 HH:MM（默认当前时间）
        #[arg(long)]
        time: Option<String>,
        /// 按场所、位置或服务关键词搜索
        #[arg(long)]
        search: Option<String>,
        /// 只显示参考状态为开放的服务
        #[arg(long)]
        open_only: bool,
        #[arg(long)]
        json: bool,
    },
    /// 查询空教室（免登录，仅在同一学期的教学周内提供推测）
    #[command(visible_alias = "forecast")]
    ClassroomForecast {
        /// 校区：01 西土城 / 04 沙河
        #[arg(long, default_value = "01", value_parser = ["01", "04", "西土城", "沙河"])]
        campus: String,
        /// 北京日期 YYYY-MM-DD（默认今天，未来最多 7 天）
        #[arg(long)]
        date: Option<String>,
        /// 要求每个所选节次均显示空闲，例如 1-3,5
        #[arg(long)]
        slots: Option<String>,
        /// 排除今天北京时间已经结束的节次
        #[arg(long)]
        skip_past: bool,
        /// 按教学楼或教室名搜索
        #[arg(long)]
        search: Option<String>,
        /// 以 JSON 输出，教室的来源为 estimated 或 observed
        #[arg(long)]
        json: bool,
    },
    /// 显示中国法定节假日与调休（默认今年）
    Holidays {
        /// 年份
        #[arg(long)]
        year: Option<i32>,
        /// 以 JSON 输出
        #[arg(long)]
        json: bool,
    },
    /// 查询今天当前生效的两校区班车时刻表
    Shuttle {
        /// 以 JSON 输出（包含来源元数据和当天状态）
        #[arg(long)]
        json: bool,
    },
    /// 查询公开活动与校内竞赛通知（不包含作业和自定义日程）
    Events {
        /// 搜索名称、主办方、类别、标签、地点或说明
        #[arg(long)]
        search: Option<String>,
        /// 事件类型，如 competition、conference、hackathon
        #[arg(long = "type")]
        event_type: Option<String>,
        /// 真实数据类别，如 人工智能、校内竞赛通知
        #[arg(long)]
        category: Option<String>,
        /// 来源：all / public / school
        #[arg(long, default_value = "all", value_parser = ["all", "public", "school"])]
        source: String,
        /// 同时显示已经截止的事件（默认隐藏）
        #[arg(long)]
        include_ended: bool,
        /// 只显示本地收藏
        #[arg(long)]
        favorites_only: bool,
        /// 收藏指定结果 ID 或输出中的 favorite_key
        #[arg(long, conflicts_with = "unfavorite")]
        favorite: Option<String>,
        /// 取消收藏指定结果 ID 或 favorite_key
        #[arg(long)]
        unfavorite: Option<String>,
        /// 以 JSON 输出（包含筛选条件、来源元数据与收藏状态）
        #[arg(long)]
        json: bool,
    },
}

#[tokio::main]
async fn main() {
    let cli = Cli::parse();
    let result = match cli.command {
        Commands::Activity { command } => personal_activities::run(command),
        Commands::Share { command } => sharing::run(command),
        Commands::Login {
            account,
            use_academic_password,
        } => commands::login(account, use_academic_password),
        Commands::Logout => commands::logout(),
        Commands::Courses { json } => commands::courses(json).await,
        Commands::CourseDelete {
            course_id,
            date,
            all_semester: _,
            yes,
        } => commands::delete_course(course_id, date, yes).await,
        Commands::CourseDeletions { json } => commands::course_deletions(json),
        Commands::CourseRestore { deletion_id } => commands::restore_course(deletion_id),
        Commands::CloudCatalogue { json } => commands::cloud_catalogue(json).await,
        Commands::CustomCalendar { from, to, json } => {
            commands::custom_calendar(from, to, json).await
        }
        Commands::Qmplus {
            include_other,
            json,
        } => commands::qmplus(include_other, json),
        Commands::Assignments { date, json } => commands::assignments(date, json).await,
        Commands::AssignmentList { json } => commands::assignment_list(json).await,
        Commands::GradeTerms { json } => commands::grade_terms(json).await,
        Commands::Grades {
            term,
            all_terms,
            records,
            json,
        } => commands::grades(term, all_terms, records, json).await,
        Commands::Exams { json } => commands::exams(json).await,
        Commands::Schedule {
            date,
            json,
            with_shared,
        } => commands::schedule(date, json, with_shared).await,
        Commands::Week {
            date,
            json,
            with_shared,
        } => commands::week(date, json, with_shared).await,
        Commands::Classrooms {
            campus,
            building,
            slots,
            skip_past,
            json,
        } => commands::classrooms(campus, building, slots, skip_past, json).await,
        Commands::ServiceHours {
            campus,
            date,
            time,
            search,
            open_only,
            json,
        } => {
            campus::service_hours(
                &campus,
                date.as_deref(),
                time.as_deref(),
                search.as_deref(),
                open_only,
                json,
            )
            .await
        }
        Commands::ClassroomForecast {
            campus,
            date,
            slots,
            search,
            skip_past,
            json,
        } => {
            campus::classroom_forecast(
                &campus,
                date.as_deref(),
                slots.as_deref(),
                search.as_deref(),
                skip_past,
                json,
            )
            .await
        }
        Commands::Holidays { year, json } => commands::holidays(year, json).await,
        Commands::Shuttle { json } => commands::shuttle(json).await,
        Commands::Events {
            search,
            event_type,
            category,
            source,
            include_ended,
            favorites_only,
            favorite,
            unfavorite,
            json,
        } => {
            commands::events(commands::EventsOptions {
                search,
                event_type,
                category,
                source,
                include_ended,
                favorites_only,
                favorite,
                unfavorite,
                json,
            })
            .await
        }
    };

    if let Err(error) = result {
        eprintln!("错误：{error}");
        std::process::exit(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn custom_calendar_requires_both_dates_and_uses_no_url_argument() {
        let valid = [
            "wts",
            "custom-calendar",
            "--from",
            "2026-12-01",
            "--to",
            "2026-12-31",
            "--json",
        ];
        assert!(Cli::try_parse_from(valid).is_ok());
        assert!(Cli::try_parse_from(&valid[..4]).is_err());
        assert!(
            Cli::try_parse_from(valid.into_iter().chain(["--url", "https://example.com"])).is_err()
        );
    }

    #[test]
    fn catalogue_queries_accept_only_fixed_options() {
        assert!(Cli::try_parse_from(["wts", "cloud-catalogue", "--json"]).is_ok());
        assert!(Cli::try_parse_from(["wts", "qmplus", "--include-other", "--json"]).is_ok());
        assert!(Cli::try_parse_from(["wts", "qmplus", "--path", "any"]).is_err());
        assert!(Cli::try_parse_from(["wts", "cloud-catalogue", "--password", "anything"]).is_err());
    }

    #[test]
    fn assignment_list_is_distinct_from_date_query_without_password_arguments() {
        assert!(matches!(
            Cli::try_parse_from(["wts", "assignment-list", "--json"])
                .unwrap()
                .command,
            Commands::AssignmentList { json: true }
        ));
        assert!(Cli::try_parse_from(["wts", "assignments", "--date", "2026-09-19"]).is_ok());
        assert!(
            Cli::try_parse_from(["wts", "assignment-list", "--password", "synthetic"]).is_err()
        );
    }

    #[test]
    fn grades_have_explicit_current_all_and_record_controls_without_password_arguments() {
        assert!(Cli::try_parse_from(["wts", "grade-terms", "--json"]).is_ok());
        assert!(Cli::try_parse_from(["wts", "grades"]).is_ok());
        assert!(
            Cli::try_parse_from(["wts", "grades", "--all-terms", "--records", "first"]).is_ok()
        );
        assert!(
            Cli::try_parse_from(["wts", "grades", "--term", "2026-2027-1", "--all-terms"]).is_err()
        );
        assert!(Cli::try_parse_from(["wts", "grades", "--password", "fixture-only"]).is_err());
        assert!(Cli::try_parse_from(["wts", "exams", "--json"]).is_ok());
    }

    #[test]
    fn local_course_delete_requires_exactly_one_scope_and_passwords_are_not_arguments() {
        assert!(Cli::try_parse_from(["wts", "course-delete", "course-id"]).is_err());
        assert!(Cli::try_parse_from([
            "wts",
            "course-delete",
            "course-id",
            "--date",
            "2026-09-07",
            "--yes"
        ])
        .is_ok());
        assert!(
            Cli::try_parse_from(["wts", "course-delete", "course-id", "--all-semester"]).is_ok()
        );
        assert!(Cli::try_parse_from([
            "wts",
            "course-delete",
            "course-id",
            "--all-semester",
            "--date",
            "2026-09-07"
        ])
        .is_err());
        assert!(Cli::try_parse_from(["wts", "login", "--use-academic-password"]).is_ok());
        assert!(
            Cli::try_parse_from(["wts", "login", "--teaching-cloud-password", "secret"]).is_err()
        );
        assert!(
            Cli::try_parse_from(["wts", "assignments", "--date", "2026-09-07", "--json"]).is_ok()
        );
    }

    #[test]
    fn login_does_not_accept_password_in_process_arguments() {
        assert!(Cli::try_parse_from([
            "where-to-study-cli",
            "login",
            "2023000000",
            "--password",
            "secret"
        ])
        .is_err());
    }

    #[test]
    fn login_can_prompt_for_account_without_process_arguments() {
        assert!(Cli::try_parse_from(["where-to-study-cli", "login"]).is_ok());
    }

    #[test]
    fn classrooms_rejects_unsupported_campuses_before_loading_credentials() {
        for id in ["01", "04"] {
            assert!(Cli::try_parse_from(["wts", "classrooms", "--campus", id]).is_ok());
        }
        assert!(Cli::try_parse_from(["wts", "classrooms", "--campus", "99"]).is_err());
    }

    #[test]
    fn classrooms_does_not_accept_non_today_date() {
        assert!(
            Cli::try_parse_from(["where-to-study-cli", "classrooms", "--date", "2026-09-01",])
                .is_err()
        );
    }

    #[test]
    fn both_classroom_commands_accept_skip_past() {
        assert!(matches!(
            Cli::try_parse_from(["wts", "classrooms", "--skip-past"])
                .unwrap()
                .command,
            Commands::Classrooms {
                skip_past: true,
                ..
            }
        ));
        assert!(matches!(
            Cli::try_parse_from([
                "wts",
                "classroom-forecast",
                "--date",
                "2026-12-15",
                "--skip-past"
            ])
            .unwrap()
            .command,
            Commands::ClassroomForecast {
                skip_past: true,
                ..
            }
        ));
    }

    #[test]
    fn campus_queries_expose_date_campus_time_period_and_search_filters() {
        let hours = Cli::try_parse_from([
            "wts",
            "dining",
            "--campus",
            "西土城",
            "--date",
            "2026-12-15",
            "--time",
            "12:30",
            "--search",
            "食堂",
            "--open-only",
            "--json",
        ])
        .unwrap();
        assert!(matches!(hours.command, Commands::ServiceHours {
            time: Some(time), date: Some(date), open_only: true, json: true, ..
        } if time == "12:30" && date == "2026-12-15"));
        let forecast = Cli::try_parse_from([
            "wts",
            "classroom-forecast",
            "--campus",
            "04",
            "--date",
            "2026-12-16",
            "--slots",
            "1-3,5",
            "--search",
            "综合",
        ])
        .unwrap();
        assert!(matches!(forecast.command, Commands::ClassroomForecast {
            campus, slots: Some(slots), search: Some(search), ..
        } if campus == "04" && slots == "1-3,5" && search == "综合"));
        assert!(Cli::try_parse_from(["wts", "forecast", "--campus", "99"]).is_err());
        assert!(Cli::try_parse_from(["wts", "service-hours", "--password", "fixture"]).is_err());
    }

    #[test]
    fn public_queries_do_not_accept_custom_endpoints_or_assignments() {
        assert!(Cli::try_parse_from([
            "where-to-study-cli",
            "shuttle",
            "--url",
            "https://example.com/data.json"
        ])
        .is_err());
        assert!(
            Cli::try_parse_from(["where-to-study-cli", "events", "--source", "assignment"])
                .is_err()
        );
    }

    #[test]
    fn events_exposes_search_filter_and_favorite_controls() {
        assert!(Cli::try_parse_from([
            "where-to-study-cli",
            "events",
            "--search",
            "人工智能",
            "--type",
            "conference",
            "--category",
            "人工智能",
            "--source",
            "public",
            "--include-ended",
            "--favorites-only",
            "--json"
        ])
        .is_ok());
        assert!(Cli::try_parse_from([
            "where-to-study-cli",
            "events",
            "--favorite",
            "contest_ddl:conference-1",
            "--unfavorite",
            "contest_ddl:conference-1"
        ])
        .is_err());
    }
}
