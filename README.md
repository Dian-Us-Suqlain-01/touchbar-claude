# Touchbar Claude

A little Claude guy on your MacBook Touch Bar that shows what Claude Code is doing!

<img width="900" alt="image" src="https://github.com/user-attachments/assets/f6561446-86c8-4908-834e-499452944474" />

<br>

## What it shows (╭ರ_•́)

#### Ready

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 11 59 PM" src="https://github.com/user-attachments/assets/058f16f5-76c1-4f45-9292-b77e7c42cda8" />

<br>

#### Building

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 12 16 PM" src="https://github.com/user-attachments/assets/f3cc5c26-6fd3-4e77-859f-e0691de239e5" />

<br>

#### Needs you

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 14 10 PM" src="https://github.com/user-attachments/assets/0b59dc49-53f1-4e6f-96f6-c5e7075de15d" />

<br>

#### Done

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 12 22 PM" src="https://github.com/user-attachments/assets/a2861c89-4eed-4410-bb4d-6cda91e292b5" />

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 12 19 PM" src="https://github.com/user-attachments/assets/7c75d239-2dea-45ea-bd3e-bbdf167442d4" />

<br>
<br>

## Little moments (◕‿◕)

#### What Claude is doing

While Claude works, the mascot dresses for the job:

- **Editing files:** hammers away at a brick wall.
- **Reading files:** puts on glasses and reads a book.
- **Searching** the code or the web: sweeps a magnifying glass around.
- **Running a command:** types at a little terminal.
- **Thinking:** looks up, with a thought bubble.
- **Running a subagent:** a tiny helper hammers alongside it.

It also reacts when something happens:

- **Committed!** or **Tests passed!**: jumps for joy with sparkles after a successful `git commit` or test run (pytest, npm test, jest, vitest, go test, cargo test, swift test and more).
- **Oops:** winces `> <` when a tool fails. Pressing Esc doesn't count.

#### Several sessions

With more than one Claude session open, the big mascot shows the one that matters most and each other session gets a little buddy at the right end of the bar: hammering, shrugging with a **?** when it needs you, hopping when it's done, or dimmed while it waits for a prompt. Up to 4 buddies show at once.

Each running session has its own colour: the first is Claude orange, then blue, green, purple, pink and yellow. To see which terminal is which, look at the bottom of Claude Code in Terminal: the status line shows a dot in that session's colour, like **● blue**. (If you use your own status line, see [Already have a status line?](#already-have-a-status-line).)

Tap the big mascot or a buddy to jump to that session. Tapping a buddy also makes it the big mascot: it stays there, showing its own status, until it ends, stepping aside only while another session needs you. Switching to a window works the same way: when you move to a VS Code, Terminal or iTerm2 window with a Claude session, that session becomes the big mascot (turn this off with **Follow the window you're in** in the menu). In Terminal and iTerm2 it brings forward that session's own window and tab; macOS asks for permission the first time. In VS Code (and Cursor, Windsurf, VSCodium) it switches to the window that has that session's project open, even on another Space or in full screen; this needs Accessibility permission (System Settings → Privacy & Security → Accessibility). If a tap doesn't switch windows after you allowed it, remove Touchbar Claude from that list with − and tap a buddy again to be asked afresh. Other apps, like the Claude app, come to the front as a whole.

#### Sound effects

Off by default. Turn them on from the menu bar icon → **Sound effects**. They use built-in macOS sounds: a chime when Claude needs you, a ta-da when it's done, a pop for a commit or passing tests, and a soft bonk when something fails.

#### Napping

After 2 minutes with nothing happening, the mascot dozes off where it stands. It wakes when Claude gets busy, a session starts or ends, or you tap, hold or pet it.

#### Tired and stressed

- **Tired** (dozing, with z's): the session's context window is at least 80% full. Try `/compact`.
- **Stressed** (trembling and sweating): your 5-hour or weekly usage limit is at least 80% used.

#### Stretch timer

After an hour of Claude working, once it's idle the bar asks **Stretch timer?**

- Tap **5m**, **10m** or **15m** to start a countdown. It shows on the bar, even while Claude works.
- While the timer runs, the mascot stays put and stretches every 30 seconds.
- When the timer ends, the mascot does a full stretch and the bar pops up.
- Tap **Skip**, or ignore the prompt for 20 seconds, and it asks again after another hour of work.
- To cancel a running timer, use the menu bar icon → **Cancel stretch timer**.

#### Morning yawn

The first time the bar is idle each morning (6 to 11), it yawns.

<br>

## Tap and hold (｡- .•)

- **Tap** the bar to jump back to your Claude session.
- **No session running?** The mascot wanders along the bar on its own. Tap once to see **Tap to start Claude**, then tap again to open Terminal and start `claude` in your home folder.
- **Pet** the mascot by dragging a finger back and forth over it while it isn't busy: it smiles, puts on a bow and jumps for joy.
- **Hold** the mascot to see details about the session.
- **Change model or effort:** in that view, tap **MODEL**, choose **Model** or **Effort**, then tap an option. The app types `/model` or `/effort` into the session's Terminal tab (Terminal only, and only while Claude is idle). macOS asks for permission the first time. Claude Code also saves the choice as your default. With no session running, the choice applies to sessions you start from the bar.

What you see depends on where you're using Claude Code:

| Detail | Claude app | Terminal |
|---|:---:|:---:|
| Model and effort | ✓ | ✓ |
| Context used | ✓ | ✓ |
| Context limit | – | ✓ |
| 5-hour and weekly usage | – | ✓ |
| Session cost (API key only) | – | ✓ |
| Project and branch | ✓ | ✓ |

#### Claude app

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-30 at 1 19 04 AM" src="https://github.com/user-attachments/assets/8e0b7f41-957c-474d-b4ed-5280b057588b" />

<br>

#### Terminal

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-30 at 1 20 00 AM" src="https://github.com/user-attachments/assets/5912ab0d-c8c7-4812-9372-39adf184c05e" />

<br>

### Why can't I see my usage limits? (≖_≖ )

Claude Code only shares usage limits with Touchbar Claude from a terminal session (Terminal, iTerm2 or VS Code's terminal), and only for Claude subscriptions, not API keys.

Usage limits are per account, so once any terminal session has shared them, every session shows them, including ones in the VS Code extension panel and the Claude app. They're tagged with the account that's logged in, so after you switch accounts you never see the old account's numbers.

Touchbar Claude hides them when they might be out of date: they show for up to 5 minutes after Claude's latest reply in a terminal session. If they're missing, send a message in a terminal session and hold the mascot again.

If you use your own status line, see [Already have a status line?](#already-have-a-status-line)

<br>

## Pages: commands and stats (⌐■_■)

Three buttons on the right of the bar switch pages:

- **Mascot:** everything above.
- **/ (commands):** every slash command you can use: Claude Code's own, your project's commands and skills, yours in `~/.claude`, and your plugins' and claude.ai-synced skills. Slide to scroll and tap one to type it into the session you're using (or the one the bar is about), which is brought forward first. It's typed without pressing Return unless you turn on **Run slash commands right away**. This needs Accessibility permission, and works in Terminal, iTerm2, VS Code's terminal and the VS Code extension panel. Terminal-only commands are left out for the extension panel and the Claude app.
- **Stats:** who's logged in and their plan, 5-hour and weekly usage, the current session's context, and today's tokens, prompts and sessions across every session.

When Claude needs you, the bar jumps back to the mascot page.

On a 13-inch MacBook Pro the Touch Bar is narrower, so the page is shrunk to keep the buttons in view. To change its width: `defaults write com.touchbarclaude.app pageWidth -float 480`, then restart Touchbar Claude.

<br>

## Menu bar icon (˶ᵔ ᵕ ᵔ˶)

Click the Touchbar Claude icon in the menu bar for:

- **Status:** what Claude is doing right now.
- **Show on Touch Bar** / **Hide from Touch Bar**
- **Keep on Touch Bar:** brings the bar back on every status change.
- **Pop up when status changes:** brings the bar back when Claude needs you or finishes.
- **Sound effects:** plays a sound when Claude needs you, finishes, commits, passes tests or hits an error.
- **Follow the window you're in:** on by default. Switching to a window with a Claude session makes it the big mascot.
- **Run slash commands right away:** presses Return after typing a command from the / page.
- **Only while Claude is running:** on by default. The bar, the Control Strip mascot and this icon hide a few seconds after the Claude app and every Claude Code session have quit, and come back when one starts.
- **Cancel stretch timer:** shown only while a timer runs.
- **Preview animation:** plays any state without a session, for example Building, Needs you, Done + flag, Tired, Stressed, Napping, Stretch break, Morning yawn, the Stretch timer prompt, each tool costume, Committed!, Oops and Several sessions.
- **Quit Touchbar Claude**

<br>

## All the states (ﾉ◕ヮ◕)ﾉ

These are renders of each state from the app's drawing code, not photos of a Touch Bar. The files are in [`screenshots/`](screenshots).

| Feature | Screenshot |
|---|---|
| Ready (session open) | ![Ready](screenshots/01-ready.png) |
| Tap to start Claude (no session) | ![Tap to start Claude](screenshots/02-tap-to-start.png) |
| Building | ![Building](screenshots/03-building.png) |
| Needs you | ![Needs you](screenshots/04-needs-you.png) |
| Done + flag | ![Done](screenshots/05-done.png) |
| Tired (context full) | ![Tired](screenshots/06-tired.png) |
| Stressed (usage limit) | ![Stressed](screenshots/07-stressed.png) |
| Napping | ![Napping](screenshots/08-napping.png) |
| Petting | ![Petting](screenshots/09-petting.png) |
| Stretch break | ![Stretch break](screenshots/10-stretch-break.png) |
| Morning yawn | ![Morning yawn](screenshots/11-morning-yawn.png) |
| Stretch timer prompt | ![Stretch timer prompt](screenshots/12-stretch-timer-prompt.png) |
| Stretch timer countdown | ![Stretch timer countdown](screenshots/13-stretch-timer-countdown.png) |
| Hold: model, context, usage | ![Details](screenshots/14-details.png) |
| Change model | ![Model picker](screenshots/15-model-picker.png) |
| Change effort | ![Effort picker](screenshots/16-effort-picker.png) |
| Next session (no session open) | ![Next session](screenshots/17-next-session.png) |

<br>

## Install („• ֊ •„)

Open Terminal and go to the project folder:

```bash
cd path/to/touchbar-claude
```

Run the installer. It builds the app, sets up the Claude Code hooks and starts it:

```bash
./install.sh
```

To have it start on its own every time you log in, run this once instead:

```bash
./install.sh --login
```

### Already have a status line?

The installer leaves your status line in place, so the context limit, usage and session colour dot won't show.

To get both, add this near the top of your status line script:

```bash
input=$(cat)
[ -x "$HOME/.claude/claudebar/claudebar-statusline.sh" ] && printf '%s' "$input" | "$HOME/.claude/claudebar/claudebar-statusline.sh"
```

If your script already has a line like `input=$(cat)`, add only the second line below it, using your own variable name. This works for shell scripts (bash, zsh or sh).

Thanks to [@TheIrrelevant](https://github.com/TheIrrelevant) for the tip!

<br>

## Everyday use (๑'ᵕ'๑)⸝*

You only need to install once. After that:

- **Start it** (for example after restarting your Mac): `open "build/Touchbar Claude.app"`
- **After changing the code:** `./build.sh`, then quit Touchbar Claude from its menu bar icon and open it again
- **Preview an animation:** menu bar icon → Preview animation
- **Stop it:** menu bar icon → Quit Touchbar Claude

The first time you change the model or effort from the bar, macOS asks whether Touchbar Claude may control Terminal. Click **Allow**. You can change this later in System Settings → Privacy & Security → Automation.

<img width="307" height="233" alt="image" src="https://github.com/user-attachments/assets/55aa0922-937b-41c1-bb30-450b2f58749b" />

<br>

## Updating 〜⁠(⁠꒪⁠꒳⁠꒪⁠)⁠〜

Touchbar Claude doesn't update itself. To get the latest version, go to the project folder and pull the changes:

```bash
cd path/to/touchbar-claude
git pull
```

Then run the installer again. It rebuilds the app, refreshes the Claude Code hooks and restarts Touchbar Claude:

```bash
./install.sh
```

If you set it up to start at login, use `./install.sh --login` instead.

To hear about new versions, click **Watch → Custom → Releases** at the top of the GitHub page.

<br>

## Credits (っ˘ω˘ς )

Thanks to [@stsak19](https://github.com/stsak19) for the slash command and stats pages, usage shared across sessions and accounts, showing only while Claude is running, the 13-inch layout and stable local signing ([their fork](https://github.com/stsak19/touchbar-claude)).

Thanks to [@DaliaAbb](https://github.com/DaliaAbb) for tap to start, the roaming and napping mascot, tired and stressed moods, petting, the stretch timer, the morning yawn and model and effort choices from the bar ([their fork](https://github.com/DaliaAbb/touchbar-claude)).

<br>

## Uninstall (•́ ᴖ •̀)

```bash
./install.sh --uninstall
```

<br>

## License

Made by [Janelle Tan](https://github.com/nokzon). Released under the [MIT License](LICENSE).

If you share or build on this, please keep the copyright notice and link back here.

The MIT License also applies to all earlier versions of this project.
