notchly.onData(async () => {
  const today = new Date();
  const year = today.getFullYear();
  const start = Date.UTC(year, today.getMonth(), today.getDate());
  const events = await (await fetch('events.json')).json();
  const items = events.map(({title, date}) => {
    const fixed = /^\d{4}-\d\d-\d\d$/.test(date);
    const stamp = y => Date.parse((fixed ? date : y + '-' + date) + 'T00:00Z');
    const first = stamp(year);
    const next = fixed || first >= start ? first : stamp(year + 1);
    return {title, next, days: Math.round((next - start) / 86400000)};
  }).filter(e => e.days >= 0).sort((a,b) => a.next - b.next);
  const main = document.querySelector('main');
  if (!main) {
    document.querySelector('strong').textContent = items[0]?.days ?? '—';
    document.querySelector('small').textContent = items[0]?.days === 1 ? 'Day' : 'Days';
    return;
  }
  main.replaceChildren();
  if (!items.length) main.textContent = 'Add a future date to events.json';
  for (const e of items) {
    const row = document.createElement('section');
    const date = document.createElement('span');
    date.textContent = new Date(e.next).toLocaleDateString(undefined, {timeZone:'UTC', month:'short', day:'numeric'});
    const time = document.createElement('b');
    time.textContent = e.days ? e.days + 'd' : 'Today';
    row.append(date, String(e.title), time);
    main.append(row);
  }
});
