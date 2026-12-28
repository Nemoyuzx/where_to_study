import { LengthMetrics } from '@kit.ArkUI';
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
          Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center,
            space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(3) } }) {
            Text(AppLocalization.text('第 {period} 节', this.language, '').replace('{period}', end.label))
              .fontSize(12)
              .fontColor(AppTheme.secondaryText())
              .constraintSize({ minWidth: 46 })
            Text(end.time)
              .fontSize(14)
              .fontColor(AppTheme.text())
              .constraintSize({ minWidth: 50 })
            if (end.breakMinutes !== null) {
              Text(AppLocalization.text('课间', this.language, '') + ' ' + end.breakMinutes.toString() + ' ' +
                AppLocalization.text('分钟', this.language, ''))
                .fontSize(12)
                .fontColor(AppTheme.primary())
            }
          }
          .width('100%')
          .accessibilityGroup(true)
        }, (end: CoursePeriodEnd) => JSON.stringify([this.language, end.label, end.time, end.breakMinutes]))
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ top: 6 })
      .id('calendar.course-period-ends')
    }
  }
}
