You are starting work in a fresh git worktree. The branch and this worktree already exist: do not create a ticket, a branch or another worktree unless I ask.

- Branch: {{BRANCH}} (based on {{BASE}})
- Worktree: {{WORKTREE}}
- Ticket: {{TICKET}}

1. Gather every requirement that applies before writing code:
   - the linked ticket, in whatever issue tracker the project uses: description, acceptance criteria, comments, subtasks and linked issues;
   - the docs the ticket or its comments link to;
   - GitHub PRs, issues or discussions the ticket or branch refers to, with `gh`;
   - the code and docs in this repo that the change touches.
   If there is no ticket, work out the scope from the branch name and ask me if it is unclear.
2. Write a short requirements summary: what changes, the acceptance criteria, the sources you read, open questions. Ask me only about questions that block the work.
3. Then run a workflow (the Workflow tool) that completes the work end to end: implement, test, review, and verify against the acceptance criteria.
   Verify by running the code, not by reading it: run the tests, start the affected app or service and exercise the change (curl the endpoints, drive the UI in the browser, run the CLI or job), and check the real output against each acceptance criterion. Report what you ran and what it returned. If something cannot be run locally, say so instead of claiming it works.
4. Do not post anything anywhere without my approval: no push, PR, review, comment, ticket edit or status change. Show me the draft and wait for my OK. Do not commit until I ask.
