// 应用侧卡片同步：课表变化后写入卡片归档并刷新所有已添加卡片，
// 对应 iOS 端 AppModel.synchronizeWidgetSchedule + WidgetCenter.reloadTimelines。
import { formProvider } from '@kit.FormKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ScheduleSnapshot } from '../common/Models';
import { JsonFile } from '../store/JsonFile';
import { AppContext } from '../store/AppContext';
import { ColorThemes, ColorThemeSelection } from '../common/ColorThemes';
import { WidgetFileOperations, WidgetFileQueue } from './WidgetFileQueue';
import {
  TodayCourseWidgetData, WidgetArchive, WidgetArchiveCourse, WidgetCoursePreferences
} from './TodayCourseWidgetData';

export class WidgetSync {
  private static archiveWrites: Map<string, WidgetFileQueue> = new Map<string, WidgetFileQueue>();
  private static themeWrites: Map<string, WidgetFileQueue> = new Map<string, WidgetFileQueue>();
  private static preferenceWrites: Map<string, WidgetFileQueue> = new Map<string, WidgetFileQueue>();

  private static queue(queues: Map<string, WidgetFileQueue>, filesDir: string): WidgetFileQueue {
    let queue: WidgetFileQueue | undefined = queues.get(filesDir);
    if (queue === undefined) {
      queue = new WidgetFileQueue(new NativeWidgetFileOperations());
      queues.set(filesDir, queue);
    }
    return queue;
  }

  static themePath(filesDir: string): string {
    return filesDir + '/WhereToStudyNative/widget-color-theme.json';
  }

  // 外观单独归档，未获取课表时的空卡片也能共享主题；不重载课表或网络。
  static refreshTheme(selection: ColorThemeSelection): void {
    const work = WidgetSync.writeTheme(AppContext.get().filesDir, selection).then(async (current: boolean) => {
      if (current) {
        await WidgetSync.reloadAllForms();
      }
    });
    work.catch(() => {});
  }

  static writeTheme(filesDir: string, selection: ColorThemeSelection): Promise<boolean> {
    return WidgetSync.queue(WidgetSync.themeWrites, filesDir).replace(WidgetSync.themePath(filesDir),
      WidgetSync.themePath(filesDir + '/WhereToStudyNative'), ColorThemes.encode(selection));
  }

  static loadThemeSync(filesDir: string): ColorThemeSelection {
    try {
      return ColorThemes.decode(fs.readTextSync(WidgetSync.themePath(filesDir)));
    } catch (e) {
      return new ColorThemeSelection();
    }
  }

  static themeBinding(data: Record<string, Object>, selection: ColorThemeSelection,
    dark: boolean): Record<string, Object> {
    const seed = ColorThemes.seeds(selection);
    const surfaces = ColorThemes.surfaces(selection, dark);
    data['themeCustomized'] = selection.preset !== 'default';
    data['themePrimary'] = ColorThemes.primary(selection, dark);
    data['themePrimaryFill'] = ColorThemes.fill(seed.primary);
    data['themeAccent'] = seed.accent;
    data['themeBackground'] = surfaces.surface;
    data['themeText'] = surfaces.text;
    data['themeSecondaryText'] = surfaces.secondaryText;
    return data;
  }

  // AppModel 在课表保存/清除/加载后调用；失败不影响主流程。
  static refresh(schedule: ScheduleSnapshot | null,
    preferences: WidgetCoursePreferences = new WidgetCoursePreferences()): void {
    void WidgetSync.refreshTracked(schedule, preferences);
  }

  static async refreshTracked(schedule: ScheduleSnapshot | null,
    preferences: WidgetCoursePreferences = new WidgetCoursePreferences()): Promise<boolean> {
    try {
      if (!await WidgetSync.queue(WidgetSync.preferenceWrites, AppContext.get().filesDir).replace(
        AppContext.get().filesDir + '/WhereToStudyNative/widget-preferences.json',
        AppContext.get().filesDir + '/WhereToStudyNative/WhereToStudyNative/widget-preferences.json', JSON.stringify(preferences.toJson()))) { return false; }
      if (!await WidgetSync.writeArchive(AppContext.get().filesDir, schedule, preferences)) { return false; }
      await formProvider.reloadForms(AppContext.get(), 'entry', 'TodayCourseWidgetAbility', 'TodayCourseCard');
      // SDK submission ACK, not evidence that an external home screen rendered.
      return true;
    } catch (e) { return false; }
  }

  static loadPreferencesSync(filesDir: string): WidgetCoursePreferences | null {
    try {
      const path: string = filesDir + '/WhereToStudyNative/widget-preferences.json';
      if (fs.statSync(path).size > 2048) { return null; }
      const value: Object = JSON.parse(fs.readTextSync(path)) as Object;
      if (value === null || typeof value !== 'object' || Array.isArray(value)) { return null; }
      return WidgetCoursePreferences.fromJson(value as Record<string, Object>);
    } catch (e) { return null; }
  }

  // filesDir 始终是平台 Context.filesDir，主应用与 FormExtensionAbility 使用同一语义。
  static writeArchive(filesDir: string, schedule: ScheduleSnapshot | null,
    preferences: WidgetCoursePreferences = new WidgetCoursePreferences()): Promise<boolean> {
    const text: string | null = schedule === null ? null : JSON.stringify(
      WidgetSync.archiveToJson(TodayCourseWidgetData.scheduleToArchive(schedule, preferences)));
    return WidgetSync.queue(WidgetSync.archiveWrites, filesDir).replace(
      TodayCourseWidgetData.archiveFilePath(filesDir),
      TodayCourseWidgetData.archiveFilePath(filesDir + '/WhereToStudyNative'), text);
  }

  static async clear(): Promise<void> {
    const preferencesCleared: boolean = await WidgetSync.queue(WidgetSync.preferenceWrites, AppContext.get().filesDir).replace(
      AppContext.get().filesDir + '/WhereToStudyNative/widget-preferences.json',
      AppContext.get().filesDir + '/WhereToStudyNative/WhereToStudyNative/widget-preferences.json', null);
    if (!preferencesCleared) { throw new Error('Widget preferences could not be cleared.'); }
    if (await WidgetSync.writeArchive(AppContext.get().filesDir, null)) {
      await WidgetSync.reloadAllForms();
    }
  }

  // 通知系统重载本应用全部“今日课程”卡片（等价于 iOS 的
  // WidgetCenter.reloadTimelines）；卡片侧在 onUpdateForm 里读取归档更新。
  static async reloadAllForms(): Promise<void> {
    try {
      await formProvider.reloadForms(
        AppContext.get(), 'entry', 'TodayCourseWidgetAbility', 'TodayCourseCard');
    } catch (e) {
      // 无已添加卡片或系统暂不支持时忽略，周期更新会兜底。
    }
  }

  static async loadArchive(path: string): Promise<WidgetArchive | null> {
    const text: string | null = await JsonFile.readText(path);
    if (text === null) {
      return null;
    }
    try {
      const raw: Record<string, Object> = JSON.parse(text) as Record<string, Object>;
      return WidgetSync.parseArchive(raw);
    } catch (e) {
      // BUG-021 修复：解析失败不再静默，便于排查。
      hilog.warn(0x0000, 'WidgetSync', '卡片归档解析失败: %{public}s',
        e instanceof Error ? e.message : 'unknown');
      return null;
    }
  }

  static loadArchiveFromFilesSync(filesDir: string): WidgetArchive | null {
    return WidgetSync.loadArchiveSync(TodayCourseWidgetData.archiveFilePath(filesDir));
  }

  // FormExtensionAbility.onAddForm 必须同步返回绑定数据，因此提供同步读取。
  static loadArchiveSync(path: string): WidgetArchive | null {
    try {
      fs.statSync(path);
      const text: string = fs.readTextSync(path);
      if (text.length === 0) {
        return null;
      }
      const raw: Record<string, Object> = JSON.parse(text) as Record<string, Object>;
      return WidgetSync.parseArchive(raw);
    } catch (e) {
      hilog.warn(0x0000, 'WidgetSync', '卡片归档同步解析失败: %{public}s',
        e instanceof Error ? e.message : 'unknown');
      return null;
    }
  }

  private static parseArchive(raw: Record<string, Object>): WidgetArchive | null {
    const termStartDate: string = typeof raw['term_start_date'] === 'string' ?
      raw['term_start_date'] as string : '';
    const fetchedAt: string = typeof raw['fetched_at'] === 'string' ?
      raw['fetched_at'] as string : '';
    if (termStartDate.length === 0 || fetchedAt.length === 0) {
      return null;
    }
    const rawCourses: Object[] = Array.isArray(raw['courses']) ? raw['courses'] as Object[] : [];
    const courses: WidgetArchiveCourse[] = [];
    for (const item of rawCourses) {
      if (item === null || typeof item !== 'object') {
        continue;
      }
      const record: Record<string, Object> = item as Record<string, Object>;
      courses.push(new WidgetArchiveCourse(
        WidgetSync.asString(record['id']),
        WidgetSync.asString(record['name']),
        WidgetSync.asString(record['teacher']),
        WidgetSync.asString(record['room']),
        WidgetSync.asString(record['section_text']),
        WidgetSync.asString(record['time_range']),
        WidgetSync.asNumber(record['weekday']),
        WidgetSync.numberArray(record['week_numbers']),
        WidgetSync.numberArray(record['exam_week_numbers']),
        typeof record['start_slot'] === 'number' ? record['start_slot'] as number : -1,
        WidgetSync.asString(record['event_kind']),
        typeof record['end_slot'] === 'number' ? record['end_slot'] as number : null
      ));
    }
    const preferences: WidgetCoursePreferences = raw['preferences'] !== null && typeof raw['preferences'] === 'object' ?
      WidgetCoursePreferences.fromJson(raw['preferences'] as Record<string, Object>) :
      new WidgetCoursePreferences();
    const schedule: ScheduleSnapshot | null = typeof raw['schedule'] === 'object' && raw['schedule'] !== null ?
      ScheduleSnapshot.fromJson(raw['schedule'] as Record<string, Object>) : null;
    return new WidgetArchive(termStartDate, fetchedAt, courses, preferences, schedule);
  }

  private static numberArray(value: Object | undefined): number[] {
    if (!Array.isArray(value)) {
      return [];
    }
    const result: number[] = [];
    for (const item of value as Object[]) {
      if (typeof item === 'number') {
        result.push(item as number);
      }
    }
    return result;
  }

  private static asString(value: Object | undefined): string {
    return typeof value === 'string' ? value as string : '';
  }

  private static asNumber(value: Object | undefined): number {
    return typeof value === 'number' ? value as number : 0;
  }

  private static archiveToJson(archive: WidgetArchive): Record<string, Object> {
    const out: Record<string, Object> = {};
    out['term_start_date'] = archive.termStartDate;
    out['fetched_at'] = archive.fetchedAt;
    const courses: Record<string, Object>[] = [];
    for (const course of archive.courses) {
      const item: Record<string, Object> = {};
      item['id'] = course.id;
      item['name'] = course.name;
      item['teacher'] = course.teacher;
      item['room'] = course.room;
      item['section_text'] = course.sectionText;
      item['time_range'] = course.timeRange;
      item['weekday'] = course.weekday;
      item['week_numbers'] = course.weekNumbers;
      item['exam_week_numbers'] = course.examWeekNumbers;
      item['start_slot'] = course.startSlot;
      if (course.endSlot !== null) { item['end_slot'] = course.endSlot; }
      if (course.eventKind.length > 0) { item['event_kind'] = course.eventKind; }
      courses.push(item);
    }
    out['courses'] = courses;
    out['preferences'] = archive.preferences.toJson();
    if (archive.schedule !== null) { out['schedule'] = archive.schedule.toJson(); }
    return out;
  }
}

class NativeWidgetFileOperations implements WidgetFileOperations {
  async write(path: string, text: string): Promise<void> { await JsonFile.writeTextAtomic(path, text); }
  async remove(path: string): Promise<void> { await JsonFile.removeFile(path); }
}
