# Cue guide

[Back to Cue](../README.md) · [Triggers](#how-a-trigger-fires) · [Rules](#configure) · [Keys](#keys) · [Shell commands](#shell-commands) · [Troubleshooting](#troubleshooting)

## Requirements

- macOS 14 or later
- Xcode or the Xcode Command Line Tools with Swift 6

## Build and install

```bash
scripts/build-app.sh
```

This builds `build/Cue.app` and signs it. Copy it to `/Applications` and open it:

```bash
cp -R build/Cue.app /Applications/
open /Applications/Cue.app
```

Cue appears in the menu bar (no Dock icon). When Cue creates its config file, it opens the editor. Choose **Use example** for an **Open Terminal** draft that uses Control + right edge to open Terminal with `open -a Terminal`, or **Start from scratch** for a blank action. **Try gesture** previews the example without opening Terminal. **Cancel** leaves the file empty so you can try again.

If the file already exists, Cue starts in the menu bar, even with no rules. Choose **Manage Automations…** to return to the editor.

The script signs with the first Apple Development certificate in your keychain. Set `CUE_SIGN_IDENTITY` to a different codesign identity (name or SHA-1 hash), or to `-` for ad-hoc signing. Without a certificate it signs ad-hoc and prints a warning. macOS ties the Accessibility permission to the signature, so an ad-hoc build loses it on every rebuild.

You can also build and test without creating the app bundle.

```bash
swift build
swift test
```

## Allow Accessibility

You can edit, use **Try gesture** and save without granting access. Cue needs Accessibility to detect real gestures and post keystrokes. After saving your first rule, choose **Open System Settings…** in the editor and turn on **Cue** under **Privacy & Security → Accessibility**.

If you skip this step or already have rules, use **Allow in System Settings…** in the Cue menu or reopen the editor. Only these buttons request permission. Cue checks again every second while waiting for access to activate enabled automations.

## Watching status

Open the status in the editor title bar or click Cue in the menu bar. **Watching · 2** means two automations can fire. The menu shows both active and saved counts. An invalid edit leaves the last working automations in force and shows a config error until you repair the file.

- **Getting started** appears on first launch. **No automations** means the saved list is empty. Use the example or create an automation from scratch.
- **All off** means every saved automation is disabled. Turn one on in the sidebar.
- **Paused** suspends all automations until you choose **Resume Cue** or quit.
- **Needs access** means an enabled automation is waiting for [Accessibility](#allow-accessibility).
- **Watching failed** means access is allowed but Cue can’t listen for gestures. Cue retries automatically. Choose **Retry Watching** to try again immediately.

## Launch at login

Choose **Launch at Login** in the menu to start Cue automatically when you log in. The item is checked while Cue is registered as a login item, and choosing it again removes the login item. Cue reads the real status from macOS each time the menu opens, so the checkmark also follows changes you make under **System Settings → General → Login Items**.

macOS may ask you to allow the login item. Until you do, the item shows a dash instead of a checkmark, with **Launch at Login needs approval in System Settings** and an **Open Login Items Settings…** item that opens the pane. Cue never changes that setting itself. If macOS refuses to register or remove the login item, the menu shows the reason.

Cue registers the app you are running, so launch the copy you want at login, for example the one in `/Applications`, before turning it on.

## Pause and resume

Choose **Pause Cue** in the menu bar to cancel a gesture in progress and stop new shortcuts and shell commands. Commands already running continue. You can still edit rules, reload the config and use **Try gesture**.

Choose **Resume Cue** and push into an edge again to use the latest valid rules. Pausing leaves the config unchanged and ends when you quit Cue.

## How a trigger fires

Cue listens for pointer movement without blocking, delaying or changing it. The gesture detector reads modifier flags from pointer events and checks the current modifiers again at the end of the pause. It doesn’t monitor keystrokes.

An enabled rule fires once per arrival when all four conditions hold.

- The pointer is on an **outer** edge of its display. Only the part with no adjacent display counts. Where another display adjoins, the pointer crosses over instead of resting, so that part never fires.
- The pointer is still moving toward the edge when it reaches it. This is the **push**. A pointer placed or moved onto the edge by software has no push and does not arm the rule.
- **Exactly** the rule's modifier keys are held. Control + Option does not fire a Control rule. Caps Lock and Fn are ignored.
- The pointer **rests** there for 150 ms, and the same modifiers are still held at the end of it. A quick pass over the edge does nothing.

If watching is interrupted during a gesture, push into the edge again after watching resumes. Once a rule fires, move the pointer off that edge before pushing into it again.

## Configure

Open the Cue menu and choose **Manage Automations…** (⌘O) to open or return to the editor. The sidebar lists automations in file order. Each row shows a name above its trigger. Unnamed automations show the shortcut or **Shell command**. Select a row to see the full action. With the list focused, use the up and down arrows to move between automations.

If you switch automations, choose **New automation** or quit Cue with an unsaved draft, choose **Save**, **Discard** or **Keep Editing**. A failed save leaves the draft open. When switching or creating an automation, **Discard** reads the latest file and updates the rules Cue watches. If the automation you chose has disappeared, Cue applies the updated rules and keeps your draft open. If the file is missing or invalid, Cue keeps your draft and the last working rules.

Use the switch next to a saved automation to turn it off or back on. The change saves immediately, even while you edit another automation. Unsaved edits stay in the editor. Turning an automation off cancels a pending gesture and keeps its trigger reserved. **Try gesture** still works without running the action.

Click an arrow on the illustrated display to choose an edge. With an edge button focused, use the arrow keys to change the selection or press Space to choose that button. Under **Hold exactly**, select the combination of Control, Option, Shift and Command the gesture requires. Clear all four for a gesture with no modifiers. **Save** checks the whole config, including duplicate triggers, and writes the change in place in the rule list. Saving formats the JSON with canonical modifier names and order. **Discard** returns to the saved rule. Closing the window keeps an unsaved draft while Cue remains open.

### Creating an automation

Choose **New Automation…** (⌘N) in the Cue menu or **New automation** in the sidebar. Both start a draft with an unused edge and modifier combination. You can also press ⌘N in the editor. Cue leaves the shortcut blank. Record one or enter a shell command to enable **Try gesture** and **Save**. Until then, **JSON** shows a reminder to complete the action. **Cancel** returns to the previous selection. **Save** appends the draft after the existing rules and selects it.

### Naming an automation

Enter an optional name when creating an automation. To change it later, choose **Rename** from the **…** menu beside the title or right-click a sidebar row and choose **Rename**. Clear the field to remove the name. Choose **Save** to write your changes. Names may repeat. The trigger identifies the automation.

In JSON, add a string such as `"name": "Open Terminal"` alongside `trigger` and `action`. Cue leaves existing files untouched when opening them. Older versions reject rules with `name`, so remove this field before switching back.

### Duplicating an automation

Choose **Duplicate** from the **…** menu beside the title or right-click a sidebar row and choose **Duplicate**. Cue opens a draft with an editable copy name and the same action. Change the edge or modifiers to give it a free trigger, then choose **Save** to append it. **Cancel** leaves the original untouched. If every trigger is in use, **Duplicate** is unavailable until you free one.

### Deleting an automation

Save or discard any draft first. Right-click a row or open **Automation options** (…) beside the selected title and choose **Delete…**. Check the name and trigger, then choose **Delete** or **Cancel**. Deleting the last automation leaves an empty list in the config file. Choose **New automation** to start again.

### Choosing an action

For a **Keystroke** action, click **Press to record** or the current shortcut and press the new combination. Cue records the physical key position using the same US ANSI key names as the config file. Escape cancels, Tab moves focus, and unsupported keys leave the current shortcut intact. Recording edits the draft. If you record Command-S, holding S leaves the draft unsaved. Release it and press Command-S again, or choose **Save**, to apply your changes.

Under **Action**, choose **Shell command** and enter the command exactly as you would in your shell, including quotes, pipes and redirection. A blank command cannot be saved. Switch back to **Keystroke** to use a shortcut. Only the selected action is saved. Editing and saving a command never runs it. Cue runs the saved command when you trigger the rule.

**Try gesture** moves the illustrated pointer to the selected edge using the draft’s modifiers and waits for the usual dwell. The preview reports a match and skips the action. You can cancel a run or try it again before saving.

### External edits and JSON preview

**Advanced → Open Config** opens the JSON for external editing. If it changes while a draft is open, **Apply draft to latest automations** keeps the external changes and reapplies your edit before you save. If the original trigger was removed, discard the draft and select the rule again. A missing or invalid file leaves the last working rules active and the draft available.

Choose **JSON** to inspect the complete configuration that **Save** would write, including unsaved changes and the other rules in order. The JSON is read-only. Choose **Editor** to return to the same rule and draft. Switching to JSON stops a gesture preview. **Try gesture** returns to the editor to show the simulation.

### Configuration file

Rules live in `~/.config/cue/config.json`. Cue creates it on first launch with no rules.

```json
{
  "rules": []
}
```

In the Cue menu, choose **Advanced → Open Config** (⌘,) to edit it. Cue applies the file as soon as you save it, with no restart, however your editor saves: in place, by replacing the file, or by deleting and recreating it. Choose **Advanced → Reload Config** (⌘R) to read it again on demand.

Each rule has a `trigger` and an `action`. This configuration combines the four [README examples](../README.md). The last rule assumes you have an executable script at `~/bin/start-work.sh`. The address bar shortcut goes to the frontmost app, so use it while Safari is active.

```json
{
  "rules": [
    {
      "trigger": { "edge": "right", "modifiers": ["control"] },
      "action": { "shell": "open -a Terminal" }
    },
    {
      "trigger": { "edge": "left", "modifiers": ["control"] },
      "action": { "keys": "shift+cmd+5" }
    },
    {
      "trigger": { "edge": "top", "modifiers": ["option"] },
      "action": { "keys": "cmd+l" }
    },
    {
      "trigger": { "edge": "bottom", "modifiers": ["option"] },
      "action": { "shell": "~/bin/start-work.sh" }
    }
  ]
}
```

- `trigger.edge`: `left`, `right`, `top` or `bottom`.
- `trigger.modifiers`: the modifier keys that must be held, exactly: any of `control` (`ctrl`), `option` (`opt`, `alt`), `shift`, `command` (`cmd`). An empty list means no modifiers held.
- `action`: exactly one of
  - `keys`: the keystroke to post, written as modifiers and one key joined by `+`, such as `ctrl+shift+4`, `cmd+option+left` or `f13`. Case and spaces around `+` do not matter.
  - `shell`: a command to run, such as `"open -a Safari"` or `"~/bin/desk.sh"`. See [Shell commands](#shell-commands).

The optional `enabled` field defaults to `true`. Cue writes `"enabled": false` for disabled rules and omits the field for enabled rules. Older versions reject files that contain this field.

Two rules may not share the same edge and modifiers. When a trigger is taken, Cue shows which automation uses it and disables **Save** and **Try gesture**. Change the edge or modifiers to keep editing, or choose **View automation**. Choose **Keep Editing** to stay with your draft or **Discard** to open the other automation.

If the config has an error, the menu shows it with its location, for example `rules[0].trigger.edge: expected one of left, right, top, bottom`, and no rules from that file are used. While Cue runs, a save with an error, or deleting the file, keeps the rules from the last working save in force. The error shows until a save fixes it. **Open Config** on a deleted file starts a new config with no rules.

### Keys

| Name | Keys |
|---|---|
| Letters and digits | `a`–`z`, `0`–`9` |
| Punctuation | `-` (`minus`), `=` (`equal`), `[` (`leftbracket`), `]` (`rightbracket`), `\` (`backslash`), `;` (`semicolon`), `'` (`quote`), `,` (`comma`), `.` (`period`), `/` (`slash`), `` ` `` (`grave`) |
| Function keys | `f1`–`f20` |
| Navigation | `left`, `right`, `up`, `down`, `home`, `end`, `pageup`, `pagedown` |
| Other | `return` (`enter`), `tab`, `space`, `delete` (`backspace`), `forwarddelete`, `escape` (`esc`) |

Key names refer to positions on the **US ANSI** keyboard layout. Cue posts the key at that position, so with another layout active the character produced may differ. On a German layout `y` posts the key labeled Z.

The posted keystroke carries only the modifiers written in `keys`. The modifiers you are holding for the trigger are not added. A Control trigger with `"keys": "shift+f1"` posts Shift+F1, not Control+Shift+F1.

### Shell commands

This single rule appends a timestamp to a log file. Add it inside the `rules` array.

```json
{
  "trigger": { "edge": "bottom", "modifiers": ["control", "option"] },
  "action": { "shell": "date >> ~/cue.log" }
}
```

Cue runs the command with your login shell, the shell set for your user account (zsh unless you changed it), as `<shell> -l -c '<command>'`. So `~`, `$HOME`, pipes and redirection work, and so does the `PATH` your shell's login files set (`.zprofile`, `.bash_profile`, Homebrew's `shellenv`). Files read only by interactive shells, such as `.zshrc`, are not read. csh and tcsh do not accept `-l` together with `-c`, so with them Cue runs `<shell> -c '<command>'`, which reads `.cshrc` but not `.login`.

- The command starts in your home directory with Cue's environment.
- Cue does not wait for it. It starts the command and keeps watching, so a slow command such as `sleep 5` does not delay the next trigger. Each trigger starts a new run, even while an earlier one is still going, and a running command keeps running when Cue quits.
- Input is empty and output is discarded. To keep output, redirect it in the command, for example `my-script >> ~/cue.log 2>&1`.
- Cue logs each run's process ID when it starts and its exit status when it ends. A non-zero exit status or a signal is logged as an error (see [Troubleshooting](#troubleshooting)). The command text is not logged, since it can hold secrets.

## Troubleshooting

- **Nothing happens.** Check [watching status](#watching-status) in the menu. Check the [edge and modifiers](#how-a-trigger-fires), especially on a second display. **Try gesture** only simulates the rule.
- **A shortcut does something unexpected.** Check the active app, your macOS shortcut settings and the [keyboard layout](#keys).
- **A command works in Terminal only.** Use an absolute path to the executable and redirect output to a file. Check which [shell startup files](#shell-commands) set your PATH.

Use the macOS unified log to see fired rules, failed shell commands and config errors.

```bash
log show --last 1h --predicate 'subsystem == "com.shakkernerd.cue"'
```

Add `--info` to also see shell commands that ended successfully.

To inspect pointer events as you reproduce a problem, stream the log. Debug entries include pointer position, movement, modifiers and timing.

```bash
log stream --level debug --predicate 'subsystem == "com.shakkernerd.cue"'
```
