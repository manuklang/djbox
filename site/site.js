// Sprache: Deutsch steht im HTML, Englisch in data-en. Die Wahl bleibt gespeichert.
(() => {
  const nodes = [...document.querySelectorAll("[data-en]")].map((el) => [el, el.innerHTML, el.dataset.en]);
  const attrs = [...document.querySelectorAll("[data-en-alt]")].map((el) => [el, el.alt, el.dataset.enAlt]);
  const title = [document.title, document.documentElement.dataset.enTitle];
  const button = document.querySelector(".lang");
  let lang;
  const store = { get: () => { try { return localStorage.lang; } catch { return null; } }, set: (v) => { try { localStorage.lang = v; } catch {} } };
  const show = (next) => {
    lang = next;
    const en = lang === "en";
    document.documentElement.lang = lang;
    document.title = en ? title[1] : title[0];
    for (const [el, de, text] of nodes) el.innerHTML = en ? text : de;
    for (const [el, de, text] of attrs) el.alt = en ? text : de;
    button.textContent = en ? "Deutsch" : "English";
    document.dispatchEvent(new Event("languagechange"));
  };
  button.addEventListener("click", () => { show(lang === "en" ? "de" : "en"); store.set(lang); });
  show(store.get() || (navigator.language.startsWith("de") ? "de" : "en"));

  for (const b of document.querySelectorAll("[data-copy]")) b.addEventListener("click", async () => {
    const code = document.getElementById(b.dataset.copy);
    const label = (de, en) => (b.textContent = lang === "en" ? en : de);
    try { await navigator.clipboard.writeText(code.textContent); label("Kopiert", "Copied"); }
    catch { getSelection().selectAllChildren(code); label("Markiert", "Selected"); }
    setTimeout(() => label("Kopieren", "Copy"), 1800);
  });
})();

// Platte: dreht sich langsam, lässt sich mit der Maus anschieben und läuft aus.
(() => {
  const record = document.querySelector(".record");
  if (!record) return;
  const still = matchMedia("(prefers-reduced-motion: reduce)");
  let angle = 0, speed = still.matches ? 0 : 24, last = 0, grab = null, visible = true, running = false;
  const pointer = (e) => { const r = record.getBoundingClientRect(); return Math.atan2(e.clientY - r.top - r.height / 2, e.clientX - r.left - r.width / 2) * 180 / Math.PI; };
  const draw = () => { record.style.transform = `rotate(${angle}deg)`; };
  const frame = (now) => {
    const dt = Math.min(0.05, (now - last) / 1000); last = now;
    if (!grab) { const rest = still.matches ? 0 : 24; speed += (rest - speed) * Math.min(1, dt * 1.6); angle += speed * dt; draw(); }
    running = visible && !document.hidden && (grab || Math.abs(speed) > 0.2);
    if (running) requestAnimationFrame(frame);
  };
  const start = () => { if (!running) { running = true; last = performance.now(); requestAnimationFrame(frame); } };
  record.addEventListener("pointerdown", (e) => { record.setPointerCapture(e.pointerId); grab = { at: pointer(e), time: e.timeStamp }; speed = 0; start(); });
  record.addEventListener("pointermove", (e) => {
    if (!grab) return;
    const at = pointer(e); let d = at - grab.at; if (d > 180) d -= 360; if (d < -180) d += 360;
    angle += d; draw(); speed = Math.max(-1400, Math.min(1400, d / Math.max(0.008, (e.timeStamp - grab.time) / 1000)));
    grab = { at, time: e.timeStamp };
  });
  const release = () => { grab = null; start(); };
  record.addEventListener("pointerup", release); record.addEventListener("pointercancel", release);
  new IntersectionObserver(([e]) => { visible = e.isIntersecting; if (visible) start(); }).observe(record);
  document.addEventListener("visibilitychange", start);
  start();
})();
