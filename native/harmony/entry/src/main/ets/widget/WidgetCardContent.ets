// Plain data for the launcher and the in-app preview. Never parse a localized title to recover a course name.
export class WidgetCardRow {
  title: string = '';
  time: string = '';
  details: string = '';
  periodEnds: string = '';
  phase: string = '';
  inProgress: boolean = false;
  upcoming: boolean = false;
}

export class WidgetCardContent {
  dimension: number = 2;
  heading: string = '';
  count: string = '';
  date: string = '';
  status: string = '';
  hint: string = '';
  empty: string = '';
  glyph: string = '';
  todayRows: WidgetCardRow[] = [];
  tomorrowTitle: string = '';
  tomorrowRows: WidgetCardRow[] = [];
}
