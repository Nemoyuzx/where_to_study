import { util } from '@kit.ArkTS';
import { zlib } from '@kit.BasicServicesKit';
import { ScheduleShareCodec, ScheduleShareDocument, ScheduleShareError, ScheduleShareErrorCode } from './ScheduleShare';
import { Utf8 } from './Utf8';

// WTS1 remains the text/storage format. WTSZ1 is only a compact QR transport.
export class ScheduleShareTransport {
  static readonly prefix: string = 'WTSZ1:';
  static readonly legacyQRCodeBytes: number = 512;
  static readonly maximumQRCodeBytes: number = 2950;

  static async qrText(raw: string): Promise<string> {
    ScheduleShareCodec.decode(raw);
    const text: string = raw.trim();
    const source: Uint8Array = new Uint8Array(Utf8.bytes(text));
    if (source.length <= ScheduleShareTransport.legacyQRCodeBytes) { return text; }
    try {
      const zip: zlib.Zip = await zlib.createZip();
      const output: ArrayBuffer = new ArrayBuffer(await zip.compressBound(source.length));
      const result: zlib.ZipOutputInfo = await zip.compress2(output, source.buffer,
        zlib.CompressLevel.COMPRESS_LEVEL_BEST_COMPRESSION, source.length);
      if (result.status === zlib.ReturnStatus.OK && result.destLen > 0) {
        const compressed: string = ScheduleShareTransport.prefix + ScheduleShareTransport.base64url(
          new Uint8Array(output, 0, result.destLen));
        if (compressed.length < source.length && compressed.length <= ScheduleShareTransport.maximumQRCodeBytes) {
          return compressed;
        }
      }
    } catch (e) {
      // Text sharing still works if the device cannot compress or the QR is too large.
    }
    return source.length <= ScheduleShareTransport.maximumQRCodeBytes ? text : '';
  }

  static async decode(raw: string): Promise<ScheduleShareDocument> {
    if (raw.length > ScheduleShareCodec.maximumTextLength ||
      Utf8.bytes(raw).length > ScheduleShareCodec.maximumTextLength) {
      throw new ScheduleShareError(ScheduleShareErrorCode.tooLarge);
    }
    const text: string = raw.trim();
    if (!text.startsWith(ScheduleShareTransport.prefix)) { return ScheduleShareCodec.decode(raw); }
    if (text.length > ScheduleShareTransport.maximumQRCodeBytes) {
      throw new ScheduleShareError(ScheduleShareErrorCode.tooLarge);
    }
    const token: string = text.substring(ScheduleShareTransport.prefix.length);
    if (!/^[A-Za-z0-9_-]+$/.test(token) || token.length % 4 === 1) {
      throw new ScheduleShareError(ScheduleShareErrorCode.invalid);
    }
    let inner: string;
    try {
      const base64: string = token.replaceAll('-', '+').replaceAll('_', '/') + '='.repeat((4 - token.length % 4) % 4);
      const compressed: Uint8Array = new util.Base64Helper().decodeSync(base64);
      if (ScheduleShareTransport.base64url(compressed) !== token) {
        throw new ScheduleShareError(ScheduleShareErrorCode.invalid);
      }
      const source: ArrayBuffer = compressed.buffer.slice(compressed.byteOffset, compressed.byteOffset + compressed.byteLength);
      const output: ArrayBuffer = new ArrayBuffer(ScheduleShareCodec.maximumTextLength + 1);
      const zip: zlib.Zip = await zlib.createZip();
      // uncompress2 returns the source bytes actually consumed, rejecting concatenated or trailing streams.
      const result: zlib.DecompressionOutputInfo = await zip.uncompress2(output, source, source.byteLength);
      if (result.status !== zlib.ReturnStatus.OK || result.sourceLength !== source.byteLength ||
        result.destLength <= 0) {
        throw new ScheduleShareError(ScheduleShareErrorCode.invalid);
      }
      if (result.destLength > ScheduleShareCodec.maximumTextLength) {
        throw new ScheduleShareError(ScheduleShareErrorCode.tooLarge);
      }
      const bytes: Uint8Array = new Uint8Array(output, 0, result.destLength);
      inner = util.TextDecoder.create('utf-8', { fatal: true, ignoreBOM: true }).decodeToString(bytes);
      // Keep strict UTF-8 semantics even on SDK versions that substitute malformed sequences.
      const encoded: number[] = Utf8.bytes(inner);
      if (encoded.length !== bytes.length || encoded.some((value: number, index: number): boolean => value !== bytes[index]) ||
        !inner.startsWith(ScheduleShareCodec.prefix) || inner.trim() !== inner || /[\r\n\u2028\u2029]/.test(inner)) {
        throw new ScheduleShareError(ScheduleShareErrorCode.invalid);
      }
    } catch (error) {
      if (error instanceof ScheduleShareError) { throw error; }
      throw new ScheduleShareError(ScheduleShareErrorCode.invalid);
    }
    return ScheduleShareCodec.decode(inner);
  }

  private static base64url(bytes: Uint8Array): string {
    return new util.Base64Helper().encodeToStringSync(bytes).replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/, '');
  }
}
