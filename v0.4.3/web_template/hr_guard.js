// Do not persist HR records in browser storage. Warn about unsaved changes.
(() => {
  let pending = false, draft = false, watching = false;
  const onExit = (event) => { event.preventDefault(); event.returnValue = ''; };
  function update() {
    const required = pending || draft;
    if (required === watching) return;
    watching = required;
    if (required) window.addEventListener('beforeunload', onExit);
    else window.removeEventListener('beforeunload', onExit);
  }
  window.hrSetPending = value => { pending = !!value; update(); };
  window.hrSetDraft = value => { draft = !!value; update(); };
})();
