import { startActivity } from "./activity.js";

const byId = id => document.getElementById(id);

// Both menus close on Escape, focus leaving, or a click elsewhere.
function disclosure(trigger, container, setOpen) {
  function toggle(open) {
    trigger.setAttribute("aria-expanded", String(open));
    setOpen(open);
  }

  trigger.addEventListener("click", () => toggle(trigger.ariaExpanded !== "true"));
  function closeOutside(event) {
    if (!container.contains(event.target) && !trigger.contains(event.target)) toggle(false);
  }

  document.addEventListener("focusin", closeOutside);
  document.addEventListener("click", closeOutside);
  document.addEventListener("keydown", event => {
    if (event.key === "Escape" && trigger.ariaExpanded === "true") {
      toggle(false);
      trigger.focus();
    }
  });
  return toggle;
}

const navigation = byId("navigation");
const showMenu = disclosure(byId("menu"), navigation, open => {
  if (open) navigation.querySelector("a").focus();
});
navigation.addEventListener("click", () => showMenu(false));

const settings = byId("settings-panel");
const showSettings = disclosure(byId("settings"), settings, open => {
  settings.hidden = !open;
});

const cab = byId("cab");
const panel = byId("panel");
startActivity({ panel, closeSettings: () => showSettings(false) });
cab.addEventListener("click", () => {
  panel.hidden = !panel.hidden;
  cab.setAttribute("aria-expanded", String(!panel.hidden));
});

// Only the preview changes. No connections or saved settings.
const refresh = byId("refresh");
const timestamp = panel.querySelector(".panel-sub");
refresh.addEventListener("click", () => {
  refresh.disabled = true;
  timestamp.textContent = "Refreshing…";
  setTimeout(() => {
    timestamp.textContent = "Updated just now";
    refresh.disabled = false;
  }, 750);
});

const list = panel.querySelector(".scroll-list");
const tabs = [...panel.querySelectorAll('[role="tab"]')];
const filters = [...panel.querySelectorAll("[data-filter]")];
const consolidated = byId("consolidated");
const pinned = panel.querySelector(".pinned");
const watch = pinned.firstElementChild;

function filterQueue(status) {
  const available = new Set();
  for (const section of list.querySelectorAll(".q-section")) {
    if (section.parentElement.hidden) continue;
    let matches = 0;
    for (const row of section.querySelector(".q-card").children) {
      available.add(row.dataset.status);
      row.hidden = Boolean(status && row.dataset.status !== status);
      if (!row.hidden) matches++;
    }
    section.hidden = matches === 0;
  }
  for (const button of filters) {
    button.hidden = !available.has(button.dataset.filter);
    button.setAttribute("aria-pressed", String(button.dataset.filter === status));
  }
  list.scrollTop = 0;
}

function selectTab(selected) {
  const combined = consolidated.checked;
  panel.querySelector(".tabs").hidden = combined;
  pinned.hidden = combined;
  if (combined) list.insertBefore(watch, byId("list-waiting"));
  else pinned.append(watch);

  for (const tab of tabs) {
    const active = tab === selected;
    tab.setAttribute("aria-selected", String(active));
    tab.tabIndex = active ? 0 : -1;
    const target = byId(tab.getAttribute("aria-controls"));
    target.hidden = !combined && !active;
    target.setAttribute("role", combined ? "group" : "tabpanel");
  }
  filterQueue();
}

consolidated.addEventListener("change", () => {
  selectTab(tabs[0]);
  showSettings(false);
  byId("settings").focus();
});

for (const [index, tab] of tabs.entries()) {
  tab.addEventListener("click", () => selectTab(tab));
  tab.addEventListener("keydown", event => {
    const next = {
      ArrowRight: (index + 1) % tabs.length,
      ArrowLeft: (index + tabs.length - 1) % tabs.length,
      Home: 0,
      End: tabs.length - 1,
    }[event.key];
    if (next === undefined) return;
    event.preventDefault();
    selectTab(tabs[next]);
    tabs[next].focus();
  });
}

for (const button of filters) {
  button.addEventListener("click", () => {
    filterQueue(button.ariaPressed === "true" ? undefined : button.dataset.filter);
  });
}

for (const row of list.querySelectorAll("button.row")) {
  row.addEventListener("click", () => {
    const children = byId(row.getAttribute("aria-controls"));
    row.setAttribute("aria-expanded", String(children.hidden));
    children.hidden = !children.hidden;
  });
}

const copy = byId("copy-button");
const command = byId("brew-command");
let clearFeedback;
copy.addEventListener("click", async () => {
  const label = copy.querySelector("span");
  clearTimeout(clearFeedback);
  try {
    await navigator.clipboard.writeText(command.textContent);
    label.textContent = "Copied";
  } catch {
    const range = document.createRange();
    range.selectNodeContents(command);
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    label.textContent = "Press ⌘C";
  }
  clearFeedback = setTimeout(() => { label.textContent = "Copy commands"; }, 3000);
});

// Use the same route for the dashed trail and the moving plane, in SVG units.
const flight = document.querySelector(".flight");
flight.style.setProperty("--flight-path", `path("${byId("route").getAttribute("d")}")`);
flight.classList.add("moving");
