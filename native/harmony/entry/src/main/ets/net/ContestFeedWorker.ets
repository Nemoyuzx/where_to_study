import { ContestFeedParser, ContestFeedResult } from './ContestFeedParser';

@Concurrent
export function parseContestFeedWorker(payload: string, maximumItemsPerDay: number): ContestFeedResult {
  return ContestFeedParser.parseVersioned(payload, maximumItemsPerDay);
}
