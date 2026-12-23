import React, { useEffect, useRef, useState } from 'react';
import { ConfirmDialog } from './Controls.jsx';

const Speech = window.SpeechRecognition ?? window.webkitSpeechRecognition;

export function VoiceInput({ onText }) {
  const [confirm, setConfirm] = useState(false);
  const [listening, setListening] = useState(false);
  const [notice, setNotice] = useState('');
  const [text, setText] = useState('');
  const active = useRef(null);

  function stop() {
    const recognition = active.current;
    active.current = null;
    recognition?.abort();
    setListening(false);
  }
  useEffect(() => {
    document.addEventListener('visibilitychange', stop);
    return () => { document.removeEventListener('visibilitychange', stop); stop(); };
  }, []);
  // Never fall back to cloud recognition, even on a browser with an older
  // similarly named speech API. A transcript can only fill the editor.
  if (!Speech?.available || !('processLocally' in Speech.prototype)) return null;

  async function listen() {
    setConfirm(false);
    setText('');
    setNotice('');
    setListening(true);
    try {
      const recognition = new Speech();
      active.current = recognition;
      recognition.lang = 'en-US';
      recognition.processLocally = true;
      const available = await Speech.available({ langs: [recognition.lang], processLocally: true });
      if (active.current !== recognition) return;
      if (available !== 'available' || !recognition.processLocally || document.hidden) throw new Error();
      recognition.onresult = event => {
        if (active.current !== recognition) return;
        const value = event.results?.[0]?.[0]?.transcript?.trim();
        if (value && value.length <= 180) setText(value);
        else setNotice('Use one short request at a time.');
      };
      recognition.onerror = () => {
        if (active.current === recognition) setNotice('Could not hear a request. Check microphone permissions or type instead.');
      };
      recognition.onend = () => {
        if (active.current === recognition) { active.current = null; setListening(false); }
      };
      recognition.start();
    } catch {
      stop();
      setNotice('Local English dictation is unavailable. You can still type your request.');
    }
  }
  return <>
    {listening ? <button type="button" onClick={stop}>Listening... Cancel</button> :
      <button type="button" onClick={() => setConfirm(true)}>Dictate on device</button>}
    {confirm && <ConfirmDialog title="Use your microphone?" action="Start listening" onConfirm={listen} onCancel={() => setConfirm(false)}>
      <p>Uses local English recognition only. Never say wallet secrets. Review the transcript before adding it to your request.</p>
    </ConfirmDialog>}
    {notice && <small role="status">{notice}</small>}
    {text && <div className="sw-stack">
      <p>{text}</p>
      <small>Check the amount, token and network. This replaces the editor text, not your swap.</small>
      <div className="sw-actions">
        <button type="button" onClick={() => { onText(text); setText(''); }}>Use transcript</button>
        <button type="button" onClick={() => setText('')}>Discard</button>
      </div>
    </div>}
  </>;
}
