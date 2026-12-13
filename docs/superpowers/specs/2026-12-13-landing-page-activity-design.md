# Tower 1.0.0 landing page design

## Let visitors try a weekly update

Keep the queue open on arrival. A visitor can answer "What did I finish this week?" inside the same panel that shows what needs attention. Keep the three pinned chapters and their timing. A fourth chapter would repeat the hero interaction and extend the scroll through the queue tutorial. Give Recap a permanent explanation in Common questions so readers who skip the demo can still find it.

The adjacent HTML mock isolates the panel flow. Its heading, instruction, "Sample data" subtitle, simplified two-tab queue and decorative menu bar belong only to the mock. Keep the site's existing interactive queue, sky, menu bar, navigation, headline, install actions, requirements, privacy copy and footer.

## Page copy

- Change "v0.8.0" to "v1.0.0" and use "What's new" in the existing release link. Point it at the matching GitHub tag. Both "Download for Mac" links use the v1.0.0 release and Tower-1.0.0.zip.
- Keep the current hero lead and add one sentence: "Tower brings GitHub pull requests, Jira tickets and CircleCI pipelines to your Mac in one queue, sorted by urgency. Open Activity to see what you finished and copy a Recap." Keep the original line width. Let it wrap naturally. (Owner decision: the original first sentence stays.)
- Insert "What goes into a Recap?" after "Where do drafts and running builds go?" Answer with "Choose Today, 7 days or 30 days. Tower counts pull requests you merged, opened and reviewed, plus Jira tickets you finished. Completed work lists merged pull requests and finished tickets together when the title or branch contains the ticket key. Copy the text into your team update. A plus sign means Tower found only some results. Recap says \"at least\" for those counts and marks missing sources as unavailable."
- No other marketing copy changes. Keep the existing group name "Interactive Tower preview with demo data". Add "Sample data" as a small persistent label in the preview menu bar on the left, opposite the existing controls. Keep it visible on all screens, outside the copied text.

## One panel, three screens

Use the current panel dimensions, dark surface, system type, inset rules, focus ring and local sprite. Use the mock for spacing and hierarchy. Keep the menu bar stationary. Replace the contents in place without changing the URL, page height or page scroll. Hide inactive screens from layout and assistive technology. No autoplay, tour, modal, separate chart library or network requests. Switch immediately, including under reduced motion. Suppress the existing panel entrance animation on internal changes.

1. In both Split and Consolidated, put the chart icon and visible "Activity" before Refresh and Settings. Close any popover on entry. Preserve queue tab, filters, groups, settings, refresh state and list scroll. Queue refresh never changes the sample history. The menu bar toggle hides and restores the current screen. Return focus to the toggle when hiding. Reload resets the preview.
2. Activity has "Queue" with a back chevron, centered "Activity", then a clipboard icon and "Recap". Start on "7 days", "PRs merged", all items. Queue clears the bar and restores the queue. Remember period and metric until reload.
3. Below the header, show a calendar and range at left and "Today", "7 days", "30 days" at right. Use this same row on Recap. A different period clears the bar, keeps the metric and resets list and summary scroll. Selecting the current period or metric does nothing.
4. Show four equal buttons with tabular totals above "PRs merged", "PRs opened", "PRs reviewed", "Tickets done". A different metric clears the bar and resets list scroll. Outline and tint the selected button. Never change the totals when filtering.
5. Place two swatches with "{range} · {count}" above the plot, current first. Draw paired bars oldest first, blue current on the left, gray previous on the right. Use one zero baseline, faint horizontal rules and integer ticks covering the larger peak. Today uses six four-hour slots labeled "12a", "4a", "8a", "12p", "4p", "8p". The week uses abbreviated weekdays. The month uses six five-day groups labeled by start date. Compare corresponding slots in the immediately preceding equal period. Each pair and its label form one target, including zero heights. Hover or focus highlights the column and exposes its full spoken label. Select either bar to filter current items only. Outline the selected column and bold its label. Select it again or press "Show all" to clear. Another pair replaces the filter.
6. Use "Merged PRs", "Opened PRs", "Reviewed PRs" or "Completed tickets" above the scrolling list. Show "1 item" or "{n} items" at right. For a selection append " · {interval}" to the heading and replace the count with "Show all". Reset list scroll on filter changes. Rows show an icon, title, reference, linked key when present and date or time, newest first. Keep them read-only. Show "No {metric} in this interval." for zero results, using "tickets done" for the fourth metric. Keep Show all available.
7. Recap has "Activity" with a back chevron, centered "Recap" and "Copy". Always use the full selected period. Returning restores the metric, bar and list position unless the period changed. Show selectable, wrapping plain text in a scrollable inset. Copy writes exactly that text on explicit activation. After success show "Copied" for two seconds, then "Copy". Repeat resets the timer. Cancel stale feedback on period or screen changes. If clipboard access fails, keep "Copy", announce "Select the text and copy it manually.", focus the text and select it. Allow retry. Never read the clipboard.

## Sample history and exact text

Freeze the sample clock at Friday, Dec 11, 2026, 5:42 PM local time. Use the adjacent mock's rows, titles, references and deterministic 60-day generator as the fixture. It follows the app demo's recent counts. Store day offsets so time zones cannot shift a row. All sources have complete data. Keep partial and unavailable states in the FAQ only. No live credentials, storage, random counts or simulated failures.

| Period | Current | Previous | Merged | Opened | Reviewed | Done |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| Today | Dec 11 | Dec 10 | 1 | 3 | 3 | 1 |
| 7 days | Dec 5–11 | Nov 28 – Dec 4 | 8 | 10 | 14 | 4 |
| 30 days | Nov 12 – Dec 11 | Oct 13 – Nov 11 | 32 | 30 | 52 | 16 |

Default bars run Sat through Fri. Current counts are 0, 0, 1, 2, 1, 3, 1. Previous counts are 0, 0, 2, 1, 2, 0, 1. Thursday reveals three merges. Saturday demonstrates zero. Model branch keys DEMO-148, DEMO-147 and DEMO-146 on merge rows 0, 1 and 4 respectively. Pair only within the selected period. Keep DEMO-145 separate. Sort by merge time for pairs and completion time for standalone tickets. Use the mock's exact row strings and dates for all periods.

Default clipboard text follows. Substitute the range, counts and work lines for other periods. Use "1 PR merged", "1 PR opened", "1 PR reviewed" and "1 ticket done" for singular counts.

```text
Dec 5–11 · My activity
8 PRs merged · 10 PRs opened
14 PRs reviewed · 4 tickets done

Completed work
• Add CSV export to the audit log (web #311, DEMO-148)
• Retry webhooks after rate limits (api #310, DEMO-147)
• Cache project settings locally (desktop #309)
• Fix timezone in weekly reports (reports #308)
• Add search to the team picker (web #307, DEMO-146)
• Skip unchanged builds (infra #306)
• Show failed invoice details (billing #305)
• Simplify the sign-in flow (accounts #304)
• Check invoice email delivery (DEMO-145)
```

## Keyboard, speech and small screens

Use native buttons with visible names, decorative icons hidden, and pressed states for period, metric and bar. Tab and Shift+Tab follow visual order. Enter and Space activate. Keep existing queue tab arrows scoped to queue tabs. Focus Queue on entry and Activity on entering Recap. Back restores the invoking button. Keep focus on changed controls and Copy. Show all returns focus to the previously selected pair. Escape within the preview closes a popover first, then steps back one action per press from Recap to Activity, from a filtered chart to all items, then to Queue. Preserve normal page shortcuts elsewhere.

Name groups "Period", "Activity type" and "{list title} per four hours", "{list title} per day" or "{list title} per five days". Name metrics "{count} {metric}". Name pairs "{interval} · {count} {metric} · {previous count} previously". Use full interval dates or time spans and singular forms where appropriate. Hide duplicate visual axes from speech. Label focusable scrolling regions "Activity items" and "Recap text". Use one persistent polite status for "{list title}, {range}, {n} items", "Recap, {range}", "Queue" and "Copied". Use "1 item" for one. Announce failures as alerts. Avoid reading the entire list on changes.

At 400 CSS pixels or less, use a two-by-two metric grid, allow the picker below the date, hide the calendar before removing any words and keep seven equal hit areas. Aim for 44px touch heights. Let legend entries wrap as units. Wrap Recap text and preserve selectable references. Keep full row titles accessible when visually truncated. At short heights or zoom, let the panel body scroll if fewer than two rows fit. Keep back actions reachable and avoid horizontal scrolling at 320px.

## Owner decisions (2026-12-13)

- No fourth feature chapter.
- Hero lead: keep the current sentence and add the Activity sentence.
- Build the full spec, including Escape steps, focus return, clipboard failure and announcements.
- Date ranges keep the mock format ("Dec 5–11"). The page shows sample data only.
- The same PR changes the release label and both download links to v1.0.0 and removes the shipped release item from the README "Next steps".

## Approaches

- **Chosen: Activity inside the hero preview.** Visitors try it in the panel they already use, with no extra scroll.
- **Rejected: a fourth feature chapter.** It repeats the hero interaction and makes the pinned chapters longer.
- **Rejected: a separate Activity section with its own panel.** It duplicates the preview and its demo data.

## Implementation handoff

The implementer owns markup, data representation, local icon selection, responsive breakpoints, clipboard API integration, release URLs and regression tests. Check both queue modes, a zero slot, a filtered Recap, period changes inside Recap, clipboard denial, focus restoration, reduced motion and phone widths. Verify that page load and all demo actions contact only the site's origin. Keep existing download and setup links as explicit navigation.
