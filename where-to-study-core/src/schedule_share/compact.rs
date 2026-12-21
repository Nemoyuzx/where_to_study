use super::{
    valid_field, ExportTimetable, SharedCourse, SharedTimetable, MAX_COURSES, MAX_SHARE_BYTES,
    PREFIX,
};
use crate::config::SLOT_TIMES;
use crate::error::{ServiceError, ServiceResult};
use chrono::{Datelike, NaiveDate, Weekday};
use std::collections::HashSet;
use std::hash::Hash;

fn invalid() -> ServiceError {
    ServiceError::new("WTSZ2 紧凑课表数据不符合格式。")
}

struct Reader<'a> {
    remaining: &'a [u8],
}

impl<'a> Reader<'a> {
    fn take(&mut self, length: usize) -> ServiceResult<&'a [u8]> {
        let (bytes, remaining) = self
            .remaining
            .split_at_checked(length)
            .ok_or_else(invalid)?;
        self.remaining = remaining;
        Ok(bytes)
    }

    fn byte(&mut self) -> ServiceResult<u8> {
        Ok(self.take(1)?[0])
    }

    fn unsigned(&mut self) -> ServiceResult<usize> {
        let first = self.byte()?;
        if first < 128 {
            return Ok(usize::from(first));
        }
        let second = self.byte()?;
        if !(1..128).contains(&second) {
            return Err(invalid());
        }
        Ok(usize::from(first & 127) | (usize::from(second) << 7))
    }

    fn count(&mut self, maximum: usize) -> ServiceResult<usize> {
        let count = self.unsigned()?;
        (1..=maximum)
            .contains(&count)
            .then_some(count)
            .ok_or_else(invalid)
    }

    fn date(&mut self) -> ServiceResult<NaiveDate> {
        let year = i32::from(self.byte()?) + 2000;
        let month = u32::from(self.byte()?);
        let day = u32::from(self.byte()?);
        NaiveDate::from_ymd_opt(year, month, day)
            .filter(|date| year <= 2099 && date.weekday() == Weekday::Mon)
            .ok_or_else(invalid)
    }

    fn string(&mut self) -> ServiceResult<String> {
        let tag = self.unsigned()?;
        let byte_count = tag >> 1;
        let utf16 = tag & 1 != 0;
        let value = if utf16 {
            if byte_count > 256 || byte_count % 2 != 0 {
                return Err(invalid());
            }
            let units: Vec<_> = self
                .take(byte_count)?
                .chunks_exact(2)
                .map(|pair| u16::from_le_bytes([pair[0], pair[1]]))
                .collect();
            String::from_utf16(&units).map_err(|_| invalid())?
        } else {
            if byte_count > 384 {
                return Err(invalid());
            }
            std::str::from_utf8(self.take(byte_count)?)
                .map_err(|_| invalid())?
                .to_owned()
        };
        if utf16 != (value.encode_utf16().count() * 2 < value.len()) || !valid_field(&value) {
            return Err(invalid());
        }
        Ok(value)
    }

    fn weeks(&mut self) -> ServiceResult<Vec<u8>> {
        match self.byte()? {
            week @ 1..=53 => Ok(vec![week]),
            tag @ 65..=116 => {
                let first = tag - 64;
                let last = self.byte()?;
                if first >= last || last > 53 {
                    return Err(invalid());
                }
                Ok((first..=last).collect())
            }
            tag @ 130..=181 => {
                let weeks = self.take(usize::from(tag - 128))?;
                if weeks.iter().any(|week| !(1..=53).contains(week))
                    || weeks.windows(2).any(|pair| pair[0] >= pair[1])
                    || weeks.windows(2).all(|pair| pair[0] + 1 == pair[1])
                {
                    return Err(invalid());
                }
                Ok(weeks.to_vec())
            }
            _ => Err(invalid()),
        }
    }

    fn table<T: Eq + Hash>(
        &mut self,
        maximum: usize,
        read_entry: impl Fn(&mut Self) -> ServiceResult<T>,
    ) -> ServiceResult<Vec<T>> {
        let count = self.count(maximum)?;
        let table = (0..count)
            .map(|_| read_entry(self))
            .collect::<ServiceResult<Vec<_>>>()?;
        if table.iter().collect::<HashSet<_>>().len() != count {
            return Err(invalid());
        }
        Ok(table)
    }

    fn column(&mut self, rows: usize, count: usize) -> ServiceResult<Vec<usize>> {
        let width = (usize::BITS - (count - 1).leading_zeros()) as usize;
        if width == 0 {
            return Ok(vec![0; rows]);
        }
        let bits = rows * width;
        let bytes = self.take(bits.div_ceil(8))?;
        let tail_bits = bits % 8;
        if tail_bits != 0 && bytes[bytes.len() - 1] >> tail_bits != 0 {
            return Err(invalid());
        }
        let mask = (1 << width) - 1;
        (0..rows)
            .map(|row| {
                let bit = row * width;
                let position = bit / 8;
                // A value at most nine bits wide can straddle at most two bytes.
                let low = usize::from(bytes[position]);
                let high = usize::from(bytes.get(position + 1).copied().unwrap_or(0)) << 8;
                let value = ((low | high) >> (bit % 8)) & mask;
                (value < count).then_some(value).ok_or_else(invalid)
            })
            .collect()
    }

    fn dictionary_column(&mut self, rows: usize, count: usize) -> ServiceResult<Vec<usize>> {
        let values = self.column(rows, count)?;
        let mut seen = 0;
        for &index in &values {
            if index > seen {
                return Err(invalid());
            }
            if index == seen {
                seen += 1;
            }
        }
        if seen != count {
            return Err(invalid());
        }
        Ok(values)
    }
}

pub(super) fn decode(bytes: &[u8]) -> ServiceResult<SharedTimetable> {
    if bytes.len() > MAX_SHARE_BYTES {
        return Err(invalid());
    }
    let mut reader = Reader { remaining: bytes };
    let start = reader.date()?.to_string();
    let count = reader.count(MAX_COURSES)?;
    let pairs = reader.table(count, |reader| Ok((reader.string()?, reader.string()?)))?;
    let rooms = reader.table(count, Reader::string)?;
    let week_lists = reader.table(count, Reader::weeks)?;
    let pair_ids = reader.dictionary_column(count, pairs.len())?;
    let room_ids = reader.dictionary_column(count, rooms.len())?;
    let week_ids = reader.dictionary_column(count, week_lists.len())?;
    let weekdays = reader.column(count, 7)?;
    let slots = reader.take(count)?;
    if !reader.remaining.is_empty() {
        return Err(invalid());
    }

    // Bound the expanded WTS1 document before accumulating repeated dictionary values.
    let mut json_size = PREFIX.len()
        + serde_json::to_string(&ExportTimetable {
            v: 1,
            start: start.clone(),
            courses: &[],
        })
        .map_err(|_| invalid())?
        .len();
    let mut courses = Vec::with_capacity(count);
    for (index, &slot) in slots.iter().enumerate() {
        let (name, teacher) = &pairs[pair_ids[index]];
        let start_slot = slot >> 4;
        let end_slot = slot & 15;
        if name.trim().is_empty()
            || start_slot > end_slot
            || usize::from(end_slot) >= SLOT_TIMES.len()
        {
            return Err(invalid());
        }
        let course = SharedCourse {
            name: name.clone(),
            teacher: teacher.clone(),
            room: rooms[room_ids[index]].clone(),
            weekday: (weekdays[index] + 1) as u8,
            start_slot,
            end_slot,
            weeks: week_lists[week_ids[index]].clone(),
        };
        json_size +=
            serde_json::to_string(&course).map_err(|_| invalid())?.len() + usize::from(index != 0);
        if json_size > MAX_SHARE_BYTES {
            return Err(ServiceError::new("WTSZ2 还原后的共享文本超过 128 KiB。"));
        }
        courses.push(course);
    }
    SharedTimetable::validated(&start, courses)
}

#[cfg(test)]
mod tests {
    use super::*;
    use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
    use flate2::{write::ZlibEncoder, Compression};
    use std::io::Write;

    fn unsigned(output: &mut Vec<u8>, value: usize) {
        if value < 128 {
            output.push(value as u8);
        } else {
            output.extend([(value & 127) as u8 | 128, (value >> 7) as u8]);
        }
    }

    fn string(output: &mut Vec<u8>, value: &str) {
        let utf16: Vec<_> = value.encode_utf16().flat_map(u16::to_le_bytes).collect();
        if utf16.len() < value.len() {
            unsigned(output, 2 * utf16.len() + 1);
            output.extend(utf16);
        } else {
            unsigned(output, 2 * value.len());
            output.extend(value.as_bytes());
        }
    }

    fn column(output: &mut Vec<u8>, count: usize, values: impl IntoIterator<Item = usize>) {
        let width = (usize::BITS - (count - 1).leading_zeros()) as usize;
        let mut partial = 0;
        let mut bits = 0;
        for value in values {
            partial |= value << bits;
            bits += width;
            while bits >= 8 {
                output.push(partial as u8);
                partial >>= 8;
                bits -= 8;
            }
        }
        if bits != 0 {
            output.push(partial as u8);
        }
    }

    fn code(bytes: &[u8]) -> String {
        let mut zlib = ZlibEncoder::new(Vec::new(), Compression::best());
        zlib.write_all(bytes).unwrap();
        format!("WTSZ2:{}", URL_SAFE_NO_PAD.encode(zlib.finish().unwrap()))
    }

    const TWO_ROWS: &[u8] = &[
        26, 9, 7, 2, // date, N
        2, 2, b'A', 0, 2, b'B', 0, // course pairs
        2, 2, b'x', 2, b'y', // rooms
        2, 1, 3, // week lists
        2, 2, 2, 48, // four columns
        1, 0x23, // slots
    ];

    #[test]
    fn compact_rejects_noncanonical_columns_dictionaries_and_trailing_data() {
        let timetable = decode(TWO_ROWS).unwrap();
        assert_eq!(timetable.courses()[0].name, "A");
        assert_eq!(timetable.courses()[1].weekday, 7);
        assert_eq!(timetable.courses()[1].weeks(), [3]);
        for (index, value) in [
            (0, 100),   // year outside 2000..2099
            (2, 8),     // date is not Monday
            (1, 13),    // invalid month
            (3, 0),     // empty course count
            (4, 3),     // dictionary exceeds row count
            (9, b'A'),  // duplicate pair
            (15, b'x'), // duplicate room
            (18, 1),    // duplicate weeks
            (19, 1),    // first dictionary ID not zero
            (20, 0),    // unreferenced room
            (21, 0),    // unreferenced week list
            (19, 130),  // padding in pair column
            (20, 130),  // padding in room column
            (21, 130),  // padding in weeks column
            (22, 112),  // padding in weekday column
            (22, 56),   // invalid weekday value 7
            (23, 14),   // end slot past 13
            (24, 0x32), // reversed slots
        ] {
            let mut malformed = TWO_ROWS.to_vec();
            malformed[index] = value;
            assert!(decode(&malformed).is_err(), "byte {index} -> {value}");
        }
        for end in 0..TWO_ROWS.len() {
            assert!(decode(&TWO_ROWS[..end]).is_err(), "{end}");
        }
        let mut extra = TWO_ROWS.to_vec();
        extra.push(0);
        assert!(decode(&extra).is_err());
        assert!(Reader { remaining: &[3] }.column(1, 3).is_err());
        assert!(decode(&[26, 9, 7, 0x81, 0x04]).is_err()); // N=513
    }

    #[test]
    fn compact_validates_canonical_strings_unsigneds_and_week_lists() {
        assert_eq!(
            Reader {
                remaining: &[0x80, 1]
            }
            .unsigned()
            .unwrap(),
            128
        );
        for malformed in [&[0x80][..], &[0x80, 0], &[0x81, 128], &[255, 255, 1]] {
            assert!(Reader {
                remaining: malformed
            }
            .unsigned()
            .is_err());
        }
        for malformed in [
            &[2, 255][..],                // invalid UTF8
            &[3, 0],                      // odd UTF16 byte count
            &[5, 0, 0xd8],                // unpaired surrogate
            &[5, b'A', 0],                // UTF16 is longer
            &[9, 0x3d, 0xd8, 0xda, 0xdc], // emoji requires UTF8 on ties
            &[6, 0xe5, 0xad, 0xa6],       // Chinese should be UTF16
            &[1],                         // empty string must be UTF8
            &[2, b'\n'],                  // invalid existing WTS1 field
            &[0x82, 6],                   // string byte count above cap
        ] {
            assert!(
                Reader {
                    remaining: malformed
                }
                .string()
                .is_err(),
                "{malformed:?}"
            );
        }
        for value in ["\u{feff}数", "A📚", "", "学", "教1", &"课".repeat(128)] {
            let mut bytes = Vec::new();
            string(&mut bytes, value);
            assert_eq!(Reader { remaining: &bytes }.string().unwrap(), value);
        }
        let mut excessive = Vec::new();
        string(&mut excessive, &"a".repeat(129));
        assert!(Reader {
            remaining: &excessive
        }
        .string()
        .is_err());
        for malformed in [
            &[0][..],
            &[54],
            &[65, 1],
            &[116, 54],
            &[117, 53],
            &[129, 1],
            &[130, 1, 2],
            &[130, 2, 1],
            &[130, 1, 1],
            &[130, 0, 3],
            &[130, 1, 54],
            &[130, 1],
        ] {
            assert!(
                Reader {
                    remaining: malformed
                }
                .weeks()
                .is_err(),
                "{malformed:?}"
            );
        }
        for (bytes, expected) in [
            (&[53][..], vec![53]),
            (&[65, 53], (1..=53).collect()),
            (&[131, 1, 5, 53], vec![1, 5, 53]),
        ] {
            assert_eq!(Reader { remaining: bytes }.weeks().unwrap(), expected);
        }
    }

    #[test]
    fn compact_decodes_nine_bit_indexes_without_reordering_rows() {
        let n = 257;
        let mut bytes = vec![26, 9, 7];
        unsigned(&mut bytes, n);
        unsigned(&mut bytes, n);
        for index in 0..n {
            string(&mut bytes, &format!("课程{index}"));
            string(&mut bytes, "");
        }
        unsigned(&mut bytes, n);
        for index in 0..n {
            string(&mut bytes, &format!("室{index}"));
        }
        unsigned(&mut bytes, n);
        for index in 0..n {
            // Distinct, non-contiguous sorted week sets, all ending at week 53.
            let weeks: Vec<u8> = (1..=9)
                .filter(|week| (index + 1) & (1 << (week - 1)) != 0)
                .chain([53])
                .collect();
            bytes.push(128 + weeks.len() as u8);
            bytes.extend(weeks);
        }
        for _ in 0..3 {
            column(&mut bytes, n, 0..n);
        }
        column(&mut bytes, 7, (0..n).map(|index| index % 7));
        bytes.extend((0..n).map(|index| (index % 14) as u8 * 17));
        let timetable = decode(&bytes).unwrap();
        assert_eq!(timetable.courses().len(), n);
        for (index, course) in timetable.courses().iter().enumerate() {
            assert_eq!(course.name, format!("课程{index}"));
            assert_eq!(course.room, format!("室{index}"));
            assert_eq!(course.weeks().last(), Some(&53));
            assert_eq!(course.weeks()[0], (index + 1).trailing_zeros() as u8 + 1);
            assert_eq!(course.weekday as usize, index % 7 + 1);
            assert_eq!(course.start_slot as usize, index % 14);
        }
    }

    #[test]
    fn compact_full_term_preserves_duplicate_rows_and_bounds_expanded_text() {
        let n = 64;
        let mut bytes = vec![26, 9, 7];
        unsigned(&mut bytes, n);
        bytes.push(1);
        string(&mut bytes, "数学📚");
        string(&mut bytes, "张老师");
        bytes.push(1);
        string(&mut bytes, "教室");
        bytes.extend([1, 65, 18]);
        column(&mut bytes, 7, (0..n).map(|index| index % 7));
        bytes.extend(std::iter::repeat_n(1, n));
        let timetable = SharedTimetable::decode(&code(&bytes)).unwrap();
        assert_eq!(timetable.courses().len(), n);
        assert_eq!(timetable.courses()[0], timetable.courses()[7]);
        assert_eq!(
            SharedTimetable::decode(&timetable.encode().unwrap()).unwrap(),
            timetable
        );

        let mut huge = vec![26, 9, 7];
        unsigned(&mut huge, 512);
        huge.push(1);
        let field = "学".repeat(128);
        string(&mut huge, &field);
        string(&mut huge, &field);
        huge.push(1);
        string(&mut huge, &field);
        huge.extend([1, 1]);
        column(&mut huge, 7, std::iter::repeat_n(0, 512));
        huge.extend(std::iter::repeat_n(0, 512));
        assert!(SharedTimetable::decode(&code(&huge))
            .unwrap_err()
            .message
            .contains("128 KiB"));
    }
}
