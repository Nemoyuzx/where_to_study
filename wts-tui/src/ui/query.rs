use chrono::Datelike;
use ratatui::layout::{Constraint, Direction, Layout, Rect};
use ratatui::style::Modifier;
use ratatui::text::{Line, Span};
use ratatui::widgets::{Borders, Cell, Paragraph, Row, Table, TableState, Tabs, Wrap};
use ratatui::Frame;
use where_to_study_lib::config::now_in_app_clock;
use where_to_study_lib::public_queries::{shuttle_at, terminal_holidays};

use crate::app::{App, QuerySection};
use crate::theme::Theme;

pub fn draw(frame: &mut Frame, area: Rect, app: &mut App, theme: &Theme) {
    let chunks = Layout::default()
        .direction(Direction::Vertical)
        .constraints([
            Constraint::Length(3),
            Constraint::Length(if app.query_section == QuerySection::Grades {
                5
            } else {
                3
            }),
            Constraint::Min(5),
            Constraint::Length(7),
        ])
        .split(area);

    let labels = if area.width < 100 {
        ["班车", "事件", "成绩", "考试", "作业", "服务", "教室"]
    } else {
        [
            "班车查询",
            "重要事件查询",
            "成绩查询",
            "考试查询",
            "课程作业",
            "服务时间",
            "空教室查询",
        ]
    };
    let tabs = Tabs::new(labels)
        .select(app.query_section as usize)
        .highlight_style(theme.primary_selected().add_modifier(Modifier::BOLD))
        .divider("  ")
        .block(theme.control_block().borders(Borders::ALL).title("查询"));
    frame.render_widget(tabs, chunks[0]);

    if app.query_section.is_campus() {
        let content = Rect::new(
            area.x,
            area.y + chunks[0].height,
            area.width,
            area.height.saturating_sub(chunks[0].height),
        );
        super::campus::draw(frame, content, app, theme);
        return;
    }
    match app.query_section {
        QuerySection::Shuttle => draw_shuttle(frame, &chunks, app, theme),
        QuerySection::Events => draw_events(frame, &chunks, app, theme),
        QuerySection::Grades => draw_grades(frame, &chunks, app, theme),
        QuerySection::Exams => draw_exams(frame, &chunks, app, theme),
        QuerySection::Assignments => draw_assignments(frame, &chunks, app, theme),
        QuerySection::ServiceHours | QuerySection::Forecast => {}
    }
}

struct PrivateQueryList<'a> {
    title: &'a str,
    lines: Vec<Line<'a>>,
    error: Option<&'a str>,
    has_cache: bool,
    source: &'a str,
}

fn draw_private_list(
    frame: &mut Frame,
    chunks: &[Rect],
    app: &App,
    theme: &Theme,
    content: PrivateQueryList<'_>,
) {
    let PrivateQueryList {
        title,
        lines,
        error,
        has_cache,
        source,
    } = content;
    frame.render_widget(
        Paragraph::new("←→ 切换查询 · r 刷新 · ↑↓ / PgUp PgDn 滚动 · s 设置")
            .wrap(Wrap { trim: false })
            .block(theme.control_block().borders(Borders::ALL).title(title)),
        chunks[1],
    );
    frame.render_widget(
        Paragraph::new(lines)
            .wrap(Wrap { trim: false })
            .scroll((app.query_scroll.min(u16::MAX as usize) as u16, 0))
            .block(theme.card_block().borders(Borders::ALL).title(title)),
        chunks[2],
    );
    let detail = if let Some(error) = error {
        format!(
            "{error}\n{}{source}",
            if has_cache {
                "正在显示此前结果。\n"
            } else {
                ""
            }
        )
    } else if app.private_query_loading(app.query_section) {
        format!("正在获取…\n{source}")
    } else {
        source.to_string()
    };
    frame.render_widget(
        Paragraph::new(detail)
            .wrap(Wrap { trim: false })
            .style(theme.muted_text())
            .block(
                theme
                    .elevated_block()
                    .borders(Borders::ALL)
                    .title("状态与来源"),
            ),
        chunks[3],
    );
}

fn draw_assignments(frame: &mut Frame, chunks: &[Rect], app: &App, theme: &Theme) {
    let title = if app.cloud.show_courses {
        "本学期教学云课程"
    } else {
        "课程作业 DDL"
    };
    let lines = match &app.cloud.catalogue {
        None => vec![Line::from("无已同步数据，按 r 获取。")],
        Some(value) if app.cloud.show_courses => {
            if value.courses.is_empty() {
                vec![Line::from("本学期暂无教学云课程")]
            } else {
                value
                    .courses
                    .iter()
                    .flat_map(|course| {
                        [
                            Line::styled(
                                course.name.as_deref().unwrap_or("课程名称未标注"),
                                theme.strong_text(),
                            ),
                            Line::from(if course.teacher_names.is_empty() {
                                "教师未标注".to_owned()
                            } else {
                                course.teacher_names.join("、")
                            }),
                            Line::from(""),
                        ]
                    })
                    .collect()
            }
        }
        Some(value) if value.assignments.is_empty() => vec![Line::from("暂无课程作业 DDL")],
        Some(value) => value
            .assignments
            .iter()
            .flat_map(|item| {
                let prefix = if app.cloud.is_unread(item) {
                    "新 · "
                } else {
                    ""
                };
                [
                    Line::styled(format!("{prefix}{}", item.title), theme.strong_text()),
                    Line::from(format!(
                        "{} · {} · {}",
                        item.deadline,
                        item.course_name.as_deref().unwrap_or("课程未标注"),
                        app.cloud.status(item)
                    )),
                    Line::from(""),
                ]
            })
            .collect(),
    };
    let mut source = if app.cloud.automatic_enabled() {
        "北邮教学云 · a 关闭自动刷新".to_owned()
    } else {
        "北邮教学云 · a 开启自动刷新".to_owned()
    };
    if let Some(stamp) = app.cloud.last_success() {
        source.push_str(&format!(" · 上次成功 {stamp}"));
    }
    draw_private_list(
        frame,
        chunks,
        app,
        theme,
        PrivateQueryList {
            title,
            lines,
            error: app.cloud.error.as_deref(),
            has_cache: app.cloud.catalogue.is_some(),
            source: &source,
        },
    )
}

fn draw_exams(frame: &mut Frame, chunks: &[Rect], app: &App, theme: &Theme) {
    let lines = match &app.query_exams {
        None => vec![Line::from("尚未查询考试；按 r 获取学校当前学期安排。")],
        Some(exams) if exams.items.is_empty() => vec![Line::from(if exams.status == "failed" {
            "考试安排获取失败，请按 r 重试。"
        } else {
            "本学期暂无考试安排"
        })],
        Some(exams) => {
            let mut items: Vec<_> = exams.items.iter().collect();
            items.sort_by(|a, b| {
                (a.date.is_empty(), &a.date, &a.start_time, &a.name).cmp(&(
                    b.date.is_empty(),
                    &b.date,
                    &b.start_time,
                    &b.name,
                ))
            });
            items
                .into_iter()
                .flat_map(|exam| {
                    let timed = where_to_study_lib::academic::exam_minutes(
                        &exam.start_time,
                        &exam.end_time,
                    )
                    .is_some();
                    let time = if timed {
                        format!("{}–{}", exam.start_time, exam.end_time)
                    } else {
                        "无时间".into()
                    };
                    let date = if exam.date.is_empty() && timed {
                        "日期待定"
                    } else {
                        &exam.date
                    };
                    let date_time_place = [date, &time, &exam.room]
                        .into_iter()
                        .filter(|value| !value.is_empty())
                        .collect::<Vec<_>>()
                        .join(" · ");
                    let note = where_to_study_lib::academic::exam_arrangement_note(exam);
                    let seat = if exam.seat.is_empty() {
                        String::new()
                    } else {
                        format!("座位 {}", exam.seat)
                    };
                    let detail = [seat.as_str(), note]
                        .into_iter()
                        .filter(|value| !value.is_empty())
                        .collect::<Vec<_>>()
                        .join(" · ");
                    [
                        Line::from(Span::styled(exam.name.as_str(), theme.strong_text())),
                        Line::from(date_time_place),
                        Line::from(detail),
                        Line::from(""),
                    ]
                })
                .collect()
        }
    };
    let source = app.query_exams.as_ref().map_or_else(
        || "来源：学校移动教务；使用教务密码。".to_string(),
        |exams| {
            format!(
                "来源：学校移动教务 · 学期 {}\n更新于 {} · {}{}",
                exams.term_id,
                exams.fetched_at,
                if exams.status == "stale" {
                    "缓存："
                } else {
                    ""
                },
                if matches!(exams.status.as_str(), "stale" | "failed") {
                    exams.message.as_str()
                } else {
                    ""
                }
            )
        },
    );
    draw_private_list(
        frame,
        chunks,
        app,
        theme,
        PrivateQueryList {
            title: "考试查询",
            lines,
            error: app.exam_error.as_deref(),
            has_cache: app.query_exams.is_some(),
            source: &source,
        },
    )
}

fn draw_grades(frame: &mut Frame, chunks: &[Rect], app: &App, theme: &Theme) {
    let controls = format!(
        "{} · {}\nt 学期 · p 记录 · a 全部学期 · r 刷新 · s 设置",
        app.grade_term_label(),
        app.grade_type_label()
    );
    frame.render_widget(
        Paragraph::new(controls).wrap(Wrap { trim: false }).block(
            theme
                .control_block()
                .borders(Borders::ALL)
                .title("学校成绩查询"),
        ),
        chunks[1],
    );
    if let Some(report) = &app.grades {
        let rows = report.items.iter().map(|item| {
            Row::new([
                Cell::from(item.name.as_str()),
                Cell::from(if item.score.is_empty() {
                    "未公布"
                } else {
                    &item.score
                }),
                Cell::from(if item.credits.is_empty() {
                    "未公布"
                } else {
                    &item.credits
                }),
            ])
        });
        let gpa = if report.average_grade_point.is_empty() {
            String::new()
        } else {
            format!(" · 平均学分绩点 {}", report.average_grade_point)
        };
        let table = Table::new(
            rows,
            [
                Constraint::Min(12),
                Constraint::Length(9),
                Constraint::Length(8),
            ],
        )
        .header(Row::new(["课程", "成绩", "学分"]).style(theme.strong_text()))
        .row_highlight_style(theme.primary_selected())
        .block(
            theme
                .card_block()
                .borders(Borders::ALL)
                .title(format!("{} 项成绩{gpa}", report.items.len())),
        );
        let mut state = TableState::default().with_selected(Some(app.grade_cursor));
        frame.render_stateful_widget(table, chunks[2], &mut state);
    } else {
        let text = if app.grades_loading() {
            "正在向学校查询成绩…"
        } else {
            app.grade_error
                .as_deref()
                .unwrap_or("尚未查询成绩；r 查询，s 前往账户设置。")
        };
        frame.render_widget(
            Paragraph::new(text)
                .wrap(Wrap { trim: false })
                .block(theme.card_block().borders(Borders::ALL).title("成绩")),
            chunks[2],
        );
    }
    let detail = app
        .grades
        .as_ref()
        .and_then(|report| report.items.get(app.grade_cursor))
        .map_or_else(
            || {
                if app
                    .grades
                    .as_ref()
                    .is_some_and(|report| report.items.is_empty())
                {
                    "所选学期暂无已公布成绩，按 a 查看全部学期。".into()
                } else {
                    "成绩仅在内存保留；账号或凭据变更后清除。".into()
                }
            },
            |item| {
                format!(
                    "{}\n{}\n{} · {} · {}\n课程代码：{} · 成绩标识：{}",
                    item.name,
                    item.semester_name,
                    item.course_attribute,
                    item.course_nature,
                    item.exam_nature,
                    item.course_code,
                    item.grade_status
                )
            },
        );
    let detail = match &app.grade_error {
        Some(error) if app.grades.is_some() => format!("{error}\n正在显示此前结果。\n{detail}"),
        Some(error) => error.clone(),
        None => detail,
    };
    frame.render_widget(
        Paragraph::new(detail).wrap(Wrap { trim: false }).block(
            theme
                .elevated_block()
                .borders(Borders::ALL)
                .title("成绩详情 · ↑↓ / PgUp PgDn"),
        ),
        chunks[3],
    );
}

fn draw_shuttle(frame: &mut Frame, chunks: &[Rect], app: &App, theme: &Theme) {
    let now = now_in_app_clock();
    let day =
        terminal_holidays::ShuttleDay::on(now.date_naive(), app.holidays.response(now.year()));
    let reference_only = day.reference_only();
    let presentation = app.shuttle.as_ref().map(|response| {
        let mut today = shuttle_at(response, now.with_timezone(&chrono::Utc));
        terminal_holidays::guard_shuttle_status(&mut today, day);
        today
    });
    let summary = match presentation.as_ref() {
        Some(today) if !reference_only => {
            let next = today.next_departure.as_deref().unwrap_or("没有待发班次");
            format!("{} · {} · {}", today.date, today.status, next)
        }
        Some(today) => format!("{} · {}", today.date, today.status),
        None if app.loading => "正在后台获取班车状态与当前生效时刻表…".to_string(),
        None => "尚未加载班车数据，按 r 重试。".to_string(),
    };
    frame.render_widget(
        Paragraph::new(summary)
            .style(theme.strong_text())
            .block(theme.card_block().borders(Borders::ALL).title("今日状态")),
        chunks[1],
    );

    let mut lines = Vec::new();
    if let Some(today) = &presentation {
        if let Some(title) = &today.notice_title {
            lines.push(Line::from(Span::styled(
                format!("生效通知：{title}"),
                theme.strong_text(),
            )));
        }
        for route in &today.routes {
            lines.push(Line::from(Span::styled(
                format!("{} → {} · {}", route.from, route.to, route.period_label),
                theme.primary_text(),
            )));
            if route.departures.is_empty() {
                lines.push(Line::from(if reference_only {
                    "  周表未列出该日班次"
                } else {
                    "  今日无发车安排"
                }));
            }
            for departure in &route.departures {
                let marker = if reference_only {
                    "  时刻参考"
                } else if departure.next {
                    "▶ 下一班"
                } else if departure.departed {
                    "  已发车"
                } else {
                    "  待发车"
                };
                lines.push(Line::from(format!(
                    "  {}  {}×{}  {marker}",
                    departure.time, departure.vehicle, departure.count
                )));
            }
        }
        if today.routes.is_empty() {
            lines.push(Line::from("当前没有处于生效日期范围内的已解析时刻表。"));
        }
        if !today.stops.is_empty() {
            lines.push(Line::from(Span::styled("发车地点", theme.strong_text())));
            for stop in &today.stops {
                lines.push(Line::from(format!("  {}：{}", stop.campus, stop.location)));
            }
        }
        for note in &today.notes {
            lines.push(Line::from(format!("提示：{note}")));
        }
    }
    frame.render_widget(
        Paragraph::new(lines)
            .block(theme.card_block().borders(Borders::ALL).title(
                if presentation.is_some() && reference_only {
                    "班车周表参考（↑↓ / PgUp PgDn 滚动）"
                } else {
                    "当前生效时刻表（↑↓ / PgUp PgDn 滚动）"
                },
            ))
            .scroll((app.query_scroll.min(u16::MAX as usize) as u16, 0))
            .wrap(Wrap { trim: false }),
        chunks[2],
    );

    let source = app.shuttle.as_ref().map_or_else(
        || "第三方来源：where-to-study.cn · 学校班车公开通知".to_string(),
        |response| {
            format!(
                "服务状态：{}{}\n第三方来源：{} · {}\n生成于：{}\n显示数据仅供参考，请以学校实际通知为准。",
                response.status,
                if response.status == "stale" {
                    "（缓存）"
                } else {
                    ""
                },
                response.source.name,
                response.source.page_url,
                response.generated_at
            )
        },
    );
    frame.render_widget(
        Paragraph::new(source)
            .style(theme.muted_text())
            .block(theme.card_block().borders(Borders::ALL).title("来源声明"))
            .wrap(Wrap { trim: false }),
        chunks[3],
    );
}

fn draw_events(frame: &mut Frame, chunks: &[Rect], app: &App, theme: &Theme) {
    let source_label = match app.query_source {
        where_to_study_lib::public_queries::ImportantEventSourceFilter::All => "全部",
        where_to_study_lib::public_queries::ImportantEventSourceFilter::Public => "公开",
        where_to_study_lib::public_queries::ImportantEventSourceFilter::School => "校内",
    };
    let search = if app.query_search_editing {
        format!("输入中：{}█", app.query_search)
    } else if app.query_search.is_empty() {
        "未设置（按 / 输入）".to_string()
    } else {
        app.query_search.clone()
    };
    let filters = format!(
        "搜索 {search} · 类型 {} · 分类 {} · 来源 {source_label} · 已结束 {} · 仅收藏 {}",
        app.query_event_type.as_deref().unwrap_or("全部"),
        app.query_category.as_deref().unwrap_or("全部"),
        if app.query_include_ended {
            "显示"
        } else {
            "隐藏"
        },
        if app.query_favorites_only {
            "是"
        } else {
            "否"
        },
    );
    frame.render_widget(
        Paragraph::new(filters)
            .block(
                theme
                    .control_block()
                    .borders(Borders::ALL)
                    .title("/ 搜索 · x 清空 · t 类型 · c 真实分类 · p 来源 · e 已结束 · v 仅收藏"),
            )
            .wrap(Wrap { trim: false }),
        chunks[1],
    );

    let visible = app.visible_query_events();
    let take = chunks[2].height.saturating_sub(2) as usize;
    let lines: Vec<Line> = visible
        .iter()
        .enumerate()
        .skip(app.query_scroll)
        .take(take.max(1))
        .map(|(index, item)| {
            let selected = index == app.query_event_cursor;
            let favorite = if app.is_favorite(item) { "★" } else { "☆" };
            let source = if item.source_type == "school_notice" {
                "校内"
            } else {
                "公开"
            };
            let deadline = item.primary_deadline.replace('T', " ");
            let deadline = deadline.get(..16).unwrap_or(&deadline);
            let content = format!(
                "{} {favorite} {deadline} [{source}/{}] {}",
                if selected { "▶" } else { " " },
                event_type_label(&item.event_type),
                item.name
            );
            if selected {
                Line::from(content).style(theme.primary_selected().add_modifier(Modifier::BOLD))
            } else {
                Line::from(content)
            }
        })
        .collect();
    let title = if app.important_events.is_none() && app.favorite_events.is_empty() {
        "重要事件（后台加载中；r 重试）".to_string()
    } else {
        format!(
            "重要事件 {} 项 · DDL 升序（↑↓ / PgUp PgDn · f 收藏）",
            visible.len()
        )
    };
    frame.render_widget(
        Paragraph::new(if lines.is_empty() {
            vec![Line::from("没有符合当前筛选条件的事件。")]
        } else {
            lines
        })
        .block(theme.card_block().borders(Borders::ALL).title(title)),
        chunks[2],
    );

    let detail = app.selected_query_event().map_or_else(
        || {
            let source = app
                .important_events
                .as_ref()
                .map(|response| response.source.as_str())
                .unwrap_or("本地收藏快照");
            format!(
                "第三方来源：{source}\n收藏保存在本地，即使远程条目消失仍可查看。\n显示数据仅供参考，请以实际情况为准。"
            )
        },
        |item| {
            format!(
                "{} · {}\n分类：{}\n主办/来源：{}\n{}\nfavorite_key：{}",
                item.deadline_label.as_deref().unwrap_or("DDL"),
                item.primary_deadline,
                if item.categories.is_empty() {
                    "未分类".to_string()
                } else {
                    item.categories.join(" / ")
                },
                item.organizer
                    .as_deref()
                    .or(item.source_name.as_deref())
                    .unwrap_or("未标注"),
                item.description
                    .as_deref()
                    .or(item.notes.as_deref())
                    .or(item.official_url.as_deref())
                    .unwrap_or("无补充说明"),
                where_to_study_lib::public_queries::favorite_key(&item)
            )
        },
    );
    frame.render_widget(
        Paragraph::new(detail)
            .style(theme.muted_text())
            .block(
                theme
                    .elevated_block()
                    .borders(Borders::ALL)
                    .title("详情与来源"),
            )
            .wrap(Wrap { trim: false }),
        chunks[3],
    );
}

fn event_type_label(event_type: &str) -> &str {
    match event_type {
        "competition" => "竞赛",
        "conference" => "会议",
        "journal_special_issue" => "期刊专题",
        "hackathon" => "黑客松",
        "summer_camp" => "夏令营",
        "pre_admission" => "预推免",
        _ => event_type,
    }
}

#[cfg(test)]
mod tests {
    use ratatui::backend::TestBackend;
    use ratatui::Terminal;

    use super::*;

    fn rendered_text(app: &mut App) -> String {
        rendered_text_at_size(app, 120, 32)
    }

    fn rendered_text_at_size(app: &mut App, width: u16, height: u16) -> String {
        let backend = TestBackend::new(width, height);
        let mut terminal = Terminal::new(backend).unwrap();
        terminal
            .draw(|frame| draw(frame, frame.area(), app, &crate::theme::LIGHT))
            .unwrap();
        terminal
            .backend()
            .buffer()
            .content()
            .iter()
            .map(|cell| cell.symbol())
            .collect::<String>()
            .replace(' ', "")
    }

    #[test]
    fn grade_query_renders_zero_text_grades_and_narrow_terminal_controls() {
        use where_to_study_lib::academic::{GradeItem, GradeReport};
        let mut app = App::new(false);
        app.query_section = QuerySection::Grades;
        app.grade_term = Some(String::new());
        app.grades = Some(GradeReport {
            items: vec![
                GradeItem {
                    name: "合成零分".into(),
                    score: "0".into(),
                    credits: "0".into(),
                    ..Default::default()
                },
                GradeItem {
                    name: "合成文字".into(),
                    score: "优秀".into(),
                    ..Default::default()
                },
            ],
            ..Default::default()
        });
        let wide = rendered_text(&mut app);
        assert!(wide.contains("成绩查询"));
        assert!(wide.contains("合成零分"));
        assert!(wide.contains("优秀"));
        assert!(!wide.contains("平均学分绩点"));
        for (width, height) in [(40, 22), (80, 24), (120, 32)] {
            let text = rendered_text_at_size(&mut app, width, height);
            assert!(text.contains("成绩"));
            assert!(text.contains("全部学期"));
            assert!(text.contains("合成零分"));
        }
        app.grade_error = Some("合成查询失败".into());
        assert!(rendered_text(&mut app).contains("正在显示此前结果"));
    }

    #[test]
    fn primary_query_tab_renders_the_shuttle_and_event_switch_at_the_top() {
        let mut app = App::new(false);
        app.selected_tab_index = 4;
        app.query_section = QuerySection::Shuttle;
        let text = rendered_text(&mut app);
        assert!(text.contains("查询"));
        assert!(text.contains("班车查询"));
        assert!(text.contains("重要事件查询"));
        assert!(text.contains("当前生效时刻表"));
    }

    #[test]
    fn shuttle_table_keeps_reference_departures_on_holidays_and_unknown_days() {
        use std::time::Instant;
        use where_to_study_lib::models::{HolidayItem, HolidaysResponse};

        let mut app = App::new(false);
        let today = now_in_app_clock().date_naive();
        let weekday = [
            "monday",
            "tuesday",
            "wednesday",
            "thursday",
            "friday",
            "saturday",
            "sunday",
        ][today.weekday().num_days_from_monday() as usize];
        app.shuttle = Some(serde_json::from_value(serde_json::json!({
            "schema_version": "1.0", "generated_at": "", "status": "healthy",
            "source": {"name": "合成班车", "page_url": ""},
            "stats": {"notices": 1, "images": 0, "parsed_schedules": 1, "needs_review": 0},
            "items": [{
                "id": "fixture", "title": "班车周表", "published_at": today.to_string(),
                "source_url": "", "parse_status": "parsed",
                "schedules": [{
                    "period": {"label": "学期", "start_date": today.to_string()},
                    "from": "西土城", "to": "沙河", "parse_status": "parsed",
                    "parse_confidence": 1.0, "parse_engine": "fixture",
                    "rows": [{"departure_time": "08:00", "services": {(weekday): {"vehicle": "大巴", "count": 1}}}]
                }]
            }]
        })).unwrap());
        for (kind, message) in [(None, "班车运行状态待确认"), (Some("holiday"), "今日放假")]
        {
            if let Some(kind) = kind {
                let now = Instant::now();
                assert!(app.holidays.start(today.year(), now, true));
                app.holidays.finish(
                    today.year(),
                    Some(HolidaysResponse {
                        year: today.year(),
                        source: "合成数据".into(),
                        fetched_at: String::new(),
                        items: vec![HolidayItem {
                            date: today.to_string(),
                            name: "合成假日".into(),
                            kind: kind.into(),
                        }],
                    }),
                    now,
                );
            }
            let text = rendered_text(&mut app);
            assert!(text.contains(message), "{text}");
            assert!(
                text.contains("08:00") && text.contains("时刻参考"),
                "{text}"
            );
            for marker in ["下一班", "待发车", "已发车", "没有待发班次"] {
                assert!(!text.contains(marker), "{text}");
            }
        }
    }

    #[test]
    fn primary_query_tab_renders_event_search_and_filter_controls() {
        let mut app = App::new(false);
        app.selected_tab_index = 4;
        app.query_section = QuerySection::Events;
        let text = rendered_text(&mut app);
        assert!(text.contains("查询"));
        assert!(text.contains("真实分类"));
        assert!(text.contains("仅收藏"));
        assert!(text.contains("详情与来源"));
    }

    #[test]
    fn assignment_query_preserves_deadline_and_hides_failed_status_at_narrow_widths() {
        let mut app = App::new(false);
        app.query_section = QuerySection::Assignments;
        use crate::cloud_sync::sample_catalogue;
        let mut catalogue =
            sample_catalogue(vec![where_to_study_lib::models::AssignmentDeadlineItem {
                course_id: None,
                id: "synthetic".into(),
                title: "合成作业".into(),
                course_name: Some("合成课程".into()),
                deadline: "2026-09-20 18:00:00".into(),
                status: Some("未提交".into()),
            }]);
        catalogue
            .courses
            .push(where_to_study_lib::assignments::CourseRef {
                id: "course".into(),
                name: Some("教学云示例".into()),
                teacher_names: vec!["示例老师".into()],
                url: String::new(),
            });
        app.cloud.catalogue = Some(catalogue);
        for (width, height) in [(40, 22), (80, 24), (120, 32)] {
            let text = rendered_text_at_size(&mut app, width, height);
            assert!(text.contains("合成作业"));
            assert!(text.contains("合成课程"));
            assert!(text.contains("2026-09-20"));
            assert!(text.contains("未提交"));
        }
        app.cloud.show_courses = true;
        assert!(rendered_text(&mut app).contains("教学云示例"));
        app.cloud.show_courses = false;
        app.cloud.apply(
            Err(where_to_study_lib::error::ServiceError::new("offline")),
            std::time::Instant::now(),
        );
        let failed = rendered_text(&mut app);
        assert!(failed.contains("教学云更新失败"));
        assert!(failed.contains("合成作业"));
        assert!(failed.contains("状态待更新"));
        assert!(!failed.contains("未提交"));
        app.cloud.catalogue = Some(sample_catalogue(vec![]));
        assert!(rendered_text(&mut app).contains("暂无课程作业DDL"));
    }

    #[test]
    fn exam_query_keeps_undated_and_exact_time_records() {
        use where_to_study_lib::academic::{ExamArrangement, ExamSchedule};
        let mut app = App::new(false);
        app.query_section = QuerySection::Exams;
        app.query_exams = Some(ExamSchedule {
            term_id: "2026-2027-1".into(),
            status: "fresh".into(),
            message: "部分考试时间待定".into(),
            items: vec![
                ExamArrangement {
                    name: "待定考试".into(),
                    time_text: "具体安排待公布".into(),
                    ..Default::default()
                },
                ExamArrangement {
                    name: "精确时间考试".into(),
                    date: "2026-09-20".into(),
                    start_time: "10:07".into(),
                    end_time: "11:43".into(),
                    time_text: "2026-09-20 10:07-11:43 · 具体地点待公布".into(),
                    ..Default::default()
                },
                ExamArrangement {
                    name: "仅日期考试".into(),
                    date: "2026-09-21".into(),
                    time_text: "2026-09-21 时间待定 · 另行通知".into(),
                    ..Default::default()
                },
                ExamArrangement {
                    name: "仅时间考试".into(),
                    start_time: "12:00".into(),
                    end_time: "14:00".into(),
                    time_text: "12:00-14:00".into(),
                    ..Default::default()
                },
            ],
            ..Default::default()
        });
        let text = rendered_text(&mut app);
        assert!(text.contains("日期待定·12:00–14:00"));
        assert!(!text.contains("日期待定·无时间"));
        assert!(text.contains("无时间"));
        assert!(text.contains("具体安排待公布"));
        assert!(!text.contains("部分考试时间待定"));
        assert!(text.contains("2026-09-21·无时间"));
        assert_eq!(text.matches("2026-09-20").count(), 1);
        assert_eq!(text.matches("2026-09-21").count(), 1);
        assert!(text.contains("具体地点待公布"));
        assert!(text.contains("另行通知"));
        assert!(!text.contains("时间待定"));
        assert!(!text.contains("10:07-11:43"));
        assert!(!text.contains("12:00-14:00"));
        assert!(!text.contains('~'));
        assert!(text.contains("10:07–11:43"));
        assert!(text.contains("2026-2027-1"));
    }

    #[test]
    fn campus_queries_render_reference_hours_room_sources_and_empty_states() {
        use where_to_study_lib::campus_info::{
            CampusServiceHours, ClassroomForecast, ForecastRoom, ServiceEntry, ServicePeriod,
            ServiceSource, ServiceState, ServiceStatus,
        };
        let mut app = App::new(false);
        app.query_section = QuerySection::ServiceHours;
        app.campus_queries.service.result = Some(CampusServiceHours {
            campus: "西土城".into(),
            today: "2026-12-14".into(),
            date: "2026-12-14".into(),
            time: "12:30".into(),
            server_time: String::new(),
            checked_at: "2026-12-14T03:00:00Z".into(),
            published: String::new(),
            source: String::new(),
            model: String::new(),
            notices_url: String::new(),
            calendar_url: String::new(),
            image_url: String::new(),
            declared: 1,
            count_matches: true,
            warning: None,
            notices: Vec::new(),
            entries: vec![ServiceEntry {
                category: "食堂".into(),
                group: "测试食堂".into(),
                place: "测试食堂".into(),
                room: "测试餐厅".into(),
                location: None,
                aliases: None,
                periods: vec![ServicePeriod {
                    start: "11:00".into(),
                    end: "13:00".into(),
                    meal: Some("午餐".into()),
                }],
                hours: Vec::new(),
                weekdays_only: false,
                reference: false,
                self_service: false,
                source: ServiceSource {
                    label: "测试来源".into(),
                    url: None,
                },
                note: None,
                status: ServiceStatus {
                    state: ServiceState::Open,
                    label: "供餐中".into(),
                    next: None,
                },
            }],
        });
        let text = rendered_text_at_size(&mut app, 60, 24);
        assert!(text.contains("仅供参考"));
        assert!(text.contains("测试餐厅"));
        assert!(text.contains("11:00–13:00"));
        app.campus_queries.service.search = "不可匹配".into();
        assert!(rendered_text(&mut app).contains("暂无符合条件"));

        app.query_section = QuerySection::Forecast;
        let mut samples = [0; 14];
        samples[2] = 2;
        app.campus_queries.forecast.result = Some(ClassroomForecast {
            today: "2026-12-14".into(),
            date: "2026-12-14".into(),
            campus_name: "西土城".into(),
            is_holiday: false,
            observed_at: Some("2026-12-14T08:36:41+08:00".into()),
            observed_slots: vec![0],
            sample_dates: vec!["2026-12-01".into(), "2026-12-08".into()],
            lookback_weeks: 8,
            rooms: vec![ForecastRoom {
                building: "教1".into(),
                room: "测试101".into(),
                size: Some(60),
                available_slots: vec![0, 2],
                unavailable_slots: Vec::new(),
                predicted_slots: (1..14).collect(),
                sample_count_by_slot: samples,
                free_count_by_slot: samples,
            }],
        });
        let text = rendered_text_at_size(&mut app, 60, 24);
        assert!(text.contains("[教1]"));
        assert!(text.contains("测试101·60座·真实数据/推测"));
        for hidden in [
            "08:00",
            "09:50",
            "08:36:41",
            "2026-12-08",
            "2/2",
            "历史样本",
            "平票",
        ] {
            assert!(!text.contains(hidden), "{hidden}");
        }
        app.campus_queries.slot = Some(3);
        let text = rendered_text(&mut app);
        assert!(text.contains("状态未知"));
        assert!(text.contains("暂无可确认空闲的教室"));
        let room = &mut app.campus_queries.forecast.result.as_mut().unwrap().rooms[0];
        room.sample_count_by_slot[3] = 2;
        room.free_count_by_slot[3] = 1;
        let text = rendered_text(&mut app);
        assert!(text.contains("状态未知"));
        assert!(!text.contains("平票"));
        let room = &mut app.campus_queries.forecast.result.as_mut().unwrap().rooms[0];
        room.free_count_by_slot[3] = 0;
        room.unavailable_slots.push(3);
        assert!(rendered_text(&mut app).contains("暂无符合筛选条件"));
        let forecast = app.campus_queries.forecast.result.as_mut().unwrap();
        forecast.rooms.clear();
        forecast.sample_dates.clear();
        let text = rendered_text(&mut app);
        assert!(!text.contains("状态未知"));
        assert!(text.contains("暂无教室数据"));
    }
}
