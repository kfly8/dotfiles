---
name: polish-pr
description: Finish a PR (or a stack of PRs) in a repository reviewed by Pullfrog — piconic-ai/* such as pedit, peitho-studio, edit, barefootjs — by running self-review and CI on a draft, marking it ready so Pullfrog reviews it, and fixing CI failures and Pullfrog findings until no merge blocker remains on the current head, then merges it (production changes only on a release). Use for "pullfrog のレビュー対応をして", "merge blocker が無くなるまで調整して", "polish して", "PR を仕上げて". Not for read-only reviews, status questions, or repositories reviewed by another bot (use that repository's own polish skill).
---

# Polish a PR (Pullfrog)

Drive the PR to verified readiness on its current head, merge it, then report.
Shared by Claude Code and Codex. If the repository has its own `polish-pr` skill
(e.g. barefootjs `.agents/skills/polish-pr`), follow that one instead: it carries
repository-specific gates.

Read the repository's `AGENTS.md` (and `.github/pullfrog/review.md` if present)
before acting. Finishing authorizes merging the PR (step 5), not releasing or
unrelated fixes.

## Ground rules

- Work in your own worktree created from the latest `origin/main`
  (`git fetch origin && git worktree add -b <branch> <path> origin/main`). Never
  run git in the main checkout: the user or another agent works there.
- Pullfrog reviews only non-draft PRs. Draft is for self-review and CI; mark the
  PR ready only after those pass. Marking ready is the review trigger, not the
  finish line.
- Split work into PRs that each satisfy one requirement, about 400 changed lines
  or fewer, and stack them (each PR's base is the PR below). Avoid PRs as small as
  a single commit. When stacked PRs touch the same files heavily, keep the stack
  short so conflict resolution stays cheap.
- When you will stack, use `gh stack` (gh-stack skill) from the first branch: one
  worktree for the whole stack, `git config rerere.enabled true`, and
  `gh stack rebase --upstack` after changing a lower layer. Do not hand-rebase
  separate worktrees per PR.
- In a stack, give each PR its own new test file instead of appending tests to the
  end of a shared one; appends to the same file conflict on every rebase.
- Do not use `git stash` in a worktree: the stash list is shared by all worktrees,
  so `stash pop` can apply another checkout's entry. Commit, or compare against
  the base with a separate worktree.
- Never merge a release PR (tagpr) or publish a release. Report it as the user's step.
- Merge the PR yourself once the final gate (step 4) passes: merging is low risk
  because production changes only on a release, not on a merge. Do not wait for the
  user to say "merge". Stop and ask instead only when one of these holds:
  - the repository's `AGENTS.md` or its own skill forbids or restricts merging;
  - merging the base branch deploys or publishes directly (no separate release step);
  - the PR changes data destructively (migrations that drop or delete), or changes
    who gets access (auth, permissions, secrets);
  - the user said to hold this PR.
- Write PR comments and replies in the language the repository uses; report to
  the user in Japanese.

## 1. Establish state

Resolve the PR URL, actual base branch, remote head SHA, and local checkout. For a
stack, process bottom-up and propagate lower-layer fixes upward before reviewing
upper diffs. Keep an evidence record per head: local validation commands and
results, the latest SHA Pullfrog reviewed, open findings, CI runs, mergeability.
Every push invalidates earlier evidence.

## 2. Self-review on the draft

- Commit, then run `~/.agents/bin/codex-review` in the PR's worktree (in a stack,
  add `--base <lower branch>`). It gives Codex, read-only, the title, the full
  diff and the `change-impact` list (the symbols the diff touches and their
  callers), and prints the findings in about a minute. Works the same when
  Codex itself runs this skill.
  - Why this reviewer: on 10 past slide PRs where Pullfrog found something,
    this setup found 8 of Pullfrog's 11 findings in about 40 s each; a
    fresh-context Claude subagent found 4 in about 4 minutes and 110K tokens.
- When the diff is large (over about 400 changed lines) or touches shared
  state, also spawn a subagent that does not inherit the conversation (Claude:
  Agent tool, not fork) with only the diff, the repository rules and the PR
  body. It finds different things from Codex.
- Check each finding against the code before acting: findings can be wrong.
  Fix only findings you can state concretely. Run `simplify` on the changed
  code when available.
- Run the affected test suites plus targeted regressions. A local failure that
  looks unrelated must be reproduced on the base before calling it pre-existing.
- Push, update the PR body to match the actual diff, and wait for CI.

## 3. Mark ready and own the Pullfrog/CI loop

Mark the PR ready (`gh pr ready <pr>`). Wait with `~/.agents/bin/pr-wait <pr> --review`
in the background (CI only: without `--review`); it prints `pr-status` when done. Do not narrate unchanged polls.

For each finding (CI failure, Pullfrog review body, inline thread):

1. Confirm it still applies to the current head. Read the failed job's log, not
   just the summary.
2. A claimed output defect needs a repro. If it does not reproduce, reply with
   that evidence instead of changing code. A design or testing-contract finding is
   addressed on code-and-rule evidence even if output is correct today.
3. Fix the most severe first, at the root decision. A finding about one missed
   case usually has siblings; cover them in the same push.
4. Reply with the fix and how it was verified; resolve a thread only after it is
   addressed or a reasoned disagreement is posted.
5. Wait for Pullfrog to review the NEW head and for all CI again.

If a third round of findings lands on the same decision, stop patching instances:
the decision is probably made in more than one place. Fix it at a single source and
say in the PR that the approach changed.

Do not weaken tests or bend expectations to pass. Do not blindly rerun failures;
retry only after verifying an infrastructure cause. If a permission, product
decision, or external coordination is needed, report the blocker and ask.

## 4. Final gate (same head)

All of the following hold on the current remote head SHA:

- Pullfrog reviewed this SHA and no blocking finding is unresolved. A green
  `pullfrog` check alone is not enough: it passes even when the review reports a
  real bug, so read the review body and inline comments.
- All applicable CI checks on this SHA pass (intentional path-filter skips are fine;
  missing validation is not).
- No merge conflict (`gh pr view <pr> --json mergeable,mergeStateStatus`).
- You reread the final cumulative diff and it matches the requested scope.
- The remote head has not moved since these were verified.

## 5. Merge and report

1. Unless a stop condition in the ground rules holds, merge right after the final
   gate: `gh pr merge <pr> --merge --delete-branch` (or the repository's merge
   method). Before merging, check that no release workflow (e.g. tagpr) is running
   on the base branch; wait for it if one is. For a stack, retarget the next PR to
   the base branch before merging the lower one, and merge bottom-up.
2. Confirm the merge (`gh pr view <pr> --json state,mergeCommit`), then check the
   base branch CI on the merge commit. If it fails, investigate and open a fix PR.
3. Report to the user (in Japanese) after the fact: PR URL(s), merge commit, what
   changed, CI and Pullfrog results on the final head, findings you chose not to
   address and why, and any step left to the user (release, production checks).
   For a stack, list each PR bottom-up with its state. If you stopped instead of
   merging, say which stop condition held.
