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
