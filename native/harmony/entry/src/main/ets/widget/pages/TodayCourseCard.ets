// 今日课程卡片 UI，对应 iOS 端 TodayCourseWidgetCard.swift 与
// Android 端 widget_today_course.xml（增强版）：
// 标题行 + 日期/状态上下文 + 最多 6 行课程（高亮前缀 + 强调条）+ 空态。
// 卡片运行环境仅支持受限 ArkTS 子集，这里只使用基础容器与 Text。
@Entry
@Component
struct TodayCourseCard {
  @LocalStorageProp('themeCustomized') themeCustomized: boolean = false;
  @LocalStorageProp('themePrimary') themePrimary: string = '#166B5D';
  @LocalStorageProp('themePrimaryFill') themePrimaryFill: string = '#166B5D';
  @LocalStorageProp('themeAccent') themeAccent: string = '#E2BC62';
  @LocalStorageProp('themeBackground') themeBackground: string = '#FFFFFF';
  @LocalStorageProp('themeText') themeText: string = '#263240';
  @LocalStorageProp('themeSecondaryText') themeSecondaryText: string = '#4F5E6E';
  @LocalStorageProp('todayTitle') todayTitle: string = '今日课程';
  @LocalStorageProp('todayCountText') todayCountText: string = '';
  @LocalStorageProp('dateContext') dateContext: string = '';
  @LocalStorageProp('statusText') statusText: string = '';
  @LocalStorageProp('compact') compact: boolean = true;
  @LocalStorageProp('course1Name') course1Name: string = '';
  @LocalStorageProp('course1Details') course1Details: string = '';
  @LocalStorageProp('course1PeriodEnds') course1PeriodEnds: string = '';
  @LocalStorageProp('course1Highlighted') course1Highlighted: boolean = false;
  @LocalStorageProp('course1Group') course1Group: string = '';
  @LocalStorageProp('course2Name') course2Name: string = '';
  @LocalStorageProp('course2Details') course2Details: string = '';
  @LocalStorageProp('course2PeriodEnds') course2PeriodEnds: string = '';
  @LocalStorageProp('course2Highlighted') course2Highlighted: boolean = false;
  @LocalStorageProp('course2Group') course2Group: string = '';
  @LocalStorageProp('course3Name') course3Name: string = '';
  @LocalStorageProp('course3Details') course3Details: string = '';
  @LocalStorageProp('course3PeriodEnds') course3PeriodEnds: string = '';
  @LocalStorageProp('course3Highlighted') course3Highlighted: boolean = false;
  @LocalStorageProp('course3Group') course3Group: string = '';
  @LocalStorageProp('course4Name') course4Name: string = '';
  @LocalStorageProp('course4Details') course4Details: string = '';
  @LocalStorageProp('course4PeriodEnds') course4PeriodEnds: string = '';
  @LocalStorageProp('course4Highlighted') course4Highlighted: boolean = false;
  @LocalStorageProp('course4Group') course4Group: string = '';
  @LocalStorageProp('course5Name') course5Name: string = '';
  @LocalStorageProp('course5Details') course5Details: string = '';
  @LocalStorageProp('course5PeriodEnds') course5PeriodEnds: string = '';
  @LocalStorageProp('course5Highlighted') course5Highlighted: boolean = false;
  @LocalStorageProp('course5Group') course5Group: string = '';
  @LocalStorageProp('course6Name') course6Name: string = '';
  @LocalStorageProp('course6Details') course6Details: string = '';
  @LocalStorageProp('course6PeriodEnds') course6PeriodEnds: string = '';
  @LocalStorageProp('course6Highlighted') course6Highlighted: boolean = false;
  @LocalStorageProp('course6Group') course6Group: string = '';
  @LocalStorageProp('moreHint') moreHint: string = '';
  @LocalStorageProp('emptyGlyph') emptyGlyph: string = '';
  @LocalStorageProp('emptyText') emptyText: string = '';

  private rows(): string[][] {
    const names: string[][] = [];
    if (this.course1Name.length > 0) {
      names.push([this.course1Name, this.course1Details, this.course1Highlighted ? '1' : '0',
        this.course1Group, this.course1PeriodEnds]);
    }
    if (this.course2Name.length > 0) {
      names.push([this.course2Name, this.course2Details, this.course2Highlighted ? '1' : '0',
        this.course2Group, this.course2PeriodEnds]);
    }
    if (this.course3Name.length > 0) {
      names.push([this.course3Name, this.course3Details, this.course3Highlighted ? '1' : '0',
        this.course3Group, this.course3PeriodEnds]);
    }
    if (this.course4Name.length > 0) {
      names.push([this.course4Name, this.course4Details, this.course4Highlighted ? '1' : '0',
        this.course4Group, this.course4PeriodEnds]);
    }
    if (this.course5Name.length > 0) {
      names.push([this.course5Name, this.course5Details, this.course5Highlighted ? '1' : '0',
        this.course5Group, this.course5PeriodEnds]);
    }
    if (this.course6Name.length > 0) {
      names.push([this.course6Name, this.course6Details, this.course6Highlighted ? '1' : '0',
        this.course6Group, this.course6PeriodEnds]);
    }
    return names;
  }

  @Builder
  courseRow(name: string, details: string, highlighted: boolean, periodEnds: string) {
    Row() {
      // 强调条：高亮课程用主色，其余金色（对应 Android/Apple）。
      Column()
        .width(3)
        .height(this.compact ? 26 : 30)
        .borderRadius(1.5)
        .backgroundColor(highlighted ?
          (this.themeCustomized ? this.themePrimaryFill : $r('app.color.app_primary_fill')) :
          (this.themeCustomized ? this.themeAccent : $r('app.color.widget_accent')))
      Column({ space: 1 }) {
        Text(name)
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.themeCustomized ? this.themeText : $r('app.color.widget_text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(details)
          .fontSize(11)
          .fontColor(this.themeCustomized ? this.themeSecondaryText : $r('app.color.widget_text_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (periodEnds.length > 0) {
          Text(periodEnds)
            .fontSize(10)
            .fontColor(this.themeCustomized ? this.themeSecondaryText : $r('app.color.widget_text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 8 })
    }
    .width('100%')
    .height(this.compact ? 30 : periodEnds.length > 0 ? 48 : 34)
    .alignItems(VerticalAlign.Center)
  }

  build() {
    Column() {
      // 标题行
      Row() {
        Text(this.todayTitle)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.themeCustomized ? this.themeText : $r('app.color.widget_text_primary'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.todayCountText)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.themeCustomized ? this.themeSecondaryText : $r('app.color.widget_text_secondary'))
      }
      .width('100%')
      .height(26)
      .alignItems(VerticalAlign.Center)

      if (this.dateContext.length > 0) {
        Text(this.dateContext)
          .fontSize(this.compact ? 10 : 11)
          .fontColor(this.themeCustomized ? this.themeSecondaryText : $r('app.color.widget_text_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .height(this.compact ? 12 : 15)
      }
      if (this.statusText.length > 0 && this.emptyText.length === 0) {
        Text(this.statusText)
          .fontSize(11)
          .minFontSize(9)
          .maxFontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.themeCustomized ? this.themeText : $r('app.color.widget_text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .height(this.compact ? 14 : 16)
      }
      Blank().height(this.compact ? 2 : 4)

      if (this.emptyText.length > 0) {
        Row({ space: 9 }) {
          Text(this.emptyGlyph)
            .fontSize(22)
            .fontColor(this.themeCustomized ? this.themePrimary : $r('app.color.widget_primary'))
          Column({ space: 2 }) {
            Text(this.emptyText)
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.themeCustomized ? this.themeText : $r('app.color.widget_text_primary'))
              .maxLines(3)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            if (this.statusText.length > 0) {
              Text(this.statusText)
                .fontSize(11)
                .fontColor(this.themeCustomized ? this.themeSecondaryText : $r('app.color.widget_text_secondary'))
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .layoutWeight(1)
        .alignItems(VerticalAlign.Center)
      } else {
        Column({ space: 0 }) {
          ForEach(this.rows(), (row: string[], index: number) => {
            if (row[3].length > 0) {
              Text(row[3])
                .fontSize(11)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.themeCustomized ? this.themeSecondaryText : $r('app.color.widget_text_secondary'))
                .height(this.compact ? 16 : 18)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }
            this.courseRow(row[0], row[1], row[2] === '1', row[4])
          }, (row: string[], index: number) => 'row.' + row.join('|') + '.' + index.toString())
          if (this.moreHint.length > 0) {
            Text(this.moreHint)
              .fontSize(11)
              .fontColor(this.themeCustomized ? this.themeSecondaryText : $r('app.color.widget_text_secondary'))
              .maxLines(1)
              .width('100%')
              .margin({ top: 2 })
          }
        }
        .width('100%')
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
    }
    .padding(12)
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Start)
    .borderRadius(16)
    .backgroundColor(this.themeCustomized ? this.themeBackground : $r('app.color.widget_background'))
  }
}
