use where_to_study_lib::error::ServiceResult;
use where_to_study_lib::models::DeadlineCalendarResponse;

#[derive(Default)]
pub struct CustomCalendar {
    sequence: u64,
    pending: Option<u64>,
    pub response: Option<DeadlineCalendarResponse>,
    pub error: Option<String>,
}

impl CustomCalendar {
    pub fn begin(&mut self) -> Option<u64> {
        if self.pending.is_some() {
            return None;
        }
        self.sequence = self.sequence.wrapping_add(1);
        self.pending = Some(self.sequence);
        self.error = None;
        self.pending
    }

    pub fn loading(&self) -> bool {
        self.pending.is_some()
    }

    pub fn finish(&mut self, id: u64, response: ServiceResult<DeadlineCalendarResponse>) {
        if self.pending != Some(id) {
            return;
        }
        self.pending = None;
        match response {
            Ok(response) => self.response = Some(response),
            Err(error) => self.error = Some(error.message),
        }
    }

    pub fn clear(&mut self) {
        self.pending = None;
        self.response = None;
        self.error = None;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn response(label: &str) -> DeadlineCalendarResponse {
        DeadlineCalendarResponse {
            start_date: "2026-11-01".into(),
            end_date: "2026-11-30".into(),
            source: label.into(),
            fetched_at: String::new(),
            used_backup: false,
            items: Vec::new(),
        }
    }

    #[test]
    fn changing_months_cannot_restore_a_previous_requests_result() {
        let mut state = CustomCalendar::default();
        let first = state.begin().unwrap();
        assert!(state.begin().is_none());
        state.clear();
        let second = state.begin().unwrap();
        state.finish(first, Ok(response("old")));
        assert!(state.loading());
        assert!(state.response.is_none());
        state.finish(second, Ok(response("new")));
        state.finish(first, Ok(response("old")));
        assert!(!state.loading());
        assert_eq!(state.response.as_ref().unwrap().source, "new");
        state.clear();
        assert!(state.response.is_none());
    }
}
