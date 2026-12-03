---
name: incremental-commits
description: Split requested work into a stack of meaningful, independently reviewable Git commits, rather than one large or many tiny commits.
---

# Incremental commits

Inspect the diff, staged changes, and recent commit history. Break the requested work into commits that build on one another. Give each commit one coherent, reviewable purpose. Order prerequisites before the changes that depend on them, and keep tests with the behavior they cover.

Avoid both a single mega commit and tiny commits that are easier to understand together. Keep each intermediate commit buildable and testable where practical. Follow the repository's commit-message conventions and leave unrelated work untouched. Do not rewrite published history or push unless separately requested.

After committing, summarize the commits in order and say what you verified.
