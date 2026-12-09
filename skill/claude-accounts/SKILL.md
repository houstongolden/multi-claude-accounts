---
name: claude-accounts
description: Set up, check, update or remove multiple Claude Desktop and Claude Code accounts on a Mac. Includes the repeatable CLI setup/status flow, separate c2 Canary browser, native app doctor and personal OAuth handoff. macOS only.
compatibility: macOS 13 or later with Claude Desktop installed at /Applications/Claude.app, the Xcode Command Line Tools, and a shell tool to run the build. Not for Windows or Linux.
---

# Claude Accounts

## Houston's repeatable setup (Mini and other Macs)

Use the existing project checkout at `~/Code/multi-claude-accounts`; clone it there on another Mac. Check `git status` and the existing Claude account apps and processes before changing anything. Do not copy credentials or session folders between accounts or Macs. Do not quit a running Claude session.

1. Run `~/Code/multi-claude-accounts/cli/install.sh bamfcom`. It backs up any CLI wrapper it must replace under `~/.claude-accounts/setup-backups`, leaves an existing account's login and sessions untouched, and can be rerun. It requires the full checkout because the browser helper is local.
2. Run `~/Code/multi-claude-accounts/cli/install.sh --status`. This reads Claude Code auth status, Canary availability, yellow c2 native app state, and the native `--doctor` output. Resolve any `PROBLEM` before claiming success. The account folder is local to each Mac.
3. If the controller is missing, run `./build.sh install` from the repo, then open Claude Accounts. Create **BAMF.com** in yellow `#D48806` only if absent; keep the original Claude as c1. Choose Google Chrome Canary for c2 links, using its Default profile. Preserve an existing app and profile.
4. Personal OAuth is a native-app handoff: Houston opens the c2 Claude app and completes sign-in in Canary. For CLI sign-in, `claude-acct login bamfcom` opens OAuth; Houston completes it. Never copy tokens, cookies, Keychain entries, `.claude.json`, or session directories to another account or Mac. Rerun status and doctor after sign-in.

On each Mac, clone/update the same repo and run the same entry point. Do not migrate sign-in state; sign in separately on that Mac. Keep the Claude Accounts controller running for `claude://` link routing. The shared agent skill is this project-owned skill, linked into the shared skill registry; do not make another copy.

This skill carries the complete source of a small Mac app, in `assets/app/`. Your job is to build it on
the user's Mac, install it, help them create their accounts, and check that it works. The app is already
written and tested; you are not designing anything. Read `references/how-it-works.md` only if something
fails or the user asks how it works.

## What the user ends up with

- **Claude Accounts** in `/Applications`: a window and a menu bar item that list the accounts.
- One app per extra account in `~/Applications/Claude Accounts/`, for example "Claude Work". Each has its
  own sign-in, its own Dock and Command-Tab entry, and the Claude logo in the color the user picked.
- Their original Claude, untouched. It stays their first account.

Say this to the user up front, in plain words, then carry on with the build unless they object:

- It is unofficial. It works by starting Anthropic's own Claude app once per account, each with a separate
  data folder. It relies on how Claude Desktop is put together today, so a future Claude update could
  break it until the source is adjusted.
- It is for people who really have more than one Claude account. It gives no extra usage, and whether
  several accounts are allowed is between them and Anthropic's terms.

## Before you build

Check these first, because each one fails in a confusing way later:

1. **It is a Mac, macOS 13 or later.** `sw_vers -productVersion`.
2. **Claude Desktop is at `/Applications/Claude.app`.** If it is somewhere else, ask the user to move it
   there. The path is fixed in the source (`Core.sourceAppPath`).
3. **The Xcode Command Line Tools are installed.** `xcode-select -p` prints a path when they are. If not,
   run `xcode-select --install`. That opens a system window the user has to click through, and takes a few
   minutes. Full Xcode is not needed.

## Build and install

1. Copy the contents of `assets/app/` out of this skill into a folder the user keeps, such as
   `~/Projects/claude-accounts` (create it with `mkdir -p` first). Build there, never inside the skill
   folder, so the skill stays clean and the user has the source for later rebuilds. If that folder already
   exists from an earlier install, replace its `Sources`, `Support` and `build.sh` with the ones from this
   skill. Leave any `build` folder alone: every build recreates it.
2. From that folder run:

   ```bash
   chmod +x build.sh && ./build.sh install
   ```

   It compiles with plain `swiftc` (about a minute), signs the app for local use, and copies it into
   `/Applications`. If an older Claude Accounts is open, the script closes that one window first. Account
   apps and the original Claude are not touched and keep running. Success ends with
   `installed: /Applications/Claude Accounts.app`.
3. Open it: `open "/Applications/Claude Accounts.app"`.
4. Run the health check from "Check that it works" below. On a fresh install it prints Claude's version,
   `Accounts: 0` and `No problems found.`, which confirms the install before the user does anything.

## Creating accounts

The user does this in the window; you cannot do it for them from the shell. It takes ten seconds per
account, and it is their choice of names and colors. Give them these steps and ask them to tell you when
an account is created and signed in:

1. **New Account**, type a name ("Work" becomes "Claude Work"), pick a color, **Create Account**.
2. **Open** on the new row. A fresh Claude window appears, signed out.
3. Sign in. Claude finishes sign-in in the web browser. **Tell the user to sign in to a second account in
   a private browser window**, or to sign out of claude.ai in the browser first. Otherwise the browser
   signs them in as the account it already knows, and the new app ends up on the wrong account.

Never type the user's email, password or sign-in codes yourself. Signing in is theirs to do.

### Giving each account its own browser (recommended for anyone adding connectors)

Sign-in is not the only thing that opens the browser: adding a connector does too, every time. By default
all of it lands in the Mac's one default browser, which is signed in to the first account. Claude Accounts
can fix that, and the user has to switch it on, because it changes a system setting:

1. In the main window, tick **Open each account's links in its own browser**. macOS asks whether to make
   "Claude Accounts Links" the default browser. The user confirms. Do not click that question for them.
2. On each account's row, "…" then **Edit…**, and under **Open links in** pick a browser, or a Chrome
   profile, that only that account uses. The menu lists every installed browser, and each profile of
   Chrome, Brave, Edge, Vivaldi and Arc when there is more than one. The simplest choice is
   **Google Chrome: new profile for this account** (also offered for Brave, Edge and Vivaldi). On Save it
   opens a new browser profile kept for that account, so the user can sign in there. Chrome names it
   "Person 2" or similar; the user can rename it in Chrome. Existing profiles are only listed if macOS
   lets Claude Accounts read the browser's data folder, which it often does not.

From then on, links opened by an account go to its browser. Links from everything else on the Mac go to
the browser that was the default before, exactly as they did. Tell the user plainly that "Claude Accounts
Links" is now what macOS calls their default browser, and that it is a pass-through, not a browser.

The first account app costs almost no disk space: the copy of Claude inside it is a copy-on-write clone.

## Check that it works

Run this right after installing, and again once the user says they have created an account:

```bash
"/Applications/Claude Accounts.app/Contents/MacOS/ClaudeAccounts" --doctor
```

It only reads, and it always reports on this Mac's real install, whichever copy of the program runs it.
It prints Claude's version, which app receives `claude://` links, and for each account: its app, the
version of its inner copy of Claude, whether that copy's signature is valid, whether it is running
(`running: yes (pid 12345)` or `running: no`), and its data folder. It ends with `No problems found.`
(exit 0) or a list of `PROBLEM:` lines, each with its fix (exit 1). Show the user the result in a sentence
or two, not the raw output.

## Things to tell the user once it works

- **Keep Claude Accounts running** (there is an "Open at login" checkbox in its window). Sign-in comes back
  from the browser as a link that macOS hands to one app. While Claude Accounts runs, that app is the
  Claude they used last, and it goes back to the original Claude when an account quits. Without it, links
  go to whichever Claude was started most recently.
- **Updates:** the original Claude updates itself as always. Each account picks up the new version the
  next time it is opened after being fully quit.
- **Colors** change the icon, not the inside of the window. That is Anthropic's interface.
- **Renaming, recoloring or deleting** an account is in the "…" menu on its row (Edit… or Delete…), and
  needs that account quit first. Changing its browser does not. Delete moves its app and its data folder to the Trash; chats live in the account online.
- **Claude Code** settings in `~/.claude` (skills, CLAUDE.md, memory) are shared by all accounts.

## Safety rules while you work

These come from building and testing it, and each one prevents real damage:

- **Never quit or kill "Claude" by name or by its identifier** (`com.anthropic.claudefordesktop`), and
  never `pkill Claude`. You may well be running inside Claude Desktop yourself, and the user's original
  Claude shares that name. To stop one account, ask the user to choose Quit on its row, or take the
  process id from that account's `running: yes (pid …)` line in `--doctor` and send that one process
  `kill -TERM`. Claude Accounts itself is safe to quit by its own
  identifier, `local.claudeaccounts.controller`.
- **Never edit anything inside `/Applications/Claude.app`**, or inside an account's
  `Contents/Runtime/Claude.payload`. macOS checks Claude's signature at every launch and kills it if a
  single file differs.
- **Do not delete an account's data folder to "fix" something** without asking. It holds that account's
  sign-in and settings.

## When something goes wrong

Start with `--doctor`. Then:

| What you see | Cause and fix |
|---|---|
| Build stops with `the Xcode Command Line Tools are missing` | Run `xcode-select --install`, wait for the user to finish it, build again. |
| New Account is greyed out | Claude is not at `/Applications/Claude.app`. Install or move it there. |
| An account bounces in the Dock and vanishes | macOS killed it. Read why: `/usr/bin/log show --last 1m --predicate 'process == "kernel" OR process == "amfid"' \| grep -i claude`. A signature message means the inner copy is damaged: quit the account, delete `Contents/Runtime/Claude.payload` inside its app, open it again. |
| An account opens but shows a blank or crashing window after a Claude update | Claude changed how it starts. Read `references/how-it-works.md`, compare with the new Claude, adjust `Sources/Core/Core.swift`, rebuild. |
| Signing in to a new account lands on the old one | The browser was already signed in. Sign out inside the new account's window, then sign in again from a private browser window. |
| A connector or sign-in page opens in a browser signed in to a different account | Link routing is off, or the account has no browser of its own. See "Giving each account its own browser". Check with `--doctor`: it prints `web links:` and, per account, `web links open in:`. |
| Links from an account still open in the usual browser after setting one | Which account opened a link, and where it went, is in `~/Library/Logs/Claude Accounts/links.log`. To see what would happen for a running account: `"/Applications/Claude Accounts.app/Contents/Helpers/Claude Accounts Links.app/Contents/MacOS/ClaudeAccountsLinks" --explain <pid>` with the pid from `--doctor`. To list what **Open links in** offers: `"/Applications/Claude Accounts.app/Contents/MacOS/ClaudeAccounts" --browsers`. |
| **Open each account's links in its own browser** is unticked again, with an orange note under it | macOS changed the default browser back (another browser asked to be the default, or the app was deleted and reinstalled by hand). The user ticks it again and confirms. `./build.sh install` keeps the setting. |
| No link opens anywhere on the Mac | The link helper is the default browser but is missing or broken. Reinstall with `./build.sh install`, or have the user pick a browser in System Settings, Desktop & Dock, Default web browser. |
| The sign-in link opened the wrong Claude | Claude Accounts was not running. Open it, click on the account you are signing in to so it is in front, and start the sign-in again. |
| An account still shows the old Claude version | It was open during the update. Quit it fully and open it again. |

## Updating or removing

**Update to a newer version of this skill's source:** replace the working folder's `Sources`, `Support`
and `build.sh` with the ones in `assets/app/`, then `./build.sh install`. Accounts and their sign-ins are
kept. Closed accounts get the new launcher the next time Claude Accounts starts.

**Remove everything** (confirm with the user first, since it signs them out of every extra account on
this Mac):

1. If **Open each account's links in its own browser** is ticked, untick it first and let the user confirm
   the macOS question. Otherwise the Mac is left with a default browser that no longer exists and links
   stop opening until they pick one in System Settings.
2. Quit each account from its row, then quit Claude Accounts.
3. Move to the Trash: `/Applications/Claude Accounts.app`, `~/Applications/Claude Accounts`, and
   `~/Library/Application Support/Claude Accounts`.
4. Open the original Claude once, so it takes `claude://` links back.

The original Claude and its data are not involved at any step.
