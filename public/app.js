"use strict";

const metricConfig = {
  deep_route_success_percent: {
    title: "Deep-route success",
    suffix: "%",
    format: (value) => `${number(value, 1)}%`,
  },
  global_success_percent: {
    title: "Global success",
    suffix: "%",
    format: (value) => `${number(value, 1)}%`,
  },
  deep_context_coverage_percent: {
    title: "Deep diagnostic coverage",
    suffix: "%",
    format: (value) => `${number(value, 0)}%`,
  },
  peak_hop_header_bytes: {
    title: "Peak hop header bytes",
    suffix: " B",
    format: (value) => bytes(value),
  },
  theoretical_deep_header_bytes: {
    title: "Deep route wire bytes",
    suffix: " B",
    format: (value) => bytes(value),
  },
  rejections_per_second: {
    title: "HTTP 431 responses per second",
    suffix: "/s",
    format: (value) => `${number(value, 0)}/s`,
  },
  dropped_members_per_second: {
    title: "Baggage members dropped per second",
    suffix: "/s",
    format: (value) => `${compact(value)}/s`,
  },
  weighted_header_bytes: {
    title: "Traffic-weighted header average",
    suffix: " B",
    format: (value) => bytes(value),
  },
};

const outputConfig = {
  duration_seconds: (value) => `${number(value)} s`,
  requests_per_second: (value) => number(value),
  deep_route_percent: (value) => `${number(value)}%`,
  batch_route_percent: (value) => `${number(value)}%`,
  shallow_route_hops: (value) => number(value),
  batch_route_hops: (value) => number(value),
  deep_route_hops: (value) => number(value),
  initial_baggage_bytes: (value) => `${number(value)} B`,
  initial_baggage_members: (value) => number(value),
  bytes_added_per_hop_before: (value) => `${number(value)} B/hop`,
  bytes_added_per_hop_after: (value) => `${number(value)} B/hop`,
  members_added_per_hop: (value) => number(value),
  other_header_bytes: (value) => `${number(value)} B`,
  proxy_header_limit_bytes: (value) => `${number(value)} B`,
  safety_margin_bytes: (value) => `${number(value)} B`,
  rollout_start_second: (value) => `${number(value)} s`,
  rollout_seconds: (value) => `${number(value)} s`,
};

const state = {
  data: null,
  request: 0,
};

const controls = [...document.querySelectorAll("[data-param]")];
const statusText = document.querySelector("#status-text");
const statusDot = document.querySelector("#status-dot");
const workbench = document.querySelector("#workbench");
const metricSelect = document.querySelector("#metric-select");

function number(value, decimals = 0) {
  return new Intl.NumberFormat("en-US", {
    maximumFractionDigits: decimals,
    minimumFractionDigits: decimals,
  }).format(value);
}

function compact(value) {
  return new Intl.NumberFormat("en-US", {
    notation: "compact",
    maximumFractionDigits: 1,
  }).format(value);
}

function bytes(value) {
  if (value >= 1024) {
    return `${number(value / 1024, 1)} KB`;
  }
  return `${number(value)} B`;
}

function setStatus(message, mode) {
  statusText.textContent = message;
  statusDot.setAttribute("data-mode", mode);
  workbench.setAttribute("aria-busy", mode === "loading" ? "true" : "false");
}

function updateOutputs() {
  for (const control of controls) {
    const output = document.querySelector(`[data-output="${control.dataset.param}"]`);
    output.textContent = outputConfig[control.dataset.param](Number(control.value));
  }
}

function queryString() {
  const params = new URLSearchParams();
  for (const control of controls) {
    params.set(control.dataset.param, control.value);
  }
  return params.toString();
}

function renderRoutes(data) {
  const routeFlow = document.querySelector("#route-flow");
  routeFlow.replaceChildren();
  for (const route of data.routes) {
    const article = document.createElement("article");
    if (route.id === "deep") {
      article.className = "route-danger";
    }
    const traffic = document.createElement("span");
    traffic.textContent = `${route.traffic_percent}% traffic`;
    const name = document.createElement("strong");
    name.textContent = route.name;
    const hops = document.createElement("b");
    hops.textContent = `${route.hops} hops`;
    article.append(traffic, name, hops);
    routeFlow.append(article);
  }
}

function renderScores(data) {
  const baseline = data.strategies.find((strategy) => strategy.id === "unbounded");
  const ingress = data.parameters.other_header_bytes + data.parameters.initial_baggage_bytes;
  document.querySelector("#wire-score").textContent = bytes(ingress);
  document.querySelector("#global-score").textContent =
    `${number(baseline.summary.global_success_percent, 1)}%`;
  document.querySelector("#deep-score").textContent =
    `${number(baseline.summary.deep_route_success_percent, 1)}%`;
  document.querySelector("#join-key").textContent = data.telemetry.join_key;
}

function metric(label, value, tone = "") {
  const item = document.createElement("div");
  if (tone) {
    item.className = tone;
  }
  const name = document.createElement("span");
  name.textContent = label;
  const result = document.createElement("strong");
  result.textContent = value;
  item.append(name, result);
  return item;
}

function renderStrategies(data) {
  const grid = document.querySelector("#strategy-grid");
  grid.replaceChildren();

  for (const strategy of data.strategies) {
    const card = document.createElement("article");
    card.className = `strategy-card strategy-${strategy.id}`;

    const header = document.createElement("header");
    const titleWrap = document.createElement("div");
    const label = document.createElement("span");
    label.textContent = strategy.label;
    const title = document.createElement("h3");
    title.textContent = strategy.name;
    titleWrap.append(label, title);
    const verdict = document.createElement("b");
    verdict.textContent = strategy.verdict;
    header.append(titleWrap, verdict);

    const description = document.createElement("p");
    description.textContent = strategy.description;

    const metrics = document.createElement("div");
    metrics.className = "card-metrics";
    metrics.append(
      metric("global success", `${number(strategy.summary.global_success_percent, 1)}%`),
      metric("deep success", `${number(strategy.summary.deep_route_success_percent, 1)}%`),
      metric(
        "deep clue coverage",
        `${number(strategy.summary.minimum_deep_context_coverage_percent)}%`,
        strategy.summary.minimum_deep_context_coverage_percent < 100 ? "metric-alert" : "",
      ),
      metric(
        "rejected",
        number(strategy.summary.total_rejections),
        strategy.summary.total_rejections > 0 ? "metric-alert" : "",
      ),
      metric("peak on wire", bytes(strategy.summary.peak_hop_header_bytes)),
      metric("members dropped", compact(strategy.summary.total_dropped_members)),
    );

    card.append(header, description, metrics);
    grid.append(card);
  }
}

function svgElement(name, attributes = {}) {
  const element = document.createElementNS("http://www.w3.org/2000/svg", name);
  for (const [key, value] of Object.entries(attributes)) {
    element.setAttribute(key, String(value));
  }
  return element;
}

function drawChart(data) {
  const metricName = metricSelect.value;
  const config = metricConfig[metricName];
  const svg = document.querySelector("#timeline-chart");
  const width = 1000;
  const height = 390;
  const margin = { top: 28, right: 28, bottom: 48, left: 76 };
  const plotWidth = width - margin.left - margin.right;
  const plotHeight = height - margin.top - margin.bottom;
  const allValues = data.strategies.flatMap((strategy) =>
    strategy.timeline.map((point) => point[metricName]),
  );
  let minimum = Math.min(...allValues, 0);
  let maximum = Math.max(...allValues);
  if (maximum === minimum) {
    maximum = minimum + 1;
  }
  const padding = (maximum - minimum) * 0.08;
  maximum += padding;
  if (minimum !== 0) {
    minimum = Math.max(0, minimum - padding);
  }

  const x = (second) =>
    margin.left + (second / Math.max(1, data.parameters.duration_seconds - 1)) * plotWidth;
  const y = (value) =>
    margin.top + plotHeight - ((value - minimum) / (maximum - minimum)) * plotHeight;

  svg.replaceChildren();
  svg.setAttribute("viewBox", `0 0 ${width} ${height}`);

  for (let index = 0; index <= 4; index += 1) {
    const value = minimum + ((maximum - minimum) * index) / 4;
    const gridY = y(value);
    svg.append(
      svgElement("line", {
        x1: margin.left,
        y1: gridY,
        x2: width - margin.right,
        y2: gridY,
        class: "grid-line",
      }),
    );
    const label = svgElement("text", {
      x: margin.left - 14,
      y: gridY + 4,
      class: "axis-label",
      "text-anchor": "end",
    });
    label.textContent = config.format(value);
    svg.append(label);
  }

  for (let index = 0; index <= 3; index += 1) {
    const second = Math.round((data.parameters.duration_seconds - 1) * index / 3);
    const label = svgElement("text", {
      x: x(second),
      y: height - 16,
      class: "axis-label",
      "text-anchor": index === 0 ? "start" : index === 3 ? "end" : "middle",
    });
    label.textContent = `${second}s`;
    svg.append(label);
  }

  const limitMetric = new Set([
    "peak_hop_header_bytes",
    "theoretical_deep_header_bytes",
    "weighted_header_bytes",
  ]);
  if (limitMetric.has(metricName)) {
    const limit = data.parameters.proxy_header_limit_bytes;
    if (limit >= minimum && limit <= maximum) {
      const limitLine = svgElement("line", {
        x1: margin.left,
        y1: y(limit),
        x2: width - margin.right,
        y2: y(limit),
        class: "limit-line",
      });
      svg.append(limitLine);
    }
  }

  for (const strategy of data.strategies) {
    const points = strategy.timeline
      .map((point) => `${x(point.second)},${y(point[metricName])}`)
      .join(" ");
    svg.append(
      svgElement("polyline", {
        points,
        fill: "none",
        stroke: strategy.color,
        "stroke-width": 4,
        "stroke-linejoin": "round",
        "stroke-linecap": "round",
        class: "strategy-line",
      }),
    );
  }

  document.querySelector("#chart-title").textContent = config.title;
  const legend = document.querySelector("#chart-legend");
  legend.replaceChildren();
  for (const strategy of data.strategies) {
    const item = document.createElement("span");
    const swatch = document.createElement("i");
    swatch.setAttribute("data-strategy", strategy.id);
    item.append(swatch, strategy.name);
    legend.append(item);
  }
}

function render(data) {
  state.data = data;
  renderScores(data);
  renderRoutes(data);
  renderStrategies(data);
  drawChart(data);
}

async function simulate() {
  const request = ++state.request;
  setStatus("repacking context…", "loading");
  try {
    const response = await fetch(`/api/simulate?${queryString()}`, {
      headers: { Accept: "application/json" },
    });
    if (!response.ok) {
      throw new Error(`model returned ${response.status}`);
    }
    const data = await response.json();
    if (request !== state.request) {
      return;
    }
    render(data);
    setStatus("jq model updated", "ready");
  } catch (error) {
    if (request === state.request) {
      setStatus("model unavailable", "error");
    }
  }
}

let timer;
for (const control of controls) {
  control.addEventListener("input", () => {
    updateOutputs();
    clearTimeout(timer);
    timer = setTimeout(simulate, 120);
  });
}

metricSelect.addEventListener("change", () => {
  if (state.data) {
    drawChart(state.data);
  }
});

updateOutputs();
simulate();
