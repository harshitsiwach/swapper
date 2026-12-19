import { Buffer } from 'buffer';

// SPL Token reads Buffer at module initialization, before the React app mounts.
globalThis.Buffer ??= Buffer;
