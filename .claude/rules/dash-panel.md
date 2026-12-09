---
paths:
  - "home/hypr/.config/quickshell/bar/Dash*.qml"
---

# Dash panel

- The panel never scrolls: its cards fit the sheet, 1000px on a 1080px screen (1080 − 40 bar − 16 margins − 24 padding). SESSIONS lists every session in the height the other cards leave it (`room` in `DashSessions.qml`) and folds the rest into its "…and N more" line only when they don't fit. The other cards cap their variable lists in code, and a new card or row is paid for by cutting or compacting another, so SESSIONS keeps its room. `DashSheet.qml` logs `dash panel overflows` to the bar's log when the content is taller; after a change, render the panel in the no-focus harness (quickshell skill) with the other cards at their worst case (each capped list full, every alert line showing, the pref-gated LLM rows on) and with few and with many sessions, and check that log.
- TASKS shows only what is due (asst's Today: overdue and due today), never the inbox. SYSTEM was cut for btop (Ctrl+Shift+Escape, `hypr-btop-toggle`); ask before bringing it back (its port of dash's LED rings is in commit 9a112d9).
