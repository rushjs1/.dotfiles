---
name: simplification
description: Review the current diff for opportunities to ship less code without losing behavior or useful test coverage.
---

# Simplification

Make a pass through the diff for changes that leave less code overall. Read enough of the surrounding code to tell which guarantees already hold before the changed code runs.

- Remove defensive validation when the same condition is enforced earlier, or when the existing downstream error is acceptable. Keep checks that protect a real boundary or a promised error contract.
- Narrow abstractions to the cases actually used. Inline small one-off helpers when that makes the call site easier to read.
- Remove tests that duplicate useful coverage or don't catch a meaningful regression. Keep the clearest test for each distinct behavior.

Make only changes that reduce code without changing intended behavior. Recheck the affected behavior after edits. If there is nothing worth simplifying, say so.
