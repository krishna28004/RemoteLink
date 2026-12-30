(() => {
  const field = document.querySelector('.help-search input');
  const topics = document.querySelector('#topics');
  const filters = topics.querySelectorAll('button');
  const status = document.querySelector('#help-count');
  const reset = document.querySelector('#help-reset');
  const sections = document.querySelectorAll('#answers section');
  const normalize = text => text.toLowerCase().replace(/[^a-z0-9]+/g, '');
  const answers = [...document.querySelectorAll('#answers details')].map(item => ({
    item, text: normalize(item.textContent)
  }));
  let topic = 'all';

  function update() {
    const words = field.value.toLowerCase().split(/\s+/).map(normalize).filter(Boolean);
    const matches = answers.filter(({item, text}) => {
      item.hidden = (topic !== 'all' && topic !== item.dataset.topic) ||
        !words.every(word => text.includes(word));
      return !item.hidden;
    });
    for (const section of sections) section.hidden = !section.querySelector('details:not([hidden])');
    for (const button of filters) button.setAttribute('aria-pressed', String(button.dataset.filter === topic));
    reset.hidden = topic === 'all' && !field.value;
    status.textContent = reset.hidden ? '' : matches.length ?
      matches.length + (matches.length === 1 ? ' answer' : ' answers') :
      'No matching answers. Try “QR”, “Wi-Fi” or “APK”.';
    if (matches.length === 1) matches[0].item.open = true;
  }

  for (const button of filters) button.addEventListener('click', () => {
    topic = button.dataset.filter;
    update();
  });
  field.addEventListener('input', update);
  reset.addEventListener('click', () => {
    field.value = '';
    topic = 'all';
    update();
    field.focus();
  });
  document.addEventListener('keydown', event => {
    if (event.key !== '/' || event.ctrlKey || event.altKey || event.metaKey ||
        event.target.closest('input,textarea,[contenteditable]')) return;
    event.preventDefault();
    field.focus();
  });
  field.parentElement.hidden = topics.hidden = false;
  update();
})();
