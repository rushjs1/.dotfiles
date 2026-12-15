# Visual evidence for code reviews

During a local `/code-review` or `/review`, inspect the diff first. If it changes
user-facing web UI, including styling alone, invoke the `capture-annotations`
skill for the same review target even when there are no findings. If the Skill
tool is unavailable, follow `~/.claude/skills/capture-annotations/SKILL.md`.

Keep the usual review format. Include the local gallery and editor links in
the terminal and link each visual finding to its annotated PNG. Keep local
paths and screenshots out of posted comments. If capture is blocked, finish
the review and state what prevented capture.
