import { AppLanguage, AppLocalization } from '../../common/AppLocalization';
import { AppTheme } from '../../common/AppTheme';
import { CoursePeriodEnd } from '../../common/ScheduleLogic';

@ComponentV2
export struct CoursePeriodEndList {
  @Param ends: CoursePeriodEnd[] = [];
  @Param language: AppLanguage = AppLanguage.simplifiedChinese;

  build() {
    if (this.ends.length > 0) {
      Column({ space: 6 }) {
        Text(AppLocalization.text('每节下课时间', this.language, ''))
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.text())
        ForEach(this.ends, (end: CoursePeriodEnd) => {
          Row({ space: 10 }) {
            Text(AppLocalization.text('第 {period} 节', this.language, '').replace('{period}', end.label))
              .fontSize(12)
              .fontColor(AppTheme.secondaryText())
              .layoutWeight(1)
            Text(end.time)
              .fontSize(12)
              .fontColor(AppTheme.text())
          }
          .width('100%')
          .accessibilityGroup(true)
        }, (end: CoursePeriodEnd) => end.label)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ top: 6 })
      .id('calendar.course-period-ends')
    }
  }
}
