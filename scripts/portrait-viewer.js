// The published portrait is a saved DOM without its event handlers.
// Use its embedded images, captions and chart labels. No data fetches.
(() => {
  const one = selector => document.querySelector(selector);
  const all = selector => [...document.querySelectorAll(selector)];
  const activate = (node, action) => {
    node.addEventListener('click', action);
    node.addEventListener('keydown', event => {
      if (event.key === 'Enter' || event.key === ' ') {
        event.preventDefault();
        action();
      }
    });
  };

  const dialog = one('#lightbox');
  function enlarge(node, title, date) {
    const image = node.querySelector('img');
    one('#lb-img').src = image.src;
    one('#lb-img').alt = image.alt;
    one('#lb-title').textContent = title;
    one('#lb-when').textContent = date;
    dialog.showModal();
  }
  for (const plate of all('.plate')) {
    activate(plate, () => enlarge(plate, plate.dataset.title, plate.querySelector('.pd').textContent));
  }
  const cover = one('.cover-img');
  one('#cover-open').onclick = () => enlarge(cover, cover.dataset.coverTitle, one('#cover-open').textContent);
  one('#lb-close').onclick = () => dialog.close();

  const months = all('#months button');
  months.forEach((button, index) => {
    button.onclick = () => {
      const selected = button.getAttribute('aria-pressed') !== 'true';
      months.forEach(b => b.setAttribute('aria-pressed', String(selected && b === button)));
      for (const line of all('#wall a[data-k]')) {
        const match = Number(line.dataset.k.slice(4, 6)) === index + 1;
        line.classList.toggle('matching', selected && match);
      }
    };
  });

  for (const part of all('#dial [data-h]')) {
    const read = () => {
      one('#dial-readout').textContent = all('#dial [data-h="' + part.dataset.h + '"]')
        .map(el => el.getAttribute('aria-label')).join(' · ');
    };
    part.onfocus = part.onpointerenter = part.onclick = read;
  }
  for (const [chart, output] of [['letter-thread', 'letter'], ['tooth-thread', 'tooth'], ['loafdots', 'loaf']]) {
    const readout = one('#' + output + '-readout');
    const marks = all('#' + chart + ' g[role="button"]');
    const original = [...readout.childNodes];
    readout.setAttribute('aria-live', 'polite');
    for (const mark of marks) {
      activate(mark, () => {
        marks.forEach(other => other.setAttribute('opacity', other === mark ? '1' : '0.55'));
        if (mark === marks[0] && output !== 'loaf') readout.replaceChildren(...original);
        else readout.textContent = mark.getAttribute('aria-label');
      });
    }
  }
  // Public destinations from the original portrait's demo link inventory.
  const people = {
    dorcas: 'dorcas_ansell', alse: 'alse_pinder', heminges: 'john_heminges',
    burbage: 'richard_burbage', kemp: 'will_kemp', anne: 'anne_shakespeare',
    susanna: 'susanna_shakespeare', judith: 'judith_shakespeare',
    hamnet: 'hamnet_shakespeare', nick: 'nick_sorrell',
  };
  const cards = all('.sitter');
  for (const card of cards) {
    card.removeAttribute('aria-controls');
    card.removeAttribute('aria-expanded');
    card.onclick = () => {
      location.href = 'https://read.williams-journal.org/app/entities/#' + people[card.dataset.k];
    };
  }
  for (const row of all('#weave g[role="button"]')) {
    const card = cards.find(c => row.getAttribute('aria-label').startsWith(c.querySelector('.nm').textContent + ','));
    if (card) activate(row, () => card.click());
  }
})();
