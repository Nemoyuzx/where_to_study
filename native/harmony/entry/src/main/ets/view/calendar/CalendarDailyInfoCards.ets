// 月视图日期详情中的共享卡片：课程作业、黄历宜忌、统一 DDL。
// Mobile 与 Expanded 教学日历复用，确保顺序、来源声明和开关语义一致。
import { AppTheme } from '../../common/AppTheme';
import { DeadlineVisual } from '../../common/DeadlineVisual';
import { DateParts, StrictDates } from '../../common/StrictDates';
import { AppModel } from '../../model/AppModel';
import { CalendarCourseSelection, CalendarSelectionEntry, CalendarSelectionKind } from '../../common/CalendarCourseSelection';
import { CalendarCourseworkItem, CalendarCourseworkProjection } from './CalendarCourseworkProjection';
import { QMPlusSession } from '../QMPlusSession';
import {
  AlmanacInfo, AssignmentDeadlineItem, CalendarDailyInfoSources, PublicDeadlineItem,
  PublicDeadlineKindInfo, PublicDeadlineSnapshot, PublicDeadlineSource
} from '../../net/CalendarDailyInfoClient';
import { AppContext } from '../../store/AppContext';
import { AppLocalization, LocalizationValues } from '../../common/AppLocalization';
import { TeachingCalendarLogic } from './CalendarLogic';
import { ShuttleQueryLayout } from '../ShuttleQueryLayout';

@ComponentV2
export struct CalendarDailyInfoCards {
  @Consumer('appModel') model: AppModel = new AppModel();
  @Param day: DateParts = StrictDates.todayParts();
  @Param courseSelection: CalendarCourseSelection = new CalendarCourseSelection();
  @Param qmPlusSession: QMPlusSession = new QMPlusSession();
  @Param selectionInteractive: boolean = true;
  private favoriteFeedbackRevision: number = 0;
  @Local almanacAdviceWidth: number = 0;
  @Local almanacFontScale: number = 1;

  aboutToAppear(): void {
    this.updateAlmanacFontScale();
  }

  private updateAlmanacFontScale(): void {
    try {
      this.almanacFontScale = ShuttleQueryLayout.fontScale(AppContext.get().config.fontSizeScale ?? 1);
    } catch (e) {
      this.almanacFontScale = 1;
    }
  }

  aboutToDisappear(): void {
    this.favoriteFeedbackRevision++;
  }

  private date(): string {
    return StrictDates.formatDateParts(this.day);
  }

  private open(url: string): void {
    try {
      AppContext.get().openLink(url);
    } catch (e) {
      // 系统无法打开链接时保持在当前页。
    }
  }

  private assignments(): AssignmentDeadlineItem[] {
    return this.model.assignmentDeadlinesByDate.get(this.date()) ?? [];
  }

  private almanac(): AlmanacInfo | null {
    return this.model.almanacByDate.get(this.date()) ?? null;
  }

  private deadlineSnapshot(): PublicDeadlineSnapshot | null {
    return this.model.publicDeadlinesByDate.get(this.date()) ?? null;
  }

  private enabledDeadlineItems(): PublicDeadlineItem[] {
    return this.model.deadlineItems(this.date());
  }

  private showsContestSource(): boolean {
    return this.model.competitionDeadlinesEnabled || this.model.conferenceDeadlinesEnabled ||
      this.model.summerCampDeadlinesEnabled ||
      this.model.hackathonDeadlinesEnabled || this.enabledDeadlineItems().some(
        (item: PublicDeadlineItem): boolean => item.source === PublicDeadlineSource.contestDDL);
  }

  private showsSchoolSource(): boolean {
    return this.model.schoolContestNoticesEnabled || this.enabledDeadlineItems().some(
      (item: PublicDeadlineItem): boolean => item.source === PublicDeadlineSource.schoolNotice);
  }

  private customSources(): PublicDeadlineItem[] {
    const result: PublicDeadlineItem[] = [];
    const seen: Set<string> = new Set<string>();
    for (const item of this.enabledDeadlineItems()) {
      if (item.source !== PublicDeadlineSource.custom) {
        continue;
      }
      const key: string = (item.sourceName ?? '') + '\u001f' + (item.sourceHomepage ?? '');
      if (!seen.has(key)) {
        seen.add(key);
        result.push(item);
      }
    }
    return result;
  }

  build() {
    Column({ space: 10 }) {
      this.assignmentCard()
      if (this.model.almanacEnabled) {
        this.almanacCard()
      }
      if (this.model.hasEnabledPublicDeadlines()) {
        this.publicDeadlineCard()
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  assignmentCard() {
    Column({ space: 8 }) {
      this.cardTitle('课程作业 DDL')
      if (this.assignments().length > 0) {
        ForEach(this.assignments(), (item: AssignmentDeadlineItem) => {
          this.assignmentRow(item)
        }, (item: AssignmentDeadlineItem) => 'assignment.' + this.date() + '.' + item.key())
      } else {
        Text(this.model.text(this.model.assignmentUnavailableByDate.get(this.date()) ??
          '当天暂无课程作业 DDL'))
          .fontSize(13)
          .fontColor(this.model.loadingAssignmentDates.has(this.date()) ?
            AppTheme.secondaryText() :
            (this.model.assignmentUnavailableByDate.has(this.date()) ? AppTheme.danger() :
              AppTheme.secondaryText()))
          .lineHeight(18)
          .width('100%')
          .onClick(() => {
            if (!this.model.loadingAssignmentDates.has(this.date()) &&
              this.model.assignmentUnavailableByDate.has(this.date())) {
              this.model.retryAssignments(this.date());
            }
          })
      }
      this.sourceLink('第三方来源：北京邮电大学云课堂', CalendarDailyInfoSources.assignments)
      if (this.courseSelection.active) {
        ForEach(this.qmItems(), (item: CalendarCourseworkItem) => {
          Column({ space: 2 }) {
            Text((this.courseSelection.contains(this.qmSelection(item).key) ? '✓ ' : '') + item.title)
              .fontSize(13).fontColor(AppTheme.text())
            Text('QMplus · ' + this.deadlineTime(item.deadline)).fontSize(11).fontColor(AppTheme.secondaryText())
          }.width('100%').padding(6).alignItems(HorizontalAlign.Start).borderRadius(6)
            .backgroundColor(this.courseSelection.contains(this.qmSelection(item).key) ? AppTheme.selection() : Color.Transparent)
            .accessibilitySelected(this.courseSelection.contains(this.qmSelection(item).key))
            .gesture(GestureGroup(GestureMode.Exclusive,
              LongPressGesture({ repeat: false }).onAction(() => this.selectEntry(this.qmSelection(item), true)),
              TapGesture().onAction(() => this.selectEntry(this.qmSelection(item), false))))
        }, (item: CalendarCourseworkItem) => 'selected-qm.' + item.key)
      }
    }
    .padding(14)
    .width('100%')
    .borderRadius(10)
    .border({ radius: 10, width: 1, color: AppTheme.border() })
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  private assignmentSelection(item: AssignmentDeadlineItem): CalendarSelectionEntry {
    return CalendarCourseSelection.fromDeadline(CalendarSelectionKind.assignment, 'ucloud.' + item.key(),
      item.title, item.deadline, this.day);
  }

  private customSelection(item: PublicDeadlineItem): CalendarSelectionEntry {
    return CalendarCourseSelection.fromDeadline(CalendarSelectionKind.custom, this.model.favoriteDeadlineKey(item),
      item.name, item.deadline, this.day);
  }

  private qmSelection(item: CalendarCourseworkItem): CalendarSelectionEntry {
    return CalendarCourseSelection.fromDeadline(item.kind === 'quiz' ? CalendarSelectionKind.quiz :
      CalendarSelectionKind.assignment, item.key, item.title, item.deadline, this.day);
  }

  private selectEntry(entry: CalendarSelectionEntry, longPress: boolean): void {
    if (this.selectionInteractive && (longPress || this.courseSelection.active)) {
      this.courseSelection.toggleEntry(this.model.schedule, entry);
    }
  }

  private qmItems(): CalendarCourseworkItem[] {
    return this.model.qmplusEnabled && !this.model.isSampleMode() ?
      CalendarCourseworkProjection.qm(this.date(), this.qmPlusSession.snapshot) : [];
  }

  @Builder
  assignmentRow(item: AssignmentDeadlineItem) {
    Row({ space: 9 }) {
      Column()
        .width(4)
        .height(38)
        .borderRadius(2)
        .backgroundColor(AppTheme.assignment())
      Column({ space: 2 }) {
        Text((this.courseSelection.contains(this.assignmentSelection(item).key) ? '✓ ' : '') + item.title)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(AppTheme.text())
          .maxLines(2)
        Text(this.assignmentSubtitle(item))
          .fontSize(11)
          .fontColor(AppTheme.secondaryText())
          .maxLines(2)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .backgroundColor(this.courseSelection.contains(this.assignmentSelection(item).key) ? AppTheme.selection() : Color.Transparent)
    .borderRadius(6)
    .accessibilitySelected(this.courseSelection.contains(this.assignmentSelection(item).key))
    .accessibilityDescription(item.title + ' · ' + this.date() + ' · ' + this.deadlineTime(item.deadline))
    .id('calendar.selection.assignment.' + item.key())
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture({ repeat: false }).onAction(() => this.selectEntry(this.assignmentSelection(item), true)),
      TapGesture().onAction(() => this.selectEntry(this.assignmentSelection(item), false))))
  }

  private assignmentSubtitle(item: AssignmentDeadlineItem): string {
    const parts: string[] = [];
    if (item.courseName !== null) {
      parts.push(item.courseName as string);
    }
    parts.push(this.deadlineTime(item.deadline));
    if (item.status !== null) {
      // The assignment status comes from UCloud and remains verbatim, just
      // like course, assignment, contest, weather, and almanac content.
      parts.push(item.status as string);
    }
    return parts.join(' · ');
  }

  @Builder
  almanacCard() {
    Column({ space: 8 }) {
      this.cardTitle('黄历信息')
      if (this.almanac() !== null) {
        // 卡片随 @Param day 原位更新；仅重建按值捕获 info 的内容，避免切换两个
        // 已有缓存的日期时继续显示前一天黄历，也无需销毁整组每日信息卡片。
        ForEach([this.date()], (dateKey: string) => {
          this.almanacContent(this.almanac() as AlmanacInfo)
        }, (dateKey: string) => 'almanac-content.' + dateKey)
      } else if (this.model.loadingAlmanacDates.has(this.date())) {
        Text(this.model.text('正在获取黄历与宜忌…'))
          .fontSize(13)
          .fontColor(AppTheme.secondaryText())
      } else if (this.model.almanacErrors.has(this.date())) {
        Text(this.model.text(this.model.almanacErrors.get(this.date()) ??
          '黄历获取失败。') + ' ' + this.model.text('点击重试'))
          .fontSize(13)
          .fontColor(AppTheme.danger())
          .lineHeight(18)
          .onClick(() => {
            this.model.loadCalendarDailyInfo(this.date(), true, false);
          })
      } else {
        Text(this.model.text('暂无黄历信息'))
          .fontSize(13)
          .fontColor(AppTheme.secondaryText())
      }
      Row({ space: 8 }) {
        Text(this.model.text('民俗信息仅供参考 · 第三方来源：UAPI'))
          .fontSize(11)
          .fontColor(AppTheme.secondaryText())
          .onClick(() => {
            this.open(CalendarDailyInfoSources.uapiOrigin);
          })
        Text(this.model.text('宜忌：Timeless API'))
          .fontSize(11)
          .fontColor(AppTheme.primary())
          .onClick(() => {
            this.open(CalendarDailyInfoSources.timelessOrigin);
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .padding(14)
    .width('100%')
    .borderRadius(10)
    .border({ radius: 10, width: 1, color: AppTheme.border() })
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  almanacContent(info: AlmanacInfo) {
    Text(AppLocalization.format('{weekday} · 农历{lunar} · {zodiac}年',
      new LocalizationValues('weekday', info.weekday, 'lunar', info.lunarDate, 'zodiac', info.zodiac),
      this.model.resolvedLanguage(), this.model.systemLanguageID))
      .fontSize(13)
      .fontWeight(FontWeight.Medium)
      .fontColor(AppTheme.text())
      .width('100%')
    Text(AppLocalization.format('干支：{year}年 {month}月 {day}日',
      new LocalizationValues('year', info.ganzhiYear, 'month', info.ganzhiMonth, 'day', info.ganzhiDay),
      this.model.resolvedLanguage(), this.model.systemLanguageID))
      .fontSize(12)
      .fontColor(AppTheme.secondaryText())
      .width('100%')
    if (this.festivalText(info).length > 0) {
      Text(this.festivalText(info))
        .fontSize(12)
        .fontColor(AppTheme.secondaryText())
        .width('100%')
    }
    if (info.yi !== null) {
      this.almanacAdviceRow('宜', info.yi as string, AppTheme.primary())
    }
    if (info.ji !== null) {
      this.almanacAdviceRow('忌', info.ji as string, AppTheme.danger())
    }
  }

  private festivalText(info: AlmanacInfo): string {
    const values: string[] = [];
    if (info.solarTerm !== null) {
      values.push(info.solarTerm as string);
    }
    if (info.lunarFestival !== null) {
      values.push(info.lunarFestival as string);
    }
    if (info.solarFestival !== null) {
      values.push(info.solarFestival as string);
    }
    return values.join(' · ');
  }

  @Builder
  almanacAdviceRow(label: string, value: string, color: ResourceColor) {
    Column({ space: 0 }) {
      if (TeachingCalendarLogic.almanacAdviceUsesVertical(this.almanacAdviceWidth,
        this.measuredAlmanacLabelWidth(label), this.almanacFontScale)) {
        Column({ space: 8 }) {
          this.almanacAdviceLabel(label, color)
          Text(value)
            .fontSize(12)
            .fontColor(AppTheme.text())
            .lineHeight(17)
            .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      } else {
        Row({ space: 8 }) {
          this.almanacAdviceLabel(label, color)
          Text(value)
            .fontSize(12)
            .fontColor(AppTheme.text())
            .lineHeight(17)
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }
    }
    .width('100%')
    .onAreaChange((oldArea: Area, newArea: Area) => {
      this.almanacAdviceWidth = Number(newArea.width);
      this.updateAlmanacFontScale();
    })
  }

  private measuredAlmanacLabelWidth(label: string): number {
    return this.getUIContext().px2vp(this.getUIContext().getMeasureUtils().measureText({
      textContent: this.model.text(label),
      fontSize: (12 * this.almanacFontScale).toString() + 'vp',
      fontWeight: FontWeight.Bold
    }));
  }

  @Builder
  almanacAdviceLabel(label: string, color: ResourceColor) {
    Text(this.model.text(label))
      .fontSize(12)
      .fontWeight(FontWeight.Bold)
      .fontColor(Color.White)
      .width(this.almanacAdviceWidth > 0 ? TeachingCalendarLogic.almanacAdviceLabelWidth(
        this.almanacAdviceWidth, this.measuredAlmanacLabelWidth(label)) : '100%')
      .padding({ left: 6, right: 6, top: 4, bottom: 4 })
      .textAlign(TextAlign.Center)
      .borderRadius(12)
      .backgroundColor(color)
  }

  @Builder
  publicDeadlineCard() {
    Column({ space: 8 }) {
      this.cardTitle('DDL · 公开活动与校内通知')
      if (this.enabledDeadlineItems().length > 0) {
        ForEach(this.enabledDeadlineItems(), (item: PublicDeadlineItem) => {
          this.publicDeadlineRow(item)
        }, (item: PublicDeadlineItem) => 'public-deadline.' + this.date() + '.' +
          this.model.favoriteDeadlineKey(item))
      } else if (this.deadlineSnapshot() !== null) {
          Text(this.model.text('当天暂无已启用类别的 DDL'))
            .fontSize(13)
            .fontColor(AppTheme.secondaryText())
      } else if (this.model.loadingPublicDeadlineDates.has(this.date())) {
        Text(this.model.text('正在获取当天 DDL…'))
          .fontSize(13)
          .fontColor(AppTheme.secondaryText())
      } else if (this.model.publicDeadlineErrors.has(this.date())) {
        Text(this.model.text(this.model.publicDeadlineErrors.get(this.date()) ??
          'DDL 获取失败。') + ' ' + this.model.text('点击重试'))
          .fontSize(13)
          .fontColor(AppTheme.danger())
          .lineHeight(18)
          .onClick(() => {
            this.model.loadCalendarDailyInfo(this.date(), false, true);
          })
      } else {
        Text(this.model.text('暂无 DDL 信息'))
          .fontSize(13)
          .fontColor(AppTheme.secondaryText())
      }
      if (this.deadlineSnapshot() !== null &&
        (this.deadlineSnapshot() as PublicDeadlineSnapshot).usedBackup) {
        Text(this.model.text((this.deadlineSnapshot() as PublicDeadlineSnapshot).source ===
          CalendarDailyInfoSources.deadlineMirror ? '本次使用 Contest DDL 镜像数据' : '本次使用备用 API'))
          .fontSize(11)
          .fontColor(AppTheme.secondaryText())
      }
      if (this.showsContestSource() || this.showsSchoolSource()) {
        Row({ space: 10 }) {
          if (this.showsContestSource()) {
            Text(this.model.text('第三方来源：Contest DDL'))
              .fontSize(11)
              .fontColor(AppTheme.primary())
              .onClick(() => {
                this.open(CalendarDailyInfoSources.deadlinePrimaryPage);
              })
            Text(this.model.text('较新镜像数据'))
              .fontSize(11)
              .fontColor(AppTheme.secondaryText())
              .onClick(() => {
                this.open(CalendarDailyInfoSources.deadlineMirror);
              })
            Text(this.model.text('备用 API'))
              .fontSize(11)
              .fontColor(AppTheme.secondaryText())
              .onClick(() => {
                this.open(CalendarDailyInfoSources.deadlineBackup);
              })
          }
          if (this.showsSchoolSource()) {
            Text(this.model.text('校内竞赛通知'))
              .fontSize(11)
              .fontColor(AppTheme.secondaryText())
              .onClick(() => {
                this.open(CalendarDailyInfoSources.schoolContestNotices);
              })
          }
        }
        .width('100%')
      }
      if (this.showsSchoolSource()) {
        Text(this.model.text('校内竞赛通知由脚本从学校内部网站公开通知页提取整理，仅供参考。'))
          .fontSize(11)
          .fontColor(AppTheme.secondaryText())
          .lineHeight(16)
          .width('100%')
      }
      ForEach(this.customSources(), (item: PublicDeadlineItem) => {
        Text(this.model.text('自定义日程来源：') +
          (item.sourceName ?? this.model.text('自定义日程')))
          .fontSize(11)
          .fontColor(item.sourceHomepage !== null ? AppTheme.primary() : AppTheme.secondaryText())
          .maxLines(2)
          .width('100%')
          .onClick(() => {
            if (item.sourceHomepage !== null) {
              this.open(item.sourceHomepage as string);
            }
          })
      }, (item: PublicDeadlineItem) => 'custom-source.' +
        (item.sourceName ?? '') + '.' + (item.sourceHomepage ?? ''))
    }
    .padding(14)
    .width('100%')
    .borderRadius(10)
    .border({ radius: 10, width: 1, color: AppTheme.border() })
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  publicDeadlineRow(item: PublicDeadlineItem) {
    Row({ space: 9 }) {
      Text(this.model.text(item.source === PublicDeadlineSource.schoolNotice ?
        '校内竞赛通知' : PublicDeadlineKindInfo.title(item.kind)))
        .fontSize(10)
        .fontWeight(FontWeight.Bold)
        .fontColor(DeadlineVisual.colorForItem(item))
        .padding({ left: 7, right: 7, top: 3, bottom: 3 })
        .borderRadius(9)
        .backgroundColor(DeadlineVisual.surfaceForItem(item))
      Column({ space: 2 }) {
        Text((item.source === PublicDeadlineSource.custom && this.courseSelection.contains(this.customSelection(item).key) ? '✓ ' : '') + item.name)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(AppTheme.text())
          .maxLines(2)
        Text(this.deadlineSubtitle(item))
          .fontSize(11)
          .fontColor(AppTheme.secondaryText())
          .maxLines(2)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .accessibilitySelected(item.source === PublicDeadlineSource.custom && this.courseSelection.contains(this.customSelection(item).key))
      .accessibilityDescription(item.name + ' · ' + this.date() + ' · ' + this.deadlineTime(item.deadline))
      .id('calendar.selection.deadline.' + this.model.favoriteDeadlineKey(item))
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ repeat: false }).onAction(() => {
          if (item.source === PublicDeadlineSource.custom) { this.selectEntry(this.customSelection(item), true); }
        }),
        TapGesture().onAction(() => {
          if (this.courseSelection.active) {
            if (item.source === PublicDeadlineSource.custom) { this.selectEntry(this.customSelection(item), false); }
          } else if (item.officialURL !== null) { this.open(item.officialURL as string); }
        })))
      Button() {
        SymbolGlyph(this.model.isFavoriteDeadline(item) ?
          $r('sys.symbol.star_fill') : $r('sys.symbol.star'))
          .fontSize(18)
          .fontColor([this.model.isFavoriteDeadline(item) ? AppTheme.assignment() :
            AppTheme.secondaryText()])
      }
      .type(ButtonType.Normal)
      .width(34)
      .height(34)
      .backgroundColor(Color.Transparent)
      .enabled(!this.courseSelection.active)
      .accessibilityText(this.model.text(this.model.isFavoriteDeadline(item) ? '取消收藏' : '收藏'))
      .onClick(() => {
        const ownerRevision: number = this.favoriteFeedbackRevision;
        const ownerDate: string = this.date();
        const uiContext = this.getUIContext();
        const showFeedback = (message: string): void => {
          if (ownerRevision !== this.favoriteFeedbackRevision || ownerDate !== this.date()) {
            return;
          }
          try {
            uiContext.getPromptAction().showToast({ message: this.model.text(message) });
          } catch (e) {
            // 卡片已卸载时，保留模型中的准确失败原因。
          }
        };
        this.model.toggleFavoriteDeadline(item).then((changed: boolean): void => {
          if (!changed) {
            showFeedback(AppModel.favoriteDeadlineLimitMessage);
          }
        }, (): void => {
          this.model.statusMessage = '无法保存收藏';
          showFeedback('无法保存收藏');
        });
      })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  private deadlineSubtitle(item: PublicDeadlineItem): string {
    const values: string[] = [this.deadlineTime(item.deadline)];
    if (item.organizer !== null) {
      values.push(item.organizer as string);
    }
    return values.join(' · ');
  }

  private deadlineTime(value: string): string {
    if (value.length >= 16 && (value.charAt(10) === 'T' || value.charAt(10) === ' ')) {
      return value.substring(11, 16);
    }
    return value;
  }

  @Builder
  cardTitle(title: string) {
    Text(this.model.text(title))
      .fontSize(15)
      .fontWeight(FontWeight.Bold)
      .fontColor(AppTheme.text())
      .width('100%')
  }

  @Builder
  sourceLink(label: string, url: string) {
    Text(this.model.text(label))
      .fontSize(11)
      .fontColor(AppTheme.primary())
      .width('100%')
      .onClick(() => {
        this.open(url);
      })
  }
}
