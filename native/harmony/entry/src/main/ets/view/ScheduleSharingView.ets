import { KeyboardAvoidMode, LengthMetrics } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { AppLanguage } from '../common/AppLocalization';
import { ScheduleSharingLocalization } from '../common/ScheduleSharingLocalization';
import { AppTheme } from '../common/AppTheme';
import { Course, ScheduleSnapshot, SlotMetadata } from '../common/Models';
import { ScheduleLogic } from '../common/ScheduleLogic';
import { ScheduleShareCodec, ScheduleShareDocument, ScheduleShareError, ScheduleShareErrorCode,
  ScheduleShareCourse } from '../common/ScheduleShare';
import { ScheduleShareTransport } from '../common/ScheduleShareTransport';
import { Utf8 } from '../common/Utf8';
import { DateParts, StrictDates } from '../common/StrictDates';
import { AppModel } from '../model/AppModel';
import { SampleModeIndicator } from './SampleModeIndicator';
import { SampleData } from '../model/SampleData';
import { SharedScheduleRecord, SharedScheduleStore } from '../store/SharedScheduleStore';
import { ScheduleShareSystem } from './ShareSystem';

enum SharePage { outgoing = 'export', incoming = 'import', saved = 'saved' }

export function scheduleSharingTitle(language: AppLanguage): string {
  return ScheduleSharingLocalization.text(language, '课表分享', 'Schedule sharing', '課表分享');
}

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
  @Param selectedDocument: ScheduleShareDocument | null = null;
  @Param selectedSnapshot: ScheduleSnapshot | null = null;
  @Param selectedText: string = '';
  @Param selectedCount: number = 0;
  @Param keyboardVisible: boolean = false;
  @Param keyboardInset: number = 0;
  private previousKeyboardMode: KeyboardAvoidMode | null = null;
  @Event onClose: () => void = () => {};
  @Local page: SharePage = SharePage.outgoing;
  @Local allCourses: boolean = true;
  @Local showAllShareCourses: boolean = false;
  @Local choices: ShareCourseChoice[] = [];
  @Local skippedEntries: number = 0;
  @Local selectedKeys: string[] = [];
  @Local payload: string = '';
  @Local exportedCourses: ScheduleShareCourse[] = [];
  @Local showingQR: boolean = false;
  @Local qrText: string = '';
  @Local qrImage: image.PixelMap | null = null;
  @Local qrGenerating: boolean = false;
  @Local qrUnavailable: boolean = false;
  @Local rawInput: string = '';
  @Local preview: ScheduleShareDocument | null = null;
  @Local draftName: string = '';
  @Local previewLimit: number = 36;
  @Local sharePreviewLimit: number = 4;
  @Local openedID: string = '';
  @Local pendingDeleteID: string = '';
  @Local week: number = 1;
  @Local busy: boolean = false;
  @Local status: string = '';
  @Local statusIsError: boolean = false;
  @Local scrollHeight: number = 0;
  private readonly scroller: Scroller = new Scroller();
  private readonly weekdays: number[] = [1, 2, 3, 4, 5, 6, 7];
  private readonly pages: SharePage[] = [SharePage.outgoing, SharePage.incoming, SharePage.saved];
  private readonly demoSchedule: ScheduleSnapshot = SampleData.schedule();
  private generatedSchedule: ScheduleSnapshot | null = null;
  private active: boolean = false;
  private scrollBottom: number = 0;
  private qrRevealPending: boolean = false;
  private qrRevision: number = 0;
  private inputRevision: number = 0;

  aboutToAppear(): void {
    this.active = true;
    // RESIZE also pans the page to the original field position when the
    // compact editor replaces the full form. Apply the measured inset once.
    const context = this.getUIContext();
    this.previousKeyboardMode = context.getKeyboardAvoidMode();
    context.setKeyboardAvoidMode(KeyboardAvoidMode.NONE);
    if (this.selectedText.length > 0) {
      this.page = SharePage.outgoing;
    } else if (this.selectedDocument !== null) {
      const snapshot: ScheduleSnapshot | null = this.sourceSchedule();
      if (snapshot !== null) {
        try {
          this.payload = ScheduleShareCodec.encodeDocument(this.selectedDocument);
          this.exportedCourses = ScheduleShareCodec.decode(this.payload).courses;
          this.generatedSchedule = snapshot;
        } catch (error) { this.showError(error as Error); }
      }
    } else {
      this.updateChoices();
      if (this.choices.length === 0 && !this.model.isSampleMode()) { this.page = SharePage.incoming; }
    }
    if (!this.model.isSampleMode()) {
      void this.store.load().catch((error: Error): void => {
        if (this.active) { this.showError(error); }
      });
    }
  }

  aboutToDisappear(): void {
    this.active = false;
    this.inputRevision++;
    this.resetQRCode();
    if (this.previousKeyboardMode !== null) {
      this.getUIContext().setKeyboardAvoidMode(this.previousKeyboardMode);
      this.previousKeyboardMode = null;
    }
  }

  @Monitor('model.schedule', 'model.runtimeMode')
  onScheduleChanged(): void {
    if (this.selectionShare()) {
      if (this.model.schedule !== this.selectedSnapshot) { this.resetPayload(); this.onClose(); }
      return;
    }
    this.updateChoices();
    if (this.model.isSampleMode()) {
      this.inputRevision++;
      this.page = SharePage.outgoing;
      this.rawInput = '';
      this.preview = null;
      this.draftName = '';
      this.openedID = '';
      this.pendingDeleteID = '';
      this.clearStatus();
    }
  }

  private localized(zh: string, en: string): string {
    return ScheduleSharingLocalization.text(this.model.resolvedLanguage(), zh, en);
  }

  private selectionShare(): boolean { return this.selectedDocument !== null || this.selectedText.length > 0; }

  private sourceSchedule(): ScheduleSnapshot | null {
    if (this.selectedDocument !== null) {
      return this.model.schedule === this.selectedSnapshot ? this.selectedSnapshot : null;
    }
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
    this.showAllShareCourses = false;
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
    this.resetQRCode();
    this.sharePreviewLimit = 4;
  }

  private resetQRCode(): void {
    this.qrRevision++;
    this.showingQR = false;
    this.qrRevealPending = false;
    this.qrGenerating = false;
    this.qrUnavailable = false;
    this.qrText = '';
    const previous: image.PixelMap | null = this.qrImage;
    this.qrImage = null;
    if (previous !== null) { void previous.release().catch(() => {}); }
  }

  private hasPayload(): boolean {
    return this.payload.length > 0 && this.generatedSchedule === this.sourceSchedule();
  }

  private top(): void {
    try { this.scroller.scrollTo({ xOffset: 0, yOffset: 0, animation: false }); } catch (e) {}
  }

  private changePage(page: SharePage): void {
    if (this.busy || this.page === page) { return; }
    if (this.keyboardVisible) { this.getUIContext().getFocusController().clearFocus(); }
    this.pendingDeleteID = '';
    this.resetQRCode();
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

  private revealQRCode(area: Area): void {
    const bottom: number = Number(area.globalPosition.y) + Number(area.height);
    if (!this.active || !this.qrRevealPending || !this.showingQR || this.scrollBottom <= 0 ||
      !Number.isFinite(bottom) || Number(area.height) <= 0) { return; }
    this.qrRevealPending = false;
    const overflow: number = bottom + 8 - this.scrollBottom;
    if (overflow <= 0) { return; }
    try {
      const offset: number = this.scroller.currentOffset().yOffset;
      this.scroller.scrollTo({ xOffset: 0, yOffset: offset + overflow, animation: false });
    } catch (e) {}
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

  private async showQRCode(): Promise<void> {
    if (!this.hasPayload() || this.qrGenerating || this.qrUnavailable) { return; }
    const payload: string = this.payload;
    const revision: number = ++this.qrRevision;
    const current = (): boolean => this.active && revision === this.qrRevision && this.hasPayload() &&
      this.payload === payload && this.page === SharePage.outgoing;
    this.qrGenerating = true;
    try {
      const text: string = await ScheduleShareTransport.qrText(payload);
      if (!current()) { return; }
      const needsNative: boolean = Utf8.bytes(text).length > ScheduleShareTransport.legacyQRCodeBytes;
      const pixel: image.PixelMap | null = needsNative ?
        await ScheduleShareSystem.createQRCode(text) : null;
      if (!current()) {
        if (pixel !== null) { void pixel.release().catch(() => {}); }
        return;
      }
      if (text.length === 0 || (needsNative && pixel === null)) {
        this.qrUnavailable = true;
        return;
      }
      this.qrText = text;
      this.qrImage = pixel;
      this.qrRevealPending = true;
      this.showingQR = true;
    } catch (e) {
      if (current()) { this.qrUnavailable = true; }
    } finally {
      if (current()) { this.qrGenerating = false; }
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

  private async sendSelectedText(systemShare: boolean): Promise<void> {
    if (this.busy || !this.active || this.selectedText.length === 0 || this.model.schedule !== this.selectedSnapshot) {
      return;
    }
    this.clearStatus();
    this.busy = true;
    try {
      if (systemShare) { await ScheduleShareSystem.sharePlainText(this.selectedText); }
      else {
        await ScheduleShareSystem.copyPlainText(this.selectedText);
        if (this.active) { this.status = this.localized('已复制分享文本', 'Share text copied'); }
      }
    } catch (error) {
      if (this.active) { this.showError(error as Error); }
    } finally { this.busy = false; }
  }

  private async readInput(scan: boolean | null): Promise<void> {
    if (this.busy || this.model.isSampleMode()) { return; }
    if (this.keyboardVisible) { this.getUIContext().getFocusController().clearFocus(); }
    const revision: number = ++this.inputRevision;
    const current = (): boolean => this.active && revision === this.inputRevision &&
      !this.model.isSampleMode() && this.page === SharePage.incoming;
    this.clearStatus();
    this.busy = true;
    try {
      const raw: string = scan === null ? this.rawInput :
        scan ? await ScheduleShareSystem.scanCode() : await ScheduleShareSystem.pasteText();
      if (!current()) { return; }
      const document: ScheduleShareDocument = await ScheduleShareTransport.decode(raw);
      if (!current()) { return; }
      this.preview = document;
      this.rawInput = '';
      this.draftName = '';
      this.previewLimit = 36;
      this.top();
    } catch (error) {
      if (current()) { this.showError(error as Error); }
    } finally {
      this.busy = false;
    }
  }

  private async savePreview(): Promise<void> {
    const document: ScheduleShareDocument | null = this.preview;
    if (this.busy || this.model.isSampleMode() || document === null) { return; }
    if (this.keyboardVisible) { this.getUIContext().getFocusController().clearFocus(); }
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
      if (this.active) { this.showError(error as Error); }
    } finally {
      this.busy = false;
    }
  }

  private async deleteRecord(id: string): Promise<void> {
    if (this.busy || !this.active || this.model.isSampleMode() || this.pendingDeleteID !== id) { return; }
    this.clearStatus();
    this.busy = true;
    try {
      await this.store.remove(id);
      this.pendingDeleteID = '';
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
    this.pendingDeleteID = '';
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

  private weekCaption(): string {
    return this.localized('第 {week} 周', 'Week {week}').replace('{week}', this.week.toString());
  }

  private weekdayText(weekday: number): string {
    const days: string[] = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    return this.model.text(days[weekday - 1] ?? '');
  }

  private tabTitle(page: SharePage): string {
    if (page === SharePage.outgoing) { return this.localized('分享', 'Share'); }
    if (page === SharePage.incoming) { return this.localized('导入', 'Import'); }
    return this.localized('好友', 'Friends');
  }

  private selectionCount(): string {
    const count: number = this.allCourses ? this.choices.length : this.selectedKeys.length;
    return this.localized('已选 {count} 门课程', count === 1 ? '{count} class selected' : '{count} classes selected')
      .replace('{count}', count.toString());
  }

  private weekDates(document: ScheduleShareDocument): string {
    const start: DateParts | null = StrictDates.parseDateString(document.termStartDate);
    if (start === null) { return ''; }
    const first: DateParts = StrictDates.addDays(start, (this.week - 1) * 7);
    return StrictDates.formatDateParts(first) + ' – ' + StrictDates.formatDateParts(StrictDates.addDays(first, 6));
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
      if (!this.keyboardVisible) { this.header() }

      Scroll(this.scroller) {
        Column({ space: 12 }) {
          if (this.status.length > 0) {
            Row({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.info_circle')).fontSize(16)
                .fontColor([this.statusIsError ? AppTheme.danger() : AppTheme.primary()])
                .accessibilityLevel('no')
              Text(this.status).fontSize(14).fontColor(this.statusIsError ? AppTheme.danger() : AppTheme.primary())
                .layoutWeight(1).accessibilityText(this.status).id('schedule-sharing.status')
            }.width('100%').padding(12).borderRadius(14).backgroundColor(AppTheme.surface())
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
        .width('100%').constraintSize({ maxWidth: 720 })
        .padding({ left: 16, right: 16, top: this.keyboardVisible ? 12 : 0, bottom: this.keyboardVisible ? 8 : 24 }).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true }).id('schedule-sharing.scroll')
        .onAreaChange((_oldArea: Area, area: Area) => {
          this.scrollHeight = Number(area.height);
          this.scrollBottom = Number(area.globalPosition.y) + this.scrollHeight;
        })
    }.width('100%').height('100%').justifyContent(FlexAlign.Start)
      .padding({ bottom: this.keyboardInset }).clip(true)
      .backgroundColor(AppTheme.background()).id('schedule-sharing')
  }

  @Builder
  header() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        if (this.model.isSampleMode()) { SampleModeIndicator({ standalone: true }) }
        Text(scheduleSharingTitle(this.model.resolvedLanguage()))
          .fontSize(20).fontWeight(FontWeight.Bold).fontColor(AppTheme.text()).layoutWeight(1)
        Button() {
          SymbolGlyph($r('sys.symbol.xmark')).fontSize(16).fontColor([AppTheme.secondaryText()])
            .accessibilityLevel('no')
        }
        .type(ButtonType.Normal).stateEffect(true).width(44).height(44).padding(0)
        .backgroundColor(AppTheme.surfaceVariant()).borderRadius(12)
        .accessibilityGroup(true)
        .accessibilityText(this.localized('关闭课表分享', 'Close schedule sharing'))
        .accessibilityDescription(this.localized('关闭课表分享', 'Close schedule sharing'))
        .id('schedule-sharing.close').onClick(() => {
          if (this.keyboardVisible) { this.getUIContext().getFocusController().clearFocus(); }
          this.onClose();
        })
      }.width('100%')
      if (!this.model.isSampleMode() && !this.selectionShare()) {
        Row({ space: 4 }) {
          ForEach(this.pages, (page: SharePage) => {
            this.segment(this.tabTitle(page), 'tab.' + page, () => this.page === page,
              () => this.changePage(page))
          }, (page: SharePage) => page)
        }.width('100%').padding(4).borderRadius(14).backgroundColor(AppTheme.surfaceVariant())
      }
    }
    .width('100%').constraintSize({ maxWidth: 720 })
    .padding({ left: 16, right: 16, top: 4, bottom: 12 })
  }

  @Builder
  segment(label: string, id: string, isSelected: () => boolean, onClick: () => void) {
    Button() {
      Text(label).fontSize(14).fontWeight(isSelected() ? FontWeight.Bold : FontWeight.Medium)
        .fontColor(isSelected() ? AppTheme.primary() : AppTheme.secondaryText()).textAlign(TextAlign.Center)
    }
    .type(ButtonType.Normal).stateEffect(true).layoutWeight(1).constraintSize({ minHeight: 44 })
    .padding({ left: 4, right: 4, top: 4, bottom: 4 })
    .backgroundColor(isSelected() ? AppTheme.surface() : Color.Transparent)
    .border({ width: 1, color: isSelected() ? AppTheme.border() : Color.Transparent, radius: 10 })
    .enabled(!this.busy).accessibilityGroup(true).accessibilityText(label).accessibilityDescription(label)
    .accessibilitySelected(isSelected())
    .id('schedule-sharing.' + id).onClick(onClick)
  }

  @Builder
  action(label: string, id: string, onClick: () => void, enabled: () => boolean = () => true,
    primary: boolean = false, danger: boolean = false, fullWidth: boolean = false) {
    Button() {
      Text(label).fontSize(14).fontWeight(primary || danger ? FontWeight.Bold : FontWeight.Medium)
        .fontColor(primary ? AppTheme.onPrimary() : danger ? AppTheme.danger() : AppTheme.primary())
        .textAlign(TextAlign.Center)
    }
    .type(ButtonType.Normal).stateEffect(true).constraintSize({ minHeight: 44, maxWidth: '100%' }).borderRadius(11)
    .width(fullWidth ? '100%' : undefined)
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .backgroundColor(primary ? AppTheme.primaryFill() : AppTheme.surfaceVariant())
    .accessibilityGroup(true).accessibilityText(label).accessibilityDescription(label)
    .enabled(enabled() && !this.busy).id('schedule-sharing.' + id).onClick(onClick)
  }

  @Builder
  selectionAction(label: string, id: string, onClick: () => void, enabled: () => boolean) {
    Button() {
      Text(label).fontSize(13).fontColor(AppTheme.primary()).fontWeight(FontWeight.Medium)
    }.type(ButtonType.Normal).stateEffect(true).backgroundColor(Color.Transparent).borderRadius(8)
      .padding({ left: 6, right: 6, top: 4, bottom: 4 }).constraintSize({ minHeight: 44 })
      .enabled(enabled() && !this.busy).accessibilityGroup(true).accessibilityText(label).accessibilityDescription(label)
      .id('schedule-sharing.' + id).onClick(onClick)
  }

  @Builder
  heading(label: string) {
    Text(label).fontSize(17).fontWeight(FontWeight.Bold).fontColor(AppTheme.text()).width('100%')
  }

  @Builder
  subtitle(label: string) {
    Text(label).fontSize(14).fontColor(AppTheme.secondaryText()).width('100%')
  }

  @Builder
  rowDivider() {
    Divider().color(AppTheme.border()).margin({ left: 12, right: 12 })
  }

  @Builder
  outgoing() {
    if (this.selectedText.length > 0) {
      this.selectedTextPreview()
    } else if (this.hasPayload()) {
      this.outgoingActions()
    } else if (this.selectedDocument !== null) {
      this.action(this.localized('更改分享范围', 'Change class selection'), 'edit', () => { this.onClose(); })
    } else if (this.choices.length === 0) {
      Column({ space: 10 }) {
        this.subtitle(this.localized('暂无可分享的普通课程。获取课表后可回来分享，也可直接导入好友课表。',
          'There are no regular classes to share. Load your schedule to share it, or import a friend’s schedule now.'))
        this.action(this.localized('导入好友课表', 'Import a friend’s schedule'), 'open-import',
          () => this.changePage(SharePage.incoming), () => true, true, false, true)
      }.width('100%').padding(12).borderRadius(14).backgroundColor(AppTheme.surface()).alignItems(HorizontalAlign.Start)
    } else {
      Column({ space: 8 }) {
        this.heading(this.localized('分享范围', 'Share scope'))
        this.subtitle(this.model.isSampleMode() ? this.localized('示例模式只分享内置示例课表。',
          'Sample mode shares the built-in sample schedule only.') : this.localized(
          '分享所选课程的名称、教师、上课地点和时间。',
          'Share the selected class names, instructors, locations, and times.'))
        Row({ space: 4 }) {
          this.segment(this.localized('整学期', 'Full semester'), 'scope.full', () => this.allCourses,
            () => this.setAllCourses(true))
          this.segment(this.localized('选择课程', 'Choose classes'), 'scope.partial', () => !this.allCourses,
            () => this.setAllCourses(false))
        }.width('100%').padding(4).borderRadius(12).backgroundColor(AppTheme.surfaceVariant())
        Row({ space: 4 }) {
          Text(this.selectionCount()).fontSize(14).fontWeight(FontWeight.Medium).fontColor(AppTheme.primary())
            .layoutWeight(1).id('schedule-sharing.selection-count')
          if (!this.allCourses) {
            this.selectionAction(this.localized('全选', 'Select all'), 'select-all', () => {
              this.selectedKeys = this.choices.map((choice: ShareCourseChoice): string => choice.key);
              this.clearStatus();
            }, () => this.selectedKeys.length < this.choices.length)
            this.selectionAction(this.localized('清空', 'Clear'), 'clear-selection', () => {
              this.selectedKeys = [];
              this.clearStatus();
            }, () => this.selectedKeys.length > 0)
          }
        }.width('100%')
        if (this.skippedEntries > 0) {
          this.subtitle(this.localized('{count} 条普通课程安排超出分享格式限制。',
            '{count} regular class entries exceed the sharing format limits.').replace('{count}', this.skippedEntries.toString()))
        }
      }.width('100%').padding(12).borderRadius(14).backgroundColor(AppTheme.surface()).alignItems(HorizontalAlign.Start)
      if (this.allCourses) {
        Column() {
          ForEach(this.showAllShareCourses ? this.choices : this.choices.slice(0, 3),
            (choice: ShareCourseChoice, index: number) => {
              if (index > 0) { this.rowDivider() }
              Column() { this.choiceLabel(choice) }
                .width('100%').padding(12).alignItems(HorizontalAlign.Start)
            }, (choice: ShareCourseChoice): string => choice.key + ':' + choice.courses.length.toString())
          if (this.choices.length > 3) {
            this.rowDivider()
            if (this.showAllShareCourses) {
              this.selectionAction(this.localized('收起课程', 'Show fewer classes'), 'fewer-choices',
                () => { this.showAllShareCourses = false; }, () => true)
            } else {
              this.selectionAction(this.localized('显示全部课程', 'Show all classes'), 'more-choices',
                () => { this.showAllShareCourses = true; }, () => true)
            }
          }
        }.width('100%').borderRadius(14).backgroundColor(AppTheme.surface()).clip(true)
      } else {
        Column() {
          ForEach(this.choices, (choice: ShareCourseChoice, index: number) => {
            if (index > 0) { this.rowDivider() }
            this.choiceRow(choice, index)
          }, (choice: ShareCourseChoice, index: number): string =>
            choice.key + ':' + choice.courses.length.toString() + ':' + index.toString())
        }.width('100%').borderRadius(14).backgroundColor(AppTheme.surface()).clip(true)
      }
      this.action(this.localized('预览分享', 'Preview share'), 'generate', () => this.generateShare(),
        () => this.allCourses || this.selectedKeys.length > 0, true, false, true)
    }
  }

  @Builder
  selectedTextPreview() {
    Column({ space: 8 }) {
      this.heading(this.localized('分享预览', 'Share preview'))
      this.subtitle(this.localized('已选 {count} 项', '{count} selected').replace('{count}', this.selectedCount.toString()))
      Text(this.selectedText).fontSize(14).fontColor(AppTheme.text()).width('100%')
        .id('schedule-sharing.selected-text')
    }.width('100%').padding(12).borderRadius(14).backgroundColor(AppTheme.surface()).alignItems(HorizontalAlign.Start)
    Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
      this.action(this.localized('复制文本', 'Copy text'), 'copy', () => { void this.sendSelectedText(false); }, () => true, true)
      this.action(this.localized('华为分享', 'System share'), 'system-share', () => { void this.sendSelectedText(true); })
    }.width('100%')
    this.action(this.localized('更改分享范围', 'Change class selection'), 'edit', () => { this.onClose(); })
  }

  @Builder
  choiceLabel(choice: ShareCourseChoice) {
    Column({ space: 2 }) {
      Text(choice.name).fontSize(15).fontWeight(FontWeight.Medium).fontColor(AppTheme.text()).width('100%')
      this.subtitle((choice.teacher.length > 0 ? choice.teacher + ' · ' : '') + this.entryCount(choice.courses.length))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  choiceRow(choice: ShareCourseChoice, index: number) {
    Button() {
      Row({ space: 12 }) {
        Stack() {
          if (this.selectedKeys.includes(choice.key)) {
            SymbolGlyph($r('sys.symbol.checkmark')).fontSize(14).fontColor([AppTheme.onPrimary()])
          }
        }.width(22).height(22).border({
          width: 1.5, color: this.selectedKeys.includes(choice.key) ? AppTheme.primaryFill() : AppTheme.secondaryText(), radius: 6
        }).backgroundColor(this.selectedKeys.includes(choice.key) ? AppTheme.primaryFill() : Color.Transparent)
          .accessibilityLevel('no-hide-descendants')
        Column() { this.choiceLabel(choice) }.layoutWeight(1)
      }.width('100%')
    }.type(ButtonType.Normal).stateEffect(true).width('100%').constraintSize({ minHeight: 44 }).padding(12)
      .backgroundColor(Color.Transparent).borderRadius(0)
      .accessibilityGroup(true)
      .accessibilityText(choice.name + ' · ' + (choice.teacher.length > 0 ? choice.teacher + ' · ' : '') +
        this.entryCount(choice.courses.length))
      .accessibilityDescription(choice.name + ' · ' + (choice.teacher.length > 0 ? choice.teacher + ' · ' : '') +
        this.entryCount(choice.courses.length))
      .accessibilityRole(AccessibilityRoleType.CHECKBOX).accessibilityChecked(this.selectedKeys.includes(choice.key))
      .accessibilitySelected(this.selectedKeys.includes(choice.key)).id('schedule-sharing.course.' + index.toString())
      .onClick(() => this.setSelected(choice.key, !this.selectedKeys.includes(choice.key)))
  }

  @Builder
  outgoingActions() {
    Column({ space: 8 }) {
      this.heading(this.localized('分享预览', 'Share preview'))
      this.subtitle((this.selectedDocument !== null ? this.localized('已选日程', 'Selected schedule') :
        this.model.isSampleMode() ? this.localized('内置示例课表', 'Built-in sample schedule') :
          this.localized('个人课表', 'Personal schedule')) + ' · ' + this.entryCount(this.exportedCourses.length))
      this.subtitle(this.localized('第一周开始：', 'First week begins: ') + (this.generatedSchedule?.termStartDate ?? ''))
    }.width('100%').padding(12).borderRadius(14).backgroundColor(AppTheme.surface()).alignItems(HorizontalAlign.Start)
    this.courseList(() => this.exportedCourses.slice(0, 1), true)
    Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
      this.action(this.localized('复制文本', 'Copy text'), 'copy', () => { void this.sendShare(false); }, () => true, true)
      this.action(this.localized('华为分享', 'System share'), 'system-share', () => { void this.sendShare(true); })
      if (!this.qrUnavailable) {
        if (this.showingQR) {
          this.action(this.localized('收起二维码', 'Hide QR code'), 'show-qr', () => {
            this.resetQRCode();
          })
        } else {
          this.action(this.localized('显示二维码', 'Show QR code'), 'show-qr', () => { void this.showQRCode(); },
            () => !this.qrGenerating)
        }
      }
    }.width('100%')
    if (this.showingQR) {
      Column() {
        Stack() {
          if (this.qrImage !== null) {
            Image(this.qrImage).width('100%').height('100%').objectFit(ImageFit.Contain)
              .interpolation(ImageInterpolation.None)
          } else {
            QRCode(this.qrText).width('100%').height('100%').color(Color.Black).backgroundColor(Color.White)
          }
        }.width('100%').aspectRatio(1).accessibilityGroup(true)
          .accessibilityText(this.localized('课表分享二维码', 'Schedule share QR code'))
          .accessibilityDescription(this.localized('课表分享二维码', 'Schedule share QR code'))
          .id('schedule-sharing.qr')
      }.width('100%').constraintSize({ maxWidth: this.scrollHeight > 16 ? Math.min(256, this.scrollHeight - 16) : 256 })
        .padding(12).backgroundColor(Color.White)
        .borderRadius(14).alignSelf(ItemAlign.Center)
        .onAreaChange((_oldArea: Area, area: Area) => this.revealQRCode(area))
    } else if (this.qrGenerating) {
      LoadingProgress().width(28).height(28).alignSelf(ItemAlign.Center)
    } else if (this.qrUnavailable) {
      this.subtitle(this.localized('文字太长，无法显示二维码。请复制文本、使用华为分享，或减少课程。',
        'This share is too long for a QR code. Copy the text, use system share, or choose fewer classes.'))
    }
    this.action(this.localized('更改分享范围', 'Change class selection'), 'edit', () => {
      if (this.selectedDocument !== null) { this.onClose(); return; }
      this.resetPayload();
      this.clearStatus();
      this.top();
    })
    if (this.exportedCourses.length > 1) {
      this.courseList(() => this.exportedCourses.slice(1, this.sharePreviewLimit), true)
    }
    if (this.exportedCourses.length > this.sharePreviewLimit) {
      this.action(this.localized('显示更多课程', 'Show more classes'), 'more-share', () => { this.sharePreviewLimit += 36; })
    }
  }

  @Builder
  incoming() {
    Column({ space: 8 }) {
      if (!this.keyboardVisible) {
        this.heading(this.localized('导入课表', 'Import schedule'))
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
          PasteButton({ icon: PasteIconStyle.LINES, text: PasteDescription.PASTE, buttonType: ButtonType.Normal })
            .height(44).borderRadius(11).backgroundColor(AppTheme.surfaceVariant()).fontColor(AppTheme.primary())
            .iconColor(AppTheme.primary()).id('schedule-sharing.paste').enabled(!this.busy)
            .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
              if (result === PasteButtonOnClickResult.SUCCESS) { void this.readInput(false); }
              else { this.showErrorCode(ScheduleShareErrorCode.systemUnavailable); }
            })
          if (ScheduleShareSystem.canScanCode()) {
            this.action(this.localized('扫描二维码', 'Scan QR code'), 'scan', () => { void this.readInput(true); })
          }
        }.width('100%')
      }
      TextArea({ text: this.rawInput, placeholder: this.localized('粘贴课表分享文本', 'Paste schedule share text') })
        .height(this.keyboardVisible ? Math.max(48, Math.min(88, this.scrollHeight - 96)) : 88)
        .width('100%').fontSize(14).padding(12)
        .backgroundColor(AppTheme.inputSurface()).border({ width: 1, color: AppTheme.border(), radius: 11 })
        .fontColor(AppTheme.text()).placeholderColor(AppTheme.secondaryText())
        .maxLength(ScheduleShareCodec.maximumTextLength + 1)
        .enabled(!this.busy)
        .accessibilityText(this.localized('课表分享文本', 'Schedule share text')).id('schedule-sharing.manual-input')
        .enterKeyType(EnterKeyType.Done)
        .onSubmit(() => this.getUIContext().getFocusController().clearFocus())
        .onChange((text: string) => { this.rawInput = text; this.clearStatus(); })
      this.action(this.localized('预览课表', 'Preview schedule'), 'preview', () => { void this.readInput(null); },
        () => this.rawInput.trim().length > 0, true, false, true)
    }.width('100%').padding(12).borderRadius(14).backgroundColor(AppTheme.surface()).alignItems(HorizontalAlign.Start)
  }

  @Builder
  incomingPreview(document: ScheduleShareDocument) {
    Column({ space: 8 }) {
      if (!this.keyboardVisible) {
        this.heading(this.localized('导入预览', 'Import preview'))
        this.subtitle(this.localized('第一周开始：', 'First week begins: ') + document.termStartDate + ' · ' +
          this.entryCount(document.courses.length))
      }
      Text(this.localized('好友课表名称', 'Friend schedule name')).fontSize(14).fontWeight(FontWeight.Medium)
        .fontColor(AppTheme.text()).accessibilityLevel('no')
      TextInput({ text: this.draftName, placeholder: this.localized('好友课表', 'Friend’s schedule') })
        .width('100%').constraintSize({ minHeight: 44 }).fontSize(14).padding(12)
        .backgroundColor(AppTheme.inputSurface()).border({ width: 1, color: AppTheme.border(), radius: 11 })
        .fontColor(AppTheme.text()).placeholderColor(AppTheme.secondaryText()).maxLength(SharedScheduleStore.maximumTitleLength)
        .accessibilityText(this.localized('好友课表名称', 'Friend schedule name')).id('schedule-sharing.name')
        .enterKeyType(EnterKeyType.Done)
        .onSubmit(() => this.getUIContext().getFocusController().clearFocus())
        .onChange((text: string) => { this.draftName = text; this.clearStatus(); })
      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
        this.action(this.localized('保存好友课表', 'Save friend’s schedule'), 'save', () => { void this.savePreview(); }, () => true, true)
        this.action(this.localized('取消导入', 'Cancel import'), 'cancel-import', () => {
          if (this.keyboardVisible) { this.getUIContext().getFocusController().clearFocus(); }
          this.preview = null;
          this.draftName = '';
          this.clearStatus();
          this.top();
        })
      }.width('100%')
    }.width('100%').padding(12).borderRadius(14).backgroundColor(AppTheme.surface()).alignItems(HorizontalAlign.Start)
    if (!this.keyboardVisible) {
      this.courseList(() => document.courses.slice(0, this.previewLimit), true)
      if (this.previewLimit < document.courses.length) {
        this.action(this.localized('显示更多课程', 'Show more classes'), 'more-preview', () => { this.previewLimit += 36; })
      }
    }
  }

  @Builder
  courseList(courses: () => ScheduleShareCourse[], showWeeks: boolean) {
    Column() {
      ForEach(courses(), (course: ScheduleShareCourse, index: number) => {
        if (index > 0) { this.rowDivider() }
        this.importedCourse(course, showWeeks)
      })
    }.width('100%').borderRadius(14).backgroundColor(AppTheme.surface()).clip(true)
  }

  @Builder
  importedCourse(course: ScheduleShareCourse, showWeeks: boolean) {
    Column({ space: 4 }) {
      Text(course.name).fontSize(15).fontWeight(FontWeight.Medium).fontColor(AppTheme.text()).width('100%')
      this.subtitle(this.coursePeriod(course))
      if (course.teacher.length > 0 || course.room.length > 0) {
        this.subtitle([course.teacher, course.room].filter((value: string): boolean => value.length > 0).join(' · '))
      }
      if (showWeeks) {
        this.subtitle(this.localized('上课周：', 'Teaching weeks: ') + course.weekNumbers.join(', '))
      }
    }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
  }

  @Builder
  saved() {
    if (this.store.loading && this.store.records.length === 0) {
      LoadingProgress().width(28).height(28).color(AppTheme.primary())
        .accessibilityText(this.localized('正在读取好友课表', 'Loading friend schedules'))
    } else if (this.store.records.length === 0) {
      Column({ space: 8 }) {
        this.subtitle(this.localized('还没有保存好友课表。', 'No friend schedules saved yet.'))
        this.action(this.localized('导入好友课表', 'Import a friend’s schedule'), 'open-import',
          () => this.changePage(SharePage.incoming), () => true, true, false, true)
      }.width('100%').padding(12).borderRadius(14).backgroundColor(AppTheme.surface()).alignItems(HorizontalAlign.Start)
    } else {
      Column() {
        ForEach(this.store.records, (record: SharedScheduleRecord, index: number) => {
          if (index > 0) { this.rowDivider() }
          this.savedRow(record)
        }, (record: SharedScheduleRecord, index: number): string => record.id + ':' + index.toString())
      }.width('100%').borderRadius(14).backgroundColor(AppTheme.surface()).clip(true)
    }
  }

  @Builder
  savedRow(record: SharedScheduleRecord) {
    Column() {
      Button() {
        Row({ space: 8 }) {
          Column({ space: 3 }) {
            this.heading(record.title)
            this.subtitle(record.document.termStartDate + ' · ' + this.entryCount(record.document.courses.length))
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(16).fontColor([AppTheme.secondaryText()])
            .accessibilityLevel('no')
        }.width('100%')
      }.type(ButtonType.Normal).stateEffect(true).width('100%').constraintSize({ minHeight: 44 }).padding(12)
        .backgroundColor(Color.Transparent).borderRadius(0).accessibilityGroup(true).accessibilityText(record.title)
        .accessibilityDescription(record.title)
        .enabled(!this.busy).id('schedule-sharing.saved.' + record.id).onClick(() => this.openRecord(record))
      this.visibilityToggle(record.id, record.title)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  visibilityToggle(id: string, title: string) {
    Button() {
      Row({ space: 8 }) {
        Text(this.localized('在日历中显示', 'Show in calendar')).fontSize(14).fontColor(AppTheme.text()).layoutWeight(1)
        Row() {
          Circle().width(16).height(16)
            .fill(this.overlayVisible(id) ? AppTheme.onPrimary() : AppTheme.secondaryText())
        }
        .justifyContent(this.overlayVisible(id) ? FlexAlign.End : FlexAlign.Start)
        .width(42).height(24).padding({ left: 4, right: 4 }).borderRadius(12)
        .backgroundColor(this.overlayVisible(id) ? AppTheme.primaryFill() : AppTheme.surfaceVariant())
        .accessibilityLevel('no-hide-descendants')
      }.width('100%')
    }.type(ButtonType.Normal).stateEffect(true).width('100%').constraintSize({ minHeight: 44 }).borderRadius(0)
      .backgroundColor(Color.Transparent).padding({ left: 12, right: 12 }).enabled(!this.busy)
      .accessibilityGroup(true)
      .accessibilityText(this.localized('在日历中显示', 'Show in calendar') + ' · ' + title)
      .accessibilityDescription(this.localized('在日历中显示', 'Show in calendar') + ' · ' + title)
      .accessibilityRole(AccessibilityRoleType.SWITCH).accessibilityChecked(this.overlayVisible(id))
      .id('schedule-sharing.visible.' + id).onClick(() => { void this.setVisible(id, !this.overlayVisible(id)); })
  }

  @Builder
  friendSchedule(record: SharedScheduleRecord) {
    this.action(this.localized('返回列表', 'Back to list'), 'back-to-list', () => {
      this.openedID = '';
      this.pendingDeleteID = '';
      this.clearStatus();
      this.top();
    })
    Column() {
      Text(record.title).fontSize(19).fontWeight(FontWeight.Bold).fontColor(AppTheme.text())
        .width('100%').padding({ left: 12, right: 12, top: 12, bottom: 8 })
      this.rowDivider()
      this.visibilityToggle(record.id, record.title)
    }.width('100%').borderRadius(14).backgroundColor(AppTheme.surface()).clip(true)
    Column({ space: 4 }) {
      Row({ space: 8 }) {
        this.action(this.localized('上周', 'Previous'), 'previous-week', () => { this.week--; }, () => this.week > 1)
        Text(this.weekCaption()).fontSize(15).fontWeight(FontWeight.Bold).fontColor(AppTheme.text())
          .textAlign(TextAlign.Center).layoutWeight(1)
        this.action(this.localized('下周', 'Next'), 'next-week', () => { this.week++; },
          () => this.week < this.lastWeek(record.document))
      }.width('100%')
      Text(this.weekDates(record.document)).fontSize(13).fontColor(AppTheme.secondaryText()).textAlign(TextAlign.Center)
        .width('100%')
    }.width('100%').padding(12).borderRadius(14).backgroundColor(AppTheme.surface())
    if (!record.document.courses.some((course: ScheduleShareCourse): boolean => course.weekNumbers.includes(this.week))) {
      this.subtitle(this.localized('这周没有课程。', 'No classes this week.'))
    }
    ForEach(this.weekdays, (weekday: number) => {
      if (this.coursesForDay(record.document, weekday).length > 0) {
        Column({ space: 8 }) {
          Text(this.weekdayText(weekday)).fontSize(15).fontWeight(FontWeight.Bold).fontColor(AppTheme.primary())
          this.courseList(() => this.coursesForDay(record.document, weekday), false)
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
    }, (weekday: number): string => weekday.toString())
    if (this.pendingDeleteID === record.id) {
      Column({ space: 8 }) {
        this.heading(this.localized('删除这份好友课表？', 'Delete this friend’s schedule?'))
        this.subtitle(record.title)
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
          this.action(this.localized('取消', 'Cancel'), 'delete-cancel', () => { this.pendingDeleteID = ''; })
          this.action(this.localized('删除', 'Delete'), 'delete-confirm',
            () => { void this.deleteRecord(record.id); }, () => true, false, true)
        }.width('100%')
      }.width('100%').padding(12).borderRadius(14).backgroundColor(AppTheme.surface()).alignItems(HorizontalAlign.Start)
    } else {
      this.action(this.localized('删除好友课表', 'Delete friend’s schedule'), 'delete', () => {
        this.pendingDeleteID = record.id;
      }, () => true, false, true)
    }
  }
}
