import { describe, expect, it } from '@ohos/hypium';
import AbilityDelegatorRegistry from '@ohos.app.ability.abilityDelegatorRegistry';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { detectBarcode, scanCore } from '@kit.ScanKit';
import { zlib } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { ScheduleShareCodec, ScheduleShareCourse, ScheduleShareDocument } from '../../../main/ets/common/ScheduleShare';
import { ScheduleShareTransport } from '../../../main/ets/common/ScheduleShareTransport';
import { ScheduleShareCompact } from '../../../main/ets/common/ScheduleShareCompact';
import { Utf8 } from '../../../main/ets/common/Utf8';
import { ScheduleShareSystem } from '../../../main/ets/view/ShareSystem';

const fixture: string = "WTS1:{\"v\":1,\"start\":\"2026-09-07\",\"courses\":[{\"n\":\"数学\",\"t\":\"张老师\",\"r\":\"教1\",\"d\":1,\"s\":0,\"e\":1,\"w\":[1,3]}]}";
const compressedFixture: string = "WTSZ1:eNoLDwk2tKpWKlOyMtRRKi5JLCpRslIyMjAy0zWw1DUwV9JRSs4vLSpOLVayiq5WygNKPpu64enaZUAJkMqnexa8aGh8uqMDyC8CS840BDJTIMYpWRnoKKWC2eVA_YY6xrG1sbUAW3glEw";

const compactFixture: string = "WTSZ2:eNqT4mRnZOQsSE2L5lWIZ2zgiGPkeDZ1piFjEyMzAyMAVbEGFQ";
const compactMulti: string = "WTSZ2:eNqT4mTnYxUtSE2LVmCwvXHrDq9CPGMDR5zowu7p1VbpgfV36gSeTZ35dEeHgpNAUH5SfklmcjGfS5Gegk9qqmBatH76x6a33QxsPolJHB_m921l4QCqNhR6smPO055dhgaGPEH5-bkKhgxsjM2MzKZOrE0cXK0sbOwc_KYdbi7KSgxPnjxh6DimJMUNJKUuRjAwCimbuIalV3TOWr3nLCMAOkM3Bg";
const multiJSON: string = "WTS1:{\"v\":1,\"start\":\"2026-09-07\",\"courses\":[{\"n\":\"数学 📚\",\"t\":\"张老师\",\"r\":\"教1\",\"d\":1,\"s\":0,\"e\":1,\"w\":[1]},{\"n\":\"计算机网络\",\"t\":\"教师 B\",\"r\":\"东区101\",\"d\":2,\"s\":1,\"e\":2,\"w\":[1,3,53]},{\"n\":\"Robotics\",\"t\":\"Dr. Lee\",\"r\":\"Room 1\",\"d\":3,\"s\":2,\"e\":3,\"w\":[2,3,4,5]},{\"n\":\"学术英语\",\"t\":\"\",\"r\":\"\",\"d\":4,\"s\":3,\"e\":4,\"w\":[8,10]},{\"n\":\"Lab\",\"t\":\"🎵\",\"r\":\"教1\",\"d\":5,\"s\":4,\"e\":5,\"w\":[4,6,7,8,15]},{\"n\":\"数学 📚\",\"t\":\"张老师\",\"r\":\"东区101\",\"d\":6,\"s\":5,\"e\":6,\"w\":[53]},{\"n\":\"计算机网络\",\"t\":\"教师 B\",\"r\":\"Room 1\",\"d\":7,\"s\":6,\"e\":7,\"w\":[1]},{\"n\":\"Robotics\",\"t\":\"Dr. Lee\",\"r\":\"\",\"d\":1,\"s\":7,\"e\":8,\"w\":[1,3,53]},{\"n\":\"学术英语\",\"t\":\"\",\"r\":\"教1\",\"d\":2,\"s\":8,\"e\":9,\"w\":[2,3,4,5]},{\"n\":\"Lab\",\"t\":\"🎵\",\"r\":\"东区101\",\"d\":3,\"s\":9,\"e\":10,\"w\":[8,10]},{\"n\":\"数学 📚\",\"t\":\"张老师\",\"r\":\"Room 1\",\"d\":4,\"s\":10,\"e\":11,\"w\":[4,6,7,8,15]},{\"n\":\"计算机网络\",\"t\":\"教师 B\",\"r\":\"\",\"d\":5,\"s\":11,\"e\":12,\"w\":[53]},{\"n\":\"Robotics\",\"t\":\"Dr. Lee\",\"r\":\"教1\",\"d\":6,\"s\":12,\"e\":13,\"w\":[1]},{\"n\":\"数学 📚\",\"t\":\"张老师\",\"r\":\"教1\",\"d\":1,\"s\":0,\"e\":1,\"w\":[1]}]}";

// Independently generated standard zlib streams exercise strict framing and schema checks.
const malformed: string[] = [
  "WTSZ1:eNoLDwk2tKpWKlOyMtRRKi5JLCpRslIyMjAy0zWw1DUwV9JRSs4vLSpOLVayiq5WygNKPpu64enaZUAJkMqnexa8aGh8uqMDyC8CS840BDJTIMYpWRnoKKWC2eVA_YY6xrG1sbUAW3gl", // truncated
  "WTSZ1:eNoLDwk2tKpWKlOyMtRRKi5JLCpRslIyMjAy0zWw1DUwV9JRSs4vLSpOLVayiq5WygNKPpu64enaZUAJkMqnexa8aGh8uqMDyC8CS840BDJTIMYpWRnoKKWC2eVA_YY6xrG1sbUAW3glEg", // checksum
  "WTSZ1:eNoLDwk2tKpWKlOyMtRRKi5JLCpRslIyMjAy0zWw1DUwV9JRSs4vLSpOLVayiq5WygNKPpu64enaZUAJkMqnexa8aGh8uqMDyC8CS840BDJTIMYpWRnoKKWC2eVA_YY6xrG1sbUAW3glE3h5eg", // trailing
  "WTSZ1:eNoLDwk2tKpWKlOyMtRRKi5JLCpRslIyMjAy0zWw1DUwV9JRSs4vLSpOLVayiq5WygNKPpu64enaZUAJkMqnexa8aGh8uqMDyC8CS840BDJTIMYpWRnoKKWC2eVA_YY6xrG1sbUAW3glE3jaCw8JNrSqVipTsjLUUSouSSwqUbJSMjIwMtM1sNQ1MFfSUUrOLy0qTi1WsoquVsoDSj6buuHp2mVACZDKp3sWvGhofLqjA8gvAkvONAQyUyDGKVkZ6CilgtnlQP2GOsaxtbG1AFt4JRM", // concatenated
  "WTSZ1:eNoLDwk2tKpWKlOyMtRRKi5JLCpRslIyMjAy0zWw1DUwV9JRSs4vLSpOLVayiq5WygNK_geKgRQ93bPgRUPj0x0dQH4RkP9s6kxDIDMFYpKSlYGOUiqYXQ7UaqhjHFsbWwsAQEQhrw", // invalid-utf8
  "WTSZ1:eNpTCA8JNrSqVipTsjLUUSouSSwqUbJSMjIwMtM1sNQ1MFfSUUrOLy0qTi1WsoquVsoDSj6buuHp2mVACZDKp3sWvGhofLqjA8gvAkvONAQyUyDGKVkZ6CilgtnlQP2GOsaxtbG1AGn5JTM", // inner-whitespace
  "WTSZ1:eNoLDwk2tKpWKlOyMtRRKi5JLCpRslIyMjAy0zWw1DUwV9JRSs4vLSpOLVayiq5WygNKPpu64enaZUAJkMqnexa8aGh8uqMDyC8CS840BDJTIMYpWRnoKKWC2eVA_YY6xrG1sbUKAICrJTM", // inner-trailing-space
  "WTSZ1:eNoLDwk2tKpWKlOyMtRRKi5JLCpRslIyMjAy0zWw1DUwV9JRSs4vLSpOLVayiq5WygNKPpu64enaZUAJkMqnexa8aGh8uqMDyC8CS840BDJTIMYpWRnoKKWC2eVA_YY6xrG1sbVcAICVJR0", // inner-newline
  "WTSZ1:eNoFwdEOgiAAAMBfUlNHvRE0J4g2UJm-NNqYmU4xNaSv706WovUvOp8zbIdgo0bSsXBs45z2EcmQ4euYOvaGzvtJ6-PK1mfCxRp-M2GKrFauXyLpupzezR6HelJtBcnAlkkfCqjkBfaFYYcAEiD0rpiUKWuM5NNMqUSBruGjaeLjk_jrs4Ly1I03-we8-DIq", // recursive
  "WTSZ1:eNrtwUERAAAEALBMvmpw561_CYJsm67IBQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAHgHrmALRA", // oversized
  "WTSZ1:H4sIAAAAAAAC_wsPCTa0qlYqU7Iy1FEqLkksKlGyUjIyMDLTNbDUNTBX0lFKzi8tKk4tVrKKrlbKA0o-m7rh6dplQAmQyqd7FrxoaHy6owPILwJLzjQEMlMgxilZGegopYLZ5UD9hjrGsbWxtQAbNbmjcwAAAA", // gzip
  "WTSZ1:Cw8JNrSqVipTsjLUUSouSSwqUbJSMjIwMtM1sNQ1MFfSUUrOLy0qTi1WsoquVsoDSj6buuHp2mVACZDKp3sWvGhofLqjA8gvAkvONAQyUyDGKVkZ6CilgtnlQP2GOsaxtbG1AA", // raw-deflate
  "WTSZ1:eNoLDwk2tKpWKlOyMtJRKi5JLCpRslIyMjAy0zWw1DUwV9JRSs4vLSpOLVayiq5WygNKPpu64enaZUAJkMqnexa8aGh8uqMDyC8CS840BDJTlKwMgcYpWRnoKKWC2eVA_YY6xrG1sbUAW-ElFA", // invalid-schema
  "WTSZ1:eNoLDwk2tKpWKlOyMtRRKi5JLCpRslIyMjAy0zWw1DUwV9JRSs4vLSpOLVayiq5WygNKPpu64enaZUAJkMqnexa8aGh8uqMDyC8CS840BDJTIMYpWRnoKKWC2eVA_YY6xrG1sbUAW3glEx", // noncanonical
];

const malformedCompact: string[] = [
  "WTSZ2:eNqT4mRnZOQsSE2L5lWIZ2zgiGPkeDZ1piFjEyMzAyMAVbEG",
  "WTSZ2:eNqT4mRnZOQsSE2L5lWIZ2zgiGPkeDZ1piFjEyMzAyMAVbEGFA",
  "WTSZ2:eNqT4mRnZOQsSE2L5lWIZ2zgiGPkeDZ1piFjEyMzAyMAVbEGFXg",
  "WTSZ2:eNqT4mRnZOQsSE2L5lWIZ2zgiGPkeDZ1piFjEyMzAyMAVbEGFXjak-JkZ2TkLEhNi-ZViGds4Ihj5Hg2daYhYxMjMwMjAFWxBhU",
  "WTSZ2:eNqT4mRnZOQsSE2L5lWIZ2zgiGPkeDZ1piFjEyMzAyMDAFvGBhU",
  "WTSZ2:eNqT4mRnZOQsSE2L5lWIZ2zgiGPkeDZ1piFjEyMzAwBPnAYU",
  "WTSZ2:eNrtwTEBAAAAwqCs61_CxxhAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAANwAvA8LwA",
];

function longSchedule(): string {
  const courses: ScheduleShareCourse[] = [];
  for (let i: number = 0; i < 55; i++) {
    const label: string = ((i + 1) * 2654435761 >>> 0).toString(36);
    courses.push(new ScheduleShareCourse('合成课程' + i.toString() + '-' + label, '示例教师' + (i % 13).toString(),
      '教学楼' + (i % 4).toString() + '-' + (100 + i).toString(), i % 7 + 1, i % 10, i % 10 + 1,
      [1, 2, 3, 4, 5, 6, 7, 8]));
  }
  return ScheduleShareCodec.encodeDocument(new ScheduleShareDocument('2026-09-07', courses));
}

function common55(): string {
  const courses: ScheduleShareCourse[] = [];
  const names: string[] = ['课程甲', '高等数学', '体育', 'Computer Science'];
  const teachers: string[] = ['甲教师', '乙教师', 'Dr. Study', '丁教师', '甲教师', '乙教师'];
  const rooms: string[] = ['教学楼 A101', '实验楼 B202', '操场', '302', '图书馆', '外语楼'];
  const weeks: number[][] = [[1, 3, 53], [3, 4], [5], [6], [7], [8], [9], [10], [11],
    [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16], [12, 14, 16]];
  for (let i: number = 0; i < 55; i++) {
    const k: number = i % 6;
    courses.push(new ScheduleShareCourse(names[k % 4], teachers[k], rooms[k], Math.floor(i / 11) + 1,
      k * 2, k * 2 + 1, weeks[i % 11]));
  }
  return ScheduleShareCodec.encodeDocument(new ScheduleShareDocument('2026-09-07', courses));
}

async function compressedCandidate(source: Uint8Array, prefix: string): Promise<string> {
  const zip: zlib.Zip = await zlib.createZip();
  const dest: ArrayBuffer = new ArrayBuffer(await zip.compressBound(source.length));
  const result: zlib.ZipOutputInfo = await zip.compress2(dest, source.buffer,
    zlib.CompressLevel.COMPRESS_LEVEL_BEST_COMPRESSION, source.length);
  expect(result.status).assertEqual(zlib.ReturnStatus.OK);
  return prefix + new util.Base64Helper().encodeToStringSync(new Uint8Array(dest, 0, result.destLen))
    .replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/, '');
}

async function expectedShortest(raw: string): Promise<string> {
  const z1: string = await compressedCandidate(new Uint8Array(Utf8.bytes(raw)), ScheduleShareTransport.prefix);
  const z2: string = await compressedCandidate(ScheduleShareCompact.encode(ScheduleShareCodec.decode(raw)),
    ScheduleShareTransport.compactPrefix);
  let best: string = '';
  let bestSize: number = Infinity;
  for (const candidate of [raw, z1, z2]) {
    const size: number = Utf8.bytes(candidate).length;
    if (size < bestSize && size <= ScheduleShareTransport.maximumQRCodeBytes) { best = candidate; bestSize = size; }
  }
  return best;
}

async function reject(raw: string): Promise<boolean> {
  try { await ScheduleShareTransport.decode(raw); return false; } catch (e) { return true; }
}

export default function scheduleShareTransportDeviceTest() {
  describe('ScheduleShareTransportDevice', () => {
    it('decodes_cross_platform_vector_and_keeps_short_legacy_qr', 0, async () => {
      expect(ScheduleShareCodec.encodeDocument(await ScheduleShareTransport.decode(compressedFixture))).assertEqual(fixture);
      expect(ScheduleShareCodec.encodeDocument(await ScheduleShareTransport.decode('\n' + compressedFixture + ' \n')))
        .assertEqual(fixture);
      expect(ScheduleShareCodec.encodeDocument(await ScheduleShareTransport.decode(compactFixture))).assertEqual(fixture);
      expect(ScheduleShareCodec.encodeDocument(await ScheduleShareTransport.decode(' \n' + compactMulti + '\n')))
        .assertEqual(multiJSON);
      expect(await ScheduleShareTransport.qrText(fixture)).assertEqual(fixture);
      const boundary: string = fixture.replace('数学', 'a'.repeat(128)).replace('张老师', 'b'.repeat(128))
        .replace('教1', 'c'.repeat(112) + '教'.repeat(16));
      expect(Utf8.bytes(boundary).length).assertEqual(512);
      expect(await ScheduleShareTransport.qrText(boundary)).assertEqual(boundary);
      const above: string = boundary.replace('c'.repeat(112), 'é' + 'c'.repeat(111));
      expect(Utf8.bytes(above).length).assertEqual(513);
      const compact: string = await ScheduleShareTransport.qrText(above);
      expect(compact).assertEqual(await expectedShortest(above));
      expect(ScheduleShareCodec.encodeDocument(await ScheduleShareTransport.decode(compact))).assertEqual(above);
    });

    it('rejects_noncanonical_malformed_extra_or_oversized_compressed_payloads', 0, async () => {
      for (const raw of malformed.concat(malformedCompact)) { expect(await reject(raw)).assertTrue(); }
      expect(await reject(compactFixture + '=')).assertTrue();
      expect(await reject('WTSZ2:')).assertTrue();
      expect(await reject('WTSZ2:' + 'a'.repeat(2945))).assertTrue();
      expect(await reject(compressedFixture + '=')).assertTrue();
      expect(await reject('WTSZ1:')).assertTrue();
      expect(await reject('WTSZ1:+' + compressedFixture.substring(6))).assertTrue();
      expect(await reject('WTSZ1:' + 'a'.repeat(2945))).assertTrue();
      expect(await reject(' '.repeat(128 * 1024) + compressedFixture)).assertTrue();
    });

    it('compresses_and_round_trips_a_55_course_schedule', 0, async () => {
      const raw: string = longSchedule();
      expect(Utf8.bytes(raw).length > 5000).assertTrue();
      const qr: string = await ScheduleShareTransport.qrText(raw);
      expect(qr).assertEqual(await expectedShortest(raw));
      expect(qr.length > 0 && qr.length <= 2950).assertTrue();
      expect(ScheduleShareCodec.encodeDocument(await ScheduleShareTransport.decode(qr))).assertEqual(raw);
    });

    it('chooses_compact_for_common_55_course_schedule_that_exceeds_legacy_qr_limit', 0, async () => {
      const raw: string = common55();
      expect(Utf8.bytes(raw).length).assertEqual(4612);
      const z1: string = await compressedCandidate(new Uint8Array(Utf8.bytes(raw)), ScheduleShareTransport.prefix);
      expect(z1.length > 512).assertTrue();
      const qr: string = await ScheduleShareTransport.qrText(raw);
      expect(qr).assertEqual(await expectedShortest(raw));
      expect(qr.startsWith(ScheduleShareTransport.compactPrefix) && qr.length <= 512).assertTrue();
      expect(ScheduleShareCodec.encodeDocument(await ScheduleShareTransport.decode(qr))).assertEqual(raw);
    });

    it('keeps_text_available_when_even_compressed_qr_exceeds_capacity', 0, async () => {
      const alphabet: string = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
      let state: number = 123456789;
      const field = (): string => {
        let text: string = '';
        for (let i: number = 0; i < 128; i++) {
          state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
          text += alphabet[(state >>> 16) % alphabet.length];
        }
        return text;
      };
      const courses: ScheduleShareCourse[] = [];
      for (let i: number = 0; i < 24; i++) {
        courses.push(new ScheduleShareCourse(field(), field(), field(), 1, 0, 1, [1]));
      }
      const raw: string = ScheduleShareCodec.encodeDocument(new ScheduleShareDocument('2026-09-07', courses));
      expect(await ScheduleShareTransport.qrText(raw)).assertEqual('');
      expect(ScheduleShareCodec.encodeDocument(await ScheduleShareTransport.decode(raw))).assertEqual(raw);
    });

    it('reads_back_native_qr_on_supported_devices_and_falls_back_on_emulators', 0, async () => {
      const raw: string = longSchedule();
      const qr: string = await ScheduleShareTransport.qrText(raw);
      const pixel: image.PixelMap | null = await ScheduleShareSystem.createQRCode(qr);
      if (!canIUse('SystemCapability.Multimedia.Scan.GenerateBarcode')) {
        expect(pixel).assertNull();
        // HarmonyOS emulators explicitly reject ScanKit generation. They can
        // still copy and decode the full WTS1 text without losing courses.
        expect(ScheduleShareCodec.decode(raw).courses.length).assertEqual(55);
        return;
      }
      if (pixel === null) { throw new Error('Native QR generator failed on a supported device'); }
      const context = AbilityDelegatorRegistry.getAbilityDelegator().getAppContext();
      const path: string = context.filesDir + '/wts-qr-test.png';
      const packer: image.ImagePacker = image.createImagePacker();
      try {
        const file: fileIo.File = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
        try { await packer.packToFile(pixel, file.fd, { format: 'image/png', quality: 100 }); }
        finally { fileIo.closeSync(file); }
        const decoded = await detectBarcode.decode({ uri: fileUri.getUriFromPath(path) },
          { scanTypes: [scanCore.ScanType.QR_CODE], enableMultiMode: false });
        expect(decoded.length).assertEqual(1);
        expect(decoded[0].originalValue).assertEqual(qr);
        expect(ScheduleShareCodec.encodeDocument(await ScheduleShareTransport.decode(decoded[0].originalValue))).assertEqual(raw);
      } finally {
        await pixel.release();
        await packer.release();
        try { fileIo.unlinkSync(path); } catch (e) {}
      }
    });
  });
}
