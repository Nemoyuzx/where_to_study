import { AppModel } from '../model/AppModel';
import { AppTheme } from '../common/AppTheme';
import { AdaptiveLayoutPolicy, DeviceState, PhoneNavigationLayout } from '../common/DeviceState';

// A single indication in the current header, or the brand row on large screens.
@ComponentV2
export struct SampleModeIndicator {
  @Consumer('appModel') model: AppModel = new AppModel();
  @Consumer('rootContentWidth') rootWidth: number = 0;
  @Consumer('rootWindowHeight') rootHeight: number = 0;
  @Param standalone: boolean = false;

  private showInSidebar(): boolean {
    return AdaptiveLayoutPolicy.useSidebar(this.rootWidth) &&
      !(PhoneNavigationLayout.useRail(this.rootWidth, this.rootHeight) && DeviceState.instance().allowsExpandedLayout());
  }

  build() {
    if (this.model.isSampleMode() && (this.standalone || !this.showInSidebar())) {
      Button({ type: ButtonType.Normal }) {
        SymbolGlyph($r('sys.symbol.eye'))
          .fontSize('15vp')
          .fontColor([AppTheme.state.dark ? '#F4CA76' : '#855400'])
          .accessibilityLevel('no')
      }
      .width(28).height(26).padding(0).borderRadius(8)
      .responseRegion({ x: -6, y: -7, width: 40, height: 40 })
      .backgroundColor(AppTheme.state.dark ? '#483817' : '#FFF0CB')
      .hitTestBehavior(HitTestMode.Block)
      .accessibilityGroup(true)
      .accessibilityText(this.model.text('示例数据 · 不连接北邮教务服务'))
      .accessibilityDescription(this.model.text('示例数据 · 不连接北邮教务服务'))
      .id('sample_mode_indicator')
      .onClick(() => {
        this.getUIContext().getPromptAction().showToast({
          message: this.model.text('示例数据 · 不连接北邮教务服务')
        });
      })
    }
  }
}
