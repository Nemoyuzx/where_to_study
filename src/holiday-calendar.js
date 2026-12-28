import calendar from '../contracts/v1/holiday-offline.json' with {type:'json'}

const HOUR = 60 * 60 * 1000
const DAY = 24 * HOUR

export function fallbackHolidayItems(year) {
  return Number.isInteger(year) ? (calendar[year]?.items ?? []).map(item => ({...item})) : []
}

export function bundledHolidayYears() {
  return Object.fromEntries(Object.keys(calendar).map(key => [key, {
    year: Number(key), source: calendar[key].source, fetched_at: '', items: fallbackHolidayItems(Number(key)),
  }]))
}

export function holidayYearsForView(targetYear, currentYear) {
  return [...new Set([currentYear, currentYear + 1, targetYear, targetYear - 1, targetYear + 1])]
    .filter(year => Number.isInteger(year) && year >= 1900 && year <= 2100)
}

// The native command validates the payload before returning it. Only a positive
// response with a recent remote timestamp can use the normal seven-day interval.
export function createHolidayLoader(fetchYear, publish, clock = Date.now) {
  const requests = new Map()
  async function load(year, currentYear) {
    const now = clock()
    const prior = requests.get(year)
    if (prior && (prior.pending || (now >= prior.at && now < prior.retryAt &&
        !(prior.future && year <= currentYear)))) return
    const request = {pending: true}
    requests.set(year, request)
    let response
    try {
      response = await fetchYear(year)
    } catch {
      // A rejected IPC call must not invalidate an already displayed calendar.
    }
    if (requests.get(year) !== request) return
    const at = clock()
    const valid = response?.year === year && Array.isArray(response.items) && response.items.length > 0
    const fetched = valid ? Date.parse(response.fetched_at) : NaN
    const fresh = valid && response.source?.startsWith('https://unpkg.com/holiday-calendar@') &&
      fetched <= at && at - fetched < 7 * DAY
    const future = !valid && year > currentYear && response?.source?.startsWith('unavailable:')
    const retryAt = fresh ? fetched + 7 * DAY : at + (future ? DAY : HOUR)
    requests.set(year, {at, retryAt, future})
    publish(year, valid ? response : null)
  }
  return {load, clear: () => requests.clear()}
}
