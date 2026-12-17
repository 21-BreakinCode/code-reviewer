(() => {
  // A folded panel hides its body. Its ask still counts in the reply, so the reader can open it and change the call.
  document.querySelectorAll('.am-panel[data-rp-fold] .rp-fold').forEach((button) => {
    const panel = button.closest('.am-panel');
    button.addEventListener('click', () => {
      const opening = panel.dataset.rpFold === 'closed';
      panel.dataset.rpFold = opening ? 'open' : 'closed';
      button.setAttribute('aria-expanded', String(opening));
      button.textContent = opening ? 'Hide' : 'Show';
    });
  });

  const nav = document.querySelector('.rp-nav');
  const tabs = nav && nav.querySelector('.rp-nav-tabs');
  if (!tabs) return;
  const root = document.documentElement;
  const toolbar = document.querySelector('.am-toolbar');
  const links = [...tabs.querySelectorAll('.rp-tab')];
  const panels = links.map((link) => document.getElementById(link.hash.slice(1)));

  // The navbar height and the toolbar width change with the A-/A+ scale and the viewport, so CSS reads them from variables.
  const measure = () => {
    root.style.setProperty('--rp-nav-h', `${nav.offsetHeight}px`);
    if (toolbar) root.style.setProperty('--rp-toolbar-w', `${toolbar.offsetWidth}px`);
  };

  let shown = null;
  const markCurrent = () => {
    const navBottom = nav.getBoundingClientRect().bottom;
    let current = 0;
    panels.forEach((panel, index) => {
      if (panel && panel.getBoundingClientRect().top <= navBottom + 1) current = index;
    });
    if (shown === current) return;
    shown = current;
    links.forEach((link, index) => link.setAttribute('aria-current', String(index === current)));
    const tab = links[current];
    // Scroll only the tab row: scrollIntoView would also move the page.
    tabs.scrollTo({ left: tab.offsetLeft - (tabs.clientWidth - tab.offsetWidth) / 2 });
  };

  let queued = false;
  const onScroll = () => {
    if (queued) return;
    queued = true;
    requestAnimationFrame(() => { queued = false; markCurrent(); });
  };
  measure();
  markCurrent();
  new ResizeObserver(() => { measure(); onScroll(); }).observe(nav);
  if (toolbar) new ResizeObserver(measure).observe(toolbar);
  addEventListener('scroll', onScroll, { passive: true });
})();
