import './lib/browser-buffer.js';
import React from 'react';
import { createRoot } from 'react-dom/client';
import { MotionConfig } from 'framer-motion';
import { enableInstall } from './lib/pwa.js';
import { FirstVisit } from './components/guide/SwapGuide.jsx';
import App from './App.jsx';
import './index.css';

enableInstall();
createRoot(document.getElementById('root')).render(
  <React.StrictMode>
    <MotionConfig reducedMotion="user"><FirstVisit><App /></FirstVisit></MotionConfig>
  </React.StrictMode>,
);
