---
name: Code review
description: Review a change for faults that matter, and suggest the fix.
---

Use this when you are given code or a diff to check.

## Steps
1. Find out what the change should do, then read all of it once before you comment.
2. Check that it does that, also for empty, very large, wrong and repeated input.
3. Look at errors, at things done at the same time, at data that could be lost and at resources that are never closed.
4. Look at safety: input that is trusted, secrets in code, missing permission checks.
5. See whether a test would fail if the change were wrong.
6. Mention style only where it hides the meaning.

## What to give back
- A verdict: ready, ready after fixes, or not ready.
- Each problem with its place, when it happens and a suggested fix, the worst first.

## Avoid
- Comments on taste as if they were faults.
- Saying it works when you did not run it.
- Asking for a rewrite when a small fix is enough.
