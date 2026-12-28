export class CourseBreakAxisMarker {
  readonly minute: number;
  readonly tickY: number;
  readonly labelY: number | null;

  constructor(minute: number, tickY: number, labelY: number | null) {
    this.minute = minute;
    this.tickY = tickY;
    this.labelY = labelY;
  }
}

export class CourseBreakAxisLayout {
  static readonly tickWidth: number = 3;
  static readonly labelHeight: number = 16;
  static readonly clockHeight: number = 18;
  private static readonly spacing: number = 1;

  static labelCenter(y: number, height: number, bodyHeight: number): number {
    const halfHeight: number = height / 2;
    return Math.min(Math.max(y, halfHeight), Math.max(bodyHeight - halfHeight, halfHeight));
  }

  static markers(minutes: number[], axisStart: number, axisEnd: number, hourHeight: number, bodyHeight: number,
    currentMinute: number | null): CourseBreakAxisMarker[] {
    const clockY: number | null = currentMinute === null ? null : CourseBreakAxisLayout.labelCenter(
      (currentMinute - axisStart) / 60 * hourHeight, CourseBreakAxisLayout.clockHeight, bodyHeight);
    const clearance: number = (CourseBreakAxisLayout.clockHeight + CourseBreakAxisLayout.labelHeight) / 2 +
      CourseBreakAxisLayout.spacing;
    const distinct: number[] = Array.from(new Set<number>(minutes)).sort((left: number, right: number) => left - right);
    const markers: CourseBreakAxisMarker[] = [];
    for (const minute of distinct) {
      if (minute < axisStart || minute > axisEnd) { continue; }
      const tickY: number = (minute - axisStart) / 60 * hourHeight;
      let labelY: number | null = CourseBreakAxisLayout.labelCenter(tickY, CourseBreakAxisLayout.labelHeight,
        bodyHeight);
      if (currentMinute !== null && clockY !== null && Math.abs(labelY - clockY) < clearance) {
        const moved: number = minute < currentMinute ? clockY - clearance : clockY + clearance;
        const clamped: number = CourseBreakAxisLayout.labelCenter(moved, CourseBreakAxisLayout.labelHeight, bodyHeight);
        // At the current minute the clock supplies the digits; the marker still supplies the exact tick.
        labelY = minute === currentMinute || moved !== clamped ? null : moved;
      }
      markers.push(new CourseBreakAxisMarker(minute, tickY, labelY));
    }
    return markers;
  }

  static hourLabelObscured(labelY: number, markers: CourseBreakAxisMarker[], clockY: number | null): boolean {
    const clockClearance: number = (CourseBreakAxisLayout.clockHeight + CourseBreakAxisLayout.labelHeight) / 2 +
      CourseBreakAxisLayout.spacing;
    if (clockY !== null && Math.abs(labelY - clockY) < clockClearance) { return true; }
    return markers.some((marker: CourseBreakAxisMarker): boolean => marker.labelY !== null &&
      Math.abs(labelY - marker.labelY) < CourseBreakAxisLayout.labelHeight + CourseBreakAxisLayout.spacing);
  }
}
