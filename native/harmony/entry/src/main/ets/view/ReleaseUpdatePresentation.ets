import { UIContext } from '@kit.ArkUI';
import { AppTheme } from '../common/AppTheme';
import { ReleaseUpdate } from '../net/ReleaseUpdateClient';
import { AppContext } from '../store/AppContext';

export class ReleaseUpdatePresentation {
  private static readonly appGalleryURL: string =
    'https://appgallery.huawei.com/app/detail?id=com.nemoyu.wheretostudy';

  static showNotes(ui: UIContext, release: ReleaseUpdate, text: (source: string) => string): void {
    const storeNote: string = text('商店可安装版本以应用商店为准。');
    ui.showAlertDialog({
      title: text('更新说明') + ' · ' + release.tag,
      message: release.notes.length > 0 ? release.notes + '\n\n' + storeNote : storeNote,
      primaryButton: { value: text('关闭提示'), action: (): void => {} },
      secondaryButton: {
        value: text('前往应用商店'),
        fontColor: AppTheme.primary(),
        action: (): void => { void ReleaseUpdatePresentation.openStore(ui, text('无法打开链接')); }
      }
    });
  }

  private static async openStore(ui: UIContext, error: string): Promise<void> {
    try {
      await AppContext.get().openLink(ReleaseUpdatePresentation.appGalleryURL);
    } catch (e) {
      ui.getPromptAction().showToast({ message: error });
    }
  }
}
