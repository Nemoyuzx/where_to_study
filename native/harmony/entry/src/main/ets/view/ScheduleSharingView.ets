import { LengthMetrics } from '@kit.ArkUI';
import { AppLanguage } from '../common/AppLocalization';
import { AppTheme } from '../common/AppTheme';
import { Course, ScheduleSnapshot, SlotMetadata } from '../common/Models';
import { ScheduleLogic } from '../common/ScheduleLogic';
import { ScheduleShareCodec, ScheduleShareDocument, ScheduleShareError, ScheduleShareErrorCode,
  ScheduleShareCourse } from '../common/ScheduleShare';
import { DateParts, StrictDates } from '../common/StrictDates';
import { AppModel } from '../model/AppModel';
import { SampleData } from '../model/SampleData';
import { SharedScheduleRecord, SharedScheduleStore } from '../store/SharedScheduleStore';
import { ScheduleShareSystem } from './ShareSystem';

enum SharePage { outgoing = 'export', incoming = 'import', saved = 'saved' }

class ShareCourseChoice {
  readonly key: string;
  readonly name: string;
  readonly teacher: string;
  readonly courses: Course[] = [];

  constructor(key: string, name: string, teacher: string) {
    this.key = key;
    this.name = name;
    this.teacher = teacher;
  }
}

@ComponentV2
export struct ScheduleSharingView {
  @Consumer('appModel') model: AppModel = new AppModel();
  @Require @Param store: SharedScheduleStore;
  @Param keyboardVisible: boolean = false;
  @Event onClose: () => void = () => {};
  @Local page: SharePage = SharePage.outgoing;
  @Local allCourses: boolean = true;
  @Local choices: ShareCourseChoice[] = [];
  @Local skippedEntries: number = 0;
  @Local selectedKeys: string[] = [];
  @Local payload: string = '';
  @Local exportedCourses: ScheduleShareCourse[] = [];
  @Local showingQR: boolean = false;
  @Local rawInput: string = '';
  @Local preview: ScheduleShareDocument | null = null;
  @Local draftName: string = '';
  @Local previewLimit: number = 36;
  @Local openedID: string = '';
  @Local week: number = 1;
  @Local busy: boolean = false;
  @Local status: string = '';
  @Local statusIsError: boolean = false;
  @Local visibilityRevision: number = 0;
  private readonly scroller: Scroller = new Scroller();
  private readonly weekdays: number[] = [1, 2, 3, 4, 5, 6, 7];
  private readonly pages: SharePage[] = [SharePage.outgoing, SharePage.incoming, SharePage.saved];
  private readonly demoSchedule: ScheduleSnapshot = SampleData.schedule();
  private generatedSchedule: ScheduleSnapshot | null = null;
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.updateChoices();
    if (this.choices.length === 0 && !this.model.isSampleMode()) { this.page = SharePage.incoming; }
    if (!this.model.isSampleMode()) {
      void this.store.load().catch((error: Error): void => {
        if (this.active) { this.showError(error); }
      });
    }
  }

  aboutToDisappear(): void {
    this.active = false;
  }

  @Monitor('model.schedule', 'model.runtimeMode')
  onScheduleChanged(): void {
    this.updateChoices();
    if (this.model.isSampleMode()) {
      this.page = SharePage.outgoing;
      this.rawInput = '';
      this.preview = null;
      this.draftName = '';
      this.openedID = '';
      this.clearStatus();
    }
  }

  private localized(zh: string, en: string): string {
    const translated: string = this.model.text(zh);
    return translated !== zh || this.model.resolvedLanguage() === AppLanguage.simplifiedChinese ? translated : en;
  }

  private sourceSchedule(): ScheduleSnapshot | null {
    return this.model.isSampleMode() ? this.demoSchedule : this.model.schedule;
  }

  private updateChoices(): void {
    const grouped: Map<string, ShareCourseChoice> = new Map<string, ShareCourseChoice>();
    let skipped: number = 0;
    for (const course of this.sourceSchedule()?.courses ?? []) {
      if (!ScheduleShareCodec.isShareableCourse(course)) {
        if (course.eventKind.length === 0 || course.eventKind === 'course') { skipped++; }
        continue;
      }
      const key: string = JSON.stringify([course.name, course.teacher]);
      let group: ShareCourseChoice | undefined = grouped.get(key);
      if (group === undefined) {
        group = new ShareCourseChoice(key, course.name, course.teacher);
        grouped.set(key, group);
      }
      group.courses.push(course);
    }
    this.choices = Array.from(grouped.values());
    this.skippedEntries = skipped;
    this.selectedKeys = [];
    this.resetPayload();
  }

  private clearStatus(): void {
    this.status = '';
    this.statusIsError = false;
  }

  private resetPayload(): void {
    this.payload = '';
    this.exportedCourses = [];
    this.generatedSchedule = null;
    this.showingQR = false;
  }

  private hasPayload(): boolean {
    return this.payload.length > 0 && this.generatedSchedule === this.sourceSchedule();
  }

  private top(): void {
    try { this.scroller.scrollTo({ xOffset: 0, yOffset: 0, animation: false }); } catch (e) {}
  }

  private changePage(page: SharePage): void {
    if (this.busy || this.page === page) { return; }
    this.page = page;
    this.clearStatus();
    this.top();
  }

  private setAllCourses(all: boolean): void {
    this.allCourses = all;
    this.clearStatus();
  }

  private setSelected(key: string, selected: boolean): void {
    if (this.selectedKeys.includes(key) === selected) { return; }
    this.selectedKeys = selected ? this.selectedKeys.concat(key) :
      this.selectedKeys.filter((value: string): boolean => value !== key);
    this.clearStatus();
  }

  private generateShare(): void {
    const snapshot: ScheduleSnapshot | null = this.sourceSchedule();
    if (snapshot === null || (!this.allCourses && this.selectedKeys.length === 0)) { return; }
    this.clearStatus();
    try {
      const selection: Course[] = [];
      for (const choice of this.choices) {
        if (this.allCourses || this.selectedKeys.includes(choice.key)) { selection.push(...choice.courses); }
      }
      const payload: string = ScheduleShareCodec.encode(new ScheduleSnapshot(snapshot.termID, snapshot.termStartDate, '', selection));
      this.exportedCourses = ScheduleShareCodec.decode(payload).courses;
      this.payload = payload;
      this.generatedSchedule = snapshot;
      this.top();
    } catch (error) {
      if (error instanceof ScheduleShareError && error.code === ScheduleShareErrorCode.invalid) {
        this.statusIsError = true;
        this.status = this.localized('课表缺少有效的第一周周一，请核对学期设置。',
          'The schedule needs a valid first Monday. Check your semester settings.');
        this.top();
      } else {
        this.showError(error as Error);
      }
    }
  }

  private async sendShare(systemShare: boolean): Promise<void> {
    if (this.busy || !this.hasPayload()) { return; }
    this.clearStatus();
    this.busy = true;
    try {
      if (systemShare) {
        await ScheduleShareSystem.shareText(this.payload);
      } else {
        await ScheduleShareSystem.copyText(this.payload);
        if (this.active && this.hasPayload()) { this.status = this.localized('已复制分享文本', 'Share text copied'); }
      }
    } catch (error) {
      if (this.active) { this.showError(error as Error); }
    } finally {
      this.busy = false;
    }
  }

  private acceptInput(raw: string): void {
    this.clearStatus();
    this.preview = null;
    try {
      this.preview = ScheduleShareCodec.decode(raw);
      this.rawInput = '';
      this.draftName = '';
      this.previewLimit = 36;
      this.top();
    } catch (error) {
      this.showError(error as Error);
    }
  }

  private async readSystemInput(scan: boolean): Promise<void> {
    if (this.busy || this.model.isSampleMode()) { return; }
    this.clearStatus();
    this.busy = true;
    try {
      const raw: string = scan ? await ScheduleShareSystem.scanCode() : await ScheduleShareSystem.pasteText();
      if (this.active && !this.model.isSampleMode()) { this.acceptInput(raw); }
    } catch (error) {
      if (this.active) { this.showError(error as Error); }
    } finally {
      this.busy = false;
    }
  }

  private async savePreview(): Promise<void> {
    const document: ScheduleShareDocument | null = this.preview;
    if (this.busy || this.model.isSampleMode() || document === null) { return; }
    const name: string = this.draftName.trim() || this.localized('好友课表', 'Friend’s schedule');
    if (!ScheduleShareCodec.isValidField(name)) {
      this.statusIsError = true;
      this.status = this.localized('请使用有效的好友课表名称。', 'Enter a valid friend schedule name.');
      return;
    }
    this.clearStatus();
    this.busy = true;
    try {
      const saved: SharedScheduleRecord = await this.store.add(document, name);
      if (this.active && !this.model.isSampleMode()) {
        this.preview = null;
        this.draftName = '';
        this.page = SharePage.saved;
        this.openRecord(saved);
        this.status = this.localized('已保存到好友课表。可在下方打开「在日历中显示」。',
          'Saved to Friends. Turn on Show in calendar below to add it to your calendar.');
      }
    } catch (error) {
      if (this.active) { this.showError(error as Error); }
    } finally {
      this.busy = false;
    }
  }

  private overlayVisible(id: string): boolean {
    return this.store.records.some((record: SharedScheduleRecord): boolean => record.id === id && record.enabled);
  }

  private async setVisible(id: string, visible: boolean): Promise<void> {
    if (this.busy || this.model.isSampleMode() || this.overlayVisible(id) === visible) { return; }
    this.clearStatus();
    this.busy = true;
    try {
      await this.store.setEnabled(id, visible);
    } catch (error) {
      if (this.active) {
        this.visibilityRevision++;
        this.showError(error as Error);
      }
    } finally {
      this.busy = false;
    }
  }

  private confirmDelete(record: SharedScheduleRecord): void {
    if (this.busy || this.model.isSampleMode()) { return; }
    this.getUIContext().showAlertDialog({
      title: this.localized('删除这份好友课表？', 'Delete this friend’s schedule?'),
      message: record.title,
      primaryButton: { value: this.localized('取消', 'Cancel'), action: () => {} },
      secondaryButton: { value: this.localized('删除', 'Delete'), fontColor: AppTheme.danger(),
        action: () => { void this.deleteRecord(record.id); } }
    });
  }

  private async deleteRecord(id: string): Promise<void> {
    if (this.busy || !this.active || this.model.isSampleMode()) { return; }
    this.clearStatus();
    this.busy = true;
    try {
      await this.store.remove(id);
      if (this.active && this.openedID === id) {
        this.openedID = '';
        this.top();
      }
    } catch (error) {
      if (this.active) { this.showError(error as Error); }
    } finally {
      this.busy = false;
    }
  }

  private showError(error: Error): void {
    this.showErrorCode(error instanceof ScheduleShareError ? error.code : '');
  }

  private showErrorCode(code: string): void {
    if (code === ScheduleShareErrorCode.cancelled) { return; }
    this.statusIsError = true;
    this.top();
    if (code === ScheduleShareErrorCode.invalid) {
      this.status = this.localized('这不是有效的课表分享文本。', 'This is not valid schedule share text.');
    } else if (code === ScheduleShareErrorCode.tooLarge) {
      this.status = this.localized('课表内容太长，请减少分享的课程。', 'The schedule is too large. Share fewer courses.');
    } else if (code === ScheduleShareErrorCode.empty) {
      this.status = this.localized('没有可分享的普通课程。', 'There are no regular classes to share.');
    } else if (code === ScheduleShareErrorCode.duplicate) {
      this.status = this.localized('这份课表已经保存。', 'This schedule is already saved.');
    } else if (code === ScheduleShareErrorCode.storageFull) {
      this.status = this.localized('好友课表已达上限，请先删除一份。', 'Friend schedules are full. Delete one first.');
    } else if (code === ScheduleShareErrorCode.storageFailed) {
      this.status = this.localized('无法更新本机的好友课表，请重试。', 'Could not update friend schedules on this device. Try again.');
    } else if (code === ScheduleShareErrorCode.systemUnavailable) {
      this.status = this.localized('此设备暂不支持这项系统操作，可改用分享文本。',
        'This system action is unavailable. You can use share text instead.');
    } else {
      this.status = this.localized('操作未完成，请重试。', 'The action did not finish. Try again.');
    }
  }

  private openRecord(record: SharedScheduleRecord): void {
    this.clearStatus();
    this.openedID = record.id;
    const start: DateParts | null = StrictDates.parseDateString(record.document.termStartDate);
    const current: number = start === null ? 1 : ScheduleLogic.weekNumber(StrictDates.todayParts(), start);
    this.week = Math.max(1, Math.min(current, this.lastWeek(record.document)));
    this.top();
  }

  private openedRecord(): SharedScheduleRecord | null {
    return this.store.records.find((record: SharedScheduleRecord): boolean => record.id === this.openedID) ?? null;
  }

  private lastWeek(document: ScheduleShareDocument): number {
    let maximum: number = 1;
    for (const course of document.courses) {
      for (const week of course.weekNumbers) { maximum = Math.max(maximum, week); }
    }
    return maximum;
  }

  private coursesForDay(document: ScheduleShareDocument, weekday: number): ScheduleShareCourse[] {
    return document.courses.filter((course: ScheduleShareCourse): boolean =>
      course.weekday === weekday && course.weekNumbers.includes(this.week))
      .sort((a: ScheduleShareCourse, b: ScheduleShareCourse): number => a.startSlot - b.startSlot || a.name.localeCompare(b.name));
  }

  private weekCaption(document: ScheduleShareDocument): string {
    const start: DateParts | null = StrictDates.parseDateString(document.termStartDate);
    const weekName: string = this.localized('第 {week} 周', 'Week {week}').replace('{week}', this.week.toString());
    if (start === null) { return weekName; }
    const first: DateParts = StrictDates.addDays(start, (this.week - 1) * 7);
    return weekName + '\n' + StrictDates.formatDateParts(first) + ' – ' + StrictDates.formatDateParts(StrictDates.addDays(first, 6));
  }

  private weekdayText(weekday: number): string {
    const days: string[] = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    return this.model.text(days[weekday - 1] ?? '');
  }

  private tabTitle(page: SharePage): string {
    if (page === SharePage.outgoing) { return this.localized('分享', 'Share'); }
    if (page === SharePage.incoming) { return this.localized('导入', 'Import'); }
    return this.localized('好友课表', 'Friends');
  }

  private entryCount(count: number): string {
    return this.localized('{count} 条上课安排', count === 1 ? '{count} class entry' : '{count} class entries')
      .replace('{count}', count.toString());
  }

  private coursePeriod(course: ScheduleShareCourse): string {
    const first: SlotMetadata = SlotMetadata.defaults[course.startSlot];
    const last: SlotMetadata = SlotMetadata.defaults[course.endSlot];
    const periods: string = this.localized('第 {first}–{last} 节', 'Periods {first}–{last}')
      .replace('{first}', first.label).replace('{last}', last.label);
    return this.weekdayText(course.weekday) + ' · ' + periods + ' · ' + first.start + '–' + last.end;
  }

  build() {
    Column() {
      if (this.keyboardVisible) {
        Blank().height(28)
      } else {
        this.header()
      }

      Scroll(this.scroller) {
        Column({ space: 12 }) {
          if (this.status.length > 0) {
            Text(this.status).fontSize(14).fontColor(this.statusIsError ? AppTheme.danger() : AppTheme.primary())
              .width('100%').id('schedule-sharing.status')
          }
          if (this.page === SharePage.outgoing || this.model.isSampleMode()) {
            this.outgoing()
          } else if (this.page === SharePage.incoming) {
            if (this.preview !== null) { this.incomingPreview(this.preview as ScheduleShareDocument) }
            else { this.incoming() }
          } else if (this.openedRecord() !== null) {
            this.friendSchedule(this.openedRecord() as SharedScheduleRecord)
          } else {
            this.saved()
          }
        }
        .width('100%').constraintSize({ maxWidth: 840 })
        .padding({ left: 16, right: 16, bottom: 24 }).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    }.width('100%').height('100%').backgroundColor(AppTheme.background()).id('schedule-sharing')
  }

  @Builder
  header() {
    Column({ space: 6 }) {
      Row({ space: 10 }) {
        Text(this.localized('课表分享', 'Schedule sharing'))
          .fontSize(23).fontWeight(FontWeight.Bold).fontColor(AppTheme.text()).layoutWeight(1)
        Button() {
          SymbolGlyph($r('sys.symbol.xmark')).fontSize(19).fontColor([AppTheme.text()])
        }
        .type(ButtonType.Normal).width(44).height(44).padding(8)
        .backgroundColor(AppTheme.surfaceVariant()).borderRadius(10)
        .accessibilityText(this.localized('关闭课表分享', 'Close schedule sharing'))
        .id('schedule-sharing.close').onClick(() => this.onClose())
      }.width('100%')
      if (!this.model.isSampleMode()) {
        Row({ space: 4 }) {
          ForEach(this.pages, (page: SharePage) => {
            Button(this.tabTitle(page))
              .type(ButtonType.Normal).layoutWeight(1).constraintSize({ minHeight: 44 })
              .padding({ left: 4, right: 4, top: 5, bottom: 5 }).borderRadius(8)
              .fontSize(14).fontColor(this.page === page ? AppTheme.primary() : AppTheme.text())
              .backgroundColor(this.page === page ? AppTheme.surface() : Color.Transparent)
              .enabled(!this.busy)
              .accessibilitySelected(this.page === page).id('schedule-sharing.tab.' + page)
              .onClick(() => this.changePage(page))
          }, (page: SharePage) => page)
        }.width('100%').padding(3).borderRadius(10).backgroundColor(AppTheme.surfaceVariant())
      }
    }
    .width('100%').constraintSize({ maxWidth: 840 })
    .padding({ left: 16, right: 16, top: 8, bottom: 10 })
  }

  @Builder
  action(label: string, id: string, onClick: () => void, enabled: () => boolean = () => true,
    primary: boolean = false, danger: boolean = false) {
    Button() {
      Text(label).fontSize(14).fontWeight(primary ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(primary ? AppTheme.onPrimary() : danger ? AppTheme.danger() : AppTheme.primary())
        .textAlign(TextAlign.Center)
    }
    .type(ButtonType.Normal).constraintSize({ minHeight: 44 }).borderRadius(8)
    .padding({ left: 12, right: 12, top: 5, bottom: 5 })
    .backgroundColor(primary ? AppTheme.primaryFill() : AppTheme.surfaceVariant())
    .accessibilityText(label).enabled(enabled() && !this.busy).id('schedule-sharing.' + id).onClick(onClick)
  }

  @Builder
  subtitle(text: string) {
    Text(text).fontSize(14).fontColor(AppTheme.secondaryText()).width('100%')
  }

  @Builder
  outgoing() {
    if (this.hasPayload()) {
      this.outgoingActions()
    } else if (this.choices.length === 0) {
      this.subtitle(this.localized('暂无可分享的普通课程。获取课表后可回来分享，也可直接导入好友课表。',
        'There are no regular classes to share. Load your schedule to share it, or import a friend’s schedule now.'))
    } else {
      this.subtitle(this.model.isSampleMode() ? this.localized('示例模式只分享内置示例课表。',
        'Sample mode shares the built-in sample schedule only.') : this.localized(
        '分享内容包含所选课程的名称、教师、上课地点和时间。',
        'Your share includes the selected class names, instructors, locations, and times.'))
      if (this.skippedEntries > 0) {
        this.subtitle(this.localized('{count} 条普通课程安排超出分享格式限制。',
          '{count} regular class entries exceed the sharing format limits.').replace('{count}', this.skippedEntries.toString()))
      }
      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(6) } }) {
        this.scopeButton(true, this.localized('整学期', 'Full semester'), 'full')
        this.scopeButton(false, this.localized('选择课程', 'Choose classes'), 'partial')
      }.width('100%')
      if (!this.allCourses) {
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(6) } }) {
          this.action(this.localized('全选', 'Select all'), 'select-all', () => {
            this.selectedKeys = this.choices.map((choice: ShareCourseChoice): string => choice.key);
            this.clearStatus();
          }, () => this.selectedKeys.length < this.choices.length)
          this.action(this.localized('取消全选', 'Clear selection'), 'clear-selection', () => {
            this.selectedKeys = [];
            this.clearStatus();
          }, () => this.selectedKeys.length > 0)
        }.width('100%')
        ForEach(this.choices, (choice: ShareCourseChoice, index: number) => {
          this.choiceRow(choice, index)
        }, (choice: ShareCourseChoice): string => choice.key)
      }
      this.action(this.localized('生成分享内容', 'Generate share'), 'generate', () => this.generateShare(),
        () => this.allCourses || this.selectedKeys.length > 0, true)
    }
  }

  @Builder
  scopeButton(all: boolean, label: string, id: string) {
    Button(label).type(ButtonType.Normal).constraintSize({ minHeight: 44 }).borderRadius(8)
      .fontSize(14).padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .backgroundColor(this.allCourses === all ? AppTheme.primaryFill() : AppTheme.surfaceVariant())
      .fontColor(this.allCourses === all ? AppTheme.onPrimary() : AppTheme.text())
      .accessibilitySelected(this.allCourses === all).id('schedule-sharing.scope.' + id)
      .onClick(() => this.setAllCourses(all))
  }

  @Builder
  choiceRow(choice: ShareCourseChoice, index: number) {
    Button() {
      Row({ space: 12 }) {
        SymbolGlyph(this.selectedKeys.includes(choice.key) ? $r('sys.symbol.checkmark_circle') : $r('sys.symbol.circle'))
          .fontSize(21).fontColor([this.selectedKeys.includes(choice.key) ? AppTheme.primary() : AppTheme.secondaryText()])
          .accessibilityLevel('no')
        Column({ space: 2 }) {
          Text(choice.name).fontSize(15).fontWeight(FontWeight.Medium).fontColor(AppTheme.text()).width('100%')
          this.subtitle((choice.teacher.length > 0 ? choice.teacher + ' · ' : '') + this.entryCount(choice.courses.length))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%')
    }.type(ButtonType.Normal).width('100%').constraintSize({ minHeight: 44 }).padding(10).borderRadius(8)
      .backgroundColor(AppTheme.surface())
      .accessibilityText(choice.name + (choice.teacher.length > 0 ? ' · ' + choice.teacher : ''))
      .accessibilitySelected(this.selectedKeys.includes(choice.key)).id('schedule-sharing.course.' + index.toString())
      .onClick(() => this.setSelected(choice.key, !this.selectedKeys.includes(choice.key)))
  }

  @Builder
  outgoingActions() {
    Text(this.localized('分享预览', 'Share preview')).fontSize(19).fontWeight(FontWeight.Bold).fontColor(AppTheme.text())
    this.subtitle((this.model.isSampleMode() ? this.localized('内置示例课表', 'Built-in sample schedule') :
      this.localized('个人课表', 'Personal schedule')) + ' · ' + this.entryCount(this.exportedCourses.length))
    this.subtitle(this.localized('第一周开始：', 'First week begins: ') + (this.generatedSchedule?.termStartDate ?? ''))
    Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
      this.action(this.localized('复制文本', 'Copy text'), 'copy', () => { void this.sendShare(false); }, () => true, true)
      this.action(this.localized('华为分享', 'System share'), 'system-share', () => { void this.sendShare(true); })
      if (ScheduleShareSystem.canShowQRCode(this.payload)) {
        if (this.showingQR) {
          this.action(this.localized('收起二维码', 'Hide QR code'), 'show-qr', () => { this.showingQR = false; })
        } else {
          this.action(this.localized('显示二维码', 'Show QR code'), 'show-qr', () => { this.showingQR = true; })
        }
      }
    }.width('100%')
    if (this.showingQR && ScheduleShareSystem.canShowQRCode(this.payload)) {
      Column() {
        QRCode(this.payload).width('100%').aspectRatio(1).color(Color.Black).backgroundColor(Color.White)
          .accessibilityText(this.localized('课表分享二维码', 'Schedule share QR code'))
          .id('schedule-sharing.qr')
      }.width('100%').constraintSize({ maxWidth: 256 }).padding(12).backgroundColor(Color.White)
        .borderRadius(8).alignSelf(ItemAlign.Center)
    } else if (!ScheduleShareSystem.canShowQRCode(this.payload)) {
      this.subtitle(this.localized('文字太长，无法显示二维码。请复制文本、使用华为分享，或减少课程。',
        'This share is too long for a QR code. Copy the text, use system share, or choose fewer classes.'))
    }
    this.action(this.localized('更改分享范围', 'Change class selection'), 'edit', () => {
      this.resetPayload();
      this.clearStatus();
      this.top();
    })
    ForEach(this.exportedCourses.slice(0, 4), (course: ScheduleShareCourse) => { this.importedCourse(course, true) })
    if (this.exportedCourses.length > 4) {
      this.subtitle(this.localized('另有 {count} 条安排包含在分享中。', '{count} more entries are included in this share.')
        .replace('{count}', (this.exportedCourses.length - 4).toString()))
    }
  }

  @Builder
  incoming() {
    Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
      PasteButton({ icon: PasteIconStyle.LINES, text: PasteDescription.PASTE, buttonType: ButtonType.Normal })
        .height(44).borderRadius(8).backgroundColor(AppTheme.surfaceVariant()).fontColor(AppTheme.primary())
        .id('schedule-sharing.paste').enabled(!this.busy)
        .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
          if (result === PasteButtonOnClickResult.SUCCESS) { void this.readSystemInput(false); }
          else { this.showErrorCode(ScheduleShareErrorCode.systemUnavailable); }
        })
      if (ScheduleShareSystem.canScanCode()) {
        this.action(this.localized('扫描二维码', 'Scan QR code'), 'scan', () => { void this.readSystemInput(true); })
      }
    }.width('100%')
    TextArea({ text: this.rawInput, placeholder: this.localized('粘贴课表分享文本', 'Paste schedule share text') })
      .height(88).width('100%').fontSize(14).padding(10).borderRadius(8).backgroundColor(AppTheme.inputSurface())
      .fontColor(AppTheme.text()).maxLength(ScheduleShareCodec.maximumTextLength + 1)
      .accessibilityText(this.localized('课表分享文本', 'Schedule share text')).id('schedule-sharing.manual-input')
      .enterKeyType(EnterKeyType.Done)
      .onSubmit(() => this.getUIContext().getFocusController().clearFocus())
      .onChange((text: string) => { this.rawInput = text; this.clearStatus(); })
    this.action(this.localized('预览课表', 'Preview schedule'), 'preview', () => this.acceptInput(this.rawInput),
      () => this.rawInput.trim().length > 0, true)
  }

  @Builder
  incomingPreview(document: ScheduleShareDocument) {
    Text(this.localized('导入预览', 'Import preview')).fontSize(19).fontWeight(FontWeight.Bold).fontColor(AppTheme.text())
    this.subtitle(this.localized('第一周开始：', 'First week begins: ') + document.termStartDate + ' · ' +
      this.entryCount(document.courses.length))
    TextInput({ text: this.draftName, placeholder: this.localized('好友课表名称', 'Friend schedule name') })
      .width('100%').height(44).fontSize(14).backgroundColor(AppTheme.inputSurface()).fontColor(AppTheme.text())
      .maxLength(SharedScheduleStore.maximumTitleLength)
      .accessibilityText(this.localized('好友课表名称', 'Friend schedule name')).id('schedule-sharing.name')
      .enterKeyType(EnterKeyType.Done)
      .onSubmit(() => this.getUIContext().getFocusController().clearFocus())
      .onChange((text: string) => { this.draftName = text; this.clearStatus(); })
    Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
      this.action(this.localized('保存好友课表', 'Save friend’s schedule'), 'save', () => { void this.savePreview(); }, () => true, true)
      this.action(this.localized('取消导入', 'Cancel import'), 'cancel-import', () => {
        this.preview = null;
        this.draftName = '';
        this.clearStatus();
        this.top();
      })
    }.width('100%')
    ForEach(document.courses.slice(0, this.previewLimit), (course: ScheduleShareCourse) => { this.importedCourse(course, true) })
    if (this.previewLimit < document.courses.length) {
      this.action(this.localized('显示更多课程', 'Show more classes'), 'more-preview', () => { this.previewLimit += 36; })
    }
  }

  @Builder
  importedCourse(course: ScheduleShareCourse, showWeeks: boolean) {
    Column({ space: 4 }) {
      Text(course.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor(AppTheme.text()).width('100%')
      this.subtitle(this.coursePeriod(course))
      if (course.teacher.length > 0 || course.room.length > 0) {
        this.subtitle([course.teacher, course.room].filter((value: string): boolean => value.length > 0).join(' · '))
      }
      if (showWeeks) {
        this.subtitle(this.localized('上课周：', 'Teaching weeks: ') + course.weekNumbers.join(', '))
      }
    }.width('100%').padding(10).borderRadius(8).backgroundColor(AppTheme.surface()).alignItems(HorizontalAlign.Start)
  }

  @Builder
  saved() {
    if (this.store.loading && this.store.records.length === 0) {
      LoadingProgress().width(28).height(28).color(AppTheme.primary())
        .accessibilityText(this.localized('正在读取好友课表', 'Loading friend schedules'))
    } else if (this.store.records.length === 0) {
      this.subtitle(this.localized('还没有保存好友课表。', 'No friend schedules saved yet.'))
      this.action(this.localized('导入好友课表', 'Import a friend’s schedule'), 'open-import',
        () => this.changePage(SharePage.incoming), () => true, true)
    } else {
      ForEach(this.store.records, (record: SharedScheduleRecord) => { this.savedRow(record) },
        (record: SharedScheduleRecord): string => record.id)
    }
  }

  @Builder
  savedRow(record: SharedScheduleRecord) {
    Column({ space: 6 }) {
      Button() {
        Row({ space: 8 }) {
          Column({ space: 3 }) {
            Text(record.title).fontSize(17).fontWeight(FontWeight.Bold).fontColor(AppTheme.text()).width('100%')
            this.subtitle(record.document.termStartDate + ' · ' + this.entryCount(record.document.courses.length))
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(16).fontColor([AppTheme.secondaryText()])
            .accessibilityLevel('no')
        }.width('100%')
      }.type(ButtonType.Normal).width('100%').constraintSize({ minHeight: 44 }).padding(0)
        .backgroundColor(Color.Transparent).accessibilityText(record.title)
        .id('schedule-sharing.saved.' + record.id).onClick(() => this.openRecord(record))
      this.visibilityToggle(record)
    }.width('100%').padding(12).borderRadius(8).backgroundColor(AppTheme.surface()).alignItems(HorizontalAlign.Start)
  }

  @Builder
  visibilityToggle(record: SharedScheduleRecord) {
    ForEach([this.visibilityRevision], () => {
      Row({ space: 10 }) {
        Text(this.localized('在日历中显示', 'Show in calendar')).fontSize(14).fontColor(AppTheme.text()).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.overlayVisible(record.id) }).height(26).width(46)
          .responseRegion({ x: 0, y: -8, width: 46, height: 42 }).selectedColor(AppTheme.primaryFill()).enabled(!this.busy)
          .accessibilityText(this.localized('在日历中显示', 'Show in calendar') + ' · ' + record.title)
          .id('schedule-sharing.visible.' + record.id).onChange((value: boolean) => { void this.setVisible(record.id, value); })
      }.width('100%').constraintSize({ minHeight: 42 })
    }, (revision: number): string => revision.toString())
  }

  @Builder
  friendSchedule(record: SharedScheduleRecord) {
    Row({ space: 8 }) {
      this.action(this.localized('返回列表', 'Back to list'), 'back-to-list', () => {
        this.openedID = '';
        this.clearStatus();
        this.top();
      })
      Text(record.title).fontSize(18).fontWeight(FontWeight.Bold).fontColor(AppTheme.text()).layoutWeight(1)
    }.width('100%')
    Column() { this.visibilityToggle(record) }
      .width('100%').padding({ left: 12, right: 12 }).borderRadius(8).backgroundColor(AppTheme.surface())
    Row({ space: 8 }) {
      this.action(this.localized('上周', 'Previous'), 'previous-week', () => { this.week--; }, () => this.week > 1)
      Text(this.weekCaption(record.document)).fontSize(14).fontColor(AppTheme.text())
        .textAlign(TextAlign.Center).layoutWeight(1)
      this.action(this.localized('下周', 'Next'), 'next-week', () => { this.week++; }, () => this.week < this.lastWeek(record.document))
    }.width('100%')
    if (!record.document.courses.some((course: ScheduleShareCourse): boolean => course.weekNumbers.includes(this.week))) {
      this.subtitle(this.localized('这周没有课程。', 'No classes this week.'))
    }
    ForEach(this.weekdays, (weekday: number) => {
      if (this.coursesForDay(record.document, weekday).length > 0) {
        Text(this.weekdayText(weekday)).fontSize(16).fontWeight(FontWeight.Bold).fontColor(AppTheme.primary())
        ForEach(this.coursesForDay(record.document, weekday), (course: ScheduleShareCourse) => { this.importedCourse(course, false) })
      }
    }, (weekday: number): string => weekday.toString())
    this.action(this.localized('删除好友课表', 'Delete friend’s schedule'), 'delete',
      () => this.confirmDelete(record), () => true, false, true)
  }
}
