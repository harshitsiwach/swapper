import { matchesPayment } from '../payment.js';

// WalletConnect falls back to signing and transaction methods if optionalMethods is empty.
const reads = ['eth_accounts', 'eth_chainId'];
const events = ['accountsChanged', 'chainChanged'];
export const readPermissions = { methods: reads, optionalMethods: reads, events, optionalEvents: events };

const send = 'eth_sendTransaction';
const mismatch = 'Wallet permission changed. Check the account and network, then request access again.';

// Closing the SDK modal does not cancel a proposal at the relay. Match the
// displayed pairing, then remember only its settled read topic, never the URI.
export async function pairReadSession(provider, chainId, signal) {
  signal?.throwIfAborted();
  let pairing;
  const shown = uri => { pairing = /^wc:([a-f0-9]{64})@2\?/i.exec(uri)?.[1]; };
  const close = () => provider.modal?.close();
  provider.once('display_uri', shown);
  signal?.addEventListener('abort', close, { once: true });
  try {
    await provider.connect({ chains: [chainId] });
    signal?.throwIfAborted();
    const session = provider.session;
    if (!pairing || session?.pairingTopic !== pairing || !session.topic) throw new Error(mismatch);
    return session.topic;
  } finally {
    provider.removeListener('display_uri', shown);
    signal?.removeEventListener('abort', close);
  }
}

function approved(session, network, address, methods) {
  if (!session?.topic?.trim() || !Number.isFinite(session.expiry) || session.expiry * 1000 <= Date.now()) return false;
  const account = `${network}:${address}`.toLowerCase();
  const scopes = Object.entries(session.namespaces ?? {});
  if (scopes.some(([, ns]) => !Array.isArray(ns?.methods) || ns.methods.some(m => !methods.includes(m)))) return false;
  // Wallets may offer more than we asked for. A grant must not include
  // another network or account, even if it also contains the right one.
  if (methods.includes(send) && scopes.some(([name, ns]) =>
    (name !== 'eip155' && name !== network) || !ns.methods.includes(send) ||
    (ns.chains != null && (!Array.isArray(ns.chains) || ns.chains.length !== 1 || ns.chains[0] !== network)) ||
    !Array.isArray(ns.accounts) || !ns.accounts.length ||
    ns.accounts.some(value => typeof value !== 'string' || value.toLowerCase() !== account))) return false;
  return [session.namespaces?.eip155, session.namespaces?.[network]].some(ns =>
    Array.isArray(ns?.methods) && methods.every(method => ns.methods.includes(method)) &&
    (ns.chains == null || (Array.isArray(ns.chains) && ns.chains.includes(network))) &&
    Array.isArray(ns.accounts) && ns.accounts.some(value => typeof value === 'string' && value.toLowerCase() === account));
}

export function canReadAccount(provider, address, chainId) {
  return Number(provider?.chainId) === chainId && !!address &&
    provider.accounts?.[0]?.toLowerCase() === address.toLowerCase() &&
    approved(provider.session, `eip155:${chainId}`, address, reads);
}

// Only this proposal's response can produce a capability. A restored SDK
// session, including one that already lists eth_sendTransaction, cannot.
export async function requestDepositAccess(provider, order, transfer, signal) {
  // The SDK can update session objects in place. Pin identifiers, not those objects.
  const { topic: readTopic, pairingTopic } = provider?.session ?? {};
  const client = provider?.signer?.client;
  const expected = Object.freeze({ ...transfer });
  const address = expected.from;
  const chainId = Number(expected.chainId);
  const invoice = Object.freeze({ ...order });
  const deadline = Date.now() + 120000;
  if (!client || !pairingTopic || !canReadAccount(provider, address, chainId) ||
      !matchesPayment(order, { order: invoice, expires: deadline }, Date.now())) throw new Error(mismatch);
  signal?.throwIfAborted();
  const network = `eip155:${chainId}`;
  const existing = new Set(client.session.getAll().map(s => s.topic));
  if (!existing.has(readTopic)) throw new Error(mismatch);
  let timer, cancelled, released = false, used = false;
  const stop = new Promise((_, reject) => {
    cancelled = () => reject(new Error('Deposit access cancelled. No payment was requested.'));
    signal?.addEventListener('abort', cancelled, { once: true });
    timer = setTimeout(() => reject(new Error('Wallet permission timed out. No payment was requested.')), 120000);
  });
  const pending = Promise.resolve().then(() => {
    signal?.throwIfAborted();
    return client.connect({
      pairingTopic,
      requiredNamespaces: { eip155: { chains: [network], methods: [send], events } },
    });
  }).then(proposal => proposal.approval()).then(session => ({
    topic: session?.topic, pairingTopic: session?.pairingTopic,
  }));
  function release() {
    if (released) return;
    released = true;
    // A wallet can settle after the prompt closed. Never disconnect a read session.
    return pending.then(session => {
      if (session.topic && !existing.has(session.topic) && session.topic !== provider.session?.topic &&
          session.pairingTopic === pairingTopic) {
        return client.disconnect({ topic: session.topic, reason: { code: 6000, message: 'Deposit review ended' } });
      }
    }).catch(() => {});
  }
  try {
    const session = await Promise.race([pending, stop]);
    const topic = session.topic;
    const expires = Date.now() + 120000;
    const valid = (current, account, chain, currentOrder) => {
      if (released || used || current !== provider || account !== address || chain !== chainId ||
          !matchesPayment(currentOrder, { order: invoice, expires }, Date.now())) return false;
      try {
        const read = client.session.get(readTopic);
        const grant = client.session.get(topic);
        if (provider.signer?.client === client && provider.session?.topic === readTopic &&
            provider.session.pairingTopic === pairingTopic && canReadAccount(provider, address, chainId) &&
            read?.topic === readTopic && read.pairingTopic === pairingTopic && approved(read, network, address, reads) &&
            grant?.topic === topic && grant.pairingTopic === pairingTopic && approved(grant, network, address, [send])) return true;
      } catch { /* A removed session can make the SDK throw instead of returning undefined. */ }
      release();
      return false;
    };
    if (signal?.aborted || Date.now() >= deadline || !topic || existing.has(topic) ||
        session.pairingTopic !== pairingTopic || !valid(provider, address, chainId, order)) throw new Error(mismatch);
    return {
      valid, release, expires,
      async send(currentOrder, tx) {
        if (!valid(provider, tx.from, Number(tx.chainId), currentOrder) || tx.to !== expected.to ||
            tx.data !== expected.data || tx.value !== expected.value) throw new Error(mismatch);
        used = true;
        try {
          return await client.request({ topic, chainId: network, request: { method: send, params: [expected] } });
        } finally {
          release();
        }
      },
    };
  } catch (error) {
    release();
    throw error;
  } finally {
    clearTimeout(timer);
    signal?.removeEventListener('abort', cancelled);
  }
}
