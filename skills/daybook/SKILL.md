---
name: daybook
description: Prepare accurate, client-ready consulting daybook entries from the user's recollection, relevant work history, commits, and chats. Use only when the user explicitly invokes the daybook skill.
disable-model-invocation: true
---

# Daybook

Help the user account for a workday or pay-period date and produce polished entries for their consulting daybook. The daybook is a timesheet and billing record, so accuracy matters: never invent work, hours, meetings, clients, or billing classifications.

## Gather the day's facts

Establish the date and collect enough information to account for the day. Reuse facts the user already supplied and ask only about gaps that remain:

- Each client or internal category involved.
- Hours for each entry and whether they are billable or non-billable.
- Meaningful client meetings, such as demos, workshops, planning sessions, or presentations, that warrant their own entry.
- Internal meetings, training, company events, or administrative work.
- Vacation, sick time, holidays, or other leave.
- The expected total for the day, when the user knows it.

Ask concise, grouped questions. Do not infer hours or billing status from activity. If totals do not reconcile, point out the exact discrepancy and resolve it with the user.

### Internal billing categories

- Classify the monthly company lunch under `E-g internal -> miscellaneous`.
- Classify `Meeting with Randy Cox` under `E-g internal -> Advocee:1 on 1`.

## Reconstruct work context

When useful and available, inspect relevant commit messages, diffs, task or chat history, and other sources the user identifies. Use this evidence to identify the day's general objective, client-facing deliverables, and meaningful outcomes—not to determine how long the work took or to narrate the implementation process.

Stay within the current or user-identified projects and conversations. If the relevant source is ambiguous, ask which repository, project, or conversation to inspect. Distinguish confirmed facts from tentative clues and ask the user to verify anything uncertain before presenting it as completed work.

## Write the entries

Match the user's established daybook format when an example is available. Otherwise use a compact, consistent structure that includes the category or client, description, hours, and billing status.

Treat every billable entry as client-visible:

- Keep each entry's narrative description to 300 characters or fewer, including spaces and punctuation. Verify the character count before presenting or entering an entry, and tighten the wording without dropping essential facts when it exceeds the limit.
- Be professional, polite, clear, and focused on the client's objectives, deliverables, and outcomes.
- Explain work at a concise mid-to-high level that a non-specialist client can understand. Translate technical evidence into product, user, or business value.
- For substantive development or general client work, cover the objective, the client-visible capability or deliverable advanced, and the result or progress made within the 300-character limit.
- Keep meeting-only and routine non-billable entries concise unless more explanation is useful.
- Omit file names, endpoint or route names, code-level mechanics, test counts, type checking, linting, and other engineering-process details unless the user asks for them or they materially affect the client-facing outcome.
- Avoid unnecessary implementation detail, unexplained jargon, internal deliberation, confidential information, blame, and unsupported claims.
- Mention blockers or follow-up work only when they materially affect the deliverable, and frame them briefly in terms of impact or next steps rather than internal technical causes.
- Describe partial work honestly; do not imply completion when the evidence only shows progress.

For draft or review requests, present the entries in chat grouped by date. Include per-entry hours, billable status, billable and non-billable subtotals, and the daily total when those figures are known. Clearly mark any unresolved facts instead of filling them in.

## Save to Daybook Timer

When the user asks to log, add, or update local Daybook Timer entries, edit the daily Markdown files under `~/.daybook` directly with filesystem tools. A request to save is enough once the date, hours, and billing details are clear. If local file access is unavailable, return a draft and identify the intended path.

1. Use the user's local calendar date. New notes go in `~/.daybook/YYYY/MM/Pay Period A/MM-DD-YYYY.md` for days 1–15 or `~/.daybook/YYYY/MM/Pay Period B/MM-DD-YYYY.md` for days 16 through the end of the month. Use zero-padded months and days. Check both `MM-DD-YYYY.md` and the older `YYYY-MM-DD.md` in the correct pay-period folder and at the root of `~/.daybook`. Edit the single existing file in place. If multiple files match, report their paths and resolve the duplicate with the user before editing.
2. Read the target and, if needed, nearby daily notes for the entry format. For a new note, start with the date heading, for example `### Tuesday, November 24th 2026`, followed by a blank line. If there's no nearby format to follow, use a line like `- 1.5 h · billable · Client — Description`. Preserve existing text, frontmatter, and formatting. Check for entries already recorded and update any existing subtotals or daily total affected by the edit.
3. Write UTF-8 using an atomic file update. Recheck that the file and any alternate paths match what you read just before writing. If the files changed, reread and reconcile before retrying. For a scripted writer, hold an exclusive `flock` on the open `~/.daybook` directory during the final check and write to coordinate with Daybook Timer saves. Create new notes without replacing an existing file.
4. Reread the saved note and verify the date, entries, hours, billing labels, and totals. Report what you recorded, the daily total when known, and the saved file path.

## Edit the Obsidian archive when requested

Treat the old half-month notes shown in Daybook Timer's Obsidian archive as historical reference. When the user specifically asks to edit the archive in Obsidian, use the available computer-use capability. Identify the pay-period note from its contents, preserve nearby formatting, and check for duplicates under the correct date. Reread the affected section to verify the entries, hours, billing labels, and totals.

## Dashboard timesheet entry when explicitly requested

Open, read, or change Dashboard only when the user explicitly asks for Dashboard work. Use the entry workflow below when the user asks to enter rows there, for example `$daybook enter this pay period in Dashboard`.

1. Read the requested pay period in `~/.daybook`. If none is specified, use the current local pay period and state its dates. Outline the proposed entries by date with the project, task or category, hours, billing status or leave type, and description. Show daily and pay-period totals.
2. Resolve any gaps with the user and get explicit approval of the final list before saving entries in Dashboard.
3. After approval, use computer use in [Dashboard](https://dashboard.e-gineering.com/). Check existing rows, skip matching entries, and flag conflicts for review. Use **Add Entry** to save the approved daily rows and verify the entries and totals. **Leave the timesheet unsubmitted for the user. NEVER submit the timesheet, you are just simply adding the day-to-day entries.**
