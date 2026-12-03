---
name: api
description: Make an inline API, naming, and documentation pass over a Go diff, as if it were about to become public developer documentation.
---

# API and documentation

Review the entire diff and make improvements inline. Treat the changed API and its documentation as something an external Go developer could rely on.

- Check new and changed names for packages, types, methods, functions, fields, and variables. Use idiomatic Go, including conventional initialisms and concise names that read naturally with the package name. Update related references when renaming.
- Write Go doc comments for new or changed exported declarations where needed. Start with the declaration's name. Explain what callers should know about behavior, inputs, results, and errors without restating the implementation. Add an example only if it makes usage clearer.
- Use plain language. Avoid em dashes, excessive semicolons, and unnecessary jargon. Keep useful existing context.

Keep the pass within the changed surface. Flag compatibility implications instead of silently expanding the scope. Format and run relevant checks after editing.
