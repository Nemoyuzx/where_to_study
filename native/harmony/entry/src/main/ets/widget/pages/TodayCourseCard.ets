import { WidgetCardContent } from '../WidgetCardContent';
import { WidgetCardView } from '../WidgetCardView';

const storage: LocalStorage = new LocalStorage();

@Entry(storage)
@Component
struct TodayCourseCard {
  @LocalStorageProp('card') card: WidgetCardContent = new WidgetCardContent();
  @LocalStorageProp('themeCustomized') themeCustomized: boolean = false;
  @LocalStorageProp('themePrimary') themePrimary: string = '#166B5D';
  @LocalStorageProp('themeAccent') themeAccent: string = '#E2BC62';
  @LocalStorageProp('themeBackground') themeBackground: string = '#FFFFFF';
  @LocalStorageProp('themeText') themeText: string = '#263240';
  @LocalStorageProp('themeSecondaryText') themeSecondaryText: string = '#4F5E6E';

  build() {
    Column() {
      WidgetCardView({
        card: this.card,
        customized: this.themeCustomized,
        primary: this.themePrimary,
        accent: this.themeAccent,
        canvasColor: this.themeBackground,
        ink: this.themeText,
        secondary: this.themeSecondaryText
      })
    }.width('100%').height('100%')
  }
}
