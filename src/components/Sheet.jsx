import React, { useId, useLayoutEffect, useRef } from 'react';

export function Sheet({ title, onClose, children, busy = false }) {
  const id = useId();
  const dialog = useRef(null);
  useLayoutEffect(() => {
    const node = dialog.current;
    node.showModal();
    return () => node.close();
  }, []);

  return <dialog ref={dialog} className="modal-card review-card app-sheet" aria-labelledby={id} aria-busy={busy}
    onCancel={event => { event.preventDefault(); if (!busy) onClose(); }}>
    <div className="modal-head">
      <h2 id={id}>{title}</h2>
      <button className="btn-brutal btn-icon" type="button" aria-label={`Close ${title}`} disabled={busy}
        onClick={onClose}>&times;</button>
    </div>
    {children}
  </dialog>;
}
