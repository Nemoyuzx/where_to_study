use ratatui::layout::{Constraint, Direction, Layout, Rect};
use ratatui::widgets::{Borders, List, ListItem, Paragraph, Wrap};
use ratatui::Frame;
use where_to_study_lib::config::today_in_app_tz;

use crate::app::App;
use crate::theme::Theme;

pub fn draw(frame: &mut Frame, area: Rect, app: &mut App, theme: &Theme) {
    let today = today_in_app_tz();
    let has_today = app.planner_classrooms_on(today).is_some();
    let loading = app.planner_classrooms_loading(today);
    let chunks = Layout::default()
        .direction(Direction::Horizontal)
        .constraints([Constraint::Length(44), Constraint::Min(20)])
        .split(area);

    // Left: filters
    let filter_chunks = Layout::default()
        .direction(Direction::Vertical)
        .constraints([
            Constraint::Length(5),
            Constraint::Min(6),
            Constraint::Length(4),
        ])
        .split(chunks[0]);

    // Campus selector
    let campus_items = [
        ListItem::new(format!(
            "{} 西土城",
            if app.campus_id == "01" { "●" } else { "○" }
        )),
        ListItem::new(format!(
            "{} 沙河",
            if app.campus_id == "04" { "●" } else { "○" }
        )),
    ];
    let campus_list = List::new(campus_items).block(
        theme
            .card_block()
            .borders(Borders::ALL)
            .title("校区（←→切换）"),
    );

    frame.render_widget(campus_list, filter_chunks[0]);

    // Buildings
    let visible_building_rows = filter_chunks[1].height.saturating_sub(2) as usize;
    let building_start = app
        .building_cursor
        .saturating_sub(visible_building_rows.saturating_sub(1));
    let building_items: Vec<ListItem> = if !has_today || app.available_buildings.is_empty() {
        vec![ListItem::new(if loading && !has_today {
            "（正在查询当前校区）"
        } else {
            "（获取空教室后显示教学楼）"
        })
        .style(theme.muted_text())]
    } else {
        app.available_buildings
            .iter()
            .enumerate()
            .skip(building_start)
            .take(visible_building_rows)
            .map(|(index, building)| {
                let selected = app.selected_buildings.contains(building);
                ListItem::new(format!(
                    "{} {} {}",
                    if index == app.building_cursor {
                        "▶"
                    } else {
                        " "
                    },
                    if selected { "☑" } else { "☐" },
                    building
                ))
                .style(if index == app.building_cursor || selected {
                    theme.primary_text()
                } else {
                    theme.muted_text()
                })
            })
            .collect()
    };
    let building_list = List::new(building_items).block(
        theme
            .card_block()
            .borders(Borders::ALL)
            .title("教学楼（↑↓移动 · 空格切换）"),
    );

    frame.render_widget(building_list, filter_chunks[1]);

    // Slots summary
    let slots_text = if app.all_slots_selected {
        "全部节次".to_string()
    } else {
        let labels: Vec<String> = app
            .selected_slots
            .iter()
            .map(|slot| (slot + 1).to_string())
            .collect();
        format!("节次：{}", labels.join(","))
    };
    let slots_para = Paragraph::new(format!(
        "{slots_text}
[1-9,0,-,=,[,]] 第1-14节 · [a] 全选 · [c] 清空"
    ))
    .block(theme.card_block().borders(Borders::ALL).title("节次筛选"))
    .wrap(Wrap { trim: false });

    frame.render_widget(slots_para, filter_chunks[2]);

    // Right: results
    let rooms = app.matching_rooms(today);
    let room_count = if has_today {
        rooms.len().to_string()
    } else {
        "—".into()
    };
    let mut items = vec![];
    if let Some(campus) = app.planner_classrooms_on(today) {
        let source = if campus.provider == "sjd" {
            "移动教务"
        } else {
            campus.provider.as_str()
        };
        items.push(ListItem::new(format!("来源：{source}")).style(theme.muted_text()));
        items.push(ListItem::new(format!("采集：{}", campus.fetched_at)).style(theme.muted_text()));
    }
    if loading {
        items.push(ListItem::new("正在获取当前校区空教室…").style(theme.muted_text()));
    }
    if let Some(error) = app.planner_classroom_error(today) {
        let message = if has_today {
            format!("刷新失败，显示上次成功的缓存：{error}")
        } else {
            format!("当前校区查询失败：{error}")
        };
        items.push(ListItem::new(message).style(theme.danger_text()));
    }
    let status_count = items.len();
    if rooms.is_empty() {
        if !loading || has_today {
            items.push(
                ListItem::new(if has_today {
                    "没有匹配的空教室。"
                } else if app.credentials_saved {
                    "按 r 查询今天的空教室。"
                } else {
                    "尚未获取空教室数据。请先登录并获取。"
                })
                .style(theme.muted_text()),
            );
        }
    } else {
        let mut current_building = String::new();
        for room in rooms {
            if room.building != current_building {
                current_building = room.building.clone();
                items
                    .push(ListItem::new(format!("[{}]", room.building)).style(theme.strong_text()));
            }
            let size = room
                .size
                .map(|s| format!("{s}座"))
                .unwrap_or_else(|| "座位未知".to_string());
            let slots: Vec<String> = room
                .available_slots
                .iter()
                .map(|slot| (slot + 1).to_string())
                .collect();
            items.push(ListItem::new(format!(
                "  {} · {} · 空闲节次: {}",
                room.room,
                size,
                slots.join(",")
            )));
        }
    }
    // Keep the selected campus source and progress visible while scrolling rooms.
    let room_items = items.split_off(status_count);
    let max_scroll = room_items.len().saturating_sub(1);
    if app.room_scroll > max_scroll {
        app.room_scroll = max_scroll;
    }
    let results_list = List::new(
        items
            .into_iter()
            .chain(room_items.into_iter().skip(app.room_scroll)),
    )
    .block(
        theme
            .card_block()
            .borders(Borders::ALL)
            .title(format!("空教室结果（{room_count} 间 · PgUp/PgDn 滚动）")),
    );

    frame.render_widget(results_list, chunks[1]);
}
