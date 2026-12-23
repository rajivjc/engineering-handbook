# Engineering Handbook

**How to let an AI coding agent do the typing without letting quality slip.**

AI agents write code quickly. They also say "done" when it isn't, write tests that can't fail, and occasionally delete things you wanted to keep. This handbook is a set of working habits, checks, and copy-paste templates that catch those problems. Almost every pattern comes with the kind of bug that makes it necessary.

It's for solo developers and small teams who build software with agents such as Claude Code, Cursor, Copilot, or Aider.

## The idea in one picture

Every piece of work goes through the same loop. You decide *what* to build, the agent decides *how*, and something other than the agent decides whether it's finished.

```mermaid
flowchart TD
    A["<b>1. Spec</b><br/>You write down what to build,<br/>what's off limits, and what done means"]
    B["<b>2. Execute</b><br/>The agent writes the code"]
    C{"<b>Gate</b><br/>Do types, build, lint<br/>and tests all pass?"}
    D["<b>3. Audit</b><br/>A fresh reviewer that didn't write<br/>the code checks it against the spec"]
    E{"Anything that<br/>must be fixed?"}
    F(["Merge"])

    A --> B --> C
    C -- "No" --> B
    C -- "Yes" --> D --> E
    E -- "Yes" --> B
    E -- "No" --> F
```

More detail: [the spec → execute → audit loop](process/spec-execute-audit-loop.md) and [the four-step gate](process/four-step-verification-gate.md).

## Guardrails: don't just ask, enforce

Writing "never do X" in a prompt is a request. The agent usually follows it, but not always. So any rule that must hold *every* time is backed by something that runs whether or not the agent remembers it.

There are five layers, cheapest first. Each one catches what the layer before it misses.

```mermaid
flowchart TD
    S(["Agent starts work"])
    L1["<b>1. Explain</b><br/>A short CLAUDE.md: the rules and why they exist"]
    L2["<b>2. Forbid</b><br/>Deny rules block actions you can't undo"]
    L3["<b>3. Contain</b><br/>A sandbox limits what any command can reach"]
    L4["<b>4. Check</b><br/>Hooks run the gate before work counts as done"]
    L5["<b>5. Review</b><br/>CI, a separate reviewer, and branch rules"]
    M(["Merged to main"])

    S --> L1 --> L2 --> L3 --> L4 --> L5 --> M
```

| Layer | Example of what it stops | Start from |
|---|---|---|
| 1. Explain | The agent "tidies up" an old version you pinned on purpose | [`CLAUDE.md.template`](onboarding/CLAUDE.md.template) |
| 2. Forbid | `git reset --hard` wiping uncommitted work; reading `.env` | [`claude-settings.template.json`](onboarding/claude-settings.template.json) |
| 3. Contain | A dependency's install script reading your secrets | [Sandbox settings](process/guardrails-over-prompts.md#3-auto-mode-and-the-sandbox-instead-of-approving-everything) |
| 4. Check | Opening a pull request while tests are failing; committing to `main` | [Pre-PR hook](onboarding/check-before-pr.sh.template), [branch guard](onboarding/guard-main-branch.sh.template), [Stop hook](onboarding/on-stop.sh.template) |
| 5. Review | Code that passes every check but doesn't do what the spec asked | [`REVIEW.md.template`](onboarding/REVIEW.md.template) |

No single layer is airtight. Deny rules and hooks match command text, so they catch honest mistakes, not a determined workaround. The settings and hook templates are written for Claude Code; with another agent, the ideas in layers 1 and 5 carry over directly. The full reasoning and known limits are in [Guardrails over prompts](process/guardrails-over-prompts.md).

## A test you've never seen fail isn't a test

This is the habit the rest of the handbook is built on, called **deliberate-violation verification**. After fixing a bug and writing a test for it, put the bug back and check that the test notices.

```mermaid
flowchart TD
    A["Fix the bug and write a test"] --> B["Put the bug back on purpose"]
    B --> C{"Does the test fail,<br/>for the right reason?"}
    C -- "Yes" --> D(["The test works.<br/>Restore the fix and ship."])
    C -- "No" --> E["The test is broken.<br/>Rewrite it."]
    E --> B
```

**The bug story.** Three sessions in a row on a real project shipped tests that passed whether or not the fix worked:

- **A security check** looked for a function name *anywhere* in a database access rule, so it passed even when the part that leaked data was unprotected.
- **A rounding test** used numbers where the right and wrong methods happened to give the same answer.
- **An undo test** triggered its failure before anything had changed, so there was nothing to undo.

All three looked fine to read. The cost is real: audit time roughly doubled for security-critical changes. [Read the full pattern](patterns/test-correctness/deliberate-violation-verification.md).

## Where to start

| You want to… | Go to |
|---|---|
| Set up a new project | [Bootstrap guide](onboarding/new-project-bootstrap.md): nine steps, using the templates |
| Make an existing project safer for agents | [Guardrails over prompts](process/guardrails-over-prompts.md) |
| Write better instructions for an agent | [Session prompt template](process/session-prompt-template.md) |
| Review what an agent produced | [Audit checklist](process/audit-pass-checklist.md) |
| Solve a specific problem | [Browse the patterns](#whats-inside) |
| See what goes wrong in practice | The case studies: [a data leak](case-studies/01-security-rls-leak.md), [a slow page](case-studies/02-performance-n-plus-1.md), [a credit spent twice](case-studies/03-correctness-race-condition.md) |
| Ship a feature that calls an LLM | [OWASP LLM checklist](security/owasp-llm-checklist.md) and [`patterns/llm/`](patterns/llm/) |

## The five principles

| Principle | In plain words |
|---|---|
| [Defense-in-depth authorization](principles/defense-in-depth-authorization.md) | Check permission at the page, the server, and the database. If one check is wrong, the others still hold. |
| [Mock/real parity](principles/mock-real-parity.md) | The app runs fully with fake services as well as real ones, and the two behave the same. |
| [Module boundary discipline](principles/module-boundary-discipline.md) | If a part of the code is meant to be separate, a test enforces it, not a comment. |
| [Atomic state](principles/atomic-state.md) | Changes that belong together all happen or none do. No half-finished updates. |
| [Single source of truth](principles/single-source-of-truth.md) | Work out a value once and use it everywhere, so the PDF and the screen can't disagree. |

You don't need all five. The [bootstrap guide](onboarding/new-project-bootstrap.md) helps you pick.

## What's inside

| Folder | What you'll find |
|---|---|
| [`principles/`](principles/) | The five principles above |
| [`patterns/`](patterns/) | 27 solutions to recurring problems, grouped below |
| [`process/`](process/) | 7 guides to running the loop: specs, the gate, guardrails, audits, commits, migrations |
| [`onboarding/`](onboarding/) | The bootstrap guide and templates to copy into your project |
| [`skills/`](skills/) | 2 skills an agent can load: [`session-prompt-author`](skills/session-prompt-author/SKILL.md) writes specs, [`session-auditor`](skills/session-auditor/SKILL.md) reviews the result |
| [`case-studies/`](case-studies/) | 3 sanitized incident reports: what broke, why, and what changed |
| [`security/`](security/) | LLM security checklist and a threat model template |
| [`decisions/`](decisions/) | A format for recording decisions, with 3 real examples |
| [`scripts/`](scripts/) | Upkeep for this repo, including 97 test cases for the hook templates |

**The patterns by group:**

| Group | Count | Covers |
|---|---|---|
| [`universal/`](patterns/universal/) | 7 | Almost any project: mock parity, one-time transformers, module boundary tests, pinned versions, convention guards, session handovers, isolated tests |
| [`test-correctness/`](patterns/test-correctness/) | 4 | Making sure tests catch what they claim to: deliberate violations, repeated-query guards, role-permission matrix, rollback testing |
| [`web/`](patterns/web/) | 6 | Next.js with Supabase or Postgres: server-only code, origin checks, Stripe retries, database access rules, all-or-nothing updates, settings from the database |
| [`llm/`](patterns/llm/) | 6 | Apps that call an LLM: rate limits, safe error messages, prompt-injection detection, input wrapping, size limits, removing personal data |
| [`domain/`](patterns/domain/) | 4 | Specific features: credit ledgers with refunds, mixed author types, knockout brackets, settings that aren't built yet |

## Where this comes from

These practices were extracted from real projects:

- [Tigress](https://github.com/rajivjc/Tigress): a club management platform shipped to a Singapore venue (1173 tests, ~54k lines of code, 27+ structured AI-coding sessions)
- [DeFlatter](https://github.com/rajivjc/deflatter): an LLM-proxy app
- [Kita](https://github.com/rajivjc/kita): a running club coordinator
- [TableStakes](https://github.com/rajivjc/tablestakes): a negotiation simulator

The guardrails also draw on Anthropic's [Rethinking Claude Code best practices](https://claude.dev/blog/rethinking-claude-code-best-practices/) (December 2026).

## What to expect

- **It has a bias.** It favours several layers of protection, automated checks over good intentions, and tests proven to catch their bug. If you disagree with that, this handbook will frustrate you, which is fine.
- **It isn't a tutorial.** If you're learning Next.js or Postgres, look elsewhere first.
- **It isn't tied to one stack.** Examples lean on Next.js and Supabase, but most ideas carry over. Narrower ones are labelled.
- **It states the costs.** These habits take time, and the pages say where they aren't worth it.

Wondering how this compares to GitHub Spec-Kit? Spec-Kit is tooling, this is discipline, and they work together. See [the comparison](spec-kit-comparison.md).

## Author and license

Built and used by [Rajiv Cheriyan](https://github.com/rajivjc) across multiple shipped projects. Patterns evolve with practice; old pages don't get retconned.

Found a case where a pattern doesn't hold? Open an issue. The failure is part of the pattern's value.

MIT licensed. See [LICENSE](LICENSE).
