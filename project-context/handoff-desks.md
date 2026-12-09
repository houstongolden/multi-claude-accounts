# Account setup and handoff desks

Use one persistent Claude Handoff hub per participating account and one Codex handoff desk per Mac. The machine and account belong in the chat title. File project work under its actual project and keep the hub for coordination. Preserve existing sessions when an account or computer changes.

## Initial setup prompt

> On this Mac, identify the machine tag and account, read the installed Claude Accounts and account-handoff skills, and check the installed version before running setup. Confirm the CLI identities, yellow BAMF.com app, Canary link route, shared skills, CLAUDE.md, settings and referenced hooks. Verify each T3 provider independently. Locate the existing hub and the machine-specific Codex desk from account-handoff. File the hub under its existing handoff section, then pin it. Pin the existing Codex desk and read back its exact ID from Pinned. Report each item as verified, blocked, or unchecked. Keep account sign-in and history local.

## Round-trip acceptance prompt

> From this exact hub, dispatch to this Mac's Codex desk using account-handoff. Include the project, intended outcome, task and a unique acceptance phrase. Return the phrase and evidence to this same account and chat. Verify receipt here. Reuse the desk and do not create another chat.

## Project tracking

Keep one row in the project's existing project-context tracker per intended outcome. Link both ends of a handoff. Update the row when evidence changes.

| Goal and acceptance condition | Machine/account and exact chat | Task and owner | Commit or work product | Receipt and remaining work |
| --- | --- | --- | --- | --- |
| Return a unique phrase to the originating chat | Source hub link → desk link | Desk executes, hub verifies | Commit if code changed | Received phrase and timestamp, or exact blocker |

A passing setup diagnostic verifies installation. A matching reply in the originating chat verifies a handoff. Record cross-machine T3 access separately. Keep private chat content and credentials out of shared repositories.
