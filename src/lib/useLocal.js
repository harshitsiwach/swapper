import { useEffect, useState } from 'react';

// Only explicit saves can replace a record, never a stale tab or failed read.
export function useLocal(key, restore, initial, sync = false) {
  const read = () => {
    let raw;
    try {
      raw = localStorage.getItem(key);
      return { raw, value: raw === null ? initial : restore(JSON.parse(raw)) };
    } catch { return { raw, error: 'Local data is unavailable. Check browser storage or reset this record.', value: null }; }
  };
  const [state, setState] = useState(read);
  const [problem, setProblem] = useState('');
  // Live monitors follow other tabs. Editors instead keep their original
  // snapshot so an explicit save can detect a conflicting edit.
  useEffect(() => {
    if (!sync) return;
    const refresh = event => {
      if (event.key !== null && event.key !== key) return;
      setState(read());
      setProblem('');
    };
    window.addEventListener('storage', refresh);
    return () => window.removeEventListener('storage', refresh);
  }, [key, sync]);
  function save(next) {
    try {
      if (localStorage.getItem(key) !== state.raw || (state.error && next !== null)) {
        throw new Error('This record changed or could not be read. Reload before saving.');
      }
      const raw = next === null ? null : JSON.stringify(restore(next));
      if (raw === null) localStorage.removeItem(key);
      else localStorage.setItem(key, raw);
      const saved = read();
      if (saved.error || saved.raw !== raw) throw new Error('Cannot verify the save. Check storage and reload.');
      setProblem('');
      setState(saved);
      return true;
    } catch (error) {
      setProblem(error instanceof DOMException ? 'Cannot save. Check storage space and browser settings.' : error.message);
      return false;
    }
  }
  return { value: state.value, save, error: problem || state.error, resetError: () => setProblem('') };
}
