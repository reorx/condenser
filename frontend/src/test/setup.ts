// Pure logic tests opt into Node. Keep DOM imports and hooks in jsdom only.
if (typeof window !== 'undefined') {
  await import('./setupDom');
}
