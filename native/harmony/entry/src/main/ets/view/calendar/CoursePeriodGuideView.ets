@ComponentV2
export struct CoursePeriodGuideView {
  @Param breakMinutes: number[] = [];
  @Param cardWidth: number = 0;
  @Param cardTop: number = 0;
  @Param cardHeight: number = 0;
  @Param axisStartMinute: number = 0;
  @Param hourHeight: number = 0;
  @Param tint: ResourceColor = Color.White;
  @Param textAreaHeight: number = 0;
  @Param textAreaWidth: number = 0;

  // Only extend a dash across free space. Narrow cards retain an edge tick.
  private guideWidth(minute: number): number {
    const start: number = this.guideTop(minute) < this.textAreaHeight ? this.textAreaWidth : 6;
    return Math.max(4, this.cardWidth - start - 2);
  }

  private guideTop(endMinute: number): number {
    return (endMinute - this.axisStartMinute) / 60 * this.hourHeight - this.cardTop;
  }

  build() {
    if (this.cardWidth >= 12 && this.breakMinutes.length > 0) {
      Stack({ alignContent: Alignment.TopStart }) {
        ForEach(this.breakMinutes, (minute: number) => {
          if (this.guideTop(minute) > 0 && this.guideTop(minute) < this.cardHeight - 1) {
            Column()
              .width(this.guideWidth(minute))
              .height(1)
              .border({ width: { top: 0.7 }, color: this.tint, style: BorderStyle.Dashed })
              .opacity(0.7)
              .position({ x: this.cardWidth - this.guideWidth(minute) - 1, y: this.guideTop(minute) })
          }
        }, (minute: number) => minute.toString())
      }
      .width(this.cardWidth)
      .height(this.cardHeight)
      .clip(true)
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no')
    }
  }
}
