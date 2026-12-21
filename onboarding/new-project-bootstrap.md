# Bootstrapping a new project from this handbook

This guide assumes you’ve cloned or are looking at this handbook and you’re starting a new project. The steps below establish the engineering discipline before you write any feature code.

## Step 1: Decide what kind of project this is

Different patterns apply to different shapes of project:

- **Web app (Next.js + Postgres typical).** See `patterns/web/`. Defense-in-depth authorization, RLS guards, atomic state via RPC, server actions formula all apply.
- **LLM-proxy app.** See `patterns/llm/` and `security/owasp-llm-checklist.md`. Prompt-injection threat model, tool-use authorization, and token-budget patterns are the load-bearing ones.
- **Both.** A web app that also calls LLMs (chatbot UI on top of a Postgres-backed app) needs both pattern sets. Plan for both, don’t pick one and hope.
- **Library or CLI.** Many universal patterns still apply (mock/real parity, single source of truth, deliberate-violation verification). The web/llm/security pattern sets probably don’t.

If the project is genuinely greenfield, write a one-paragraph project sketch before going further. The shape of the project determines which principles you’ll lean on hardest.

If you’re bringing the handbook to a project that’s already running, do a one-time audit pass first. Pick the loudest pattern that applies (often defense-in-depth authorization), retrofit it, and ship the retrofit as its own session. Don’t try to apply every principle in one go; that’s a refactor, not a bootstrap.

## Step 2: Create the canonical agent context file

- Copy `onboarding/CLAUDE.md.template` to `CLAUDE.md` at the new project’s root.
- Fill in the placeholders: what the project is, the facts the agent can’t see in the code (a deliberately pinned version, the timezone, the role hierarchy), and which of the listed rules apply. Delete the rules that don’t.
- For each rule you keep, name what enforces it — a test, a hook, a deny rule, or CI. If nothing does yet, that’s a gap to close in Step 5, not a reason to write the rule in capitals.
- If you’re using an agent that reads `AGENTS.md` (some do, some don’t), copy `onboarding/AGENTS.md.template` and fill in framework-version warnings and known agent mistakes for the stack you’re using.

This file is read at the start of every agent session, so keep it short. It explains rules and the reasons behind them; it is not what enforces them. Don’t describe the code (file tours, function lists, folder trees) — the agent reads the code, and a stale description misleads it. Put step-by-step procedures in a skill. See [`process/guardrails-over-prompts.md`](../process/guardrails-over-prompts.md).

## Step 3: Establish the verification sequence

- Add a `package.json` script for each step: `lint`, `build`, `test`, `typecheck`. The exact command depends on your stack (`npx tsc --noEmit`, `npm run build`, `npm run lint`, `npx vitest run` for the typical Next.js shape).
- Wrap all four in one script, `scripts/verify.sh` (see [`process/four-step-verification-gate.md`](../process/four-step-verification-gate.md)). CI, the Stop hook, and the pre-PR hook all run this one script, so they can’t drift apart.
- In your CI, run `scripts/verify.sh` on every PR. Fail the build if it fails.
- Resist the urge to skip steps for speed. `tsc --noEmit` in particular catches bugs the other three miss; vitest transpiles via esbuild without type-checking, and `next build` doesn’t type-check files outside the app’s import graph.

## Step 4: Pick the principles that apply

Read `principles/` start to finish. Most projects need three of the five immediately:

- [`defense-in-depth-authorization.md`](../principles/defense-in-depth-authorization.md) — any project with auth. Three layers: route, server action, database. Each catches a different class of mistake.
- [`mock-real-parity.md`](../principles/mock-real-parity.md) — any project with external dependencies you don’t want in dev/CI. Every data-layer function has a real branch and a mock branch, both kept in sync.
- [`atomic-state.md`](../principles/atomic-state.md) — any project with multi-row mutations. Mutations live inside a database function; the application calls the function as a single RPC.

The other two layer in when their preconditions show up:

- [`single-source-of-truth.md`](../principles/single-source-of-truth.md) — applies once you have a value flowing to multiple surfaces (PDF + UI, CSV + API, etc.). Compute once, project to every surface.
- [`module-boundary-discipline.md`](../principles/module-boundary-discipline.md) — applies once you have modules. Commit to lift-out-able or host-folded explicitly; “boundary by convention” is the failure mode.

Don’t adopt principles you don’t need. A library or CLI has no auth and no RLS; bolting on defense-in-depth is theater. The handbook’s value is in honest application, not checklist completeness.

## Step 5: Set up convention guard tests

For any “we never do X” rule, write a convention guard test. [`patterns/universal/convention-guard-tests.md`](../patterns/universal/convention-guard-tests.md) documents the pattern in full. Common ones for a typical web stack:

- Timezone hardcoding — no `new Date()` without explicit timezone handling.
- RLS NULL-coalescence — every RLS policy clause coalesces role-check function calls.
- `server-only` import boundary — every data-layer file starts with `import 'server-only'`.
- Module imports — the grep-based boundary test for any lift-out-able module.

Write these tests early. They’re cheap to add when the codebase is small and expensive to retrofit when it isn’t. Each guard you add should also get a deliberate-violation pass: introduce a fake violation, confirm the guard fails, remove the violation. A guard that hasn’t been deliberate-violated is functionally untested — see [`decisions/examples/deliberate-violation-verification.md`](../decisions/examples/deliberate-violation-verification.md).

## Step 6: Put the guardrails in place

Do this once the gate exists and before the first feature session. The full reasoning is in [`process/guardrails-over-prompts.md`](../process/guardrails-over-prompts.md); the short version is that a rule that must hold every time needs something other than the agent's memory to enforce it.

- **Deny rules and hooks.** Copy the three hook templates — [`on-stop.sh.template`](on-stop.sh.template), [`check-before-pr.sh.template`](check-before-pr.sh.template), [`guard-main-branch.sh.template`](guard-main-branch.sh.template) — into `.claude/hooks/` without the `.template` suffix, and set each one’s `GATE` or `PROTECTED` line. Then copy [`claude-settings.template.json`](claude-settings.template.json) to `.claude/settings.json`. The two `PreToolUse` hooks need `jq` installed; without it they block every Bash call and say why. Commit the lot. Add the project's own load-bearing files (acceptance tests, a validator) to the `Edit(...)` deny list. The template denies edits to `scripts/verify.sh` and `.claude/`, so create those before you copy the settings file in, or the agent can't write them.
- **Your own machine.** In `~/.claude/settings.json`: turn on the sandbox (`/sandbox`), deny reads of `~/.ssh/**` and `~/.aws/**`, and remove broad allow rules such as `Bash(*)` (check with `/permissions`).
- **Test the guardrails once.** Break a check on purpose. Ask the agent to open a non-draft PR; the pre-PR hook should refuse. In a cloud session, or locally with `ON_STOP_LOCAL=1` set, ask it to finish; the Stop hook should send it back (by default it does nothing on a laptop). Ask it to run `git clean -n`; the deny rule should refuse. Revert.
- **Repository rules.** Add `.github/CODEOWNERS` covering `.github/`, `.claude/`, `scripts/verify.sh`, and acceptance tests. Protect `main`: require a PR, the CI job by name, code-owner review, resolved conversations, and an up-to-date branch, applied to admins too. On a private repository without branch protection, the `guard-main-branch` hook is the best fallback available, but it only catches honest mistakes. It matches command text, so it doesn’t enforce anything against a determined script.

## Step 7: Set up the review workflow

- Every PR gets a review from a fresh-context agent — one that didn’t write the change. Copy [`REVIEW.md.template`](REVIEW.md.template) to `REVIEW.md` and fill in what failure means in this project and where to look hardest. The [`session-auditor`](../skills/session-auditor/SKILL.md) skill and [`process/audit-pass-checklist.md`](../process/audit-pass-checklist.md) are the source material.
- The reviewer reports findings on the PR and doesn’t edit the branch; the author’s session applies them. Branch rules decide what merges.
- Findings use the handbook’s one scale: BLOCKER stops the merge; NIT and ACCEPTED can be deferred or filed as issues.
- Scale human review by risk. Docs-only changes need no human once checks pass; ordinary changes get one reviewer; the riskiest paths in CODEOWNERS get two. Write the split down as a table in `CLAUDE.md` (`rajivjc/trend-join` CLAUDE.md §6 is the worked example).
- Every few weeks, read back through recent merged PRs for findings that keep recurring, and turn each into a test, a guard, or a `REVIEW.md` line.

## Step 8: Start writing sessions

- Use the spec-prompt template in `onboarding/spec-prompt.template.md`.
- Each session: structured prompt (with acceptance tests and a one-line definition of done) → execute → PR review → fix-up.
- One commit per session on `main` — squash-merge the PR (see [`process/single-commit-per-session.md`](../process/single-commit-per-session.md)). The session number, the deliverables, and the review findings live in the same git history.
- Keep sessions small enough to fit on one screen. If the objective doesn’t fit in a paragraph, split.
- Write the spec prompt as if you were briefing a new contributor. Source material to mine, deliverables, constraints, out-of-scope. The agent doesn’t have your context until you write it down.
- After the review, if there are BLOCKER findings, the author’s session fixes them in a new commit on the same PR. Don’t amend. The review trail is the value.

## Step 9: Maintain ADRs as you go

- When you make a decision that’s not obvious, write an ADR.
- Use the ADR format in [`decisions/adr-format.md`](../decisions/adr-format.md).
- Include negative consequences honestly. The Consequences section that’s all positive is the smell that the ADR isn’t finished yet.
- ADRs are immutable. When a decision is overturned, write a new ADR that supersedes the old one. Don’t edit the original.

The trail of ADRs is what makes the project legible to your future self. The handbook’s [`decisions/examples/`](../decisions/examples/) has three worked examples to crib from.
