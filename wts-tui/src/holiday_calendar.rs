use std::collections::BTreeMap;
use std::time::{Duration, Instant};

use where_to_study_lib::holidays;
use where_to_study_lib::models::HolidaysResponse;
use where_to_study_lib::public_queries::terminal_holidays;

const RETRY_DELAY: Duration = Duration::from_secs(60 * 60);
const FRESHNESS_CHECK: Duration = Duration::from_secs(24 * 60 * 60);

#[derive(Default)]
pub struct HolidayCalendar {
    years: BTreeMap<i32, Year>,
}

struct Year {
    response: Option<HolidaysResponse>,
    remote: bool,
    pending: bool,
    check_after: Option<Instant>,
}

impl Year {
    fn load(year: i32) -> Self {
        let cached = terminal_holidays::cached(year);
        let remote = cached.is_some();
        let response = cached.or_else(|| {
            holidays::offline_response(year)
                .ok()
                .filter(|response| terminal_holidays::has_data(response, year))
        });
        Self {
            response,
            remote,
            pending: false,
            check_after: None,
        }
    }
}

impl HolidayCalendar {
    pub fn response(&self, year: i32) -> Option<&HolidaysResponse> {
        self.years.get(&year)?.response.as_ref()
    }

    pub fn loading(&self, year: i32) -> bool {
        self.years.get(&year).is_some_and(|state| state.pending)
    }

    pub fn start(&mut self, year: i32, now: Instant, force: bool) -> bool {
        if holidays::validate_fetch_year(year).is_err() {
            return false;
        }
        let state = self.years.entry(year).or_insert_with(|| Year::load(year));
        if state.pending || (!force && state.check_after.is_some_and(|deadline| now < deadline)) {
            return false;
        }
        if !force
            && state.remote
            && state
                .response
                .as_ref()
                .is_some_and(holidays::cache_is_fresh)
        {
            state.check_after = Some(now + FRESHNESS_CHECK);
            return false;
        }
        state.pending = true;
        true
    }

    pub fn finish(&mut self, year: i32, response: Option<HolidaysResponse>, now: Instant) {
        let Some(state) = self.years.get_mut(&year).filter(|state| state.pending) else {
            return;
        };
        state.pending = false;
        if let Some(response) = response.filter(|value| terminal_holidays::has_data(value, year)) {
            state.remote = true;
            state.response = Some(response);
            state.check_after = Some(now + FRESHNESS_CHECK);
        } else {
            state.check_after = Some(now + RETRY_DELAY);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use where_to_study_lib::models::HolidayItem;

    #[test]
    fn failed_or_empty_requests_retry_with_cooldown_and_retain_confirmed_data() {
        let mut holidays = HolidayCalendar::default();
        let now = Instant::now();
        let year = 2099;
        // Keep the test independent of the user's on-disk holiday cache.
        holidays.years.insert(
            year,
            Year {
                response: None,
                remote: false,
                pending: false,
                check_after: None,
            },
        );
        assert!(holidays.start(year, now, false));
        assert!(!holidays.start(year, now, true));
        let mut response = HolidaysResponse {
            year,
            fetched_at: "2098-12-01T00:00:00+08:00".into(),
            source: "https://example.org/holidays".into(),
            items: vec![],
        };
        holidays.finish(year, Some(response.clone()), now);
        assert!(holidays.response(year).is_none());
        assert!(!holidays.start(year, now, false));
        assert!(holidays.start(year, now + RETRY_DELAY, false));
        response.items.push(HolidayItem {
            date: "2099-01-01".into(),
            name: "元旦".into(),
            kind: "holiday".into(),
        });
        holidays.finish(year, Some(response), now + RETRY_DELAY);
        assert!(!holidays.start(year, now + RETRY_DELAY, false));
        assert!(holidays.start(year, now + RETRY_DELAY, true));
        holidays.finish(year, None, now + RETRY_DELAY);
        assert_eq!(holidays.response(year).unwrap().items[0].name, "元旦");
        assert!(!holidays.start(year, now + RETRY_DELAY, false));
        assert!(holidays.start(year, now + 2 * RETRY_DELAY, false));
    }
}
