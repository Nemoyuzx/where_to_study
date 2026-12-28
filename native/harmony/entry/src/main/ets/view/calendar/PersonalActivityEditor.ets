import { AppModel } from '../../model/AppModel';
import { AppTheme } from '../../common/AppTheme';
import { PersonalActivity, PersonalActivityDraft, PersonalActivityValidation } from '../../common/PersonalActivity';
import { DateParts, StrictDates } from '../../common/StrictDates';

@ComponentV2
export struct PersonalActivityEditor {
  @Consumer('appModel') model: AppModel = new AppModel();
  @Param activity: PersonalActivity | null = null;
  @Param date: DateParts = StrictDates.todayParts();
  @Event onClose: () => void = () => {};
  @Local title: string = '';
  @Local dateText: string = '';
  @Local allDay: boolean = true;
  @Local start: string = '09:00';
  @Local end: string = '10:00';
  @Local location: string = '';
  @Local notes: string = '';
  @Local error: string = '';
  @Local busy: boolean = false;

  aboutToAppear(): void {
    const selected: string = StrictDates.formatDateParts(this.date);
    this.dateText = this.activity?.date ??
      (PersonalActivityValidation.date(selected) === null ? StrictDates.formatDateParts(StrictDates.todayParts()) : selected);
    this.title = this.activity?.title ?? '';
    this.allDay = this.activity?.allDay ?? true;
    this.start = this.activity?.start || '09:00';
    this.end = this.activity?.end || '10:00';
    this.location = this.activity?.location ?? '';
    this.notes = this.activity?.notes ?? '';
  }

  private chooseDate(): void {
    const current: DateParts = PersonalActivityValidation.date(this.dateText) ?? StrictDates.todayParts();
    this.getUIContext().getFocusController().clearFocus();
    this.getUIContext().showDatePickerDialog({
      selected: new Date(current.year, current.month - 1, current.day, 12),
      start: new Date(2000, 0, 1, 12),
      end: new Date(2099, 11, 31, 12),
      showTime: false,
      onAccept: (value: DatePickerResult): void => {
        if (value.year !== undefined && value.month !== undefined && value.day !== undefined) {
          this.dateText = StrictDates.formatDateParts(new DateParts(value.year, value.month + 1, value.day));
          this.error = '';
        }
      }
    });
  }

  private chooseTime(isStart: boolean): void {
    const minute: number = PersonalActivityValidation.minute(isStart ? this.start : this.end) ?? 0;
    const selected: Date = new Date(2024, 0, 15, Math.floor(minute / 60), minute % 60);
    this.getUIContext().getFocusController().clearFocus();
    this.getUIContext().showTimePickerDialog({
      selected: selected,
      useMilitaryTime: true,
      onAccept: (value: TimePickerResult): void => {
        const text: string = value.hour.toString().padStart(2, '0') + ':' + value.minute.toString().padStart(2, '0');
        if (isStart) { this.start = text; } else { this.end = text; }
        this.error = '';
      }
    });
  }

  private async save(): Promise<void> {
    if (this.busy) { return; }
    let draft: PersonalActivityDraft;
    try {
      draft = PersonalActivityValidation.normalize(new PersonalActivityDraft(this.title, this.dateText, this.allDay,
        this.start, this.end, this.location, this.notes));
    } catch (e) {
      this.error = (e as Error).message;
      return;
    }
    this.busy = true;
    try {
      await this.model.savePersonalActivity(this.activity?.id ?? null, draft);
      this.onClose();
    } catch (e) {
      this.error = (e as Error).message === '活动加载失败' ? '活动加载失败' : '活动保存失败';
    } finally {
      this.busy = false;
    }
  }

  private confirmDelete(): void {
    this.getUIContext().getFocusController().clearFocus();
    this.getUIContext().showAlertDialog({
      title: this.model.text('删除此活动？'),
      message: this.activity?.title ?? '',
      primaryButton: { value: this.model.text('取消'), action: () => {} },
      secondaryButton: {
        value: this.model.text('确认删除'),
        fontColor: AppTheme.danger(),
        action: (): void => { void this.remove(); }
      }
    });
  }

  private async remove(): Promise<void> {
    const activity: PersonalActivity | null = this.activity;
    if (activity === null || this.busy) { return; }
    this.busy = true;
    try {
      await this.model.removePersonalActivity(activity.id);
      this.onClose();
    } catch (e) {
      this.error = '活动删除失败';
    } finally {
      this.busy = false;
    }
  }

  @Builder
  fieldLabel(label: string) {
    Text(this.model.text(label))
      .fontSize(14).fontWeight(FontWeight.Medium).fontColor(AppTheme.text()).layoutWeight(1)
  }

  @Builder
  pickerRow(label: string, value: string, id: string, action: () => void) {
    Row({ space: 8 }) {
      this.fieldLabel(label)
      Button(value)
        .type(ButtonType.Normal).borderRadius(10).constraintSize({ minHeight: 40 })
        .fontWeight(FontWeight.Medium).fontSize(14).fontColor(AppTheme.primary())
        .backgroundColor(AppTheme.surfaceVariant())
        .accessibilityText(this.model.text(label) + ' ' + value)
        .id(id).onClick(action)
    }
    .width('100%')
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Text(this.model.text('仅保存在本机')).fontSize(13).fontColor(AppTheme.secondaryText())
        Text(this.model.text('活动名称')).fontSize(14).fontWeight(FontWeight.Medium).fontColor(AppTheme.text())
        TextInput({ text: this.title, placeholder: this.model.text('活动名称') })
          .width('100%').enterKeyType(EnterKeyType.Done)
          .fontColor(AppTheme.text()).backgroundColor(AppTheme.surfaceVariant())
          .onSubmit(() => this.getUIContext().getFocusController().clearFocus())
          .accessibilityText(this.model.text('活动名称')).id('calendar.activity.title')
          .onChange((value: string) => { this.title = value; this.error = ''; })
        this.pickerRow('日期', this.dateText, 'calendar.activity.date', () => this.chooseDate())
        Row({ space: 8 }) {
          this.fieldLabel('全天')
          Toggle({ type: ToggleType.Switch, isOn: this.allDay })
            .selectedColor(AppTheme.primaryFill())
            .accessibilityText(this.model.text('全天'))
            .id('calendar.activity.all-day')
            .onChange((value: boolean) => { this.allDay = value; this.error = ''; })
        }
        .width('100%')
        if (!this.allDay) {
          this.pickerRow('开始时间', this.start, 'calendar.activity.start', () => this.chooseTime(true))
          this.pickerRow('结束时间', this.end, 'calendar.activity.end', () => this.chooseTime(false))
          Text(this.model.text('北京时间')).fontSize(12).fontColor(AppTheme.secondaryText())
        }
        Text(this.model.text('地点')).fontSize(14).fontWeight(FontWeight.Medium).fontColor(AppTheme.text())
        TextInput({ text: this.location, placeholder: this.model.text('地点') })
          .width('100%').enterKeyType(EnterKeyType.Done)
          .fontColor(AppTheme.text()).backgroundColor(AppTheme.surfaceVariant())
          .onSubmit(() => this.getUIContext().getFocusController().clearFocus())
          .accessibilityText(this.model.text('地点')).id('calendar.activity.location')
          .onChange((value: string) => { this.location = value; this.error = ''; })
        Text(this.model.text('备注')).fontSize(14).fontWeight(FontWeight.Medium).fontColor(AppTheme.text())
        TextArea({ text: this.notes, placeholder: this.model.text('备注') })
          .width('100%').height(76).fontColor(AppTheme.text()).backgroundColor(AppTheme.surfaceVariant())
          .accessibilityText(this.model.text('备注')).id('calendar.activity.notes')
          .onChange((value: string) => { this.notes = value; this.error = ''; })
        if (this.error.length > 0) {
          Text(this.model.text(this.error)).fontSize(13).fontColor(AppTheme.danger())
            .accessibilityGroup(true).id('calendar.activity.error')
        }
        Row({ space: 8 }) {
          Button(this.model.text('取消'))
            .type(ButtonType.Normal).borderRadius(10).fontColor(AppTheme.primary())
            .backgroundColor(AppTheme.surfaceVariant()).layoutWeight(1).constraintSize({ minHeight: 40 })
            .labelStyle({ maxLines: 2 })
            .id('calendar.activity.cancel').onClick(() => this.onClose())
          Button(this.model.text('保存'))
            .type(ButtonType.Normal).borderRadius(10).fontColor(AppTheme.onPrimary())
            .backgroundColor(AppTheme.primaryFill()).layoutWeight(1).constraintSize({ minHeight: 40 })
            .labelStyle({ maxLines: 2 })
            .id('calendar.activity.save').onClick(() => { void this.save(); })
        }
        .width('100%')
        if (this.activity !== null) {
          Button(this.model.text('删除活动'))
            .type(ButtonType.Normal).borderRadius(10).fontColor(AppTheme.danger())
            .backgroundColor(AppTheme.surfaceVariant()).width('100%').constraintSize({ minHeight: 40 })
            .labelStyle({ maxLines: 2 })
            .id('calendar.activity.delete').onClick(() => this.confirmDelete())
        }
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .constraintSize({ maxWidth: 560 })
      .padding({ left: 20, right: 20, top: 6, bottom: 22 })
      .enabled(!this.busy)
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .scrollable(ScrollDirection.Vertical)
    .scrollBar(BarState.Auto)
    .edgeEffect(EdgeEffect.Fade, { alwaysEnabled: true })
    .id('calendar.activity.editor')
  }
}
