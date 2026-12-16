use chrono::NaiveDate;
use serde::{Deserialize, Serialize};
use zeroize::{Zeroize, ZeroizeOnDrop};

use crate::models::ClassroomsRequest;

/// Credential payload shared with file-backed terminal clients.
///
/// Platform-specific storage remains owned by each application target.
#[derive(Clone, Default, PartialEq, Eq, Serialize, Deserialize, Zeroize, ZeroizeOnDrop)]
pub struct Credentials {
    pub account: String,
    pub password: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub teaching_cloud_password: Option<String>,
    #[serde(default)]
    pub account_scope: String,
}

impl Credentials {
    pub fn assignment_password(&self) -> &str {
        self.teaching_cloud_password
            .as_deref()
            .filter(|value| !value.is_empty())
            .unwrap_or(&self.password)
    }
}

/// Classroom lookup accepts complete saved academic credentials or an anonymous request.
pub fn classrooms_request(
    campus_id: String,
    target_date: NaiveDate,
    saved: Option<Credentials>,
) -> ClassroomsRequest {
    let (account, password) = saved
        .filter(|credentials| {
            !credentials.account.trim().is_empty() && !credentials.password.is_empty()
        })
        .map_or((None, None), |mut credentials| {
            (
                Some(std::mem::take(&mut credentials.account)),
                Some(std::mem::take(&mut credentials.password)),
            )
        });
    ClassroomsRequest {
        account,
        password,
        campus_id: Some(campus_id),
        target_date: Some(target_date.to_string()),
    }
}

impl std::fmt::Debug for Credentials {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Credentials")
            .field("has_account", &!self.account.is_empty())
            .field("has_password", &!self.password.is_empty())
            .field(
                "has_teaching_cloud_password",
                &self.teaching_cloud_password.is_some(),
            )
            .finish_non_exhaustive()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn classroom_request_uses_only_complete_saved_academic_credentials() {
        let date = NaiveDate::from_ymd_opt(2026, 12, 16).unwrap();
        let mut bytes = [0_u8; 16];
        getrandom::fill(&mut bytes).expect("random test data");
        let academic: String = bytes.iter().map(|byte| format!("{byte:02x}")).collect();
        let cloud: String = bytes.iter().map(|byte| format!("{byte:03}")).collect();
        for (saved, signed_in) in [
            (None, false),
            (Some((" ", academic.as_str())), false),
            (Some(("student", "")), false),
            (Some(("student", academic.as_str())), true),
        ] {
            let saved = saved.map(|(account, password)| Credentials {
                account: account.into(),
                password: password.into(),
                teaching_cloud_password: Some(cloud.clone()),
                account_scope: String::new(),
            });
            let request = classrooms_request("04".into(), date, saved);
            assert_eq!(request.campus_id.as_deref(), Some("04"));
            assert_eq!(request.target_date.as_deref(), Some("2026-12-16"));
            assert_eq!(request.account.as_deref(), signed_in.then_some("student"));
            assert_eq!(
                request.password.as_deref(),
                signed_in.then_some(academic.as_str())
            );
        }
    }
}
