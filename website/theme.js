// Apply the saved preference before styles load to avoid a theme flash.
(() => {
  const key = 'remotelink-theme';
  const system = window.matchMedia('(prefers-color-scheme: light)');
  let preference;
  try { preference = localStorage.getItem(key); } catch { /* Storage may be disabled. */ }
  if (preference !== 'light' && preference !== 'dark') preference = null;
  const current = () => preference || (system.matches ? 'light' : 'dark');
  function apply() {
    const theme = current();
    document.documentElement.dataset.theme = theme;
    const icon = document.querySelector('link[rel=icon]');
    if (icon) icon.href = theme === 'light' ? 'assets/link-mark-light.svg' : 'assets/link-mark.svg';
    const meta = document.querySelector('meta[name="theme-color"]');
    if (meta) meta.content = theme === 'light' ? '#eef1f5' : '#151513';
    const button = document.querySelector('.theme-toggle');
    if (button) {
      const next = theme === 'dark' ? 'light' : 'dark';
      button.setAttribute('aria-label', `Switch to ${next} mode`);
      button.title = `Switch to ${next} mode`;
      button.querySelector('span').textContent = next === 'light' ? 'Light' : 'Dark';
      button.querySelector('svg').innerHTML = next === 'light'
        ? '<circle cx="12" cy="12" r="4"/><path d="M12 2v2m0 16v2M2 12h2m16 0h2M5 5l2 2m10 10 2 2M19 5l-2 2M7 17l-2 2"/>'
        : '<path d="M20 15.2A8.5 8.5 0 0 1 8.8 4a8.5 8.5 0 1 0 11.2 11.2Z"/>';
    }
  }
  apply();
  system.addEventListener('change', () => { if (!preference) apply(); });
  window.addEventListener('storage', event => {
    if (event.key !== key && event.key !== null) return;
    preference = event.newValue === 'light' || event.newValue === 'dark' ? event.newValue : null;
    apply();
  });
  document.addEventListener('DOMContentLoaded', () => {
    const header = document.querySelector('.site-header');
    if (!header) return;
    const button = document.createElement('button');
    button.type = 'button';
    button.className = 'theme-toggle';
    button.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"></svg><span></span>';
    button.addEventListener('click', () => {
      preference = current() === 'dark' ? 'light' : 'dark';
      try { localStorage.setItem(key, preference); } catch { /* Keep the choice for this page. */ }
      apply();
    });
    header.insertBefore(button, header.querySelector('.header-cta'));
    apply();
  });
})();
