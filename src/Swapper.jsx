import './lib/browser-buffer.js';
import React from 'react';
import { MotionConfig } from 'framer-motion';
import { FirstVisit } from './components/guide/SwapGuide.jsx';
import App from './App.jsx';

export default function Swapper() {
  return <MotionConfig reducedMotion="user"><FirstVisit><App /></FirstVisit></MotionConfig>;
}
