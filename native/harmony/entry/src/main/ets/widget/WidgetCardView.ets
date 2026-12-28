import { WidgetCardContent, WidgetCardRow } from './WidgetCardContent';

// The launcher and settings preview use the same card tree and color roles.
@ComponentV2
export struct WidgetCardView {
  @Param card: WidgetCardContent = new WidgetCardContent();
  @Param customized: boolean = false;
  @Param primary: string = '';
  @Param accent: string = '';
  @Param canvasColor: string = '';
  @Param ink: string = '';
  @Param secondary: string = '';

  private fg(): ResourceColor {
    return this.customized ? this.ink : $r('app.color.widget_text_primary');
  }

  private muted(): ResourceColor {
    return this.customized ? this.secondary : $r('app.color.widget_text_secondary');
  }

  private brand(): ResourceColor {
    return this.customized ? this.primary : $r('app.color.widget_primary');
  }

  private small(): boolean { return this.card.dimension === 2; }
  private large(): boolean { return this.card.dimension === 4; }

  @Builder
  titleBar() {
    Row({ space: 6 }) {
      Image($r('app.media.ic_widget_calendar'))
        .width(this.small() ? 18 : 21).height(this.small() ? 18 : 21)
        .fillColor(this.brand()).accessibilityLevel('no')
      Text(this.card.heading)
        .fontSize(this.small() ? 15 : 17).fontWeight(FontWeight.Bold)
        .fontColor(this.fg()).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (this.card.count.length > 0) {
        Text(this.card.count)
          .fontSize(this.small() ? 11 : 12).fontWeight(FontWeight.Medium).fontColor(this.muted())
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: this.small() ? '35%' : '30%' })
      }
    }
    .width('100%').height(this.small() ? 21 : 23).alignItems(VerticalAlign.Center)
    if (this.card.date.length > 0) {
      Row() {
        Text(this.card.date)
          .maxFontSize(this.small() ? 10 : 11).minFontSize(this.small() ? 8 : 9)
          .fontColor(this.muted()).fontWeight(FontWeight.Medium)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
        if (!this.small() && this.card.status.length > 0 && this.card.empty.length === 0) {
          Text(' · ' + this.card.status)
            .maxFontSize(11).minFontSize(9).fontWeight(FontWeight.Medium).fontColor(this.muted())
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: '56%' })
        }
      }
      .width('100%').height(this.small() ? 15 : this.large() ? 22 : 17).alignItems(VerticalAlign.Center)
    }
    if (this.small() && this.card.status.length > 0 && this.card.empty.length === 0) {
      Text(this.card.status)
        .fontWeight(FontWeight.Medium).fontColor(this.muted())
        .maxFontSize(11).minFontSize(9).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%').height(15)
    }
  }

  @Builder
  phaseBadge(row: WidgetCardRow) {
    Stack() {
      Column()
        .backgroundColor(row.inProgress ? this.brand() :
          this.customized ? this.accent : $r('app.color.widget_accent'))
        .opacity(row.inProgress ? 0.14 : 0.24)
        .borderRadius(9)
        .width('100%').height('100%')
      Text(row.phase)
        .fontSize(10).fontWeight(FontWeight.Bold).fontColor(this.fg())
        .padding({ left: 6, right: 6 })
        .textOverflow({ overflow: TextOverflow.Ellipsis }).maxLines(1)
    }
    .width(row.phase.length > 5 ? 80 : row.phase.length > 2 ? 44 : 34).height(17)
  }

  @Builder
  course(row: WidgetCardRow) {
    Row({ space: 8 }) {
      Column()
        .width(3).height(this.small() ? 28 : 31).borderRadius(2)
        .backgroundColor(row.phase.length > 0 ? this.brand() :
          this.customized ? this.accent : $r('app.color.widget_accent'))
      Column({ space: 1 }) {
        Row({ space: 5 }) {
          Text(row.title).layoutWeight(1)
            .fontSize(this.small() ? 12 : this.large() ? 15 : 14).fontWeight(FontWeight.Medium)
            .fontColor(row.phase.length > 0 ? this.brand() : this.fg())
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if ((!this.small() || row.upcoming) && row.phase.length > 0) {
            this.phaseBadge(row)
          }
        }
        .width('100%').alignItems(VerticalAlign.Center)
        if (row.time.length > 0 || row.details.length > 0) {
          Row() {
            if (row.time.length > 0) {
              Text(row.time)
                .fontSize(this.small() ? 10 : this.large() ? 12 : 11).fontColor(this.muted())
                .maxLines(1).constraintSize({ maxWidth: '100%' })
            }
            if (row.details.length > 0) {
              Text((row.time.length > 0 ? ' · ' : '') + row.details)
                .layoutWeight(1).maxFontSize(this.small() ? 10 : this.large() ? 12 : 11).minFontSize(9)
                .fontColor(this.muted()).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .width('100%').alignItems(VerticalAlign.Center)
        }
        if (row.periodEnds.length > 0) {
          Text(row.periodEnds).width('100%').maxFontSize(this.large() ? 11 : 10).minFontSize(9).fontColor(this.muted())
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .layoutWeight(1).alignItems(HorizontalAlign.Start)
    }
    .width('100%').alignItems(VerticalAlign.Center)
    .layoutWeight(row.periodEnds.length > 0 ? 1.42 : 1)
    .constraintSize({ maxHeight: (this.large() ? 41 : this.small() ? 34 : 37) + (row.periodEnds.length > 0 ? 14 : 0) })
  }

  @Builder
  emptyState() {
    Row({ space: 8 }) {
      if (this.card.date.length > 0) {
        Text(this.card.glyph).fontSize(13).fontWeight(FontWeight.Bold).fontColor(Color.White)
          .width(19).height(19).textAlign(TextAlign.Center).borderRadius(10).backgroundColor(this.brand())
      }
      Column({ space: 3 }) {
        Text(this.card.empty).fontSize(this.small() ? 13 : 15).fontWeight(FontWeight.Medium).fontColor(this.fg())
          .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        if (!this.small() && this.card.status.length > 0) {
          Text(this.card.status).fontSize(12).fontColor(this.muted())
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        }
      }
      .layoutWeight(1).alignItems(HorizontalAlign.Start)
    }
    .width('100%').margin({ top: this.large() ? 12 : 8 }).alignItems(VerticalAlign.Center)
  }

  @Builder
  today() {
    if (this.card.empty.length > 0) {
      this.emptyState()
    } else {
      ForEach(this.card.todayRows, (row: WidgetCardRow) => {
        this.course(row)
      }, (row: WidgetCardRow, index: number) => index.toString() + JSON.stringify(row))
      if (this.card.hint.length > 0) {
        Text(this.card.hint).fontSize(11).fontColor(this.muted()).width('100%').height(15)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
  }

  @Builder
  tomorrow() {
    Text(this.card.tomorrowTitle)
      .fontSize(11).fontWeight(FontWeight.Bold).fontColor(this.muted())
      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      .width('100%').height(this.large() ? 21 : 18)
    ForEach(this.card.tomorrowRows, (row: WidgetCardRow) => {
      this.course(row)
    }, (row: WidgetCardRow, index: number) => index.toString() + JSON.stringify(row))
  }

  build() {
    Column() {
      this.titleBar()
      Blank().height(this.large() ? 4 : 2)
      this.today()
      if (this.card.tomorrowRows.length > 0) {
        this.tomorrow()
      }
    }
    .padding({ left: this.small() ? 11 : 14, right: this.small() ? 11 : 14,
      top: this.large() ? 14 : 10, bottom: this.large() ? 14 : 10 })
    .width('100%').height('100%')
    .alignItems(HorizontalAlign.Start)
    .borderRadius(20)
    .backgroundColor(this.customized ? this.canvasColor : $r('app.color.widget_background'))
  }
}
