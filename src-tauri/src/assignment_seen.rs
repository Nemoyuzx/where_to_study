//! Bounded business identifiers, scoped by the existing cache owner and term.
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};
const MAX_IDS: usize = 20_000;
const MAX_ID_BYTES: usize = 1_200;
#[derive(Default, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Seen {
    pub owner: String,
    pub term: String,
    pub baseline: bool,
    pub ids: BTreeSet<String>,
    pub saturated: bool,
    #[serde(default)]
    cloud_class_identity: bool,
}
impl Seen {
    pub fn observe(
        &mut self,
        owner: &str,
        term: &str,
        ids: &[String],
        restore: bool,
    ) -> Vec<String> {
        if self.owner != owner || self.term != term {
            *self = Self {
                owner: owner.into(),
                term: term.into(),
                ..Self::default()
            };
        }
        let notify = self.baseline && !restore && !self.saturated;
        let mut fresh = Vec::new();
        for id in ids {
            if self.ids.contains(id) {
                continue;
            }
            if self.ids.len() >= MAX_IDS {
                self.saturated = true;
                break;
            }
            self.ids.insert(id.clone());
            if notify {
                fresh.push(id.clone());
            }
        }
        self.baseline = true;
        fresh
    }
    pub fn valid(&self) -> bool {
        self.ids.len() <= MAX_IDS
            && self
                .ids
                .iter()
                .all(|id| !id.is_empty() && id.len() <= MAX_ID_BYTES)
    }

    pub fn observe_cloud(
        &mut self,
        owner: &str,
        term: &str,
        ids: &[String],
        legacy_ids: &[(String, String)],
        restore: bool,
    ) -> Vec<String> {
        if self.owner == owner && self.term == term {
            if !self.cloud_class_identity {
                for (scoped, legacy) in legacy_ids {
                    if self.ids.len() < MAX_IDS && self.ids.contains(legacy) {
                        self.ids.insert(scoped.clone());
                    }
                }
            } else if !restore && !self.saturated && ids.iter().any(|id| !self.ids.contains(id)) {
                self.absorb_cloud_identity_changes(ids, legacy_ids);
            }
        }
        let fresh = self.observe(owner, term, ids, restore);
        if !restore {
            self.cloud_class_identity = true;
        }
        fresh
    }

    fn absorb_cloud_identity_changes(&mut self, ids: &[String], aliases: &[(String, String)]) {
        let scoped = aliases
            .iter()
            .map(|(key, raw)| (key.as_str(), raw.as_str()))
            .collect::<BTreeMap<_, _>>();
        let mut current_counts = BTreeMap::<_, usize>::new();
        for raw in scoped.values() {
            *current_counts.entry(*raw).or_default() += 1;
        }
        let mut previous_counts = None;
        let mut inherited = BTreeSet::new();
        for id in ids {
            if self.ids.contains(id) {
                continue;
            }
            let raw = scoped.get(id.as_str()).copied().unwrap_or(id);
            let current = current_counts.get(raw).copied().unwrap_or(0);
            let is_named = scoped.contains_key(id.as_str());
            // A classless homepage record is redundant for notifications while
            // its ID is accompanied by a class-owned record in this snapshot.
            if !is_named && current > 0 {
                inherited.insert(id);
                continue;
            }
            if is_named && (current != 1 || !self.ids.contains(raw)) {
                continue;
            }
            let previous: &mut BTreeMap<String, usize> = previous_counts.get_or_insert_with(|| {
                let mut counts = BTreeMap::new();
                for id in self.ids.iter().filter(|id| id.starts_with('[')) {
                    if let Ok([_, raw]) = serde_json::from_str::<[String; 2]>(id) {
                        *counts.entry(raw).or_default() += 1;
                    }
                }
                counts
            });
            let count = previous.get(raw).copied().unwrap_or(0);
            if (!is_named && count == 1) || (is_named && count == 0) {
                inherited.insert(id);
            }
        }
        self.ids.extend(
            inherited
                .into_iter()
                .take(MAX_IDS.saturating_sub(self.ids.len()))
                .cloned(),
        );
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    fn ids(values: &[&str]) -> Vec<String> {
        values.iter().map(|s| (*s).into()).collect()
    }
    #[test]
    fn baseline_restore_restart_and_deleted_reappearing_ids_do_not_notify() {
        let mut seen = Seen::default();
        assert!(seen
            .observe("owner", "term", &ids(&["a"]), false)
            .is_empty());
        assert_eq!(
            seen.observe("owner", "term", &ids(&["a", "b"]), false),
            ids(&["b"])
        );
        let mut seen: Seen = serde_json::from_slice(&serde_json::to_vec(&seen).unwrap()).unwrap();
        assert!(seen.observe("owner", "term", &[], false).is_empty());
        assert!(seen
            .observe("owner", "term", &ids(&["a", "b", "c"]), true)
            .is_empty());
        assert!(seen
            .observe("owner", "term", &ids(&["a", "b", "c"]), false)
            .is_empty());
        assert!(seen
            .observe("other", "term", &ids(&["d"]), false)
            .is_empty());
        assert!(seen
            .observe("other", "new-term", &ids(&["e"]), false)
            .is_empty());
    }
    #[test]
    fn saturation_is_bounded_and_never_realerts_evicted_ids() {
        let mut seen = Seen::default();
        let all: Vec<_> = (0..MAX_IDS).map(|i| i.to_string()).collect();
        seen.observe("owner", "term", &all, false);
        assert!(seen
            .observe("owner", "term", &ids(&["overflow"]), false)
            .is_empty());
        assert!(seen
            .observe("owner", "term", &ids(&["overflow"]), false)
            .is_empty());
        assert_eq!(seen.ids.len(), MAX_IDS);
    }

    #[test]
    fn old_cloud_ids_are_migrated_once_after_cache_restore() {
        let mut seen: Seen = serde_json::from_value(serde_json::json!({
            "owner": "owner", "term": "term", "baseline": true,
            "ids": ["shared-id"], "saturated": false
        }))
        .unwrap();
        assert!(seen
            .observe_cloud("owner", "term", &ids(&["shared-id"]), &[], true)
            .is_empty());
        let a = r#"["a","shared-id"]"#;
        let b = r#"["b","shared-id"]"#;
        let c = r#"["c","shared-id"]"#;
        let mut aliases = vec![
            (a.to_string(), "shared-id".into()),
            (b.to_string(), "shared-id".into()),
        ];
        assert!(seen
            .observe_cloud("owner", "term", &ids(&[a, b]), &aliases, false)
            .is_empty());
        let mut seen: Seen = serde_json::from_slice(&serde_json::to_vec(&seen).unwrap()).unwrap();
        aliases.push((c.to_string(), "shared-id".into()));
        assert_eq!(
            seen.observe_cloud("owner", "term", &ids(&[a, b, c]), &aliases, false),
            ids(&[c])
        );
    }

    #[test]
    fn cloud_identity_transitions_remain_quiet_without_hiding_another_class() {
        let a = r#"["a","shared-id"]"#;
        let b = r#"["b","shared-id"]"#;
        let alias = |scoped: &str| (scoped.to_string(), "shared-id".to_string());
        let mut seen = Seen::default();

        assert!(seen
            .observe_cloud("owner", "term", &ids(&[]), &[], false)
            .is_empty());
        assert_eq!(
            seen.observe_cloud("owner", "term", &ids(&["shared-id"]), &[], false),
            ids(&["shared-id"])
        );
        assert!(seen
            .observe_cloud("owner", "term", &ids(&[a]), &[alias(a)], false)
            .is_empty());
        assert_eq!(
            seen.observe_cloud("owner", "term", &ids(&[a, b]), &[alias(a), alias(b)], false),
            ids(&[b])
        );

        let mut seen = Seen::default();
        assert!(seen
            .observe_cloud("owner", "term", &ids(&[a]), &[alias(a)], false)
            .is_empty());
        assert!(seen
            .observe_cloud("owner", "term", &ids(&["shared-id"]), &[], false)
            .is_empty());
        assert_eq!(
            seen.observe_cloud("owner", "term", &ids(&[b]), &[alias(b)], false),
            ids(&[b])
        );

        let mut seen = Seen::default();
        assert!(seen
            .observe_cloud("owner", "term", &[], &[], false)
            .is_empty());
        assert_eq!(
            seen.observe_cloud("owner", "term", &ids(&["shared-id", a]), &[alias(a)], false),
            ids(&[a])
        );
    }
}
