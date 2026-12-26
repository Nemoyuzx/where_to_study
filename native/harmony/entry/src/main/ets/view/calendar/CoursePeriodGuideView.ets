import { CalendarTypography } from '../../common/CalendarTypography';
import { DeviceState } from '../../common/DeviceState';
import { CoursePeriodEnd } from '../../common/ScheduleLogic';

export class CoursePeriodGuideLayout {
  static readonly minimumCardWidth: number = 12;
  static readonly minimumLabeledCardWidth: number = 88;
  static readonly compactWidth: number = 4;
  static readonly labeledWidth: number = 36;

  static width(cardWidth: number): number {
    return cardWidth >= CoursePeriodGuideLayout.minimumLabeledCardWidth ?
      CoursePeriodGuideLayout.labeledWidth : CoursePeriodGuideLayout.compactWidth;
  }

  static rightPadding(ends: CoursePeriodEnd[], cardWidth: number, regularPadding: number): number {
    if (ends.length < 2 || cardWidth < CoursePeriodGuideLayout.minimumCardWidth) { return regularPadding; }
    // Keep the period labels in a separate area from the course content.
    return cardWidth >= CoursePeriodGuideLayout.minimumLabeledCardWidth ?
      CoursePeriodGuideLayout.labeledWidth + 4 : Math.max(regularPadding, CoursePeriodGuideLayout.compactWidth);
  }
}

@ComponentV2
export struct CoursePeriodGuideView {
  @Param ends: CoursePeriodEnd[] = [];
  @Param cardWidth: number = 0;
  @Param cardTop: number = 0;
  @Param cardHeight: number = 0;
  @Param axisStartMinute: number = 0;
  @Param hourHeight: number = 0;
  @Param tint: ResourceColor = Color.White;
  private readonly isPc: boolean = DeviceState.isPc2in1();

  private guideTop(endMinute: number): number {
    return (endMinute - this.axisStartMinute) / 60 * this.hourHeight - this.cardTop;
  }

  private canShowTime(time: string, top: number): boolean {
    if (this.cardWidth < CoursePeriodGuideLayout.minimumLabeledCardWidth || top >= this.cardHeight - 16) {
      return false;
    }
    const ui = this.getUIContext();
    const clockWidth: number = ui.px2vp(ui.getMeasureUtils().measureText({
      textContent: time,
      fontSize: CalendarTypography.fontSize(8, this.isPc).toString() + 'fp'
    }));
    return clockWidth <= CoursePeriodGuideLayout.labeledWidth;
  }

  build() {
    if (this.cardWidth >= CoursePeriodGuideLayout.minimumCardWidth && this.ends.length > 1) {
      Stack({ alignContent: Alignment.TopStart }) {
        ForEach(this.ends.slice(0, -1), (end: CoursePeriodEnd) => {
          if (this.guideTop(end.minute) > 0 && this.guideTop(end.minute) < this.cardHeight - 1) {
            Column({ space: 1 }) {
              Column()
                .width('100%')
                .height(1)
                .border({ width: { top: 0.7 }, color: this.tint, style: BorderStyle.Dashed })
                .opacity(0.7)
              if (this.canShowTime(end.time, this.guideTop(end.minute))) {
                Text(end.time)
                  .fontSize(CalendarTypography.fontSize(8, this.isPc))
                  .fontColor(this.tint)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Clip })
              }
            }
            .width(CoursePeriodGuideLayout.width(this.cardWidth))
            .position({ x: this.cardWidth - CoursePeriodGuideLayout.width(this.cardWidth), y: this.guideTop(end.minute) })
          }
        }, (end: CoursePeriodEnd) => end.label)
      }
      .width(this.cardWidth)
      .height(this.cardHeight)
      .clip(true)
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no')
    }
  }
}
