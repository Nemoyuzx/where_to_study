import { describe, expect, it } from '@ohos/hypium';
import { ScheduleShareCodec, ScheduleShareCourse, ScheduleShareDocument } from '../main/ets/common/ScheduleShare';
import { ScheduleShareCompact } from '../main/ets/common/ScheduleShareCompact';

function bytes(hex: string): Uint8Array {
  const values: number[] = [];
  for (let i: number = 0; i < hex.length; i += 2) { values.push(parseInt(hex.substring(i, i + 2), 16)); }
  return new Uint8Array(values);
}

function hex(data: Uint8Array): string {
  let result: string = '';
  for (let i: number = 0; i < data.length; i++) { result += data[i].toString(16).padStart(2, '0'); }
  return result;
}

function rejected(data: Uint8Array): boolean {
  try { ScheduleShareCompact.decode(data); return false; } catch (e) { return true; }
}

const singleJSON: string = "WTS1:{\"v\":1,\"start\":\"2026-09-07\",\"courses\":[{\"n\":\"数学\",\"t\":\"张老师\",\"r\":\"教1\",\"d\":1,\"s\":0,\"e\":1,\"w\":[1,3]}]}";
const singleHex: string = "1a09070101097065665b0d205f0180085e0108e6959931018201030001";
const multiJSON: string = "WTS1:{\"v\":1,\"start\":\"2026-09-07\",\"courses\":[{\"n\":\"数学 📚\",\"t\":\"张老师\",\"r\":\"教1\",\"d\":1,\"s\":0,\"e\":1,\"w\":[1]},{\"n\":\"计算机网络\",\"t\":\"教师 B\",\"r\":\"东区101\",\"d\":2,\"s\":1,\"e\":2,\"w\":[1,3,53]},{\"n\":\"Robotics\",\"t\":\"Dr. Lee\",\"r\":\"Room 1\",\"d\":3,\"s\":2,\"e\":3,\"w\":[2,3,4,5]},{\"n\":\"学术英语\",\"t\":\"\",\"r\":\"\",\"d\":4,\"s\":3,\"e\":4,\"w\":[8,10]},{\"n\":\"Lab\",\"t\":\"🎵\",\"r\":\"教1\",\"d\":5,\"s\":4,\"e\":5,\"w\":[4,6,7,8,15]},{\"n\":\"数学 📚\",\"t\":\"张老师\",\"r\":\"东区101\",\"d\":6,\"s\":5,\"e\":6,\"w\":[53]},{\"n\":\"计算机网络\",\"t\":\"教师 B\",\"r\":\"Room 1\",\"d\":7,\"s\":6,\"e\":7,\"w\":[1]},{\"n\":\"Robotics\",\"t\":\"Dr. Lee\",\"r\":\"\",\"d\":1,\"s\":7,\"e\":8,\"w\":[1,3,53]},{\"n\":\"学术英语\",\"t\":\"\",\"r\":\"教1\",\"d\":2,\"s\":8,\"e\":9,\"w\":[2,3,4,5]},{\"n\":\"Lab\",\"t\":\"🎵\",\"r\":\"东区101\",\"d\":3,\"s\":9,\"e\":10,\"w\":[8,10]},{\"n\":\"数学 📚\",\"t\":\"张老师\",\"r\":\"Room 1\",\"d\":4,\"s\":10,\"e\":11,\"w\":[4,6,7,8,15]},{\"n\":\"计算机网络\",\"t\":\"教师 B\",\"r\":\"\",\"d\":5,\"s\":11,\"e\":12,\"w\":[53]},{\"n\":\"Robotics\",\"t\":\"Dr. Lee\",\"r\":\"教1\",\"d\":6,\"s\":12,\"e\":13,\"w\":[1]},{\"n\":\"数学 📚\",\"t\":\"张老师\",\"r\":\"教1\",\"d\":1,\"s\":0,\"e\":1,\"w\":[1]}]}";
const multiHex: string = "1a09070e05157065665b20003dd8dadc0d205f0180085e15a18b977b3a67517fdc7e10e69599e5b888204210526f626f746963730e44722e204c656511665b2f67f182ed8b00064c616208f09f8eb50408e695993112e4b89ce58cba3130310c526f6f6d203100060183010335420582080a85040607080f35884644232200e4e4e40088c6221a0b0088c61ad158000112233445566778899aabbccd01";

export default function scheduleShareCompactTest() {
  describe('ScheduleShareCompactTest', () => {
    it('matches_the_independent_single_and_multi_shared_binary_vectors', 0, () => {
      expect(hex(ScheduleShareCompact.encode(ScheduleShareCodec.decode(singleJSON)))).assertEqual(singleHex);
      expect(hex(ScheduleShareCompact.encode(ScheduleShareCodec.decode(multiJSON)))).assertEqual(multiHex);
      expect(ScheduleShareCodec.encodeDocument(ScheduleShareCompact.decode(bytes(singleHex)))).assertEqual(singleJSON);
      expect(ScheduleShareCodec.encodeDocument(ScheduleShareCompact.decode(bytes(multiHex)))).assertEqual(multiJSON);
    });

    it('preserves_exact_strings_duplicate_rows_and_9_bit_dictionary_ids', 0, () => {
      const courses: ScheduleShareCourse[] = [];
      for (let i: number = 0; i < 300; i++) {
        const weeks: number[] = [];
        for (let bit: number = 0; bit < 9; bit++) { if ((i & (1 << bit)) !== 0) { weeks.push(bit + 1); } }
        weeks.push(53);
        courses.push(new ScheduleShareCourse('课表😀' + i.toString(), '\uFEFF教师' + i.toString(),
          'Room' + i.toString(), i % 7 + 1, i % 13, i % 13 + 1, weeks));
      }
      courses.push(courses[257]);
      const original: string = ScheduleShareCodec.encodeDocument(new ScheduleShareDocument('2024-02-26', courses));
      expect(ScheduleShareCodec.encodeDocument(ScheduleShareCompact.decode(
        ScheduleShareCompact.encode(ScheduleShareCodec.decode(original))))).assertEqual(original);
    });

    it('rejects_noncanonical_or_malformed_binary_fields_and_columns', 0, () => {
      const invalid: string[] = [
        "1a09070101097065665b0d205f0180085e0108e69599310182010300", // missing
        "1a09070101097065665b0d205f0180085e0108e695993101820103000100", // extra
        "1a0d070101097065665b0d205f0180085e0108e6959931018201030001", // bad-month
        "1a09080101097065665b0d205f0180085e0108e6959931018201030001", // non-Monday
        "1a0907810001097065665b0d205f0180085e0108e6959931018201030001", // two-byte-count-noncanonical
        "1a0907810401097065665b0d205f0180085e0108e6959931018201030001", // count-too-large
        "1a09070001097065665b0d205f0180085e0108e6959931018201030001", // count-zero
        "1a09070e05157065665b20003dd8dadc0d205f0180085e15a18b977b3a67517fdc7e10e69599e5b888204210526f626f746963730e44722e204c656511665b2f67f182ed8b00064c616208f09f8eb50408e695993112e4b89ce58cba3130310c526f6f6d203100060183010335420582080a85040607080f358f4644232200e4e4e40088c6221a0b0088c61ad158000112233445566778899aabbccd01", // invalid-index
        "1a09070101097065665b0d205f0180085e0108e6959931018201038001", // nonzero-padding
        "1a09070101097065665b0d205f0180085e0108e6959931018201030701", // invalid-weekday
        "1a09070101097065665b0d205f0180085e0108e69599310182010300ee", // invalid-slot
        "1a09070101077065665b0d205f0180085e0108e6959931018201030001", // odd-utf16
        "1a090701010900d8665b0d205f0180085e0108e6959931018201030001", // unpaired-utf16
        "1a090701010ce695b0e5ada60d205f0180085e0108e6959931018201030001", // noncanonical-utf8
        "1a09070101097065665b0d205f0180085e0108e6959931018201020001", // noncanonical-week
        "1a0907010104c0800d205f0180085e0108e6959931018201030001", // malformed-utf8
        "1a09070202097065665b0d205f0180085e097065665b0d205f0180085e0108e69599310182010300000101", // duplicate-table-unused

      ];
      for (const candidate of invalid) { expect(rejected(bytes(candidate))).assertTrue(); }
    });

    it('rejects_compact_data_whose_expanded_WTS1_exceeds_the_limit', 0, () => {
      const field: string = '课'.repeat(128);
      const single: Uint8Array = ScheduleShareCompact.encode(new ScheduleShareDocument('2026-09-07',
        [new ScheduleShareCourse(field, field, field, 1, 0, 1, [1])]));
      // N=512 with the same single dictionary entries, then 192 weekday bytes and 512 slot bytes.
      const repeated: number[] = [single[0], single[1], single[2], 128, 4];
      for (let i: number = 4; i < single.length - 2; i++) { repeated.push(single[i]); }
      repeated.push(...new Array<number>(192).fill(0), ...new Array<number>(512).fill(1));
      expect(rejected(new Uint8Array(repeated))).assertTrue();
      expect(rejected(new Uint8Array(ScheduleShareCodec.maximumTextLength + 1))).assertTrue();
    });
  });
}
