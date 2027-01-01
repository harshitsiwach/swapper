export const invitePattern = /^[A-HJ-NP-Z2-9]{8}$/;
export function inviteFrom(url) {
  const ref = url.searchParams.get('ref');
  return /^\/invite\/?$/.test(url.pathname) && !url.hash && invitePattern.test(ref) &&
    url.search === `?ref=${ref}` ? ref : '';
}

const key = 'swapper-invite-id-v1';
function installationId() {
  let id = localStorage.getItem(key);
  if (id === null) {
    id = Array.from(crypto.getRandomValues(new Uint8Array(32)), n => n.toString(16).padStart(2, '0')).join('');
    localStorage.setItem(key, id);
  }
  if (!/^[\da-f]{64}$/.test(id) || localStorage.getItem(key) !== id) throw new Error();
  return id;
}

export async function requestInvite(ref) {
  let installation;
  try {
    // Two tabs can open an invitation before either has an installation ID.
    installation = navigator.locks ? await navigator.locks.request(key, installationId) : installationId();
  } catch { throw new Error('Check browser storage. Your invite identity could not be saved.'); }
  const response = await fetch('/invites', {
    method: 'POST', credentials: 'omit', redirect: 'error', cache: 'no-store', referrerPolicy: 'no-referrer',
    headers: { 'Content-Type': 'application/json' }, signal: AbortSignal.timeout(8000),
    body: JSON.stringify({ installation, ref }),
  });
  const result = await response.json();
  if (!response.ok || !invitePattern.test(result.code) || !Number.isSafeInteger(result.accepted) ||
      result.accepted < 0 || !(result.inviter === null || invitePattern.test(result.inviter)) ||
      (ref && result.inviter !== ref)) throw new Error(result.error || 'Could not verify your invitation.');
  return result;
}
