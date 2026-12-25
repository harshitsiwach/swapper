import React, { useEffect, useState } from 'react';
import { createRoot } from 'react-dom/client';
import { enableInstall, standalone } from './lib/pwa.js';
import { websiteVisit } from './lib/routes.js';
import './index.css';

function unavailable() {
  return { default: () => <p className="info-strip" role="alert">
    Could not open Swapper. Check your connection and <a href={window.location.href}>reload this page</a>.
  </p> };
}

// The marketing page has no dependency on wallet, price or order code.
const Site = React.lazy(() => import('./components/site/Site.jsx').catch(unavailable));
const Swapper = React.lazy(() => import('./Swapper.jsx').catch(unavailable));

function Entry() {
  const [website, setWebsite] = useState(() => websiteVisit(standalone()));
  useEffect(() => {
    if (!website) return;
    // Existing /#activity, /#wallets etc. can also arrive in this tab.
    const follow = () => { if (!websiteVisit(standalone())) setWebsite(false); };
    window.addEventListener('hashchange', follow);
    return () => window.removeEventListener('hashchange', follow);
  }, [website]);
  return <React.Suspense fallback={<p className="info-strip" role="status">Opening Swapper...</p>}>
    {website ? <Site /> : <Swapper />}
  </React.Suspense>;
}

enableInstall();
createRoot(document.getElementById('root')).render(
  <React.StrictMode><Entry /></React.StrictMode>,
);
