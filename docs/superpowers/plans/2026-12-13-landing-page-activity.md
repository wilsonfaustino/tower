# Landing page Activity and Recap Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let visitors open Activity and Recap inside the hero preview of the landing page, with sample data, and point the page at v1.0.0.

**Architecture:** A pure ES module (`page/activity-data.js`) holds the sample history, the report and the Recap text; Node tests pin it to the spec values. A second module (`page/activity.js`) renders the Activity and Recap screens inside the existing `#panel` and owns focus, Escape and Copy. `page/page.js` becomes a module that imports it and hands over the hooks it needs (close the settings popover, the queue nodes).

**Tech Stack:** Static HTML, CSS, vanilla JS modules (no build, no dependencies). Tests: Node 20+ `node --test`. Served by GitHub Pages from `page/` (`.github/workflows/pages.yml`).

**Spec:** `docs/superpowers/specs/2026-12-13-landing-page-activity-design.md`. Reference mockup: `docs/superpowers/specs/2026-12-13-landing-page-activity-mock.html` (port its generator, strings and CSS; do not copy its queue, heading or menu bar).

## Global Constraints

- No third-party requests, no chart library, no new dependency. Icons go in the existing inline sprite in `page/index.html` as `<symbol id="i-...">`.
- Sample clock frozen at Friday, Dec 11, 2026, 5:42 PM local time. Rows store day offsets, so the time zone cannot move a row.
- Default state: "7 days", "PRs merged", no bar selected.
- Totals: Today 1/3/3/1, 7 days 8/10/14/4, 30 days 32/30/52/16 (merged, opened, reviewed, done).
- Ranges: Today "Dec 11" vs "Dec 10"; 7 days "Dec 5–11" vs "Nov 28 – Dec 4"; 30 days "Nov 12 – Dec 11" vs "Oct 13 – Nov 11".
- Copy rules: sentence case, straight quotes in source text, no em dashes, no emojis, active voice.
- Switch screens at once, also under reduced motion. No URL change, no page scroll change.
- Hero lead (owner decision): "Tower brings GitHub pull requests, Jira tickets and CircleCI pipelines to your Mac in one queue, sorted by urgency. Open Activity to see what you finished and copy a Recap."
- No fourth feature chapter.

## Review Focus

1. A visitor in a time zone far from the author's (Tokyo, Los Angeles) sees the same ranges, bars and Recap. Test: Task 1 runs the suite under `TZ=Asia/Tokyo` and `TZ=America/Los_Angeles`.
2. Escape with the settings popover open closes only the popover, and the preview stays on its screen. Test: Task 2 browser check step.
3. Copy, then a period change within two seconds: the label goes back to "Copy" at once and no old "Copied" shows later. Test: Task 3 browser check step.
4. Clipboard denied (Safari over plain HTTP, or a denied permission): "Copy" stays, the alert says "Select the text and copy it manually.", and the Recap text is focused and selected. Test: Task 3 step that stubs `navigator.clipboard.writeText` to reject.
5. Phone width 320px: no horizontal page scroll, metrics in a two-by-two grid, all seven week bars tappable. Test: Task 5 width check.

---

### Task 1: Sample history, report and Recap text

**Files:**
- Create: `page/activity-data.js`
- Test: `tests/page/activity-data.test.mjs` (outside `page/` so it does not deploy)

**Interfaces:**
- Produces (all named exports of `page/activity-data.js`):
  - `PERIODS = [1, 7, 30]` (days; 1 is Today)
  - `METRICS = [{ key: "merged", label: "PRs merged", listTitle: "Merged PRs", noun: "PRs merged" }, { key: "opened", label: "PRs opened", listTitle: "Opened PRs", noun: "PRs opened" }, { key: "reviewed", label: "PRs reviewed", listTitle: "Reviewed PRs", noun: "PRs reviewed" }, { key: "done", label: "Tickets done", listTitle: "Completed tickets", noun: "tickets done" }]`
  - `activityReport(period: number, metricIndex: number, slot: number | null) -> { range: string, previousRange: string, totals: number[4], currentTotal: number, previousTotal: number, bars: { label: string, detail: string, current: number, previous: number }[], scale: { top: number, step: number }, items: { title: string, meta: string, when: string }[] }`
  - `recapText(period: number) -> string`
  - `bucketWord(period: number) -> "four hours" | "day" | "five days"`

- [ ] **Step 1: Write the failing tests**

```js
import { test } from "node:test";
import assert from "node:assert/strict";
import { activityReport, recapText } from "../../page/activity-data.js";

test("totals and ranges match the spec for each period", () => {
  const expected = {
    1: [[1, 3, 3, 1], "Dec 11", "Dec 10"],
    7: [[8, 10, 14, 4], "Dec 5–11", "Nov 28 – Dec 4"],
    30: [[32, 30, 52, 16], "Nov 12 – Dec 11", "Oct 13 – Nov 11"],
  };
  for (const [period, [totals, range, previousRange]] of Object.entries(expected)) {
    const report = activityReport(Number(period), 0, null);
    assert.deepEqual(report.totals, totals);
    assert.equal(report.range, range);
    assert.equal(report.previousRange, previousRange);
  }
});

test("week bars run Sat to Fri with the spec counts", () => {
  const report = activityReport(7, 0, null);
  assert.deepEqual(report.bars.map(bar => bar.label), ["Sat", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri"]);
  assert.deepEqual(report.bars.map(bar => bar.current), [0, 0, 1, 2, 1, 3, 1]);
  assert.deepEqual(report.bars.map(bar => bar.previous), [0, 0, 2, 1, 2, 0, 1]);
});

test("today has six four-hour slots and the month six five-day slots", () => {
  assert.deepEqual(activityReport(1, 0, null).bars.map(bar => bar.label), ["12a", "4a", "8a", "12p", "4p", "8p"]);
  assert.equal(activityReport(30, 0, null).bars.length, 6);
});

test("a selected slot filters current items only", () => {
  assert.equal(activityReport(7, 0, 5).items.length, 3);
  assert.equal(activityReport(7, 0, 0).items.length, 0);
  assert.deepEqual(activityReport(7, 0, 5).totals, [8, 10, 14, 4]);
});

test("merged rows with a branch key show the key in the meta", () => {
  const metas = activityReport(7, 0, null).items.map(item => item.meta);
  assert.ok(metas.some(meta => meta.includes("web #311") && meta.includes("DEMO-148")));
});

test("the default recap matches the spec text", () => {
  assert.equal(recapText(7), [
    "Dec 5–11 · My activity",
    "8 PRs merged · 10 PRs opened",
    "14 PRs reviewed · 4 tickets done",
    "",
    "Completed work",
    "• Add CSV export to the audit log (web #311, DEMO-148)",
    "• Retry webhooks after rate limits (api #310, DEMO-147)",
    "• Cache project settings locally (desktop #309)",
    "• Fix timezone in weekly reports (reports #308)",
    "• Add search to the team picker (web #307, DEMO-146)",
    "• Skip unchanged builds (infra #306)",
    "• Show failed invoice details (billing #305)",
    "• Simplify the sign-in flow (accounts #304)",
    "• Check invoice email delivery (DEMO-145)",
  ].join("\n"));
});

test("today's recap uses singular forms", () => {
  const lines = recapText(1).split("\n");
  assert.equal(lines[1], "1 PR merged · 3 PRs opened");
  assert.equal(lines[2], "3 PRs reviewed · 1 ticket done");
});
```

- [ ] **Step 2: Run the tests to see them fail**

Run: `node --test tests/page/`
Expected: FAIL, cannot find module `page/activity-data.js`.

- [ ] **Step 3: Implement `page/activity-data.js`**

Port the mock's `weekly`, `examples`, `verbs`, `areas`, `repos` arrays, its row generator, `linked` pairing (merge rows 0, 1, 4 pair with tickets DEMO-148, DEMO-147, DEMO-146 when inside the period), grouping, scale (`high = max(2, peaks)`, `step = ceil(high / 4)`, `top = ceil(high / step) * step`) and Recap assembly, as named functions with descriptive names. Dates come from `new Date(2026, 11, 11 - dayOffset)` and `Intl.DateTimeFormat("en-US", ...)`; never from `Date.now()`. Ranges in one month print "Dec 5–11", across months "Nov 28 – Dec 4" (en dash, as in the spec). Item `when`: Today shows the time ("4:15 PM"), other periods the date ("Dec 10"). Recap sorts work newest first (merge time for pairs, completion time for lone tickets).

If a spec value cannot come from the mock generator, stop and report the mismatch; do not hand-edit numbers.

- [ ] **Step 4: Run the tests in three time zones**

Run: `node --test tests/page/ && TZ=Asia/Tokyo node --test tests/page/ && TZ=America/Los_Angeles node --test tests/page/`
Expected: all PASS three times.

- [ ] **Step 5: Commit**

```bash
git add page/activity-data.js tests/page/activity-data.test.mjs
git commit -m "feat(page): add Activity sample history and Recap text"
```

### Task 2: Activity screen in the hero preview

**Files:**
- Create: `page/activity.js`
- Modify: `page/page.js` (becomes a module; imports and starts Activity)
- Modify: `page/index.html` (Activity button in `.panel-header` before `#refresh`; `<div id="activity-view" hidden>` and `<div id="recap-view" hidden>` inside `#panel`; `<p id="activity-status" class="visually-hidden" aria-live="polite">`; sprite symbols `i-chart-bar`, `i-calendar`, `i-caret-left`, `i-clipboard-text`; `<script type="module" src="page.js">` replaces the `defer` tag)
- Modify: `page/style.css` (activity styles ported from the mock, using the page tokens `--surface`, `--edge`, `--secondary` and the panel focus ring)

**Interfaces:**
- Consumes: Task 1 exports.
- Produces: `startActivity({ panel: HTMLElement, queueNodes: HTMLElement[], closeSettings: () => void, cab: HTMLButtonElement }) -> { isOpen: () => boolean }` from `page/activity.js`. `queueNodes` are the header controls, `.tabs`, `.scroll-list`, `.pinned` and `.legend` that hide while Activity shows.

- [ ] **Step 1: Make `page.js` a module and wire `startActivity`**

`showSettings` and `cab` stay in `page.js`; pass `closeSettings: () => showSettings(false)`. The existing settings Escape handler keeps priority: Activity's Escape handler returns early when `byId("settings").ariaExpanded === "true"`.

- [ ] **Step 2: Build the Activity screen per spec sections 2 to 6**

Header: "Queue" back button, centered "Activity", "Recap" button. Period row: calendar, range, `role="group" aria-label="Period"` with Today / 7 days / 30 days (`aria-pressed`). Metrics: `aria-label="Activity type"`, four buttons with tabular totals, name `"{count} {metric label}"`. Legend: two swatches "{range} · {count}". Plot: `aria-label="{listTitle} per {bucketWord}"`, one button per pair, name "{detail} · {current} {noun} · {previous} previously", `aria-pressed`. List: heading `listTitle` (plus " · {detail}" when filtered) with "{n} items"/"1 item" or "Show all"; region `aria-label="Activity items"`; empty text "No {noun} in this interval.". Rules from the spec: a different period clears the bar and keeps the metric; a different metric clears the bar; the same period or metric does nothing; list scroll resets on filter changes; period and metric stay until reload.

- [ ] **Step 3: Focus, Escape and status**

Entering Activity calls `closeSettings()`, focuses "Queue". Back restores focus to the Activity button. "Show all" returns focus to the pair that was selected. Escape inside `#panel`: Recap to Activity, filtered to all items, Activity to queue. `#activity-status` text: "{listTitle}, {range}, {n} items" / "Queue". The `#cab` toggle hides and restores the current screen and keeps its focus rule.

- [ ] **Step 4: Browser check**

Run: `python3 -m http.server 8099 -d page` and open `http://localhost:8099/`.
Expected:
- Activity opens on 7 days, PRs merged, 8; Thu bar lists 3 items; Sat lists "No PRs merged in this interval."
- Queue tab, filter, groups and Consolidated survive a round trip.
- With the settings popover open, Escape closes only the popover (Review Focus 2).
- DevTools Network after load and all actions: only `localhost:8099` requests.

- [ ] **Step 5: Commit**

```bash
git add page/activity.js page/page.js page/index.html page/style.css
git commit -m "feat(page): open Activity from the hero preview"
```

### Task 3: Recap screen and Copy

**Files:**
- Modify: `page/activity.js`, `page/style.css`

**Interfaces:**
- Consumes: `recapText(period)` (Task 1), the views from Task 2.

- [ ] **Step 1: Build Recap per spec section 7**

Header: "Activity" back button, centered "Recap", "Copy". Same period row. Text in `<pre>`-like wrapping block, selectable, `role="region" aria-label="Recap text" tabindex="0"`. Entering Recap focuses "Activity"; back restores metric, bar and list scroll unless the period changed.

- [ ] **Step 2: Copy**

`navigator.clipboard.writeText(text)`. Success: "Copied" for 2000 ms, a repeat resets the timer, a period or screen change cancels it. Failure: keep "Copy", alert "Select the text and copy it manually." (`role="alert"`), focus and select the text. Never read the clipboard.

- [ ] **Step 3: Browser check**

Expected:
- Copy then paste in a text editor gives exactly `recapText(7)`.
- Copy, then switch to 30 days within 2 s: label is "Copy" at once and stays (Review Focus 3).
- In the console run `navigator.clipboard.writeText = () => Promise.reject(new Error("denied"))`, then Copy: alert text shows, the Recap text is selected (Review Focus 4).

- [ ] **Step 4: Commit**

```bash
git add page/activity.js page/style.css
git commit -m "feat(page): add Recap with Copy to the preview"
```

### Task 4: Page copy, release links and README

**Files:**
- Modify: `page/index.html` (hero lead, release label and both ZIP links, FAQ, "Sample data" menu bar label)
- Modify: `README.md` ("Next steps")

- [ ] **Step 1: Apply the copy**

- Hero lead: the Global Constraints sentence, exact.
- Release label: `v1.0.0`, link `https://github.com/wilsonfaustino/tower/releases/tag/v1.0.0`. Both "Download for Mac" links: `https://github.com/wilsonfaustino/tower/releases/download/v1.0.0/Tower-1.0.0.zip`.
- FAQ after "Where do drafts and running builds go?": the spec's "What goes into a Recap?" question and answer, exact.
- "Sample data": small label at the left of `.menubar`, `aria-hidden` not set (it is real text), outside the Recap text.
- README "Next steps": remove "Release Activity and Recap so you can compare PR and ticket counts and copy a summary of completed work." and renumber.

- [ ] **Step 2: Verify**

Run: `grep -n 'v0\.8\.0\|0\.8\.0' page/index.html; grep -n 'Release Activity' README.md`
Expected: no output.

- [ ] **Step 3: Commit**

```bash
git add page/index.html README.md
git commit -m "docs(page): point the page at v1.0.0 and explain Recap"
```

### Task 5: Small screens and reduced motion

**Files:**
- Modify: `page/style.css`

- [ ] **Step 1: Apply spec "Keyboard, speech and small screens" layout rules**

At `max-width: 400px`: metrics `grid-template-columns: 1fr 1fr`, 44px min height; picker may wrap below the date; calendar icon hides first; legend entries wrap as units; panel body scrolls when fewer than two rows fit.

- [ ] **Step 2: Browser check at 320, 390, 768, 1024 and 1440px, and with reduced motion on**

Expected: no horizontal page scroll at 320px (Review Focus 5); seven week bars tappable; screens switch with no animation under reduced motion; the panel entrance animation does not replay on screen changes.

- [ ] **Step 3: Run the data tests again**

Run: `node --test tests/page/`
Expected: PASS.

- [ ] **Step 4: Commit**

```bash
git add page/style.css
git commit -m "fix(page): fit Activity on phone widths"
```

## Unresolved questions

- Add `node --test tests/page/` to CI (`ci.yml` or `pages.yml`)? The plan does not, to keep the PR on the page.
