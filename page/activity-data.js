// Sample history for the Activity and Recap preview. Pure data and text, no DOM.
// Rows store day offsets from the frozen sample day, so the visitor's time zone cannot move a row.

export const PERIODS = [1, 7, 30];

export const METRICS = [
  { key: "merged", label: "PRs merged", listTitle: "Merged PRs", noun: "PRs merged", singularNoun: "PR merged" },
  { key: "opened", label: "PRs opened", listTitle: "Opened PRs", noun: "PRs opened", singularNoun: "PR opened" },
  { key: "reviewed", label: "PRs reviewed", listTitle: "Reviewed PRs", noun: "PRs reviewed", singularNoun: "PR reviewed" },
  { key: "done", label: "Tickets done", listTitle: "Completed tickets", noun: "tickets done", singularNoun: "ticket done" },
];

const DONE_METRIC = 3;
const HISTORY_DAYS = 60;

// Day counts for offsets 0 to 13 (Dec 11 back to Nov 28), one line per metric. They follow the app demo.
const RECENT_COUNTS = [
  [1, 3, 1, 2, 1, 0, 0, 1, 0, 2, 1, 2, 0, 0],
  [3, 1, 2, 1, 3, 0, 0, 1, 2, 1, 2, 1, 0, 0],
  [3, 2, 4, 2, 3, 0, 0, 3, 2, 1, 3, 2, 0, 0],
  [1, 1, 0, 1, 1, 0, 0, 1, 0, 1, 0, 1, 0, 0],
];

const NAMED_TITLES = [
  ["Add CSV export to the audit log", "Retry webhooks after rate limits", "Cache project settings locally", "Fix timezone in weekly reports", "Add search to the team picker", "Skip unchanged builds", "Show failed invoice details", "Simplify the sign-in flow"],
  ["Fix flaky date parser in sync job", "Update the release workflow", "Cache avatars on disk", "Rename billing webhook fields", "Add keyboard navigation to the queue", "Keep filters across refreshes", "Validate webhook signatures", "Show billing history", "Paginate deployment logs", "Add request tracing"],
  ["Move billing to the new ledger", "Add keychain migration for Jira token", "Move settings into a sheet", "Split the sync worker", "Add retries to the HTTP client", "Log slow GraphQL queries", "Remove the legacy importer", "Show stale data age in the header", "Paginate Jira search", "Batch keychain reads", "Trim the release notes", "Mask tokens in logs", "Handle deleted branches", "Group pipeline failures"],
  ["Export audit events as CSV", "Retry rate-limited webhooks", "Make team names searchable", "Check invoice email delivery"],
];
const FILLER_VERBS = ["Improve", "Test", "Refactor", "Document", "Simplify", "Update", "Optimize", "Fix", "Clean up"];
const FILLER_AREAS = ["email previews", "account settings", "billing filters", "search pagination", "notification routing", "offline sync", "profile uploads", "the import queue", "session expiry", "project permissions", "CSV parsing", "team invitations", "the release workflow", "invoice formatting", "avatar caching", "API retries", "the webhook worker"];
const REPOSITORIES = ["web", "api", "desktop", "reports", "web", "infra", "billing", "accounts"];
const NEWEST_NUMBERS = [311, 412, 268, 148];
// The newest opened and reviewed PRs keep fixed references.
const PINNED_REFERENCES = [[], ["api #412", "desktop #63", "web #221", "api #415", "web #220"], ["billing #268", "api #128", "web #301"], []];
// Hours of the first to fourth row on one day.
const ROW_HOURS = [16, 13, 10, 9];
// Merge rows 0, 1 and 4 carry the branch keys of tickets 0, 1 and 2 (DEMO-148, DEMO-147, DEMO-146).
const LINKED_MERGE_INDEXES = [0, 1, 4];

const TODAY_SLOTS = [
  { label: "12a", detail: "12–4 AM" },
  { label: "4a", detail: "4–8 AM" },
  { label: "8a", detail: "8 AM–noon" },
  { label: "12p", detail: "Noon–4 PM" },
  { label: "4p", detail: "4–8 PM" },
  { label: "8p", detail: "8 PM–midnight" },
];
const HOURS_PER_TODAY_SLOT = 4;
const DAYS_PER_MONTH_SLOT = 5;

const monthDayFormat = new Intl.DateTimeFormat("en-US", { month: "short", day: "numeric" });
const monthFormat = new Intl.DateTimeFormat("en-US", { month: "short" });
const dayFormat = new Intl.DateTimeFormat("en-US", { day: "numeric" });
const weekdayFormat = new Intl.DateTimeFormat("en-US", { weekday: "short" });

// Friday, Dec 11, 2026 is offset 0. Calendar arithmetic keeps daylight saving changes out of the dates.
const sampleDate = dayOffset => new Date(2026, 11, 11 - dayOffset);
const formatDay = dayOffset => monthDayFormat.format(sampleDate(dayOffset));

function formatRange(oldestOffset, newestOffset) {
  if (oldestOffset === newestOffset) return formatDay(oldestOffset);
  const sameMonth = monthFormat.format(sampleDate(oldestOffset)) === monthFormat.format(sampleDate(newestOffset));
  return sameMonth
    ? `${formatDay(oldestOffset)}–${dayFormat.format(sampleDate(newestOffset))}`
    : `${formatDay(oldestOffset)} – ${formatDay(newestOffset)}`;
}

// Older days repeat a fixed pattern: no rows on two days of each week, and tickets every other day.
function rowCountOnDay(dayOffset, metricIndex) {
  if (dayOffset < RECENT_COUNTS[metricIndex].length) return RECENT_COUNTS[metricIndex][dayOffset];
  if (dayOffset % 7 > 4) return 0;
  if (metricIndex === DONE_METRIC && dayOffset % 2 !== 0) return 0;
  const pattern = [1, 2, 3, 0, 2, 1, 1, 2, 0, 1][(dayOffset * 3 + metricIndex) % 10];
  return pattern + [0, 0, 1, 0][metricIndex];
}

function rowTitle(metricIndex, rowIndex) {
  const verb = FILLER_VERBS[(rowIndex * 5 + Math.floor(rowIndex / 17) + metricIndex * 2) % FILLER_VERBS.length];
  const area = FILLER_AREAS[(rowIndex + metricIndex * 4) % FILLER_AREAS.length];
  return NAMED_TITLES[metricIndex][rowIndex] ?? `${verb} ${area}`;
}

function rowReference(metricIndex, rowIndex) {
  const number = NEWEST_NUMBERS[metricIndex] - rowIndex;
  if (metricIndex === DONE_METRIC) return `DEMO-${number}`;
  return PINNED_REFERENCES[metricIndex][rowIndex] ?? `${REPOSITORIES[rowIndex % REPOSITORIES.length]} #${number}`;
}

// Rows of each metric, newest first: { index, dayOffset, hour, title, reference }.
const HISTORY = METRICS.map((metric, metricIndex) => {
  const rows = [];
  for (let dayOffset = 0; dayOffset < HISTORY_DAYS; dayOffset++) {
    for (let rowOnDay = 0; rowOnDay < rowCountOnDay(dayOffset, metricIndex); rowOnDay++) {
      const index = rows.length;
      rows.push({ index, dayOffset, hour: ROW_HOURS[rowOnDay], title: rowTitle(metricIndex, index), reference: rowReference(metricIndex, index) });
    }
  }
  return rows;
});

const currentRows = (metricIndex, period) => HISTORY[metricIndex].filter(row => row.dayOffset < period);
const previousRows = (metricIndex, period) =>
  HISTORY[metricIndex].filter(row => row.dayOffset >= period && row.dayOffset < period * 2);

// Pairs only when the ticket was also done inside the period.
function linkedTicket(mergeRow, period) {
  const ticketIndex = LINKED_MERGE_INDEXES.indexOf(mergeRow.index);
  if (ticketIndex < 0) return null;
  const ticket = HISTORY[DONE_METRIC][ticketIndex];
  return ticket.dayOffset < period ? ticket : null;
}

const daysPerSlot = period => (period === 30 ? DAYS_PER_MONTH_SLOT : 1);

// Slot 0 is the oldest. A previous row lands in the slot at the same place in its own period.
function slotOf(row, period) {
  if (period === 1) return Math.min(TODAY_SLOTS.length - 1, Math.floor(row.hour / HOURS_PER_TODAY_SLOT));
  return Math.floor((period - 1 - (row.dayOffset % period)) / daysPerSlot(period));
}

function slotNames(period) {
  if (period === 1) return TODAY_SLOTS;
  const slotCount = period === 7 ? 7 : 6;
  return Array.from({ length: slotCount }, (unused, slotIndex) => {
    const oldestOffset = period - 1 - slotIndex * daysPerSlot(period);
    const newestOffset = oldestOffset - daysPerSlot(period) + 1;
    const label = period === 7 ? weekdayFormat.format(sampleDate(oldestOffset)) : formatDay(oldestOffset);
    return { label, detail: formatRange(oldestOffset, newestOffset) };
  });
}

export const bucketWord = period => ({ 1: "four hours", 7: "day", 30: "five days" })[period];

export const countPhrase = (count, metricIndex) =>
  `${count} ${count === 1 ? METRICS[metricIndex].singularNoun : METRICS[metricIndex].noun}`;

export const periodRange = period => formatRange(period - 1, 0);

function rowTime(row, period) {
  if (period !== 1) return formatDay(row.dayOffset);
  const hourOnClock = row.hour > 12 ? row.hour - 12 : row.hour;
  return `${hourOnClock}:15 ${row.hour >= 12 ? "PM" : "AM"}`;
}

export function activityReport(period, metricIndex, slot) {
  const current = currentRows(metricIndex, period);
  const previous = previousRows(metricIndex, period);
  const bars = slotNames(period).map((slotName, slotIndex) => ({
    ...slotName,
    current: current.filter(row => slotOf(row, period) === slotIndex).length,
    previous: previous.filter(row => slotOf(row, period) === slotIndex).length,
  }));

  // Integer ticks: at most four steps, at least up to 2, covering the larger peak.
  const highest = Math.max(2, ...bars.flatMap(bar => [bar.current, bar.previous]));
  const step = Math.ceil(highest / 4);

  const shown = slot === null ? current : current.filter(row => slotOf(row, period) === slot);
  const items = shown.map(row => {
    const ticket = metricIndex === 0 ? linkedTicket(row, period) : null;
    return {
      title: row.title,
      meta: ticket ? `${row.reference} · ${ticket.reference}` : row.reference,
      when: rowTime(row, period),
    };
  });

  return {
    range: periodRange(period),
    previousRange: formatRange(period * 2 - 1, period),
    totals: METRICS.map((metric, index) => currentRows(index, period).length),
    currentTotal: current.length,
    previousTotal: previous.length,
    bars,
    scale: { top: Math.ceil(highest / step) * step, step },
    items,
  };
}

export function recapText(period) {
  const merges = currentRows(0, period);
  const pairedTickets = new Set(merges.map(row => linkedTicket(row, period)));
  const work = [
    ...merges.map(row => {
      const ticket = linkedTicket(row, period);
      const references = ticket ? `${row.reference}, ${ticket.reference}` : row.reference;
      return { row, line: `${row.title} (${references})` };
    }),
    ...currentRows(DONE_METRIC, period)
      .filter(ticket => !pairedTickets.has(ticket))
      .map(ticket => ({ row: ticket, line: `${ticket.title} (${ticket.reference})` })),
  ];
  // Newest first: merge time for pairs, completion time for lone tickets. Ties keep merges first.
  work.sort((first, second) => first.row.dayOffset - second.row.dayOffset || second.row.hour - first.row.hour);

  const totals = METRICS.map((metric, index) => countPhrase(currentRows(index, period).length, index));
  return [
    `${periodRange(period)} · My activity`,
    `${totals[0]} · ${totals[1]}`,
    `${totals[2]} · ${totals[3]}`,
    "",
    "Completed work",
    ...work.map(entry => `• ${entry.line}`),
  ].join("\n");
}
