# AGENTS.md

> **Every session, every agent:** read the HAND-OFF block of [AGENT_BOARD.md](AGENT_BOARD.md) first and update it before you finish; it is the only channel between agents. Finished a build: set `STATUS: READY_FOR_REVIEW` (Log entry at the top, your Status rows, Open questions). It is how Claude and the Antigravity agent hand work to each other.

> **Roles (owner, 2026-11-30):** Claude = architect and reviewer (designs, validates, writes the build prompts, reviews). Antigravity = developer (builds, tests, device QA). See `AGENT_BOARD.md`.

All AI agents (Claude, Gemini / Antigravity, Codex, Copilot...): start with **[CLAUDE.md](CLAUDE.md)**. It covers the
rules, architecture, current version, delivery and offline paths, how to test and how to sync. Then read
[PROJECT_CONTEXT.md](PROJECT_CONTEXT.md) for the history and the newest `docs/NEXT_AGENT_PROMPT_v*.md` for the work in
flight.
