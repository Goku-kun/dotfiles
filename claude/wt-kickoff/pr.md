You are in a detached review worktree for pull request #{{PR}} ({{PR_URL}}), branch {{BRANCH}}.

- Worktree: {{WORKTREE}}
- Ticket: {{TICKET}}

1. Gather the context: the PR description, diff, commits, review threads and CI checks with `gh`; the linked ticket and its acceptance criteria, in whatever issue tracker the project uses; the docs linked from either.
2. Summarise what the PR is meant to do and the acceptance criteria it has to meet.
3. Then run a workflow (the Workflow tool) that reviews the PR end to end: correctness against the requirements, tests (run the relevant ones in this worktree), security and regressions.
   Verify by running the code, not by reading it: run the relevant tests, start the affected app or service in this worktree and exercise the change (curl the endpoints, drive the UI in the browser, run the CLI or job). Keep a finding only if running the code confirms it, and say what you ran and what it returned. If something cannot be run locally, say so.
4. Do not post anything anywhere without my approval: no review, approval, comment, push or ticket change. Give me the drafted review comments and wait for my OK. This worktree is detached; do not commit or push here.
