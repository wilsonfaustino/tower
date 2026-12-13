import { METRICS, PERIODS, activityReport, bucketWord, countPhrase, periodRange, recapText } from "./activity-data.js";

const ROW_ICONS = ["i-git-merge", "i-git-pull-request", "i-chat-text", "i-check-square"];
const COPIED_LABEL_MS = 2000;

const icon = symbol => `<svg class="ph" aria-hidden="true"><use href="#${symbol}"/></svg>`;
const itemCount = count => (count === 1 ? "1 item" : `${count} items`);

// Each action maps the state to the next one. Returning the same state means "do nothing".
const ACTIONS = {
  "open-activity": state => ({ ...state, view: "activity" }),
  queue: state => ({ ...state, view: "queue", slot: null }),
  recap: state => ({ ...state, view: "recap" }),
  "back-to-activity": state => ({ ...state, view: "activity" }),
  "show-all": state => ({ ...state, slot: null }),
  period: (state, period) => (period === state.period ? state : { ...state, period, slot: null }),
  metric: (state, metricIndex) => (metricIndex === state.metricIndex ? state : { ...state, metricIndex, slot: null }),
  bar: (state, slot) => ({ ...state, slot: state.slot === slot ? null : slot }),
};

// Escape takes the first step that applies, one per press.
const BACK_STEPS = [
  { appliesTo: state => state.view === "recap", action: "back-to-activity" },
  { appliesTo: state => state.slot !== null, action: "show-all" },
  { appliesTo: state => state.view === "activity", action: "queue" },
];

// The control that gets focus after an action. Actions not listed keep focus on the control they changed.
const FOCUS_AFTER = { "open-activity": "queue", queue: "open-activity", recap: "back-to-activity", "back-to-activity": "recap" };

function screenHeader(backAction, backLabel, title, trailingButton) {
  return `<div class="screen-header">
    <button type="button" data-action="${backAction}">${icon("i-caret-left")}${backLabel}</button>
    <strong>${title}</strong>
    ${trailingButton}
  </div>`;
}

function periodRow(state) {
  const periodButtons = PERIODS.map(period => {
    const name = period === 1 ? "Today" : `${period} days`;
    return `<button type="button" data-action="period-${period}" aria-pressed="${period === state.period}">${name}</button>`;
  });
  return `<div class="period-row">
    <span class="period-range">${icon("i-calendar")}${periodRange(state.period)}</span>
    <div class="period-picker" role="group" aria-label="Period">${periodButtons.join("")}</div>
  </div>`;
}

function activityMarkup(state) {
  const report = activityReport(state.period, state.metricIndex, state.slot);
  const metric = METRICS[state.metricIndex];

  const metricButtons = METRICS.map((each, index) =>
    `<button type="button" data-action="metric-${index}" aria-pressed="${index === state.metricIndex}"><b>${report.totals[index]}</b> ${each.label}</button>`);

  const tickCount = report.scale.top / report.scale.step + 1;
  const ticks = Array.from({ length: tickCount }, (unused, tickIndex) => {
    const value = tickIndex * report.scale.step;
    return `<span style="bottom:${(value / report.scale.top) * 100}%"><b>${value}</b></span>`;
  });
  const barHeight = count => `<i style="height:${(count / report.scale.top) * 100}%"></i>`;
  const pairs = report.bars.map((bar, slotIndex) => {
    const name = `${bar.detail} · ${countPhrase(bar.current, state.metricIndex)} · ${bar.previous} previously`;
    return `<button type="button" class="plot-pair" data-action="bar-${slotIndex}" aria-pressed="${state.slot === slotIndex}" aria-label="${name}" title="${name}">${barHeight(bar.current)}${barHeight(bar.previous)}<span>${bar.label}</span></button>`;
  });

  const filtered = state.slot !== null;
  const heading = filtered ? `${metric.listTitle} · ${report.bars[state.slot].detail}` : metric.listTitle;
  const headingEnd = filtered
    ? `<button type="button" data-action="show-all">Show all</button>`
    : `<span>${itemCount(report.items.length)}</span>`;
  const rows = report.items.map(item => `<li class="activity-item">${icon(ROW_ICONS[state.metricIndex])}
      <span class="item-text"><span class="item-title" title="${item.title}">${item.title}</span><span class="item-meta">${item.meta}</span></span>
      <span class="item-when">${item.when}</span></li>`);
  const listBody = rows.length
    ? `<ul>${rows.join("")}</ul>`
    : `<p class="activity-empty">No ${metric.noun} in this interval.</p>`;

  const recapButton = `<button type="button" data-action="recap">${icon("i-clipboard-text")}Recap</button>`;
  return `${screenHeader("queue", "Queue", "Activity", recapButton)}
    ${periodRow(state)}
    <div class="metrics" role="group" aria-label="Activity type">${metricButtons.join("")}</div>
    <div class="chart-key"><span><i></i>${report.range} <b>· ${report.currentTotal}</b></span><span><i></i>${report.previousRange} <b>· ${report.previousTotal}</b></span></div>
    <div class="plot" role="group" aria-label="${metric.listTitle} per ${bucketWord(state.period)}">
      <div class="plot-axis" aria-hidden="true">${ticks.join("")}</div>
      ${pairs.join("")}
    </div>
    <div class="list-heading">${heading}${headingEnd}</div>
    <div class="activity-list" role="region" aria-label="Activity items" tabindex="0">${listBody}</div>`;
}

// The text goes in with textContent after render, so it stays plain text.
function recapMarkup(state) {
  return `${screenHeader("back-to-activity", "Activity", "Recap", `<button type="button" data-action="copy">Copy</button>`)}
    ${periodRow(state)}
    <p class="copy-failure" role="alert"></p>
    <div class="recap-text" role="region" aria-label="Recap text" tabindex="0"></div>`;
}

function statusText(state) {
  if (state.view === "queue") return "Queue";
  if (state.view === "recap") return `Recap, ${periodRange(state.period)}`;
  const report = activityReport(state.period, state.metricIndex, state.slot);
  return `${METRICS[state.metricIndex].listTitle}, ${report.range}, ${itemCount(report.items.length)}`;
}

export function startActivity({ panel, closeSettings }) {
  const activityView = panel.querySelector("#activity-view");
  const recapView = panel.querySelector("#recap-view");
  const status = panel.querySelector("#activity-status");
  const queueList = panel.querySelector(".scroll-list");
  let state = { view: "queue", period: 7, metricIndex: 0, slot: null };
  let savedListScroll = 0;
  // Not every browser keeps the scroll offset of a box hidden with display: none.
  let savedQueueScroll = 0;
  // A copy that finishes after a render belongs to a screen that is gone, so it shows nothing.
  let renderCount = 0;
  let copiedTimer;

  function render() {
    renderCount++;
    clearTimeout(copiedTimer);
    panel.dataset.screen = state.view;
    activityView.hidden = state.view !== "activity";
    recapView.hidden = state.view !== "recap";
    activityView.innerHTML = state.view === "activity" ? activityMarkup(state) : "";
    recapView.innerHTML = state.view === "recap" ? recapMarkup(state) : "";
    if (state.view === "recap") recapView.querySelector(".recap-text").textContent = recapText(state.period);
  }

  async function copyRecap() {
    clearTimeout(copiedTimer);
    const copyRender = renderCount;
    const copyButton = recapView.querySelector('[data-action="copy"]');
    const failure = recapView.querySelector(".copy-failure");
    const recapRegion = recapView.querySelector(".recap-text");
    failure.textContent = "";
    try {
      await navigator.clipboard.writeText(recapRegion.textContent);
      if (copyRender !== renderCount) return;
      copyButton.textContent = "Copied";
      status.textContent = "Copied";
      copiedTimer = setTimeout(() => { copyButton.textContent = "Copy"; }, COPIED_LABEL_MS);
    } catch {
      if (copyRender !== renderCount) return;
      copyButton.textContent = "Copy";
      failure.textContent = "Select the text and copy it manually.";
      recapRegion.focus({ preventScroll: true });
      getSelection().selectAllChildren(recapRegion);
    }
  }

  function run(actionKey) {
    if (actionKey === "copy") return copyRecap();
    const [, name, value] = actionKey.match(/^(.+?)(?:-(\d+))?$/);
    const previous = state;
    state = ACTIONS[name](state, Number(value));
    if (state === previous) return;

    if (name === "open-activity") {
      closeSettings();
      savedQueueScroll = queueList.scrollTop;
    }
    if (name === "recap") savedListScroll = activityView.querySelector(".activity-list").scrollTop;
    if (name === "period") savedListScroll = 0;
    render();
    if (name === "back-to-activity") activityView.querySelector(".activity-list").scrollTop = savedListScroll;
    if (name === "queue") queueList.scrollTop = savedQueueScroll;
    const focusKey = name === "show-all" ? `bar-${previous.slot}` : FOCUS_AFTER[name] ?? actionKey;
    panel.querySelector(`[data-action="${focusKey}"]`).focus({ preventScroll: true });
    status.textContent = statusText(state);
  }

  panel.addEventListener("click", event => {
    const control = event.target.closest("[data-action]");
    if (control) run(control.dataset.action);
  });

  panel.addEventListener("keydown", event => {
    // The settings popover closes first, through its own handler.
    if (event.key !== "Escape" || panel.querySelector("#settings").ariaExpanded === "true") return;
    const step = BACK_STEPS.find(each => each.appliesTo(state));
    if (step) run(step.action);
  });
}
