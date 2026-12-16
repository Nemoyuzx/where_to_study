use ratatui::layout::{Constraint, Direction, Layout, Rect};
use ratatui::widgets::{Borders, List, ListItem, Paragraph, Wrap};
use ratatui::Frame;

use crate::app::App;
use crate::theme::Theme;

pub fn draw(frame: &mut Frame, area: Rect, app: &mut App, theme: &Theme) {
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
            Constraint::Length(6),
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
    let building_items: Vec<ListItem> = if app.available_buildings.is_empty() {
        vec![ListItem::new("（获取空教室后显示教学楼）").style(theme.muted_text())]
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
    let first_slot = app.planner_first_slot();
    let slots_text = if app.all_slots_selected && app.planner_skip_past {
        "全部未结束节次".to_string()
    } else if app.all_slots_selected {
        "全部节次".to_string()
    } else {
        let labels: Vec<String> = app
            .selected_slots
            .iter()
            .filter(|&&slot| slot >= first_slot)
            .map(|slot| (slot + 1).to_string())
            .collect();
        format!("节次：{}", labels.join(","))
    };
    let past_label = if app.planner_skip_past { "开" } else { "关" };
    let slots_para = Paragraph::new(format!(
        "{slots_text}
[1-9,0,-,=,[,]] 第1-14节 · [a] 全选 · [c] 清空
[p] 排除已过节次（{past_label}）"
    ))
    .block(theme.card_block().borders(Borders::ALL).title("节次筛选"))
    .wrap(Wrap { trim: false });

    frame.render_widget(slots_para, filter_chunks[2]);

    // Right: results
    let rooms = app.matching_rooms(first_slot);
    let room_count = rooms.len();
    let mut items = vec![];
    if rooms.is_empty() {
        items.push(
            ListItem::new(if app.classrooms.is_some() {
                "没有匹配的空教室。"
            } else {
                "按 r 查询今天的空教室，无需登录。"
            })
            .style(theme.muted_text()),
        );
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
                .filter(|&&slot| slot >= first_slot)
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
    let max_scroll = items.len().saturating_sub(1);
    if app.room_scroll > max_scroll {
        app.room_scroll = max_scroll;
    }
    let results_list = List::new(items.into_iter().skip(app.room_scroll)).block(
        theme
            .card_block()
            .borders(Borders::ALL)
            .title(format!("空教室结果（{room_count} 间 · PgUp/PgDn 滚动）")),
    );

    frame.render_widget(results_list, chunks[1]);
}

#[cfg(test)]
mod tests {
    use super::*;
    use ratatui::{backend::TestBackend, Terminal};

    #[test]
    fn planner_offers_today_lookup_before_login() {
        let mut app = App::new(false);
        let mut terminal = Terminal::new(TestBackend::new(100, 24)).unwrap();
        terminal
            .draw(|frame| draw(frame, frame.area(), &mut app, &crate::theme::LIGHT))
            .unwrap();
        let content: String = terminal
            .backend()
            .buffer()
            .content()
            .iter()
            .map(|cell| cell.symbol())
            .collect();
        assert!(content
            .replace(' ', "")
            .contains("按r查询今天的空教室，无需登录。"));
    }
}
