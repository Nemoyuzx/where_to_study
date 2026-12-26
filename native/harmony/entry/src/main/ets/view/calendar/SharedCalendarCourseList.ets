import { AppTheme } from '../../common/AppTheme';
import { AppLanguage } from '../../common/AppLocalization';
import { CalendarTypography } from '../../common/CalendarTypography';
import { DeviceState } from '../../common/DeviceState';
import { ScheduleLogic } from '../../common/ScheduleLogic';
import { CoursePeriodEndList } from './CoursePeriodEndList';
import { SharedCalendarCourse, SharedCalendarProjection } from './SharedCalendarProjection';

@ComponentV2
export struct SharedCalendarMarker {
  @Param language: AppLanguage = AppLanguage.simplifiedChinese;
  @Param compact: boolean = true;
  @Param tint: ResourceColor = AppTheme.secondaryText();
  private readonly isPc: boolean = DeviceState.isPc2in1();

  build() {
    Text(SharedCalendarProjection.shortLabel(this.language))
      .fontSize(CalendarTypography.fontSize(this.compact ? 8 : 10, this.isPc))
      .fontWeight(FontWeight.Bold)
      .fontColor(this.tint)
      .accessibilityLevel('no')
  }
}

@ComponentV2
export struct SharedCalendarCourseList {
  @Param entries: SharedCalendarCourse[] = [];
  @Param language: AppLanguage = AppLanguage.simplifiedChinese;
  @Param showHeading: boolean = true;
  @Param showPeriodEnds: boolean = false;

  build() {
    Column({ space: 10 }) {
      if (this.showHeading) {
        Text(SharedCalendarProjection.title(this.language))
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.text())
      }
      ForEach(this.entries, (entry: SharedCalendarCourse) => {
        Column({ space: 3 }) {
          Text(entry.course.name)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(AppTheme.text())
            .width('100%')
          Text(entry.owner + ' · ' + entry.course.timeRange)
            .fontSize(12)
            .fontColor(AppTheme.secondaryText())
            .width('100%')
          if (entry.course.room.length > 0) {
            Text(entry.course.room).fontSize(12).fontColor(AppTheme.secondaryText()).width('100%')
          }
          if (this.showPeriodEnds) {
            CoursePeriodEndList({ ends: ScheduleLogic.coursePeriodEnds(entry.course), language: this.language })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding(8)
        .border({ width: 1, radius: 6, color: AppTheme.selectedDate(), style: BorderStyle.Dashed })
        .borderRadius(6)
        .backgroundColor(AppTheme.surfaceVariant())
      }, (entry: SharedCalendarCourse) => entry.id)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .id('calendar.shared.course-list')
  }
}
