export class ClassroomDateStripPlan {
  readonly rows: string[][];
  readonly columns: number;
  readonly cellWidth: number;

  constructor(rows: string[][], columns: number, cellWidth: number) {
    this.rows = rows;
    this.columns = columns;
    this.cellWidth = cellWidth;
  }
}

// Date options are an ordered set of complete touch targets. Match the card's
// measured width and longest localized label, then center balanced equal cells.
export class ClassroomDateStripLayout {
  static readonly gap: number = 2;
  static readonly padding: number = 2;
  static readonly labelPadding: number = 1;
  static readonly fontSize: number = 13;

  static plan(dates: string[], width: number, widestLabel: number): ClassroomDateStripPlan {
    if (dates.length === 0) { return new ClassroomDateStripPlan([], 0, 0); }
    const available: number = Number.isFinite(width) ? Math.max(1, width - 2 * ClassroomDateStripLayout.padding) : 1;
    const label: number = Number.isFinite(widestLabel) && widestLabel > 0 ? widestLabel : 0;
    const minimum: number = Math.max(1, label + 2 * ClassroomDateStripLayout.labelPadding);
    const capacity: number = Math.max(1, Math.min(dates.length,
      Math.floor((available + ClassroomDateStripLayout.gap) / (minimum + ClassroomDateStripLayout.gap))));
    const rowCount: number = Math.ceil(dates.length / capacity);
    const columns: number = Math.ceil(dates.length / rowCount);
    const base: number = Math.floor(dates.length / rowCount);
    const extra: number = dates.length % rowCount;
    const rows: string[][] = [];
    let start: number = 0;
    for (let row: number = 0; row < rowCount; row++) {
      const length: number = base + (row < extra ? 1 : 0);
      rows.push(dates.slice(start, start + length));
      start += length;
    }
    return new ClassroomDateStripPlan(rows, columns,
      (available + ClassroomDateStripLayout.gap) / columns - ClassroomDateStripLayout.gap);
  }
}
