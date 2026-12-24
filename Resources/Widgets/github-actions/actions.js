notchly.onData(data => {
  const info = {
    missing:'Install GitHub CLI (gh) to display workflows.',
    login:'Sign in with gh auth login and refresh.',
    offline:'GitHub is unreachable. Check the connection and refresh.'
  };
  const panel = document.querySelector('main');
  const list = panel || document.querySelector('div');
  const runs = Array.isArray(data.runs) ? data.runs.slice(0, 6) : [];
  const title = document.querySelector('b');
  list.replaceChildren();
  if (!runs.length) {
    title.textContent = panel ? 'GitHub Actions' : data.error ? 'Setup' : 'Actions';
    if (panel) list.textContent = info[data.error] || 'No recent runs';
    return;
  }
  title.textContent = panel ? data.repo : data.repo.split('/').at(-1);
  for (const run of runs) {
    const status = run.status === 'completed' ?
      ({success:'success',failure:'failure'}[run.conclusion] || 'divider') : 'running';
    const dot = document.createElement('i');
    dot.style.background = 'var(--md-' + status + ')';
    if (!panel) { list.prepend(dot); continue; }
    const row = document.createElement('a');
    if (run.url?.startsWith('https://github.com/')) row.href = run.url;
    const name = document.createElement('span');
    name.textContent = run.workflowName || run.name || 'Workflow';
    const label = document.createElement('small');
    label.textContent = run.conclusion || run.status;
    row.append(dot, name, label);
    list.append(row);
  }
});
