pub mod calendar;
mod campus;
pub mod home;
pub mod planner;
pub mod query;
pub mod schedule;
pub mod settings;
pub mod theme_editor;

use chrono::Datelike;
use ratatui::layout::{Constraint, Direction, Layout};
use ratatui::style::{Modifier, Style};
use ratatui::text::{Line, Span};
use ratatui::widgets::Wrap;
use ratatui::widgets::{Block, Borders, Paragraph, Tabs};
use ratatui::Frame;
use where_to_study_lib::config::today_in_app_tz;

use crate::app::{App, TAB_LABELS};
use crate::theme::Theme;

pub fn draw(frame: &mut Frame, app: &mut App, theme: &Theme) {
    if let Some(panel) = &mut app.daily_panel {
        panel.draw(frame, theme);
        return;
    }
    let area = frame.area();
    if let Some(editor) = &app.theme_editor {
        theme_editor::draw(frame, area, editor, theme);
        return;
    }
    if app.course_manager.is_some() {
        crate::course_manager::draw(frame, area, app, theme);
        return;
    }
    if app.color_theme.preset != "default" {
        frame.render_widget(
            Block::default().style(Style::default().bg(theme.background).fg(theme.text)),
            area,
        );
    }
    if let Some(panel) = &app.personal_activity_panel {
        panel.draw(frame, area, app, theme);
        return;
    }
    if let Some(mut panel) = app.sharing_panel.take() {
        panel.draw(frame, app, theme);
        app.sharing_panel = Some(panel);
        return;
    }

    let chunks = Layout::default()
        .direction(Direction::Vertical)
        .constraints([
            Constraint::Length(3),
            Constraint::Min(0),
            Constraint::Length(3),
            Constraint::Length(1),
        ])
        .split(area);

    // Tab bar
    let titles: Vec<Line> = TAB_LABELS
        .iter()
        .enumerate()
        .map(|(index, label)| {
            if index == app.selected_tab_index {
                Line::from(format!("● {label}"))
            } else {
                Line::from(format!("  {label}"))
            }
        })
        .collect();
    let tabs = Tabs::new(titles)
        .select(app.selected_tab_index)
        .highlight_style(
            Style::default()
                .fg(theme.primary)
                .add_modifier(Modifier::BOLD),
        )
        .block(
            theme
                .control_block()
                .borders(Borders::ALL)
                .title("Where To Study"),
        );
    frame.render_widget(tabs, chunks[0]);

    // Content area
    let content_area = chunks[1];
    match app.selected_tab_index {
        0 => home::draw(frame, content_area, app, theme),
        1 => schedule::draw(frame, content_area, app, theme),
        2 => planner::draw(frame, content_area, app, theme),
        3 => calendar::draw(frame, content_area, app, theme),
        4 => query::draw(frame, content_area, app, theme),
        _ => settings::draw(frame, content_area, app, theme),
    }

    // Status bar
    let status = status_line(app);
    let status_style = if app.error_message.is_some() {
        theme.danger_text()
    } else {
        theme.muted_text()
    };
    let status_bar = Paragraph::new(status)
        .style(status_style)
        .block(Block::default().borders(Borders::NONE))
        .wrap(Wrap { trim: false });
    frame.render_widget(status_bar, chunks[2]);

    // Key hint bar
    let hint = if app.selected_tab_index == 4
        && app.query_section == crate::app::QuerySection::Grades
    {
        "←/→ 切换查询 · t 学期 · p 记录 · a 全部学期 · r 刷新 · ↑↓ 浏览 · s 账户设置"
    } else if app.selected_tab_index == 4
        && app.query_section == crate::app::QuerySection::Assignments
    {
        "r 刷新 · c 课程／作业 · a 自动 · n 已读 · ↑↓ 浏览"
    } else if app.selected_tab_index == 4 && app.query_section == crate::app::QuerySection::Exams {
        "←/→ 切换查询 · r 刷新 · ↑↓ / PgUp PgDn 浏览 · s 账户设置 · Tab/1-6 切换页面"
    } else if app.selected_tab_index == 4 && app.query_section.is_campus() {
        "←/→ 切换查询 · r 查询 · ↑↓ 滚动 · Tab 切页 · q 退出"
    } else if app.selected_tab_index == 4 {
        "←/→ 切换班车/事件/成绩/考试/作业 · r 刷新 · ↑↓ 浏览 · 事件：/ 搜索 t 类型 c 分类 p 来源 e 已结束 f 收藏"
    } else if app.selected_tab_index == 2 {
        "Tab/Shift+Tab 或 Alt+1–6 切页 · r 刷新 · q 退出"
    } else {
        "Tab 切页 · r 刷新 · w 天气/黄历 · m 管理课程 · q 退出"
    };
    let hint_bar = Paragraph::new(Span::styled(hint, theme.muted_text()));
    frame.render_widget(hint_bar, chunks[3]);
}

fn status_line(app: &App) -> String {
    let mut parts: Vec<String> = Vec::new();
    if app.cloud.unread_count() > 0 {
        parts.push(format!(
            "发现 {} 项新作业 · 查询「作业」查看",
            app.cloud.unread_count()
        ));
    }
    if let Some(error) = &app.error_message {
        parts.push(format!("错误：{error}"));
    } else if let Some(status) = &app.status_message {
        parts.push(status.clone());
    }
    if app.loading {
        parts.push("加载中…".to_string());
    }
    let date = crate::date_today_label();
    let week = app
        .current_week()
        .map(|week| {
            format!(
                "公历第 {} 周 · 教学第 {week} 周",
                today_in_app_tz().iso_week().week()
            )
        })
        .unwrap_or_default();
    parts.push(format!("{date} {week}"));
    if parts.is_empty() {
        "就绪".to_string()
    } else {
        parts.join("  ·  ")
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::color_theme::{channels, contrast, ColorTheme};
    use ratatui::{backend::TestBackend, Terminal};

    #[test]
    fn exam_summary_stays_out_of_the_shared_status_bar() {
        use where_to_study_lib::academic::ExamSchedule;
        use where_to_study_lib::models::ScheduleResponse;

        let mut app = App::new(false);
        for state in ["fresh", "stale", "failed"] {
            app.schedule = Some(ScheduleResponse {
                exam_schedule: Some(ExamSchedule {
                    status: state.into(),
                    message: "部分考试时间待定".into(),
                    ..Default::default()
                }),
                ..Default::default()
            });
            for page in 0..6 {
                app.selected_tab_index = page;
                assert!(!status_line(&app).contains("考试"));
            }
        }
    }

    #[test]
    fn teaching_cloud_deadlines_survive_failure_but_their_status_does_not() {
        use where_to_study_lib::error::ServiceError;
        use where_to_study_lib::models::AssignmentDeadlineItem;

        let mut app = App::new(false);
        let today = today_in_app_tz();
        let assignment = AssignmentDeadlineItem {
            course_id: Some("class".into()),
            id: "deadline".into(),
            title: "合成截止".into(),
            course_name: Some("合成课程".into()),
            deadline: format!("{today} 23:55:00"),
            status: Some("已批改".into()),
        };
        app.cloud.catalogue = Some(crate::cloud_sync::sample_catalogue(vec![assignment]));
        let render = |app: &mut App| {
            let mut terminal = Terminal::new(TestBackend::new(100, 25)).unwrap();
            terminal
                .draw(|frame| draw(frame, app, &crate::theme::LIGHT))
                .unwrap();
            terminal
                .backend()
                .buffer()
                .content()
                .iter()
                .map(|cell| cell.symbol())
                .collect::<String>()
                .replace(' ', "")
        };
        for page in [0, 1, 3] {
            app.selected_tab_index = page;
            let visible = render(&mut app);
            assert!(visible.contains("合成截止"), "page {page}: {visible}");
            assert!(visible.contains("已批改"), "page {page}: {visible}");
            if page == 3 {
                assert!(visible.contains("作1"));
            }
        }
        app.cloud
            .apply(Err(ServiceError::new("offline")), std::time::Instant::now());
        for page in [0, 1, 3] {
            app.selected_tab_index = page;
            let failed = render(&mut app);
            assert!(failed.contains("教学云更新失败"));
            assert!(failed.contains("上次成功"));
            assert!(failed.contains("合成截止"));
            assert!(!failed.contains("已批改"));
        }
    }

    #[test]
    fn all_real_pages_render_themed_canvas_cards_navigation_and_borders() {
        for dark in [false, true] {
            for preset in ["ocean", "violet", "amber", "rose", "custom"] {
                for page in 0..6 {
                    let mut app = App::new(dark);
                    app.selected_tab_index = page;
                    app.color_theme = ColorTheme {
                        preset: preset.into(),
                        primary: "#FFFFFF".into(),
                        ..ColorTheme::default()
                    };
                    let theme = crate::current_theme(&app);
                    let mut terminal = Terminal::new(TestBackend::new(100, 30)).unwrap();
                    terminal
                        .draw(|frame| draw(frame, &mut app, &theme))
                        .unwrap();
                    let cells = terminal.backend().buffer().content();
                    for surface in [theme.background, theme.surface, theme.surface_variant] {
                        assert!(
                            cells.iter().any(|cell| cell.bg == surface),
                            "missing {surface:?} on page {page}, {preset}, dark={dark}"
                        );
                    }
                    assert!(cells
                        .iter()
                        .any(|cell| cell.symbol() == "┌" && cell.fg == theme.border));
                    for cell in cells.iter().filter(|cell| {
                        cell.fg == theme.text
                            || cell.fg == theme.text_muted
                            || cell.fg == theme.primary
                    }) {
                        if [
                            theme.background,
                            theme.surface,
                            theme.surface_variant,
                            theme.elevated,
                        ]
                        .contains(&cell.bg)
                        {
                            assert!(contrast(channels(cell.fg), channels(cell.bg)) >= 4.5);
                        }
                    }
                }
            }
        }
    }

    #[test]
    fn default_keeps_terminal_surface_behavior_and_unfocused_inputs_use_theme_controls() {
        for custom in [false, true] {
            let mut app = App::new(false);
            app.selected_tab_index = 5;
            app.login_account = "theme-input".into();
            if custom {
                app.color_theme.preset = "rose".into();
            }
            let theme = crate::current_theme(&app);
            let mut terminal = Terminal::new(TestBackend::new(100, 30)).unwrap();
            terminal
                .draw(|frame| draw(frame, &mut app, &theme))
                .unwrap();
            let buffer = terminal.backend().buffer();
            if custom {
                assert_eq!(buffer[(14, 4)].bg, theme.surface_variant);
                assert_eq!(buffer[(0, 0)].bg, theme.surface_variant);
            } else {
                assert_eq!(buffer[(0, 0)].bg, ratatui::style::Color::Reset);
                assert_eq!(buffer[(14, 4)].bg, ratatui::style::Color::Reset);
            }
        }
    }
}
