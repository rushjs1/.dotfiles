---
name: simplification
description: Review the current diff for opportunities to ship less code without losing behavior or useful test coverage.
---

Now do a pass through this diff and look for any simplification opportunities result in net less code. We want to avoid over-defensive validations that are already asserted ahead of time or result in acceptable errors downstream. We want to avoid overly generalized functions or small one-time use helpers. We want to avoid tests that are redundant or not valuable enough. There may be none, if so, just say so.
