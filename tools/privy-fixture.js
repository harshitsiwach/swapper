// Only resolved by the isolated in-memory build in privy-smoke.mjs.
import { useSyncExternalStore } from 'react';

const address = '0x' + '1'.repeat(40);
const solana = '9NvE68JVWHHHGLp5NNELtM5fiBw6SXHrzqQJjUqaykC1';
const linked = (chainType, address) => ({
  type: 'wallet', walletClientType: 'privy', chainType, address, id: chainType, imported: false, userCanSign: true, walletIndex: 0,
});
const user = { id: 'fixture', linkedAccounts: [linked('ethereum', address), linked('solana', solana)] };
let authenticated = sessionStorage.fixture === 'on';
const events = new EventTarget();
const subscribe = listener => {
  events.addEventListener('change', listener);
  return () => events.removeEventListener('change', listener);
};
function change(value) {
  authenticated = value;
  sessionStorage.fixture = value ? 'on' : 'off';
  events.dispatchEvent(new Event('change'));
}
window.privyCalls = [];
function ethereumProvider() {
  let chain = 1;
  return {
    async request({ method, params }) {
      window.privyCalls.push(method);
      if (method === 'eth_accounts') return [address];
      if (method === 'eth_chainId') return '0x' + chain.toString(16);
      if (method === 'wallet_switchEthereumChain') {
        chain = Number(params[0].chainId);
        window.privyCalls.push('switch:' + chain);
        events.dispatchEvent(new Event('chainChanged'));
        return;
      }
      if (method === 'eth_sendTransaction' && window.privySend) return window.privySend(params[0]);
      throw new Error('Unexpected request');
    },
    on: (name, listener) => events.addEventListener(name, listener),
    removeListener: (name, listener) => events.removeEventListener(name, listener),
  };
}
const wallets = [
  { ...linked('ethereum', address), connectorType: 'embedded', getEthereumProvider: async () => ethereumProvider() },
  { address: solana, standardWallet: { isPrivyWallet: true } },
];

export function PrivyProvider({ children }) { return children; }
export function usePrivy() {
  const active = useSyncExternalStore(subscribe, () => authenticated);
  return { ready: true, authenticated: active, user: active ? user : null,
    async logout() {
      window.privyCalls.push('logout');
      if (window.holdLogout) await new Promise(resolve => { window.finishLogout = resolve; });
      change(false);
    } };
}
export function useLogin({ onComplete, onError }) {
  return { login() {
    window.privyCalls.push('login');
    if (window.refuse) return onError();
    change(true);
    onComplete({ user });
  } };
}
export const useWallets = () => ({ ready: true, wallets });
export const useSignTransaction = () => ({ signTransaction: () => { throw new Error('No signing during login'); } });
export const useSignTypedData = () => ({
  signTypedData(typed, options) {
    window.privyCalls.push('signTypedData');
    return window.privySign(typed, options);
  },
});
export const useCreateWallet = () => ({ createWallet: () => { throw new Error('Do not create an additional wallet'); } });
