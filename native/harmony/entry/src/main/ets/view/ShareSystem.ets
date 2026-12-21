import { uniformTypeDescriptor } from '@kit.ArkData';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { generateBarcode, scanBarcode, scanCore } from '@kit.ScanKit';
import { image } from '@kit.ImageKit';
import { systemShare } from '@kit.ShareKit';
import { ScheduleShareCodec, ScheduleShareError, ScheduleShareErrorCode } from '../common/ScheduleShare';
import { ScheduleShareTransport } from '../common/ScheduleShareTransport';
import { Utf8 } from '../common/Utf8';
import { AppContext } from '../store/AppContext';

export class ScheduleShareSystem {
  static async createQRCode(text: string): Promise<image.PixelMap | null> {
    const bytes: Uint8Array = new Uint8Array(Utf8.bytes(text));
    const size: number = bytes.length;
    if (!canIUse('SystemCapability.Multimedia.Scan.GenerateBarcode') || size === 0 ||
      size > ScheduleShareTransport.maximumQRCodeBytes) { return null; }
    // QR version 40 byte capacities: M 2331, L 2953. Leave the transport's
    // small margin at L and never pass an over-capacity payload to the SDK.
    const levels: generateBarcode.ErrorCorrectionLevel[] = size <= 2331 ?
      [generateBarcode.ErrorCorrectionLevel.LEVEL_M, generateBarcode.ErrorCorrectionLevel.LEVEL_L] :
      [generateBarcode.ErrorCorrectionLevel.LEVEL_L];
    for (const level of levels) {
      try {
        // ScanKit's string overload is limited to 512 characters; the byte
        // overload supports the larger symbol capacities without truncation.
        return await generateBarcode.createBarcode(bytes.buffer, {
          scanType: scanCore.ScanType.QR_CODE, width: 1024, height: 1024,
          level: level, margin: 4
        });
      } catch (e) {
        // Retry at L, then leave normal text sharing available.
      }
    }
    return null;
  }

  static canScanCode(): boolean {
    return canIUse('SystemCapability.Multimedia.Scan.ScanBarcode');
  }

  static async copyText(text: string): Promise<void> {
    return ScheduleShareSystem.copyPlainText(ScheduleShareCodec.encodeDocument(ScheduleShareCodec.decode(text)));
  }

  static async copyPlainText(text: string): Promise<void> {
    const payload: string = ScheduleShareSystem.checkedInput(text);
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, payload);
      const property: pasteboard.PasteDataProperty = data.getProperty();
      property.shareOption = pasteboard.ShareOption.LOCALDEVICE;
      data.setProperty(property);
      await pasteboard.getSystemPasteboard().setData(data);
    } catch (e) {
      throw new ScheduleShareError(ScheduleShareErrorCode.systemFailed);
    }
  }

  // Call from the successful native PasteButton handler while the system has granted that gesture access.
  static async pasteText(): Promise<string> {
    let text: string;
    try {
      text = (await pasteboard.getSystemPasteboard().getData()).getPrimaryText();
    } catch (e) {
      throw new ScheduleShareError(ScheduleShareErrorCode.systemFailed);
    }
    return ScheduleShareSystem.checkedInput(text);
  }

  static async shareText(text: string): Promise<void> {
    return ScheduleShareSystem.sharePlainText(ScheduleShareCodec.encodeDocument(ScheduleShareCodec.decode(text)));
  }

  static async sharePlainText(text: string): Promise<void> {
    const payload: string = ScheduleShareSystem.checkedInput(text);
    if (!canIUse('SystemCapability.Collaboration.SystemShare')) {
      throw new ScheduleShareError(ScheduleShareErrorCode.systemUnavailable);
    }
    try {
      const controller: systemShare.ShareController = new systemShare.ShareController(new systemShare.SharedData({
        utd: uniformTypeDescriptor.UniformDataType.PLAIN_TEXT,
        content: payload
      }));
      await controller.show(AppContext.get(), { selectionMode: systemShare.SelectionMode.SINGLE });
    } catch (e) {
      throw new ScheduleShareError(ScheduleShareErrorCode.systemFailed);
    }
  }

  static async scanCode(): Promise<string> {
    if (!ScheduleShareSystem.canScanCode()) {
      throw new ScheduleShareError(ScheduleShareErrorCode.systemUnavailable);
    }
    let result: scanBarcode.ScanResult;
    try {
      // The system-owned scan UI also offers a user-driven album picker.
      result = await scanBarcode.startScanForResult(AppContext.get(), {
        scanTypes: [scanCore.ScanType.QR_CODE], enableMultiMode: false, enableAlbum: true
      });
    } catch (e) {
      const error: BusinessError = e as BusinessError;
      throw new ScheduleShareError(error.code === 1000500002 ?
        ScheduleShareErrorCode.cancelled : ScheduleShareErrorCode.systemFailed);
    }
    return ScheduleShareSystem.checkedInput(result.originalValue);
  }

  private static checkedInput(text: string): string {
    if (typeof text !== 'string' || text.trim().length === 0) {
      throw new ScheduleShareError(ScheduleShareErrorCode.invalid);
    }
    if (text.length > ScheduleShareCodec.maximumTextLength ||
      Utf8.bytes(text).length > ScheduleShareCodec.maximumTextLength) {
      throw new ScheduleShareError(ScheduleShareErrorCode.tooLarge);
    }
    return text;
  }
}
