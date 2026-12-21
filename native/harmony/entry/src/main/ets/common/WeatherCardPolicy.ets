import { CampusWeatherDay } from '../net/DailyInfoClient';

// 天气卡片只保存当前页面会话状态；每次新建页面都从折叠态开始。
export class WeatherCardPolicy {
  static readonly startsExpanded: boolean = false;

  // ArkUI reuses ForEach children by key. The date alone is shared by
  // different campuses and by successive reports for the same campus.
  static dayKey(campusID: string, day: CampusWeatherDay): string {
    return campusID + ':' + JSON.stringify(day);
  }

  static toggled(current: boolean): boolean {
    return !current;
  }
}
