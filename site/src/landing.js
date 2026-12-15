// The landing's existence heatmap (viz.js, the page's one chart layer), drawn from
// api/features.json for the features the grid shows: the Alpine filter (app.js) announces every
// change with 'sig:filter' and the theme toggle with 'dark-mode', and the heatmap redraws. A cell
// opens its feature's own page by following the link the server rendered on the feature's card (the
// one link function, scripts/routes.mjs). The maximize toggle is kept in the address (?matrix=max).
// Every line runs in e2e/tests/landing.spec.ts.
import { fetched } from './core.js';
import { ecInit, frame, heatmap } from './viz.js';

const byId = (id) => document.getElementById(id);

/** The heatmap of the features the grid shows; a cell opens its feature's page. */
function matrix(features) {
  const box = byId('matrix-chart');
  const chart = ecInit(box);
  return () => {
    const rows = features.features.filter((f) => !byId(`feature-${f.id}`).hidden);
    box.style.height = `${Math.max(rows.length, 1) * 32 + 110}px`;
    chart.resize();
    heatmap(chart, {
      rows,
      columns: features.columns,
      // The cell follows the link on the feature's card: one address, rendered once.
      open: (row) => byId(`feature-${row.id}`).querySelector('h3 a').click(),
    });
  };
}

async function main() {
  const status = byId('matrix-status');
  let features;
  try {
    features = await (await fetched('api/features.json')).json();
  } catch (e) {
    status.textContent = `The heatmap could not load: ${e.message}.`;
    return;
  }
  const draw = matrix(features);
  frame(byId('matrix-frame'), byId('matrix-maximize'), 'matrix');
  window.addEventListener('sig:filter', draw);
  document.addEventListener('dark-mode', draw);
  draw();
  status.textContent =
    "Each cell opens its feature's page. Hover a cell for its evidence; the cards below say " +
    'the same.';
}

main();
