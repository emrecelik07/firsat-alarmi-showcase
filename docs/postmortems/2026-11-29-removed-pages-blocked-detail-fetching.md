# Postmortem: three removed pages held back 27 others

**Found and fixed:** 29 November 2026 · **Severity:** low, delayed content, no outage

## Summary

The worker reads the list of items from each source and then opens the page of every new item to store its full text. For one
source, three items had been taken off the site and their pages returned 404. The worker counted those as three failures in a
row, took the source for unreachable and gave up on it for that scan. The other 27 items had to wait.

## Impact

- 27 listed items had a title and a link to the original page, but no text.
- On that day 281 items were open: 197 had their text, 78 had not been tried yet and 6 had come back empty. The 27 are part of
  the 78; the rest had other causes.
- The list itself, the daily scans and the other sources were not affected.

## Timeline

| When | What |
| --- | --- |
| 20 November | Fetching of item pages goes live, with a limit of 3 failures in a row per source |
| 29 November | A diagnostic report on the server shows 27 untried items for one source |
| 29 November, 13:54 | The fix is merged to `main` |
| 30 November | The counts from the report become visible on the admin screen |

## Root cause

The limit exists so that the worker leaves a site alone when it refuses requests or its pages have changed. It treated every
error the same way. But a 404 or 410 says something about one item, not about the site.

Items that had disappeared from the source's list were also not placed behind the current ones, so they could use up the three
attempts first.

## Detection

By hand, with a report that counts filled, untried and empty items per source. No alert fired: a source counts as healthy when
its list can be read, and problems with item pages are only noted in the scan's error field.

## Fix

- 404 and 410 now mean "this item is gone". They are recorded, but do not count as failures.
- Items seen in the latest list are fetched first.
- A test covers a source with three removed and three current items.

## Action items

| Action | Status |
| --- | --- |
| Treat 404 and 410 as "item gone" instead of a failure | Done, 29 November 2026 |
| Fetch items from the latest list first | Done, 29 November 2026 |
| Add a test with removed and current items in one source | Done, 29 November 2026 |
| Show filled, untried and empty counts per source on the admin screen | Done, 30 November 2026 |
| Alert when the number of waiting items passes a threshold | **Open.** The threshold is not chosen yet |

## What is not known

- **How long the items waited.** Failed pages were not retried for 7 days, so according to the code the next scan would have
  moved on to the remaining items. That makes it a delay of about one scan, repeated whenever three more items disappeared. The
  affected scans were not looked up at the time.
- **The numbers after the fix.** The issue was closed as resolved, but no second count was written down.
