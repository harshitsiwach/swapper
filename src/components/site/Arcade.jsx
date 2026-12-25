import React from 'react';
import { TokenBTC } from '@web3icons/react';
import './arcade.css';

function Spark({ x, y, size, colour = 'var(--yellow)' }) {
  return <g transform={`translate(${x} ${y})`}>
    <path className="arc-spark" fill={colour} strokeWidth="4"
      d={`M0 -${size} Q3 -3 ${size * .82} 0 Q3 3 0 ${size} Q-3 3 -${size * .82} 0 Q-3 -3 0 -${size}Z`} />
  </g>;
}

function Coin({ type, x, y, angle, face, rim }) {
  const bitcoin = type === 'btc', solana = type === 'sol';
  return <g transform={`translate(${x} ${y}) rotate(${angle})`}>
    <g className={`arc-coin arc-${type}`}>
      <g transform="scale(.89 1)" strokeWidth="5">
        <path d="M-64-1a64 64 0 0 1 128 0v12a64 64 0 0 1-128 0Z" fill={rim} />
        {[-50, -35, -18, 0, 18, 35, 50].map(dx =>
          <path key={dx} d={`M${dx} ${Math.sqrt(64 ** 2 - dx ** 2) - 2}v11`} strokeWidth="3" />)}
        <circle r="64" fill={face} />
        <circle r="54" stroke={solana ? '#555265' : 'white'} strokeWidth="3" fill="none" />
        <path d="M-46-35a58 58 0 0 1 44-23M9-57l6 1" stroke="white" strokeWidth="4" fill="none" />
        {bitcoin ? <g stroke="none" className="arc-bitcoin" transform="translate(-54 -54) rotate(-14 54 54)">
          <TokenBTC variant="branded" size={108} />
        </g> : solana ? <path stroke="none" fill="url(#arc-solana)"
          d="M-22-32H38L24-16H-36ZM-36-8H24L38 8H-22ZM-22 16H38L24 32H-36Z" /> :
          <g strokeWidth="2.4" fill="#8865e6">
            <path d="M0-44 27 0 0 15-27 0Z" fill="#dbceff" />
            <path d="M0-44 27 0 0 15Z" fill="#a985ff" />
            <path d="M0-12 27 0 0 15-27 0Z" fill="#9f7dff" />
            <path d="M0-12 27 0 0 15Z" fill="#6741c0" />
            <path d="M-27 8 0 44 27 8 0 23Z" fill="#d4c6ff" />
            <path d="M0 23 27 8 0 44Z" />
          </g>}
      </g>
    </g>
  </g>;
}

function Screen() {
  return <g transform="translate(9 87) skewX(4)">
    <rect width="350" height="270" rx="15" fill="#382f45" />
    <path d="M9 20V8H339V20" fill="none" strokeWidth="10" />
    <rect x="15" y="15" width="320" height="239" rx="36" fill="#65576b" />
    <rect x="19" y="19" width="313" height="228" rx="35" fill="url(#arc-screen)" strokeWidth="8" />
    <g clipPath="url(#arc-glass)" stroke="none">
      <path fill="url(#arc-grid)" d="M22 20H330V246H22Z" />
      <g fill="#ff568a">
        {[0, 1, 2].map(i => <path key={i} transform={`translate(${42 + i * 21} 38) scale(1.7)`}
          d="M1 0H4V1H5V2H6V1H7V0H10V1H11V5H10V6H9V7H8V8H7V9H6V10H5V9H4V8H3V7H2V6H1V5H0V1H1Z" />)}
      </g>
      <g fill="#62f4d8">
        {[0, 1, 2, 3].map(i => <rect key={i} className="arc-meter" style={{ '--i': i }}
          x={283 + 7 * i} y={48 - 3 * i} width="4.5" height={6 + 3 * i} />)}
      </g>
      <path fill="var(--yellow)" d="M55 89h5v6h6v5h-6v6h-5v-6h-6v-5h6ZM264 64h4v5h5v4h-5v5h-4v-5h-5v-4h5Z" />
      <path fill="var(--cyan)" d="M287 133h5v6h6v5h-6v6h-5v-6h-6v-5h6ZM69 174h4v5h5v4h-5v5h-4v-5h-5v-4h5Z" />
      <g className="arc-swappy">
        <image href="/swappyready.png" x="65" y="26" width="220" height="183" />
        <image className="arc-hello" href="/swappyhello.png" x="65" y="26" width="220" height="183" />
      </g>
      <g className="arc-start" fill="var(--yellow)">
        <text x="175" y="228" textAnchor="middle" fontFamily="var(--font-mono)" fontSize="17" fontWeight="800" letterSpacing="2">PRESS START</text>
        <path d="M90 214v14l9-7ZM260 214v14l-9-7Z" />
      </g>
      <path fill="url(#arc-scan)" d="M19 19H332V247H19Z" />
      <path className="arc-glint" d="M-100 260 56 0H108L-48 260ZM-37 260 119 0H133L-23 260Z" fill="#fff" opacity=".13" />
      <path d="M33 75V57Q33 33 57 33H72" fill="none" stroke="#e1fffe" strokeWidth="5" opacity=".6" />
    </g>
  </g>;
}

function Controls() {
  return <g>
    <path d="M-28 397H345V438L364 450H10L-21 441Q-28 439-28 427Z" />
    <path fill="#e63385" d="M-29 395 346 391V428Q346 438 334 438H-17Q-29 438-29 426Z" />
    <path fill="var(--pink)" d="M-29 395 346 391V417Q346 427 334 427H-17Q-29 427-29 416Z" stroke="none" />
    <path fill="#ff92c6" d="M24 350H375L347 401Q344 407 333 407H-18Q-37 407-26 395Z" />
    <path d="M-10 400H327Q335 400 338 395L359 360" stroke="white" strokeWidth="4" fill="none" />
    <path d="M17 361H365M14 365H361" fill="none" strokeWidth="2" opacity=".4" />
    <path d="M-14 419H87M236 419H328" strokeWidth="4" />
    <path d="M139 419H182M151 413 139 419 151 425M171 413 183 419 171 425" strokeWidth="3" fill="none" />
    <ellipse cx="67" cy="383" rx="45" ry="15" stroke="none" opacity=".23" />
    <ellipse cx="63" cy="380" rx="37" ry="14" fill="#44394b" strokeWidth="5" />
    <ellipse cx="63" cy="377" rx="25" ry="8" strokeWidth="2" />
    <g className="arc-stick">
      <path d="M64 376 49 328" strokeWidth="19" />
      <path d="M64 376 49 328" stroke="#b0c3d5" strokeWidth="10" />
      <path d="M61 375 48 333" stroke="white" strokeWidth="3" />
      <circle cx="46" cy="318" r="29" fill="#ec2569" />
      <circle cx="40" cy="312" r="21" fill="#ff536a" stroke="none" />
      <path d="M29 315Q31 304 42 302" fill="none" strokeWidth="6" stroke="white" />
    </g>
    {[[199, 377, 'var(--yellow)', '#ed8618'], [266, 371, 'var(--cyan)', '#2581b8']].map(([x, y, face, rim], i) =>
      <g transform={`translate(${x} ${y})`} key={x} strokeWidth="4">
        <ellipse rx="33" ry="14" cy="5" />
        <g className={`arc-control arc-control-${i}`}>
          <path d="M-26-7H26V3a26 11 0 0 1-52 0Z" fill={rim} />
          <ellipse rx="26" ry="11" cy="-8" fill={face} />
          <path d="M-16-8q5-5 15-5" stroke="white" strokeWidth="3" fill="none" />
        </g>
      </g>)}
  </g>;
}

function Cabinet() {
  return <g transform="matrix(1 .076 -.012 1 139 81)" fill="currentColor" strokeWidth="5.5">
    <path d="M26 487V517Q26 523 34 523H72L95 511V485ZM276 489V517Q276 523 283 523H325L346 510V487ZM397 478V495L425 481V462Z" />
    <path d="M6 7 97-39Q110-45 126-45H440Q465-45 465-21V425Q465 450 446 460L354 510 25 392Z"
      fill="#68eeef" />
    <path d="M24 5 105-34Q113-38 128-38H430" fill="none" stroke="white" strokeWidth="5" />
    <path d="M129-36H182L105 0H52ZM196-36H212L135 0H119Z" fill="white" opacity=".45" stroke="none" />
    <g strokeWidth="4">
      {[0, 1, 2, 3, 4, 5, 6].map(i => <path key={i} d={`M${244 + 13 * i}-16l24-12`} />)}
    </g>
    <path d="M345 3 435-40Q465-54 465-19V432Q465 451 448 460L352 509 346 432 346 393 375 350 354 94Z"
      fill="#16a8cf" />
    <path d="M373 4 439-29Q452-35 452-13V428Q452 440 443 447L376 482V428L394 353 373 86Z"
      fill="var(--cyan)" strokeWidth="3" />
    <path d="M426-20V452L377 479 372 425 391 350 375 80 377 5Z" fill="url(#arc-print)" stroke="none" />
    <path d="M378 154 451 56V122L383 212ZM386 240 451 156V176L388 262Z" fill="#fff" stroke="none" opacity=".42" />
    <path d="M386 24l46-23M386 36l46-23M386 48l46-23" fill="none" strokeWidth="6" />
    <path d="M392 191 454 113 428 211 457 194 396 333 408 242 382 258Z" />
    <path d="M390 181 452 103 426 201 455 184 397 315 407 232 380 248Z"
      fill="var(--yellow)" strokeWidth="4" />
    <path d="M394 208l4-22 38-51" stroke="#fff8b7" fill="none" strokeWidth="4" />
    {[0, 1, 2, 3].map(i => <path key={i} d={`M${401 + 12 * i} ${389 - 6 * i}v41`} strokeWidth="5" />)}
    <path d="M0 20Q0 0 20 0H344Q363 0 364 19V76L357 92 375 349 345 406V488Q345 511 325 511H27Q6 511 6 489V419L25 343 5 90 0 77Z"
      fill="var(--cyan)" />
    <path d="M7 452H345V489Q345 512 325 512H27Q6 512 6 488Z" fill="#0ab0cb" />
    <path d="M10 452H341V482Q341 499 325 499H27Q10 499 10 482Z" fill="var(--cyan)" stroke="none" />
    <g transform="translate(33 461)">
      {[0, 1, 2, 3, 4, 5].map(i => <path key={i} d={`M${i * 12} 3l-7 22`} />)}
      <rect x="121" y="-6" width="82" height="42" rx="8" fill="#463d55" strokeWidth="4" />
      <rect x="129" y="2" width="31" height="26" rx="4" fill="var(--yellow)" strokeWidth="3" />
      <path d="M144 8v14" />
      <path strokeWidth="4" d="M173 8h18M173 16h18M173 24h18" />
      <circle cx="268" cy="13" r="10" fill="var(--lime)" strokeWidth="4" />
      <path d="M244 13h-9M226 13h-4" strokeWidth="4" />
    </g>
    <path d="M345 406 375 349V391L345 437Z" fill="#b42765" />
    <Screen />
    <path d="M5 78 24 91 40 341 23 352 4 95ZM343 87 363 79 382 345 374 352 361 345Z" fill="var(--cyan)" />
    <path d="M11 97 29 329M354 122l13 202" stroke="#adf9ff" strokeWidth="4" fill="none" />
    <path d="M24 343H362L375 352H23Z" />
    <path d="M4 76H362L357 98H12Z" fill="#0994bc" />
    <rect width="365" height="88" rx="18" fill="var(--cyan)" />
    <path d="M7 41V20Q7 7 21 7H339" stroke="#d8ffff" fill="none" strokeWidth="5" />
    <rect x="16" y="12" width="333" height="65" rx="10" fill="#f1941b" strokeWidth="4" />
    <rect x="19" y="15" width="327" height="54" rx="7" fill="var(--yellow)" stroke="none" />
    <path d="M80 15h56L81 69H25ZM150 15h18L114 69H96Z" stroke="none" fill="#fffbb7" opacity=".6" />
    <path d="M26 35V26Q26 21 32 21H69M84 21H94" stroke="white" strokeWidth="4" fill="none" />
    <g className="arc-sign" stroke="none" fontFamily="var(--font-display)" fontSize="42" textAnchor="middle">
      <text x="184" y="62" fill="var(--pink)">SWAPPER</text>
      <text x="182" y="59">SWAPPER</text>
    </g>
    <path stroke="none" d="M44 30 48 41 58 44 48 48 44 59 40 48 30 44 40 41ZM321 30 325 41 335 44 325 48 321 59 317 48 307 44 317 41Z" />
    <Controls />
  </g>;
}

export default function Arcade({ play, moving }) {
  function tilt(event) {
    if (!moving || event.pointerType !== 'mouse') return;
    const el = event.currentTarget;
    const box = el.getBoundingClientRect();
    el.style.setProperty('--dx', ((event.clientX - box.x) / box.width - .5).toFixed(3));
    el.style.setProperty('--dy', ((event.clientY - box.y) / box.height - .5).toFixed(3));
  }
  function reset({ currentTarget }) {
    currentTarget.style.removeProperty('--dx');
    currentTarget.style.removeProperty('--dy');
  }

  return <button className="site-arcade" data-ambient="" type="button" onClick={play} onPointerMove={tilt}
    onPointerLeave={reset} aria-label="Press start to watch the swap demo" aria-haspopup="dialog">
    <svg viewBox="0 0 700 660" aria-hidden="true" fill="none" stroke="currentColor"
      strokeLinecap="round" strokeLinejoin="round" strokeWidth="5">
      <defs>
        <pattern id="arc-print" width="7" height="7" patternUnits="userSpaceOnUse" patternTransform="rotate(35)">
          <circle cx="3" cy="3" r="1.3" fill="#043d78" opacity=".38" stroke="none" />
        </pattern>
        <pattern id="arc-scan" width="4" height="4" patternUnits="userSpaceOnUse">
          <path d="M0 1H4" stroke="#04072a" opacity=".16" strokeWidth="1" />
        </pattern>
        <pattern id="arc-grid" width="24" height="24" patternUnits="userSpaceOnUse">
          <path d="M24 0H0V24" fill="none" stroke="#36fff4" opacity=".2" strokeWidth="1.4" />
        </pattern>
        <radialGradient id="arc-screen">
          <stop stopColor="#13b7ae" /><stop offset=".78" stopColor="#144557" /><stop offset="1" stopColor="#172136" />
        </radialGradient>
        <linearGradient id="arc-solana" x1="75%" y1="0" x2="30%" y2="100%">
          <stop stopColor="#14f195" /><stop offset=".48" stopColor="#4ed3ff" /><stop offset="1" stopColor="#a45aff" />
        </linearGradient>
        <clipPath id="arc-glass"><rect x="23" y="23" width="305" height="220" rx="29" /></clipPath>
      </defs>
      <g className="arc-background">
        <ellipse className="arc-shadow" cx="339" cy="622" rx="222" ry="19" fill="currentColor" stroke="none" opacity=".15" />
        <path strokeWidth="3.5" strokeDasharray="9 12"
          d="M69 281C21 175 246 53 447 61S730 237 572 341 76 535 34 418Q21 385 55 342M570 304C717 423 607 523 508 570" />
        <path d="M37 352 57 337 55 362M611 315 570 304 579 336" strokeWidth="4" />
        <Spark x={93} y={103} size={31} />
        <Spark x={362} y={23} size={16} colour="var(--pink)" />
        <Spark x={659} y={327} size={32} colour="var(--pink)" />
        <Spark x={85} y={539} size={28} colour="var(--cyan)" />
        <Spark x={628} y={568} size={18} />
        <path d="M77 385 43 402M80 401 65 418M588 63 608 33M605 72 639 54M571 60 573 43" strokeWidth="6" />
      </g>
      <g className="arc-cabinet">
        <g className="arc-float"><Cabinet /></g>
      </g>
      <g className="arc-foreground">
        <Coin type="eth" x="77" y="249" angle={-21} face="#f5efff" rim="#9872eb" />
        <Coin type="btc" x="594" y="164" angle={22} face="#ff971f" rim="#ffbd23" />
        <Coin type="sol" x="590" y="475" angle={-15} face="#201f27" rim="#6e46e0" />
        <Spark x={529} y={522} size={23} />
        <Spark x={626} y={238} size={15} colour="white" />
        <Spark x={125} y={320} size={16} colour="var(--pink)" />
      </g>
    </svg>
  </button>;
}
