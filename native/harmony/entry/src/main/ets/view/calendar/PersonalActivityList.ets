import { AppTheme } from '../../common/AppTheme';
import { CalendarCourseSelection } from '../../common/CalendarCourseSelection';
import { PersonalActivity } from '../../common/PersonalActivity';
import { ScheduleSnapshot } from '../../common/Models';

@ComponentV2
export struct PersonalActivityList {
  @Param activities: PersonalActivity[] = [];
  @Param selection: CalendarCourseSelection = new CalendarCourseSelection();
  @Param schedule: ScheduleSnapshot | null = null;
  @Param label: string = '';
  @Param allDayLabel: string = '';
  @Param interactive: boolean = true;
  @Event onEdit: (activity: PersonalActivity) => void = () => {};

  private isSelected(activity: PersonalActivity): boolean {
    return this.selection.contains(CalendarCourseSelection.fromActivity(activity, this.allDayLabel).key);
  }

  private activate(activity: PersonalActivity, longPress: boolean): void {
    if (!this.interactive) { return; }
    if (longPress || this.selection.active) {
      this.selection.toggleEntry(this.schedule, CalendarCourseSelection.fromActivity(activity, this.allDayLabel));
    } else {
      this.onEdit(activity);
    }
  }

  build() {
    if (this.activities.length > 0) {
      Column({ space: 8 }) {
        Text(this.label)
          .fontSize(14).fontWeight(FontWeight.Bold).fontColor(AppTheme.text())
        ForEach(this.activities, (activity: PersonalActivity) => {
          Row({ space: 8 }) {
            Column({ space: 3 }) {
              Text((this.isSelected(activity) ? '✓ ' : '') + activity.title)
                .fontSize(14).fontWeight(FontWeight.Medium).fontColor(AppTheme.selectionText())
                .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(activity.timeLabel(this.allDayLabel) + (activity.location.length > 0 ? ' · ' + activity.location : ''))
                .fontSize(12).fontColor(AppTheme.secondaryText()).maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%').constraintSize({ minHeight: 42 })
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
          .borderRadius(8).backgroundColor(AppTheme.selectionSurface())
          .border({ radius: 8, width: this.isSelected(activity) ? 1 : 0, color: AppTheme.primary() })
          .accessibilityGroup(true).accessibilitySelected(this.isSelected(activity))
          .focusable(this.interactive)
          .id('calendar.activity.row.' + activity.id)
          .gesture(GestureGroup(GestureMode.Exclusive,
            LongPressGesture({ repeat: false }).onAction(() => this.activate(activity, true)),
            TapGesture().onAction(() => this.activate(activity, false))))
        }, (activity: PersonalActivity) => JSON.stringify(activity))
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }
}
