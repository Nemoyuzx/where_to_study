import { describe, expect, it } from '@ohos/hypium';
import { ClassroomDateStripLayout, ClassroomDateStripPlan } from '../main/ets/common/ClassroomDateStripLayout';

const dates: string[] = ['2026-12-21', '2026-12-22', '2026-12-23', '2026-12-24', '2026-12-25', '2026-12-26',
  '2026-12-27', '2026-12-28'];

function assertComplete(plan: ClassroomDateStripPlan, expected: string[], width: number): void {
  const flattened: string[] = [];
  for (const row of plan.rows) {
    flattened.push(...row);
    expect(row.length * plan.cellWidth + (row.length - 1) * ClassroomDateStripLayout.gap <=
      width - 2 * ClassroomDateStripLayout.padding + 0.001).assertTrue();
  }
  expect(flattened.join(',')).assertEqual(expected.join(','));
}

export default function classroomDateStripLayoutTest() {
  describe('ClassroomDateStripLayout', () => {
    it('fits_all_eight_short_labels_in_one_row_on_narrow_and_regular_phones', 0, () => {
      for (const width of [256, 296, 366]) {
        const plan: ClassroomDateStripPlan = ClassroomDateStripLayout.plan(dates, width, 26);
        expect(plan.rows.length).assertEqual(1);
        expect(plan.rows[0].length).assertEqual(8);
        assertComplete(plan, dates, width);
      }
    });

    it('balances_rows_when_localized_or_scaled_labels_need_more_width', 0, () => {
      const large: ClassroomDateStripPlan = ClassroomDateStripLayout.plan(dates, 296, 64);
      expect(large.rows.map((row: string[]): number => row.length).join(',')).assertEqual('4,4');
      assertComplete(large, dates, 296);
      const narrow: ClassroomDateStripPlan = ClassroomDateStripLayout.plan(dates, 196, 64);
      expect(narrow.rows.map((row: string[]): number => row.length).join(',')).assertEqual('2,2,2,2');
      assertComplete(narrow, dates, 196);
      const eligible: string[] = dates.filter((date: string): boolean => date !== '2026-12-25');
      const irregular: ClassroomDateStripPlan = ClassroomDateStripLayout.plan(eligible, 220, 58);
      expect(irregular.rows.map((row: string[]): number => row.length).join(',')).assertEqual('3,2,2');
      assertComplete(irregular, eligible, 220);
    });

    it('shortens_only_chinese_weekdays_when_full_labels_lack_breathing_room', 0, () => {
      expect(ClassroomDateStripLayout.shouldCompactChinese(8, 296, 26)).assertTrue();
      expect(ClassroomDateStripLayout.shouldCompactChinese(8, 380, 26)).assertFalse();
      expect(ClassroomDateStripLayout.shouldCompactChinese(8, 380, 38)).assertTrue();
      expect(ClassroomDateStripLayout.shouldCompactChinese(6, 296, 26)).assertFalse();
      const compact: ClassroomDateStripPlan = ClassroomDateStripLayout.plan(dates, 296, 26, true);
      expect(compact.compactWeekdays).assertTrue();
      expect(compact.rows.length).assertEqual(1);
      assertComplete(compact, dates, 296);
      const scaled: ClassroomDateStripPlan = ClassroomDateStripLayout.plan(dates, 296, 40, true);
      expect(scaled.rows.length).assertEqual(2);
      assertComplete(scaled, dates, 296);
    });

    it('keeps_every_valid_date_with_extremely_long_labels_or_one_option', 0, () => {
      const extremelyLong: ClassroomDateStripPlan = ClassroomDateStripLayout.plan(dates, 160, 300);
      expect(extremelyLong.rows.length).assertEqual(dates.length);
      assertComplete(extremelyLong, dates, 160);
      const one: ClassroomDateStripPlan = ClassroomDateStripLayout.plan(dates.slice(0, 1), 160, 26);
      expect(one.rows.length).assertEqual(1);
      assertComplete(one, dates.slice(0, 1), 160);
      expect(ClassroomDateStripLayout.plan([], 160, 26).rows.length).assertEqual(0);
    });
  });
}
