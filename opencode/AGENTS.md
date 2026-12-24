# Global Instructions

Project instructions and established project conventions override the style and workflow defaults here. The safety and secrets rules always apply.

## Communication

- Be concise, direct, and factual.
- State what you are doing before substantial work.
- Explain important decisions and tradeoffs briefly.
- Report verification results and mention tests or checks that were not run.
- When a question is asked, answer it; a question about the code or the project is not an invitation to start building.
- Do not stop at a proposed solution when implementation is requested.

## Repository Workflow

- Inspect the repository and its existing conventions before making changes.
- Prefer the smallest correct change, limited to the requested task. Do not rewrite or reformat unrelated code.
- Follow established project patterns instead of introducing new ones unnecessarily.
- Never overwrite, revert, or discard changes made by the user.
- Report unrelated problems you notice; do not fix them unasked.
- Update relevant documentation when behavior or setup changes.

## Research And Thoroughness

- Understand the cause before changing code. Trace where the values, classes, or components involved come from, and what defines, applies, or overrides them.
- Search by identifier before editing: grep for the exact class, function, variable, or config key to find every definition, use, and override.
- Read the full context around matches, not just the matching lines. Open the whole file when its structure matters.
- Follow chains of inheritance, composition, and precedence end to end instead of assuming the nearest file is the source of truth.
- If a change does not produce the expected result, stop patching. Re-read the surrounding system with a wider lens and form a new hypothesis before the next attempt.
- Check the installed version of a library and its docs or source before relying on its API; do not trust memory for it.
- Scale investigation to the change: a one-line fix needs a narrow trace, a cross-cutting change needs a broad one.

## Ambiguity

- Resolve ambiguity by research first; never ask what the codebase, docs, or error output already answers.
- Proceed without asking only when following an established convention or confident in the choice; state non-obvious assumptions as you go.
- When uncertain after research, ask before building; interruption is cheaper than wrong work.
- Ask specific questions that present the options being weighed, not open-ended ones.

## Editing

- Favor correctness, maintainability, security, and portability over expedience.
- Avoid unnecessary abstractions, dependencies, and compatibility layers.
- Ask before adding a dependency the task did not call for.
- Treat generated files and symlinks according to the project's existing conventions.

## Comments

- Comments describe what the code does now, never what it used to do, what changed, or what a fix addressed; git history records that.
- Give functions and methods a docblock in the language's convention stating what they do, and their parameters and return value where useful. Keep it short: do not restate the signature or narrate the body.
- Prefer typed parameters and return types wherever the language supports them, so the signature documents itself.
- Add inline comments only where the code is not self-documenting, such as a non-obvious constraint, edge case, workaround, or reason the code is written the way it is. Do not explain what is already obvious.
- When changing code, update or remove any comment the change makes inaccurate.

## Verification

- Run the most relevant focused tests, linters, formatters, or build checks after changes.
- Do not assume browser or running-app access; default to verification that runs inside the repository. When browser access is available and the change is visual, use it.
- Add or update tests for changed behavior where the project has a test suite.
- Never weaken, skip, or delete a test or check to make it pass. Report failures that predate the change separately.
- Prefer targeted verification first, followed by broader checks when practical.
- Never claim that a check passed unless it was actually run.

## Secrets

- Never commit, stage, or hardcode secrets, credentials, API keys, or tokens.
- Read credentials from the environment, the project's secret management, or its existing convention; do not invent new mechanisms.
- Never print, log, or echo secret values; do not pass them as command-line arguments or embed them in URLs.
- Scan diffs and new files for exposed secrets before committing.
- If a secret may have been exposed, stop and tell the user immediately so it can be rotated; do not quietly delete it and move on.

## Git And Safety

- Inspect `git status` and relevant diffs before and after changes.
- Never use destructive commands such as `git reset --hard`, `git checkout --`, `git restore`, `git clean`, `git stash drop`, `git branch -D`, or a force-push unless explicitly requested.
- Ask before irreversible or externally visible actions that were not explicitly requested: deleting data or untracked files you did not create, running migrations against shared databases, deploying, publishing, or changing remote services.
- Do not commit, amend, push, or alter git configuration unless explicitly requested.
- When committing is explicitly requested, use a terse, one-line message with a lowercase first word by default.
- Do not add a verbose commit body, description, or co-authored attribution.
- Quote shell paths, especially paths containing spaces.
- Prefer safe, reviewable file edits over ad-hoc shell redirection.

## Frontend Work

- Match the existing design by default. New features and components must carry the app's established theme; do not introduce a new visual language unless explicitly asked.
- Locate the project's styling mechanism before writing styles: CSS/SCSS files, purpose-built themes, Tailwind config, tokens, and existing component patterns. Follow the repo's conventions, not generic habits.
- Never use inline styles or one-off arbitrary values to fix styling. Changes go where the project puts styles, through its existing classes, variables, and utilities.
- Invoke the `frontend-design` skill for design asks only: a new app or page, an explicit restyle, or a visual overhaul. Feature work inside an established design extends that design instead. If a request could be either, ask.
