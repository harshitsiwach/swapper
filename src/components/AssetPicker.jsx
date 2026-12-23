import React, { useLayoutEffect, useMemo, useRef, useState } from 'react';
import { CHAIN_META, ASSET_KINDS, getAssetById, searchAssets, parseAssetId } from '../lib/assets.js';
import { favoriteIds } from '../lib/shortcuts.js';
import { STORAGE_KEYS } from '../lib/store.js';
import { useLocal } from '../lib/useLocal.js';
import { TokenBadge, NetworkBadge } from './Icon.jsx';

function buildCustomAsset(form) {
  const chain = form.chain;
  const meta = CHAIN_META[chain];
  if (!meta) throw new Error('Pick a chain first.');
  let assetPart = form.asset.trim();
  if (!assetPart) throw new Error('Enter the asset part (symbol or contract/mint address).');
  // A bare contract/mint address becomes the asset part.
  const parsed = parseAssetId(assetPart);
  if (parsed && CHAIN_META[parsed.chain]) {
    if (parsed.chain !== chain) throw new Error(`That id belongs to ${parsed.chain}, not ${chain}.`);
    assetPart = parsed.asset;
  }
  const isAddressLike = /^0x[a-fA-F0-9]{40}$/.test(assetPart) || /^[1-9A-HJ-NP-Za-km-z]{32,44}$/.test(assetPart) && meta.type === 'solana';
  const id = `${chain}.${assetPart}`;
  if (id.length > 128 || !/^[\w.-]+$/.test(assetPart)) throw new Error('Enter a valid Rift asset ID without spaces.');
  const ticker = (form.ticker || (isAddressLike ? assetPart.slice(0, 6).toUpperCase() : assetPart)).toUpperCase();
  const decimals = form.decimals === '' ? null : Number(form.decimals);
  if (decimals !== null && (!Number.isInteger(decimals) || decimals < 0 || decimals > 18)) {
    throw new Error('Decimals must be a whole number 0–18 or blank.');
  }
  return {
    id,
    chain,
    riftSymbol: assetPart,
    ticker: ticker.slice(0, 14),
    name: form.name || ticker,
    kind: form.kind || 'token',
    decimals,
    address: isAddressLike ? assetPart : (form.address?.trim() || null),
    iconSymbol: /^[A-Za-z0-9]{2,10}$/.test(ticker) ? ticker : null,
    custom: true,
  };
}

export function AssetPicker({ title, assets, selectedId, onSelect, onClose, onAddCustom, customError }) {
  const dialog = useRef(null);
  const search = useRef(null);
  useLayoutEffect(() => {
    const node = dialog.current;
    node.showModal();
    search.current.focus();
    return () => node.close();
  }, []);
  const [query, setQuery] = useState('');
  const [chainFilter, setChainFilter] = useState('all');
  const [kindFilter, setKindFilter] = useState('all');
  const [limit, setLimit] = useState(12);
  const favorites = useLocal(STORAGE_KEYS.favorites, favoriteIds, []);
  const grid = useRef(null);
  useLayoutEffect(() => {
    setLimit(12);
    grid.current.scrollTop = 0;
  }, [query, chainFilter, kindFilter]);
  const [showCustom, setShowCustom] = useState(false);
  const [formError, setFormError] = useState('');
  const [form, setForm] = useState({
    chain: 'ethereum', asset: '', ticker: '', name: '', kind: 'token', decimals: '', address: '',
  });

  const chainsPresent = useMemo(() => {
    const order = Object.keys(CHAIN_META);
    const present = new Set(assets.map((a) => a.chain));
    return order.filter((c) => present.has(c));
  }, [assets]);

  const filtered = useMemo(() => {
    let list = searchAssets(query, assets);
    if (chainFilter !== 'all') list = list.filter((a) => a.chain === chainFilter);
    if (kindFilter === 'favorites') list = list.filter(asset => favorites.value?.includes(asset.id));
    else if (kindFilter !== 'all') list = list.filter((a) => a.kind === kindFilter);
    return list;
  }, [query, chainFilter, kindFilter, assets, favorites.value]);

  const submitCustom = () => {
    try {
      const asset = buildCustomAsset(form);
      const existing = getAssetById(asset.id, assets);
      if (existing) {
        onSelect(existing);
        onClose();
        return;
      }
      if (!onAddCustom(asset)) return;
      onSelect(asset);
      onClose();
    } catch (e) {
      setFormError(e.message);
    }
  };

  const setField = (k) => (e) => setForm((f) => ({ ...f, [k]: e.target.value }));

  return (
    <dialog className="modal-card picker-card" ref={dialog} aria-label={title}
      onCancel={event => { event.preventDefault(); onClose(); }}
      onClick={event => {
        if (event.target !== dialog.current) return;
        const { left, right, top, bottom } = dialog.current.getBoundingClientRect();
        if (event.clientX < left || event.clientX > right || event.clientY < top || event.clientY > bottom) onClose();
      }}>
        <div className="modal-head">
          <h2>{title}</h2>
          <button type="button" className="btn-brutal btn-icon" onClick={onClose} aria-label="Close picker">✕</button>
        </div>

        <label className="field-label" htmlFor="asset-search">Search tokens and chains</label>
        <input
          id="asset-search"
          ref={search}
          type="search"
          autoComplete="off"
          autoCapitalize="off"
          spellCheck={false}
          className="picker-search"
          placeholder="USDC Base, SOL, contract or mint"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
        />

        <div className="chip-row" role="group" aria-label="Filter by chain">
          <button type="button" aria-pressed={chainFilter === 'all'} className={`chip ${chainFilter === 'all' ? 'chip-on' : ''}`} onClick={() => setChainFilter('all')}>All chains</button>
          {chainsPresent.map((c) => (
            <button
              key={c}
              type="button"
              aria-pressed={chainFilter === c}
              className={`chip ${chainFilter === c ? 'chip-on' : ''}`}
              onClick={() => setChainFilter(c)}
            >
              <NetworkBadge chain={c} size={18} /> {CHAIN_META[c].name}
            </button>
          ))}
        </div>

        <div className="chip-row" role="group" aria-label="Filter by type">
          {[ASSET_KINDS[0], ['favorites', 'Favorites'], ...ASSET_KINDS.slice(1)].map(([key, label]) => (
            <button
              key={key}
              type="button"
              aria-pressed={kindFilter === key}
              className={`chip chip-kind ${kindFilter === key ? 'chip-on' : ''}`}
              onClick={() => setKindFilter(key)}
            >
              {label}
            </button>
          ))}
        </div>

        {favorites.error && <p role="alert" className="field-error">{favorites.error}</p>}
        <div className="picker-grid" ref={grid}>
          {filtered.slice(0, limit).map((asset) => (
            <div key={asset.id} className={`asset-row ${selectedId === asset.id ? 'asset-card-selected' : ''}`}>
            <button
              type="button"
              className="asset-card"
              onClick={() => { onSelect(asset); onClose(); }}
            >
              <TokenBadge asset={asset} size={42} />
              <span className="asset-card-main">
                <strong>{asset.ticker}</strong>
                <span>{asset.name}</span>
                <span className="asset-card-id">{asset.id}{asset.custom ? ' · custom' : ''}</span>
              </span>
              <span className="asset-card-chain">
                <NetworkBadge chain={asset.chain} size={20} />
                {CHAIN_META[asset.chain]?.name}
              </span>
            </button>
            {!asset.custom && favorites.value && <button type="button" className="asset-star"
              aria-label={`Favorite ${asset.ticker} on ${CHAIN_META[asset.chain].name}`}
              aria-pressed={favorites.value.includes(asset.id)} onClick={() => {
                const current = favorites.value;
                favorites.save(current.includes(asset.id) ? current.filter(id => id !== asset.id) : [...current, asset.id]);
              }}>{favorites.value.includes(asset.id) ? <>&#9733;</> : <>&#9734;</>}</button>}
            </div>
          ))}
          {limit < filtered.length && <button type="button" className="btn-brutal btn-small picker-more"
            onClick={() => setLimit(n => n + 12)}>Show more ({filtered.length - limit} left)</button>}
          {filtered.length === 0 ? (
            <p className="picker-empty" role="status">{kindFilter === 'favorites' ?
              'No favorites here. Choose Everything and star a token to keep it here.' :
              'No matching tokens. Try another network or a full contract or mint address.'}</p>
          ) : null}
        </div>

        <button
          type="button"
          className="btn-brutal btn-small custom-toggle"
          onClick={() => setShowCustom((s) => !s)}
          aria-expanded={showCustom}
        >
          {showCustom ? 'Hide custom asset form' : '+ Add a custom asset'}
        </button>

        {showCustom ? (
          <div className="custom-form">
            <p className="fine-print">
              Paste a full Rift id (<code>base.steakhouseUSDC</code>), a symbol on the chosen chain, or a
              contract/mint address. Custom assets use an external wallet for deposits.
            </p>
            <div className="custom-form-grid">
              <label>Chain
                <select value={form.chain} onChange={setField('chain')}>
                  {Object.entries(CHAIN_META).map(([id, m]) => (
                    <option key={id} value={id}>{m.name} ({id})</option>
                  ))}
                </select>
              </label>
              <label>Asset (symbol / address / full id)
                <input value={form.asset} onChange={setField('asset')} placeholder="usdc or 0x… or solana.xxx" />
              </label>
              <label>Ticker (display)
                <input value={form.ticker} onChange={setField('ticker')} placeholder="USDC" />
              </label>
              <label>Name
                <input value={form.name} onChange={setField('name')} placeholder="My token" />
              </label>
              <label>Type
                <select value={form.kind} onChange={setField('kind')}>
                  <option value="token">Token</option>
                  <option value="stable">Stablecoin</option>
                  <option value="vault">Vault share</option>
                  <option value="stock">Tokenized stock</option>
                  <option value="native">Native gas coin</option>
                </select>
              </label>
              <label>Decimals (optional)
                <input value={form.decimals} onChange={setField('decimals')} inputMode="numeric" placeholder="6" />
              </label>
              <label>Contract / mint (if asset was a symbol)
                <input value={form.address} onChange={setField('address')} placeholder="0x… or mint…" />
              </label>
            </div>
            {(formError || customError) && <p role="alert" className="field-error">{formError || customError}</p>}
            <p className="fine-print warning-text">
              Verify the token and network in your wallet. Swapper only prepares transfers for registered
              assets. A custom name or address does not verify a token.
            </p>
            <button type="button" className="btn-brutal btn-primary" onClick={submitCustom}>Add &amp; select</button>
          </div>
        ) : null}
    </dialog>
  );
}
