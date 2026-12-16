use crossterm::event::{KeyCode, KeyEvent};
use ratatui::layout::{Constraint, Layout};
use ratatui::style::Style;
use ratatui::text::Line;
use ratatui::widgets::{Borders, Paragraph};
use ratatui::Frame;
use where_to_study_lib::error::ServiceResult;
use where_to_study_lib::qm_snapshot::{self, QmSnapshot};

use crate::theme::Theme;

pub struct QmPanel {
    snapshot: ServiceResult<QmSnapshot>,
    include_other: bool,
    scroll: usize,
    max_scroll: usize,
    page_size: usize,
}

impl QmPanel {
    pub fn load() -> Self {
        Self {
            snapshot: qm_snapshot::load(),
            include_other: false,
            scroll: 0,
            max_scroll: 0,
            page_size: 1,
        }
    }

    pub fn key(&mut self, key: KeyEvent) -> bool {
        if !key.modifiers.is_empty() {
            return true;
        }
        match key.code {
            KeyCode::Esc => return false,
            KeyCode::Char('o') => {
                self.include_other = !self.include_other;
                self.scroll = 0;
            }
            KeyCode::Up => self.scroll = self.scroll.saturating_sub(1),
            KeyCode::Down => self.scroll = (self.scroll + 1).min(self.max_scroll),
            KeyCode::PageUp => self.scroll = self.scroll.saturating_sub(self.page_size),
            KeyCode::PageDown => self.scroll = (self.scroll + self.page_size).min(self.max_scroll),
            KeyCode::Home => self.scroll = 0,
            KeyCode::End => self.scroll = self.max_scroll,
            _ => {}
        }
        true
    }

    pub fn draw(&mut self, frame: &mut Frame, theme: &Theme) {
        let area = frame.area();
        let mut card = theme.card_block();
        if area.width >= 28 && area.height >= 8 {
            card = card.borders(Borders::ALL);
        }
        let inner = card.inner(area);
        frame.render_widget(card, area);

        let [title, body, footer] = Layout::vertical([
            Constraint::Length(1),
            Constraint::Min(0),
            Constraint::Length(1),
        ])
        .areas(inner);
        frame.render_widget(
            Line::styled("QMplus · 离线快照", theme.strong_text()),
            title,
        );
        frame.render_widget(
            Line::styled(
                "Esc 返回 · o 其它学期 · ↑↓ 滚动 · PgUp/PgDn 翻页",
                theme.muted_text(),
            ),
            footer,
        );

        let mut rows = Vec::new();
        match &self.snapshot {
            Ok(snapshot) => {
                let view = snapshot.view(self.include_other);
                rows.push(Line::styled(
                    format!(
                        "采集于 {}（北京时间）{}",
                        view.fetched_at_beijing,
                        if snapshot.partial {
                            " · 部分数据"
                        } else {
                            ""
                        }
                    ),
                    theme.muted_text(),
                ));
                rows.push(Line::styled(
                    if self.include_other {
                        "显示全部学期"
                    } else {
                        "显示本学期与学期未确认课程"
                    },
                    theme.primary_text(),
                ));
                if view.courses.is_empty() {
                    rows.push(Line::styled(
                        "这个范围没有 EBU/BBC 课程。",
                        theme.muted_text(),
                    ));
                }
                for course in view.courses {
                    rows.push(Line::styled(
                        format!("{} · {}", course.current_term_status.label(), course.name),
                        theme.strong_text(),
                    ));
                    for activity in view
                        .activities
                        .iter()
                        .filter(|item| item.course_id == course.id)
                    {
                        rows.push(Line::styled(
                            format!("  {} · {}", activity.kind.label(), activity.title),
                            Style::default(),
                        ));
                        rows.push(Line::styled(
                            format!("  {}", activity.timing_label()),
                            theme.muted_text(),
                        ));
                    }
                }
            }
            Err(error) => rows.push(Line::styled(error.message.clone(), theme.danger_text())),
        }

        let wrapped = wrap_rows(rows, body.width);
        self.page_size = usize::from(body.height).max(1);
        self.max_scroll = wrapped.len().saturating_sub(self.page_size);
        self.scroll = self.scroll.min(self.max_scroll);
        frame.render_widget(
            Paragraph::new(
                wrapped
                    .into_iter()
                    .skip(self.scroll)
                    .take(self.page_size)
                    .collect::<Vec<_>>(),
            ),
            body,
        );
    }
}

fn wrap_rows(rows: Vec<Line<'static>>, width: u16) -> Vec<Line<'static>> {
    use ratatui::text::Span;

    let width = usize::from(width);
    let mut result = Vec::new();
    if width == 0 {
        return result;
    }
    for row in rows {
        let mut line = String::new();
        let mut columns = 0;
        for grapheme in row.styled_graphemes(Style::default()) {
            let size = Span::raw(grapheme.symbol).width();
            if size > width {
                continue;
            }
            if columns + size > width {
                result.push(Line::styled(std::mem::take(&mut line), row.style));
                columns = 0;
            }
            line.push_str(grapheme.symbol);
            columns += size;
        }
        result.push(Line::styled(line, row.style));
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    use crossterm::event::KeyModifiers;
    use ratatui::{backend::TestBackend, Terminal};
    use where_to_study_lib::error::ServiceError;

    #[test]
    fn offline_panel_keeps_keyboard_navigation_within_the_viewport() {
        let mut panel = QmPanel {
            snapshot: Err(ServiceError::new("请选择本地 QMplus 快照文件。")),
            include_other: false,
            scroll: 0,
            max_scroll: 7,
            page_size: 3,
        };
        let key = |code| KeyEvent::new(code, KeyModifiers::NONE);
        assert!(panel.key(key(KeyCode::PageDown)));
        assert_eq!(panel.scroll, 3);
        assert!(panel.key(key(KeyCode::End)));
        assert_eq!(panel.scroll, 7);
        assert!(panel.key(key(KeyCode::Down)));
        assert_eq!(panel.scroll, 7);
        assert!(panel.key(key(KeyCode::Char('o'))));
        assert!(panel.include_other);
        assert_eq!(panel.scroll, 0);

        let mut terminal = Terminal::new(TestBackend::new(22, 6)).unwrap();
        terminal
            .draw(|frame| panel.draw(frame, &crate::theme::LIGHT))
            .unwrap();
        let text = terminal
            .backend()
            .buffer()
            .content()
            .iter()
            .map(|cell| cell.symbol())
            .collect::<String>()
            .replace(' ', "");
        assert!(text.contains("QMplus·离线快照"));
        assert!(text.contains("请选择本地"));
        assert!(text.contains("Esc返回"));
        assert!(!panel.key(key(KeyCode::Esc)));
    }
}
