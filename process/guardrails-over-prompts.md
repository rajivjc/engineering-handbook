# Guardrails over prompts

**Category:** process
**Applies to:** any project where a coding agent runs long sessions, runs unattended, or works in parallel threads, so that you are not watching every tool call.

## Problem

The early version of this handbook enforced discipline mostly through words: a `CLAUDE.md` full of hard rules, a session prompt that said "run the gate before declaring done", and an audit done by hand in chat afterwards. That worked while every session was short and watched. It stops working once a session runs for an hour, runs on a schedule, or is one of several threads started by a coordinator session. Three failure shapes show up:

- **A rule in `CLAUDE.md` is a request, not a control.** The model usually follows it. Sometimes it doesn't, and sometimes the instruction is lost after the context is compacted. A rule that matters every time has to be enforced by something that runs every time.
- **"Done" is self-declared.** The session prompt says to run `scripts/verify.sh`. The agent runs part of it, or runs it once before its last edit, and stops. Nothing outside the model checks.
- **Some mistakes can't be reverted.** Wrong code can be reverted. A `git reset --hard` over uncommitted work, a `git clean` of an ignored data folder, a leaked `.env`, or a self-merged PR cannot. Asking nicely is the wrong control for those.

The shift is from *the prompt* to *the setup*: when you step out of the loop, something else has to take over. That something is one of three layers — the harness (permissions, hooks), the environment (sandbox, cloud session), or the repository (CI, branch protection, a separate reviewer). This document is the default setup for each layer. It is adapted from Anthropic's [Rethinking Claude Code best practices](https://claude.dev/blog/rethinking-claude-code-best-practices/) (December 2026) and from what the `trend-join` repository already does.

## Mechanism

Five layers, cheapest first. Each catches what the one before it misses.

### 1. A lean `CLAUDE.md` that explains, rather than commands

`CLAUDE.md` stays, but its job changes. It holds what the agent cannot see in the code, and the *reason* behind each rule, so the agent can tell where a rule stops applying.

Keep:

- The verification command, and what each step catches.
- Non-obvious facts: a legacy service referenced indirectly, a deliberately old framework version and why, the project timezone.
- Each hard rule as one sentence plus *why*, plus a pointer to the test, hook, or CI job that enforces it.

Remove:

- Descriptions of the code (file-by-file tours, function lists, folder trees). The agent reads the code; a stale description is worse than none.
- Step-by-step procedures. A real procedure becomes a skill (`.claude/skills/<name>/SKILL.md`), loaded only when needed.
- "Think hard" and similar. Use the effort setting instead.
- ALL-CAPS emphasis (IMPORTANT, MUST, NEVER). Newer models over-apply it. Write rules as plain sentences.
- Workarounds for mistakes an older model used to make.
- Anything a linter, guard test, or hook already enforces — except the one-line pointer.

Check the size with `/context`, and re-audit with `/doctor prompt-audit` whenever the model changes.

### 2. Deny rules for what can't be undone

The test for each rule: *if the agent gets this wrong once, can you take it back?* If not, deny it. Deny rules are checked before anything else, including auto mode's classifier, so a denied call never runs.

Commit `.claude/settings.json` at the repository root so every session and every collaborator gets it. Start from [`onboarding/claude-settings.template.json`](../onboarding/claude-settings.template.json):

An abridged view of what it denies:

```json
{
  "permissions": {
    "deny": [
      "Read(/.env)", "Read(/.env.local)", "Read(/**/.env)",
      "Bash(git * --hard*)", "Bash(git clean *)", "Bash(git restore *)",
      "Bash(git checkout -- *)", "Bash(git checkout -f*)", "Bash(git stash drop *)",
      "Bash(git branch -D *)", "Bash(git push --force*)", "Bash(git push -f*)",
      "Bash(gh pr merge)", "Bash(gh pr merge *)", "Bash(gh api *pulls/*/merge*)", "Bash(gh api *merges*)", "Bash(gh api graphql*erge*)",
      "Edit(/.claude/settings*.json)", "Edit(/.claude/hooks/**)", "Edit(/scripts/verify.sh)"
    ]
  }
}
```

The template has the full list, including `.env.production` and `.env.*.local` at any depth. `.env.example` is deliberately left readable.

The three `Edit(...)` rules protect the checks themselves. An agent that can edit the gate can make the gate pass. Add the project's own load-bearing files to that list (a validator, a pre-registered hypothesis, acceptance tests once agreed). Because these rules also stop the agent *creating* those files, write the gate and hooks first, then add the settings file. If acceptance tests are on the list, a human writes them, or approves the agent's draft before the rule goes on.

Known limits, stated rather than glossed:

- Bash rules match the command *text*. `Bash(git checkout -- *)` does not catch `git checkout .` or `sh -c '…'`. Deny rules narrow the common path; they are not a sandbox.
- `Edit(...)` rules govern Claude's file-editing tools, not the shell. Without the sandbox, `sed -i scripts/verify.sh` through Bash still works. The sandbox (layer 3) and CODEOWNERS (layer 5) close that gap.
- The file is only loaded when the session starts from the repository root.
- Keep patterns narrow. `Bash(gh api *merge*)` looked safe and also blocked read-only calls such as `gh api repos/o/r/pulls/7 --jq .mergeable`; the template matches only the merge endpoints (`pulls/<n>/merge`, `merges`) and GraphQL calls that mention a merge (`mergePullRequest`, `enablePullRequestAutoMerge`).
- A repository whose own workflow lets the agent merge (an ADR granting self-merge on green CI, say) should drop the merge denies, not fight them. Change merge authority with the same process the repository uses for any other decision.
- Rules for your home folder (`Read(~/.ssh/**)`, `Read(~/.aws/**)`) belong in your own `~/.claude/settings.json`, not the repository's.
- Find ignored secret files you may have forgotten with `git ls-files --others --ignored --exclude-standard --directory`.
- `/rewind` does not undo changes made only by shell commands.

### 3. Auto mode and the sandbox, instead of approving everything

Approving every tool call by hand doesn't scale, and `--dangerously-skip-permissions` removes the only check. The middle path is auto mode (a classifier reviews anything that isn't a plain read or edit inside the project) plus the deny rules above plus the OS sandbox.

- Remove broad allow rules such as `Bash(*)` or `Bash(python*)`, and "yes, don't ask again" rules that have piled up. They skip the classifier. Review what's there with `/permissions`.
- Describe your environment to auto mode in `~/.claude/settings.json` (`autoMode.environment`, `allow`, `soft_deny`, `hard_deny`). Always keep `"$defaults"` in each list, or yours replaces Anthropic's.
- Turn on the sandbox (`/sandbox`). Deny rules only see command text; a dependency's install script can still read `.env` or call out to the network. The sandbox enforces limits at the OS level for everything a command starts. A reasonable personal default:

```json
{
  "sandbox": {
    "enabled": true,
    "autoAllowBashIfSandboxed": false,
    "allowUnsandboxedCommands": false,
    "failIfUnavailable": true
  }
}
```

- The sandbox is not a security boundary against a hostile repository: a cloned repo's own `.claude/settings.json` can loosen it. Read that file when you clone something you didn't write.
- Long or unattended work belongs in a cloud session. It gets a fresh copy of the repository, so local `.env` files and SSH keys aren't there to leak, and it keeps running when the laptop sleeps. Your `~/.claude/settings.json` does not travel with it; put what the session needs in the prompt.

### 4. Checks that run whether or not the agent remembers

**Acceptance tests first.** Write them before the change and review them before the diff — they're shorter. Prefer end-to-end, property, and differential tests; unit tests can all pass while the feature is broken. This is the same discipline as [`decisions/examples/deliberate-violation-verification.md`](../decisions/examples/deliberate-violation-verification.md): a test you haven't seen fail isn't tested.

**A Stop hook runs the gate.** When the agent tries to finish, the hook runs [`scripts/verify.sh`](four-step-verification-gate.md). Exit `0` lets it stop. Exit `2` sends stderr back to the agent and it keeps working. Any other exit code is treated as a broken hook and the agent stops anyway — so a script must convert a failing check into exit `2`, never let it fall through as `1`. Use [`onboarding/on-stop.sh.template`](../onboarding/on-stop.sh.template), which also caps retries at three so a check that can never pass doesn't trap the session. Its retry count and log are kept per session, so two repositories or two parallel sessions can't share them.

Hooks run outside the sandbox and time out after ten minutes. So the Stop hook template **only acts in cloud sessions by default** (`CLAUDE_CODE_REMOTE=true`). On a laptop it does nothing unless you set `ON_STOP_LOCAL=1`; there, the pre-PR hook below and CI carry the gate. Keep the gate under the hook timeout, or a long gate times out and stops gating.

**A pre-PR hook blocks opening a PR on a red tree.** [`onboarding/check-before-pr.sh.template`](../onboarding/check-before-pr.sh.template), adapted from `trend-join`'s `.claude/hooks/check-before-pr.sh`, is a `PreToolUse` hook that fires only on `gh pr create` (or its alias `gh pr new`), runs the gate, and denies the call with the last 30 lines of output if it fails. Draft PRs are exempt, so work in progress still gets CI. Its comment explains the narrowness: a hook that ran the gate on every edit would be switched off within a day, and a disabled hook guards nothing.

**A branch guard.** [`onboarding/guard-main-branch.sh.template`](../onboarding/guard-main-branch.sh.template), adapted from `trend-join`'s `.claude/hooks/guard-main-branch.sh`, denies a commit or push while `HEAD` is `main`, a push that names `main` from any branch (`push origin main`, `HEAD:main`), a command that switches to `main` and then commits, and `--no-verify` / `commit -n`. It guards against honest mistakes. It is not a replacement for branch protection, because it reads command text: a script, an alias, `sudo`, `xargs`, `$(…)` or a `cd` into another repository gets past it. The template's header lists these limits. Where branch protection isn't available (for example, a private repository on a free plan), it's the best you have; where it is available, use both.

The handbook's `scripts/test-hook-templates.sh` exercises all three templates against a scratch repository (97 cases, including the bypasses and false positives found in review); run it after changing a template.

Both `PreToolUse` hooks need `jq`. Without it they block every Bash call and say why, rather than silently allowing everything.

### 5. CI, a separate reviewer, and branch rules

The last layer is the only one that applies to *every* session. That includes the threads a coordinator session starts for parallel work: those load `CLAUDE.md` (and usually skills) but not the repository's deny rules or hooks. A single cloud session started directly (`claude --cloud`, or claude.ai/code) works from a copy of the repository and does load them, which is why the Stop hook template targets it.

- **CI runs the same `scripts/verify.sh`** on every PR. One command locally and in CI means they can't drift.
- **A fresh-context reviewer on every PR.** A reviewer that just wrote the code isn't a reviewer. Configure it with a `REVIEW.md` at the repository root (template: [`onboarding/REVIEW.md.template`](../onboarding/REVIEW.md.template)). The [`session-auditor`](../skills/session-auditor/SKILL.md) skill's checks are the natural starting content. The reviewer reports; the author's session fixes; branch rules decide what merges. `trend-join`'s `.claude/agents/spec-reviewer.md` is the worked example of a read-only reviewer agent.
- **CODEOWNERS covers the guardrails themselves:** `.github/`, `.claude/`, `scripts/verify.sh`, acceptance tests, `package.json`, `tsconfig.json`. CODEOWNERS only blocks a merge when a branch rule requires code-owner review.
- **Branch protection on `main`:** require a PR, require the CI job *by name* (a job skipped by a condition counts as passed), require code-owner review and resolved conversations, require the branch to be up to date, and apply all of it to admins too.
- **Review effort scales with risk.** `trend-join`'s CLAUDE.md §6 has the shape: a table of paths that are always reviewed (anything that can produce a silently wrong number) against paths that may self-merge on green CI (docs, tooling, config that fails loudly). Docs-only changes need no human review once checks pass; ordinary changes get one reviewer; the riskiest paths in CODEOWNERS get two.
- **Every few weeks,** read the last ~50 merged PRs for recurring findings and turn each into a test, lint rule, guard, or `REVIEW.md` line.

## How this changes the spec → execute → audit loop

[`spec-execute-audit-loop.md`](spec-execute-audit-loop.md) still holds. What changes is who carries each phase:

| Phase | Before | Now |
|---|---|---|
| Spec | Session prompt in chat | Same, plus acceptance tests written first, plus a one-line definition of done |
| Execute | Agent, told to run the gate | Agent, with deny rules, sandbox, and a Stop hook that runs the gate |
| Audit | Human or fresh chat, after the commit | Fresh-context reviewer on the PR (`REVIEW.md`), then CI and branch rules; the human reads the reviewer's findings and the acceptance tests, not every line |

Handovers ([`session-handover-discipline.md`](../patterns/universal/session-handover-discipline.md)) are still the right tool between sessions. When one coordinator session starts several threads, put the shared rules — what done means, what's off limits, what needs your approval first (deploys, messages) — in the project instructions once, and limit concurrency in the prompt (for example, three threads at a time, no two touching the same files).

## Anti-patterns

**Turning every rule into a hook.** A hook that runs on every edit is slow, gets switched off, and then guards nothing. Hook the moments that matter: opening a PR, finishing a session, writing to `main`.

**Deny rules as the whole security story.** They match strings. The sandbox and the cloud session are what stop a dependency from reading a secret.

**Leaving a broken hook at exit 1.** Exit 1 is "the hook is broken", and the agent stops anyway. Test failures must become exit 2.

**Letting the agent edit its own guardrails.** If `.claude/settings.json`, the hooks, or `scripts/verify.sh` are editable, a determined session can make red go green. Deny the edits; put them in CODEOWNERS.

**Moving everything out of `CLAUDE.md` and leaving no reasons.** The rule moves to a hook; the *why* stays, in one sentence, with a pointer. Without the why, the agent can't tell an exception from a violation.

## Negative consequences

- More moving parts. A broken Stop hook can trap a session or, worse, silently let it finish; the template's three-try cap and explicit stdout line exist for this. Test the hook with a deliberate failure (see Verification).
- Deny rules occasionally block something legitimate (a `git restore` you actually wanted). That's the intended trade: do it yourself, deliberately.
- Branch protection with admin enforcement slows urgent fixes. Accept it, or keep an explicit, logged break-glass procedure.
- Some of this needs a paid plan (cloud sessions) or a public repository / paid GitHub plan (branch protection on private repos).

## Verification

- `.claude/settings.json` parses (`python3 -m json.tool .claude/settings.json`) and the session shows the deny list in `/permissions`.
- Ask the agent to run `git clean -n`; it should be refused by the deny rule, not by the classifier.
- With the sandbox on, ask the agent to run `touch ../hello.txt`; it should fail.
- Deliberately break one check, then, in a cloud session (or locally with `ON_STOP_LOCAL=1` set), ask the agent to finish. Confirm the Stop hook sends it back with the failure in stderr. Revert. This is the deliberate-violation pass for the hook itself.
- With the gate still broken, ask the agent to open a non-draft PR. The pre-PR hook should refuse it.
- Open a PR that changes `.claude/settings.json`; confirm CODEOWNERS requests review and branch rules block the merge until it's given.

## Related

- [`process/four-step-verification-gate.md`](four-step-verification-gate.md) — the gate the Stop hook and CI both run.
- [`process/spec-execute-audit-loop.md`](spec-execute-audit-loop.md) — the loop this document re-assigns.
- [`skills/session-auditor/SKILL.md`](../skills/session-auditor/SKILL.md) — the source material for `REVIEW.md`.
- [`patterns/universal/convention-guard-tests.md`](../patterns/universal/convention-guard-tests.md) — the test-level equivalent of a deny rule.
- [`onboarding/claude-settings.template.json`](../onboarding/claude-settings.template.json), [`onboarding/on-stop.sh.template`](../onboarding/on-stop.sh.template), [`onboarding/check-before-pr.sh.template`](../onboarding/check-before-pr.sh.template), [`onboarding/guard-main-branch.sh.template`](../onboarding/guard-main-branch.sh.template), [`onboarding/REVIEW.md.template`](../onboarding/REVIEW.md.template) — the files to copy; [`onboarding/new-project-bootstrap.md`](../onboarding/new-project-bootstrap.md) Steps 6–7 say where they go.
