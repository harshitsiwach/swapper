import { useEffect, useRef, useState } from 'react';
import { useOnline } from './pwa.js';

// Only refresh in the foreground. Reusing a cached observation never extends
// its lifetime, and late responses belong to the feed that requested them.
export function useFeed(key, load, lifetime = 300000, retain = lifetime) {
  const online = useOnline();
  const [state, setState] = useState({});
  const [nonce, setNonce] = useState(0);
  const latest = useRef(load);
  latest.current = load;
  useEffect(() => {
    if (!key || !online) {
      setState({});
      return;
    }
    let disposed = false, timer, inFlight = false;
    async function refresh() {
      if (disposed || document.hidden || inFlight) return;
      inFlight = true;
      clearTimeout(timer);
      let data;
      setState(previous => ({ key, busy: true, data: previous.key === key &&
        Date.now() - previous.data?.checked < retain ? previous.data : null }));
      try { data = await latest.current(); } catch { /* independent unavailable state */ }
      if (disposed) return;
      inFlight = false;
      setState({ key, busy: false, data });
      const age = data?.checked ? Math.max(0, Date.now() - data.checked) : 0;
      timer = setTimeout(refresh, Math.max(1000, lifetime - age));
    }
    refresh();
    document.addEventListener('visibilitychange', refresh);
    return () => {
      disposed = true;
      clearTimeout(timer);
      document.removeEventListener('visibilitychange', refresh);
    };
  }, [key, nonce, lifetime, retain, online]);
  const current = !!key && online && state.key === key;
  return { data: current ? state.data : null, busy: !!key && online && (!current || state.busy), retry: () => setNonce(n => n + 1) };
}
