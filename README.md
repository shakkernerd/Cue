# Cue

Cue is a macOS menu bar app that turns screen edges into shortcuts. Push your pointer against any outer edge to send a keystroke, run a shell command or launch a script.

The automation below opens Terminal when you hold **Control** and push against the **right edge**.

![Cue watching three automations with Control and the right edge mapped to the shell command open -a Terminal](docs/terminal.png)

**More automations you can set up**

- **Control + left** → Open the screenshot toolbar with ⇧⌘5.
- **Option + top** → With Safari active, focus the address bar with ⌘L.
- **Option + bottom** → Run your project setup script, `~/bin/start-work.sh`.

## Get started

You’ll need macOS 14 or later and Swift 6 from Xcode or the Command Line Tools. Run these commands from the repository root.

```bash
scripts/build-app.sh
cp -R build/Cue.app /Applications/
open /Applications/Cue.app
```

## Open Terminal from the right edge

1. On first launch, choose **Use example**. To return, choose **Manage Automations…** in the Cue menu.
2. Check that the draft shows **Right**, **Control** and `open -a Terminal`.
3. Choose **Try gesture** to preview without running the command, then **Save**.
4. If prompted in the editor, choose **Open System Settings…** and turn on **Cue** under **Privacy & Security → Accessibility**.

When Cue says **Watching**, hold only Control, push against the right edge and rest there for 150 ms. Move away before pushing again.

## Why I built Cue

I share one monitor between two Macs and wanted the input to switch as I moved my mouse between them.

---

[Setup and signing](docs/guide.md#build-and-install) · [Automations and JSON](docs/guide.md#configure) · [Troubleshooting](docs/guide.md#troubleshooting) · [MIT license](LICENSE)
