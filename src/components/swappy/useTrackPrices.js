import { useEffect } from 'react';
import { refreshTracks } from '../../lib/performance.js';
import { useFeed } from '../../lib/useFeed.js';

// On save, seed only that copy. The dashboard checks all dated copies with
// one rate sheet. Never attach a late response to an edit or a re-copy.
export function useTrackPrices(library, only = undefined) {
  const source = library.value;
  const rows = source?.filter(item => item.since && (only === undefined || only === item.code)) ?? [];
  const key = !library.error && rows.map(item => `${item.code}@${item.since}`).join(',');
  const feed = useFeed(key, async () => ({ ...await refreshTracks(rows), source }), 60000, 0);
  const { data } = feed;
  useEffect(() => {
    if (!data?.next || source !== data.source || document.hidden) return;
    library.save(source.map(item => data.next.find(next => next.code === item.code) ?? item));
  }, [data]);
  return feed;
}
