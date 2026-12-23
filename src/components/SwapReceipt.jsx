import React, { useEffect, useState } from 'react';
import { Sheet } from './Sheet.jsx';

// Draw from the public labels, not a screenshot of the private order panel.
async function renderReceipt({ from, to }) {
  const mascot = new Image();
  mascot.src = '/swappyready.png';
  await Promise.all([mascot.decode(), document.fonts.ready]);
  const canvas = document.createElement('canvas');
  canvas.width = 1080;
  canvas.height = 1152;
  const ctx = canvas.getContext('2d');
  ctx.scale(3, 3);
  const css = getComputedStyle(document.documentElement);
  const token = name => css.getPropertyValue(`--${name}`).trim();
  const ink = token('ink');
  function box(x, y, w, h, radius, fill) {
    ctx.beginPath();
    ctx.roundRect(x, y, w, h, radius);
    ctx.fillStyle = token(fill);
    ctx.fill();
    ctx.strokeStyle = ink;
    ctx.lineWidth = 3;
    ctx.stroke();
  }
  function text(label, x, y, size, width, face = 'display', color = 'ink') {
    ctx.fillStyle = token(color);
    ctx.font = `${face === 'display' ? 400 : 700} ${size}px ${token(`font-${face}`)}`;
    ctx.textAlign = 'center';
    ctx.fillText(label, x, y, width);
  }
  ctx.fillStyle = token('bg');
  ctx.fillRect(0, 0, 360, 384);
  ctx.fillStyle = token('orange');
  for (let y = 6; y < 384; y += 12) {
    for (let x = 6; x < 360; x += 12) ctx.fillRect(x, y, 1, 1);
  }
  box(23, 23, 320, 340, 20, 'ink');
  box(18, 18, 320, 340, 20, 'card');
  box(34, 33, 126, 34, 10, 'ink');
  text('SWAPPER', 97, 57, 20, 110, 'display', 'yellow');
  text('SWAP RECEIPT', 261, 55, 14, 122, 'mono');
  ctx.drawImage(mascot, 107, 70, 144, 120);
  ctx.save();
  ctx.translate(178, 212);
  ctx.rotate(-0.045);
  box(-106, -22, 218, 52, 12, 'ink');
  box(-110, -26, 218, 52, 12, 'lime');
  text('Delivered!', 0, 11, 34, 200);
  ctx.restore();
  ctx.setLineDash([5, 5]);
  ctx.beginPath();
  ctx.moveTo(34, 260);
  ctx.lineTo(321, 260);
  ctx.lineWidth = 2;
  ctx.stroke();
  ctx.setLineDash([]);
  for (const [label, x] of [[from, 96], [to, 260]]) {
    text(label.ticker, x, 286, 22, 118);
    text(label.network, x, 306, 15, 118, 'body', 'muted');
  }
  box(160, 272, 36, 36, 18, 'cyan');
  text('\u2192', 178, 297, 22, 24, 'mono');
  text('Routed by Rift', 178, 341, 13, 240, 'mono');
  return new Promise((resolve, reject) => canvas.toBlob(blob => blob ? resolve(blob) : reject(), 'image/png'));
}

function Preview({ receipt, close }) {
  const [image, setImage] = useState(null);
  const [error, setError] = useState('');
  const [attempt, setAttempt] = useState(0);
  const [sharing, setSharing] = useState(false);
  useEffect(() => {
    let cancelled = false, url;
    renderReceipt(receipt).then(blob => {
      if (cancelled) return;
      url = URL.createObjectURL(blob);
      const file = new File([blob], 'Swapper-receipt.png', { type: blob.type });
      let shareable = false;
      try { shareable = !!navigator.share && navigator.canShare?.({ files: [file] }); }
      catch { /* File sharing can be blocked while downloads still work. */ }
      setImage({ url, file, shareable });
    }).catch(() => { if (!cancelled) setError('Could not prepare the image. Check app storage or reconnect.'); });
    return () => { cancelled = true; if (url) URL.revokeObjectURL(url); };
  }, [receipt, attempt]);
  async function share() {
    setSharing(true);
    setError('');
    try { await navigator.share({ files: [image.file] }); }
    catch (problem) { if (problem.name !== 'AbortError') setError('Could not share. Try downloading the image instead.'); }
    finally { setSharing(false); }
  }
  const { from, to } = receipt;
  return <Sheet title="Receipt preview" onClose={close}>
    {image ? <>
      <img className="receipt-preview" src={image.url}
        alt={`Delivered: ${from.ticker} on ${from.network} to ${to.ticker} on ${to.network}`} />
      <p>Share only this image. It shows the tokens and networks, not amounts, dates, addresses or IDs.</p>
      <div className="sheet-actions">
        {image.shareable && <button type="button" className="btn-brutal btn-cyan" disabled={sharing} aria-busy={sharing}
          onClick={share}>{sharing ? 'Sharing...' : 'Share receipt'}</button>}
        <a className="btn-brutal btn-small" href={image.url} download={image.file.name}>Download PNG</a>
      </div>
    </> : !error ? <p role="status">Preparing receipt...</p> :
      <button type="button" className="btn-brutal" onClick={() => { setError(''); setAttempt(n => n + 1); }}>Try again</button>}
    {error && <p role="alert" className="field-error">{error}</p>}
  </Sheet>;
}

export function SwapReceipt({ receipt }) {
  const [preview, setPreview] = useState(null);
  if (!receipt) return null;
  return <>
    <button type="button" className="btn-brutal btn-small btn-cyan" aria-haspopup="dialog"
      onClick={() => setPreview(receipt)}>Preview receipt</button>
    {preview && <Preview receipt={preview} close={() => setPreview(null)} />}
  </>;
}
