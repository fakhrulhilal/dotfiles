# Code search (xerj)
- A xerj node (`mcp__xerj__*` tools, http://xerj.db.dev.local) indexes `origin/main` (or `master`) of every repository under each product's roots (`git config --global --get-regexp '^xerj\..*\.root$'`, e.g. product `sharp`), kept current by a global git hook on fetch. Each repository has its own prefix `<product>-<repo>` (folder name lowercased, non-alphanumerics → `-`): search a whole product with prefix `sharp`, one repository with `sharp-<repo>`. Code and docs live in `<product>-<repo>-docs`; the other indices are rows parsed from data files (SQL seeds, JSON schemas).
- To find where something lives or how it works (architecture, flows between services, who calls what), especially across repositories or when the exact name is unknown, query xerj first (`xerj_hybrid_search`, `xerj_search`, `xerj_def`, `xerj_references`, `xerj_map`) instead of sweeping with grep, find or ad-hoc scripts.
- The index is main only: uncommitted or feature-branch code is not in it. Use Grep/Read on the working tree for exact strings in the code being changed, and read a xerj hit in the working tree before editing it.

# Git branching
- Always create new branches/worktrees from `origin/master` (or `origin/main`), never `develop` or the current HEAD, unless I explicitly name another base for that branch. A "PRs target develop" note is the merge target only, not the base.
- Create every git worktree under `~/.worktrees/`, named `[repo_name].[branch_name]`
  (e.g. repo `Sharp`, branch `feature/ABC-123` → `~/.worktrees/Sharp.feature_ABC-123`).
  - `repo_name`: folder name of the main repository checkout (not of the current worktree).
  - Replace any character invalid in a path (`/ \ : * ? " < > |`, spaces and control characters) with `_`, in both parts.
  - This overrides tool defaults such as `.claude/worktrees/` inside the repo.

# Code comments
- No need to add documentation (docblocks, comments) in the code unless it's not self explanatory enough.

# Git commits
- Commit messages summarize the change from a business perspective at a glance; no need to go deep into technical details.

# Reference docs
- When I name or attach a doc (`@path.md`, a link, "see X.md"), every statement in it is a requirement for the change: "prefer", "should", "use" and examples included. Apply each one to every place it fits, not only where the doc's example shows it. Deviate only if something actually blocks it, and say what blocks it.
- Before reporting done, go through the doc point by point and show a table: each point, where it is applied (file or commit), or why it was not applied. No table means not done.
