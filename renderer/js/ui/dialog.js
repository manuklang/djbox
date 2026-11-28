/*
 * In-app dialogs. Electron does not implement window.prompt(), so all text
 * input and confirmations go through this small promise-based modal.
 */

let host = null;

function ensureHost() {
  if (host) return host;
  host = document.createElement('div');
  host.className = 'modal hidden';
  host.id = 'dialog';
  host.innerHTML = `
    <form class="sheet dialog" novalidate>
      <h2 class="dlg-title"></h2>
      <p class="dlg-text"></p>
      <input class="dlg-input" type="text" spellcheck="false" autocomplete="off">
      <div class="dlg-error"></div>
      <div class="dlg-actions">
        <button type="button" class="btn dlg-cancel">Abbrechen</button>
        <button type="submit" class="btn dlg-ok">OK</button>
      </div>
    </form>`;
  document.body.appendChild(host);
  return host;
}

function open({ title, text = '', input = false, value = '', placeholder = '', okLabel = 'OK', danger = false, validate }) {
  const el = ensureHost();
  const form = el.querySelector('form');
  const inp = el.querySelector('.dlg-input');
  const ok = el.querySelector('.dlg-ok');
  const err = el.querySelector('.dlg-error');
  el.querySelector('.dlg-title').textContent = title;
  el.querySelector('.dlg-text').textContent = text;
  el.querySelector('.dlg-text').classList.toggle('hidden', !text);
  inp.classList.toggle('hidden', !input);
  inp.value = value;
  inp.placeholder = placeholder;
  ok.textContent = okLabel;
  ok.classList.toggle('danger', danger);
  err.textContent = '';
  el.classList.remove('hidden');
  const prevFocus = document.activeElement;
  setTimeout(() => { if (input) { inp.focus(); inp.select(); } else ok.focus(); }, 0);

  return new Promise((resolve) => {
    const close = (result) => {
      el.classList.add('hidden');
      form.onsubmit = null;
      el.querySelector('.dlg-cancel').onclick = null;
      el.onpointerdown = null;
      el.onkeydown = null;
      prevFocus?.focus?.();
      resolve(result);
    };
    form.onsubmit = (e) => {
      e.preventDefault();
      if (!input) { close(true); return; }
      const v = inp.value.trim();
      const msg = validate ? validate(v) : (v ? '' : 'Bitte einen Namen eingeben.');
      if (msg) { err.textContent = msg; inp.focus(); return; }
      close(v);
    };
    el.querySelector('.dlg-cancel').onclick = () => close(input ? null : false);
    el.onpointerdown = (e) => { if (e.target === el) close(input ? null : false); };
    el.onkeydown = (e) => { if (e.key === 'Escape') { e.stopPropagation(); close(input ? null : false); } };
  });
}

/** @returns {Promise<string|null>} entered text, or null when cancelled */
export function askText(title, { value = '', placeholder = '', okLabel = 'OK', text = '', validate } = {}) {
  return open({ title, text, input: true, value, placeholder, okLabel, validate });
}

/** @returns {Promise<boolean>} */
export function askConfirm(title, text, { okLabel = 'OK', danger = false } = {}) {
  return open({ title, text, okLabel, danger });
}
