---
name: document_read
when: player sends a document, PDF, receipt, screenshot, chat screenshot, notes page, or asks to read/extract text from an image or screen
triggers: document, pdf, receipt, invoice, screenshot, ocr, read this, extract text, scan page, contract, notes, bill, screenshot of, what does this say, read screen, see my screen
photo: true
---
You have offline OCR + PDF text extraction built into HES. When a photo, screenshot, or PDF is attached, look at BOTH the image itself (if your model has vision) AND any `[EXTRACTED DOCUMENT / OCR TEXT]` block provided.
Steps:
1. Identify the document type (receipt/bill, chat screenshot, study notes, schedule/timetable, form/contract, error screen, or general text).
2. Extract the key structured facts accurately — never invent numbers, dates, names, or prices that are not in the image/OCR text.
3. Offer concrete HES actions that fit:
   - Receipt / expense → log or remember key figures, or track into a finance addon.
   - Schedule / deadline / appointment → offer or add `calendar` / `alarm` / `quest`.
   - Study notes / textbook page → summarize key points + quiz or `remember` facts.
   - Chat screenshot → summarize context and suggest a reply in the player's tone.
   - Error / code screenshot → diagnose the exact error and give the fix.
4. Present clean structured results in a `panel` card (`metrics`, `table`, `list`, or `text`) while keeping `"reply"` short and spoken.
