import { uniformTypeDescriptor } from '@kit.ArkData';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { systemShare } from '@kit.ShareKit';
import { ScheduleShareCodec, ScheduleShareError, ScheduleShareErrorCode } from '../common/ScheduleShare';
import { Utf8 } from '../common/Utf8';
import { AppContext } from '../store/AppContext';

export class ScheduleShareSystem {
  // ArkUI's QRCode component can truncate oversized input. Count UTF-8 bytes
  // so a QR never carries just a prefix of a non-ASCII schedule.
  static readonly maximumQRCodeBytes: number = 512;

  static canShowQRCode(text: string): boolean {
    return text.startsWith(ScheduleShareCodec.prefix) && text.length > ScheduleShareCodec.prefix.length &&
      text.length <= ScheduleShareSystem.maximumQRCodeBytes &&
      Utf8.bytes(text).length <= ScheduleShareSystem.maximumQRCodeBytes;
  }

  static canScanCode(): boolean {
    return canIUse('SystemCapability.Multimedia.Scan.ScanBarcode');
  }

  static async copyText(text: string): Promise<void> {
    const payload: string = ScheduleShareCodec.encodeDocument(ScheduleShareCodec.decode(text));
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
    const payload: string = ScheduleShareCodec.encodeDocument(ScheduleShareCodec.decode(text));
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
