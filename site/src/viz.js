// The page's one chart layer (the owner's ECharts layer, skill echarts-viz-layer): ecInit() is the
// only call of echarts.init on the page. It refuses a hidden or zero-width box, adds motion (off
// under prefers-reduced-motion), the ARIA description from the box's aria-label and a resize on
// every change of the box. Colours come from the validated palette and the page's theme. frame()
// makes a chart maximizable: the frame fills the viewport, Escape restores it, focus returns to
// the button, and the state is kept in the address (?<param>=max) so a maximized view is a link.
// ECharts itself is assets/echarts.min.js (site/package.json), which library() loads only when a
// chart is about to be seen (whenVisible), so a page's first load stays light.
const PALETTE = {
  light: ['#2a78d6', '#eb6834', '#1baf7a', '#eda100', '#e87ba4', '#008300', '#6250d6', '#e34948'],
  dark: ['#3987e5', '#d95926', '#199e70', '#c98500', '#d55181', '#008300', '#9085e9', '#e66767'],
};

/** The theme's tokens: ink, muted text, grid and surface, and the palette. */
export function theme() {
  const dark = document.documentElement.classList.contains('dark');
  return {
    dark,
    ink: dark ? '#f9fafb' : '#111827',
    muted: dark ? '#d1d5db' : '#4b5563',
    grid: dark ? '#374151' : '#e5e7eb',
    surface: dark ? '#1f2937' : '#ffffff',
    palette: dark ? PALETTE.dark : PALETTE.light,
  };
}

/** Resolves once `el` comes within `rootMargin` of the viewport (an IntersectionObserver). */
export function whenVisible(el, rootMargin) {
  return new Promise((resolve) => {
    const seen = new IntersectionObserver(
      (entries) => {
        if (!entries.some((e) => e.isIntersecting)) return;
        seen.disconnect();
        resolve();
      },
      { rootMargin },
    );
    seen.observe(el);
  });
}

/** Loads ECharts (`src`, a classic script defining window.echarts) once, when a chart needs it. */
let loading = null;
export function library(src) {
  loading ??= new Promise((resolve, reject) => {
    const script = document.createElement('script');
    script.src = src;
    script.onload = resolve;
    script.onerror = () => {
      loading = null;
      reject(new Error(`${src.replace(/^.*\/assets\//, 'assets/')} did not load`));
    };
    document.head.append(script);
  });
  return loading;
}

/** The one door to ECharts: a chart in `box`, which must be shown and have a size. */
export function ecInit(box) {
  if (!box.offsetWidth || !box.offsetHeight) throw new Error(`viz: #${box.id} has no size`);
  const chart = window.echarts.init(box, null, { renderer: 'canvas' });
  const setOption = chart.setOption.bind(chart);
  const still = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  chart.setOption = (option, notMerge) =>
    setOption(
      {
        animation: !still,
        animationDuration: 850,
        animationEasing: 'cubicOut',
        animationDelay: (i) => Math.min(i * 14, 420),
        animationDurationUpdate: 380,
        aria: { enabled: true, label: { description: box.getAttribute('aria-label') } },
        ...option,
      },
      notMerge,
    );
  new ResizeObserver(() => chart.resize()).observe(box);
  return chart;
}

/** A maximize toggle for the figure `frame`, kept in the address as ?<param>=max. */
export function frame(figure, button, param) {
  const MAX = ['fixed', 'inset-0', 'z-50', 'm-0', 'overflow-auto', 'rounded-none'];
  const set = (on, push) => {
    figure.classList.toggle('is-max', on);
    for (const c of MAX) figure.classList.toggle(c, on);
    button.setAttribute('aria-pressed', String(on));
    button.querySelector('[data-label]').textContent = on ? 'Restore' : 'Maximize';
    if (push) {
      const url = new URL(window.location.href);
      if (on) url.searchParams.set(param, 'max');
      else url.searchParams.delete(param);
      window.history.replaceState(null, '', url);
    }
  };
  button.addEventListener('click', () => set(button.getAttribute('aria-pressed') !== 'true', true));
  document.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && button.getAttribute('aria-pressed') === 'true') {
      set(false, true);
      button.focus();
    }
  });
  set(new URLSearchParams(window.location.search).get(param) === 'max', false);
}

const STATES = ['gap', 'n/a', 'ok'];

/** Text for the tooltip, which ECharts renders as HTML. */
const esc = (value) =>
  String(value).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

/** The existence matrix as a heatmap: a row per feature, a column per surface; a click opens it. */
export function heatmap(chart, { rows, columns, open }) {
  const t = theme();
  const colors = { gap: t.palette[7], 'n/a': '#9ca3af', ok: t.palette[2] };
  const data = rows.flatMap((r, y) =>
    columns.map((c, x) => [x, y, STATES.indexOf(r.cells[c].state)]),
  );
  chart.setOption(
    {
      tooltip: {
        confine: true,
        formatter: (p) => {
          const row = rows[p.value[1]];
          const col = columns[p.value[0]];
          const cell = row.cells[col];
          const note = cell.evidence ?? cell.reason ?? cell.issue ?? 'no issue yet';
          return `${esc(row.short_title)}, ${esc(col)}: ${esc(cell.state)}<br>${esc(note)}`;
        },
      },
      grid: { left: 8, right: 8, top: 8, bottom: 48, containLabel: true },
      xAxis: {
        type: 'category',
        data: columns,
        position: 'top',
        axisLabel: {
          color: t.muted,
          fontSize: 13,
          interval: 0,
          rotate: chart.getWidth() < 560 ? 45 : 0,
        },
        axisLine: { lineStyle: { color: t.grid } },
      },
      yAxis: {
        type: 'category',
        data: rows.map((r) => r.short_title),
        inverse: true,
        axisLabel: { color: t.ink, fontSize: 13 },
        axisLine: { lineStyle: { color: t.grid } },
      },
      visualMap: {
        type: 'piecewise',
        dimension: 2,
        orient: 'horizontal',
        left: 'center',
        bottom: 0,
        textStyle: { color: t.ink },
        pieces: STATES.map((s, i) => ({ value: i, label: s, color: colors[s] })),
      },
      series: [
        {
          type: 'heatmap',
          data,
          label: {
            show: true,
            color: '#111827',
            fontSize: 13,
            formatter: (p) => STATES[p.value[2]],
          },
          itemStyle: { borderColor: t.surface, borderWidth: 2 },
          emphasis: { itemStyle: { borderColor: t.ink, borderWidth: 2 } },
        },
      ],
    },
    true,
  );
  chart.off('click');
  chart.on('click', (p) => open(rows[p.value[1]], columns[p.value[0]]));
}
