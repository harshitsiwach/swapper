import React, { useState } from 'react';
import { addressFromCode, destinationHint, isValidDestination } from '../lib/addresses.js';
import { CHAIN_META } from '../lib/assets.js';
import { Sheet } from './Sheet.jsx';

async function decodeImage(file) {
  if (!/^image\/(?:png|jpeg|webp|heic|heif)$/i.test(file.type) || file.size > 16000000) return null;
  const url = URL.createObjectURL(file);
  try {
    const image = new Image();
    image.src = url;
    await image.decode();
    const scale = Math.min(1, 1400 / Math.max(image.naturalWidth, image.naturalHeight));
    const canvas = document.createElement('canvas');
    canvas.width = Math.round(image.naturalWidth * scale);
    canvas.height = Math.round(image.naturalHeight * scale);
    const context = canvas.getContext('2d');
    context.drawImage(image, 0, 0, canvas.width, canvas.height);
    const pixels = context.getImageData(0, 0, canvas.width, canvas.height);
    const { default: jsQR } = await import('jsqr');
    return jsQR(pixels.data, pixels.width, pixels.height)?.data;
  } finally { URL.revokeObjectURL(url); }
}

function Scan({ chain, pick, close }) {
  const [scanning, setScanning] = useState(false);
  const [address, setAddress] = useState('');
  const [error, setError] = useState('');
  async function scan(event) {
    const file = event.target.files[0];
    if (!file) return;
    event.target.value = '';
    setScanning(true);
    setAddress('');
    setError('');
    try {
      const value = addressFromCode(chain, await decodeImage(file));
      if (value) setAddress(value);
      else setError('Use a single address-only QR for this network. Payment amounts and other instructions are not accepted.');
    } catch { setError('Could not read this image. Try a clear PNG or paste the address instead.'); }
    finally { setScanning(false); }
  }
  return <Sheet title={`Scan ${CHAIN_META[chain].name} address`} onClose={close}>
    <p>Choose a QR image or take a photo. The image stays on this device. Never scan a wallet backup.</p>
    <label className="field-label">Address QR image
      <input type="file" className="qr-file" accept="image/*" onChange={scan} disabled={scanning} />
    </label>
    {scanning && <p role="status">Reading locally...</p>}
    {error && <p className="field-error" role="alert">{error}</p>}
    {address && <>
      <code className="wallet-address">{address}</code>
      <p>Verify the full address and network with the recipient. A bare address cannot confirm the network.</p>
      <button className="btn-brutal btn-primary" type="button" onClick={() => pick(address)}>Use scanned address</button>
    </>}
  </Sheet>;
}

function Book({ book, chain, entries, address, pick, close }) {
  const [name, setName] = useState('');
  const [deleting, setDeleting] = useState(null);
  const [notice, setNotice] = useState('');
  const network = CHAIN_META[chain].name;
  function save(event) {
    event.preventDefault();
    if (book.save([{ name: name.trim(), chain, address }, ...book.value])) {
      setName('');
      setNotice(`Saved on ${network} in this browser.`);
    }
  }
  return <Sheet title={`${network} address book`} onClose={close}>
    <p>Only {network} contacts appear here. Always verify the full address. Selecting one fills the field without creating an order.</p>
    {book.error && <p role="alert" className="field-error">{book.error}</p>}
    {!entries.length && <p>No contacts saved for this network.</p>}
    {entries.map(entry => <div key={entry.name} className="sheet-section">
      <strong>{entry.name}</strong>
      <code className="wallet-address">{entry.address}</code>
      <div className="sheet-actions">
        {deleting === entry ? <>
          <button type="button" className="btn-brutal btn-small" onClick={() => setDeleting(null)}>Cancel</button>
          <button type="button" className="btn-brutal btn-small btn-danger" onClick={() => {
            if (book.save(book.value.filter(item => item !== entry))) setNotice('Contact removed.');
            setDeleting(null);
          }}>Remove contact</button>
        </> : <>
          <button type="button" className="btn-brutal btn-small btn-cyan" onClick={() => pick(entry.address)}>Use {entry.name}</button>
          <button type="button" className="btn-brutal btn-small" onClick={() => setDeleting(entry)}>Remove</button>
        </>}
      </div>
    </div>)}
    {book.value && (isValidDestination(chain, address) ? <form className="sheet-section" onSubmit={save}>
      <strong>Save this {network} address locally</strong>
      <code className="wallet-address">{address}</code>
      <label className="field-label">Contact name
        <input type="text" className="field-input" value={name} maxLength={24} autoComplete="off"
          onChange={event => { setName(event.target.value); setNotice(''); }} />
      </label>
      <button className="btn-brutal btn-small" disabled={!name.trim()} type="submit">Save contact</button>
    </form> : <p className="fine-print">To add a contact, enter a valid {network} address in Review first.</p>)}
    {notice && <p role="status">{notice}</p>}
  </Sheet>;
}

export function AddressField({ id, chain, value, onChange, disabled, invalid, error, book, children }) {
  const [tool, setTool] = useState(null);
  const field = id === 'review-to' ? 'destination' : 'refund';
  const entries = book.value?.filter(contact => contact.chain === chain) ?? [];
  function pick(address) {
    if (!disabled && isValidDestination(chain, address)) onChange(address);
    setTool(null);
  }
  return <>
    <label className="field-label" htmlFor={id}>{children}</label>
    <textarea id={id} rows={2} className={`field-input address-input${invalid ? ' field-input-error' : ''}`}
      disabled={disabled} aria-invalid={invalid} aria-describedby={invalid ? `${id}-error` : undefined}
      autoCapitalize="off" autoComplete="off" spellCheck={false} value={value}
      placeholder={destinationHint(chain)} onChange={e => onChange(e.target.value)}
      onPaste={event => {
        const address = addressFromCode(chain, event.clipboardData.getData('text/plain'));
        if (address) { event.preventDefault(); onChange(address); }
      }} />
    {invalid && <p id={`${id}-error`} className="field-error">{error}</p>}
    <div className="address-tools">
      <button type="button" disabled={disabled} aria-haspopup="dialog" aria-label={`Open ${field} address book`}
        onClick={() => setTool('book')}>Address book{entries.length > 0 && ` (${entries.length})`}</button>
      <button type="button" disabled={disabled} aria-haspopup="dialog" aria-label={`Scan ${field} QR`}
        onClick={() => setTool('scan')}>Scan QR</button>
    </div>
    {tool === 'book' && <Book {...{ chain, book, entries, pick }} address={value.trim()} close={() => setTool(null)} />}
    {tool === 'scan' && <Scan {...{ chain, pick }} close={() => setTool(null)} />}
  </>;
}
