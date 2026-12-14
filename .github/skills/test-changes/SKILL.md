---
name: test-changes
description: Identify and run the tests relevant to a repository change, then report passed, failed, and unrun tests.
---

# Testing Repository Changes

Use this skill after a code change when you need to choose and run appropriate tests. It applies to implementation, test, configuration, and documentation changes.

## Procedure

1. Inspect the changed files and identify the behavior or area affected. Find candidate tests under `.specs/` by following the code's module, feature, and call relationships; do not assume a test filename maps directly to a source filename. Tests use the `*.spec.lua` convention.
2. Run the most relevant focused test or tests first. In VS Code, use **Busted this file** for a selected spec. From the project root on Windows, the equivalent is:

   ```text
   busted.bat "--lpath=__tests/?.lua;__tests/wow_api/?.lua" -v .specs\path\to\relevant.spec.lua
   ```

   For a different operating system or shell, follow the corresponding documented command in `.github/copilot-instructions.md` and `.vscode/tasks.json`.
3. Run the complete Busted suite before finishing, even if focused tests passed or the change is not Lua. Use the VS Code **Busted All** task, or the documented full-suite command:

   ```text
   busted -f .busted --lpath="__tests/?.lua;__tests/wow_api/?.lua" -Xoutput --color --no-coverage
   ```

   The command requires Busted and the project test dependencies to be installed. Do not treat a focused test as a substitute for the full suite.
4. Report the exact commands or tasks used, which tests passed, which failed, and which were not run. If a command cannot start or testing is blocked by a missing dependency or environment issue, report that as unrun with the reason; never describe it as passing. For changes with no meaningful focused test, say so and still run the full suite.
