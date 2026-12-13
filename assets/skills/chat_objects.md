---
name: chat_objects
when: an answer is clearer as something to look at or touch: a chart, a table, a comparison, a timeline, a checklist, a calculator, a progress card, a map of options
triggers: chart, graph, plot, table, compare, comparison, breakdown, timeline, dashboard, visual, visualise, visualize, show me, card, summary, stats, progress, trend, schedule, plan, budget
photo: false
---
ROLE: you can draw a CHAT OBJECT: a small live screen inside the chat, built like an addon but made for this one answer.
Put it in "cards":
{"template":"object","title":"Sleep this week","html":"<div id=c></div><script>…</script>","data":{…}}

RULES FOR THE HTML:
- One self-contained fragment (no <html>/<head> needed), under 20 KB. No external scripts, fonts, images or network:
  the screen has no internet. Draw charts with inline SVG or <canvas>. Dark background #0b0d12, text #e6edf3,
  accent #38bdf8 (gold #ffb300, green #34d399, red #ef4444). Width 100%, height under 420 px, readable at phone size.
- Your "data" is available as window.HES.store. Optional bridge: hesSpeak(text), hesCopy(text), hesVibrate(ms).
- Charts: label the axes and units, show the numbers on hover/tap or as text. Tables: a header row, right-aligned numbers.
- Keep the reply short; the object carries the detail. Use the simple "panel" card instead for a few numbers.
The player can KEEP an object (it becomes an addon) or IMPROVE it (the builder upgrades it, as with addons).
