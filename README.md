# AnyScribble

**An experiment in giving instructions with your voice and Apple Pencil.** Draw over your Mac screen from an iPad while you explain a change. AnyScribble records the screen, your voice, and the timing of each stroke. Keep the recording locally or send it to a Codex chat.

For example, circle a button and say “move this here” as you draw an arrow. The recording preserves which button you meant, even if you erase the arrow before you finish speaking.

**Mac + iPad only for now.** I built this around the hardware I have. The Mac hosts the live session and the iPad is the drawing surface. You can also try Practice on the iPad alone. This is an early prototype, so expect rough edges.

**0.17** · macOS 15+ · iPadOS 18+ · [Windows and Android ports](#can-i-port-this-to-windows-or-android) · [Source-available license](#license)

![An arrow and a highlight on the card design in Practice mode](Notes/PracticeInk.png)

## Try it in the simulator

You can try the practice canvas without a Mac screen share, Apple Pencil, developer account, or Codex setup. Use a Mac with Xcode installed. The tested toolchain is Xcode 27.2 with Swift 6.4.2 in Swift 5 language mode.

1. Open [AnyScribble.xcodeproj](AnyScribble.xcodeproj) in Xcode. Choose the **AnyScribble** scheme and an iPad simulator, then press **⌘R**.
2. Drag across the middle stack of cards to draw. Select the arrow tool and point to the right stack. Try **Undo**, **Clear**, then **Undo** again.
3. Select **Pointer** to hide the ink and **Lecture** to bring it back. The simulator accepts direct touches. The physical iPad uses Apple Pencil for ink.

For a command-line build and quick checks, run these from the repository root. The scripts build without launching either app.

```sh
./build-target.sh mac
./build-target.sh pad
./Tests/Smoke.sh
```

## Run on your own iPad

Add your Apple account in Xcode. Create `Local.xcconfig` beside `Signing.xcconfig` with your team ID and a unique bundle prefix. Replace both example values. Git ignores this file.

```xcconfig
DEVELOPMENT_TEAM = YOURTEAMID
ANYSCRIBBLE_BUNDLE_PREFIX = com.example.yourname.anyscribble
```

Xcode appends `.mac`, `.pad`, and `.uitests`. Select the **AnyScribble** scheme and your iPad, then run. Switch to **AnyScribbleMac** and **My Mac** and run again. Both apps should now be open.

### Mirror and record

1. Leave Sidecar off. Allow local network access on both devices. On the Mac, choose **Pair iPad**. On iPad, tap the display icon at the top of the tool rail and enter the code. This pairing lasts one session.
2. Move private windows off the main display. Choose **Mirror** on the Mac and approve screen recording if prompted. If macOS asks you to restart, reopen the app and pair again.
3. Draw with Pencil, pan with one finger, and pinch to zoom. Use **Fit** to return to the full display. **Lecture** leaves your mouse alone. **Enable Pencil clicks** is optional and lets the iPad operate the real Mac pointer in **Pointer** mode.
4. Tap **Record**, allow the iPad microphone, and wait for the timer. Talk and draw, then tap **Stop**. Keep the Mac app open until the recording finishes. Choose **End Session** on the Mac when done.

**Live records the entire shared display**, including other windows you reveal while zoomed in. Practice records the iPad canvas. Both use the iPad microphone. A take started in Practice stays on iPad even if you begin mirroring halfway through.

| Where you start | Where to find the movie and timed stroke log |
| --- | --- |
| Practice | Files → On My iPad → AnyScribble → Recordings |
| Live | `~/Library/Application Support/AnyScribble/Recordings` on Mac |

## Send a take to Codex (optional)

[Install the local plugin](Agent/README.md#install-on-mac) and sign in to a compatible Codex CLI. After one-time pairing, paste a chat link or thread ID into the **Mac** panel and select **Link Chat**. Verify the destination before recording. The recent-chat picker requires a separately provisioned development pair.

Try saying “Describe the change I marked. Don’t edit any files.” Tap **Send All** only if you want the linked chat to act with its existing permissions. The online provider can receive audio and screen images, including earlier views. A queued request can leave media in `~/Library/Application Support/AnyScribble/Takes`. Check the chat before retrying a submission.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| Paired but still seeing cards | Choose **Mirror** on the Mac. Pairing alone keeps the desktop private. |
| No connection | Keep both apps in front, check Local Network access, cancel pairing, and use a fresh code. |
| No ink on the iPad | Use **Lecture** and a supported Apple Pencil. Finger gestures move the view. |
| Extension unavailable | Use **Mirror**. The experimental extended desktop relies on a private macOS API. |

[Full guide and recording format](GUIDE.md) · [Build and test notes](CONTRIBUTING.md) · [Experiments and limitations](RELEASE.md)

## Can I port this to Windows or Android?

Yes. A Windows host paired with an iPad, or an Android client paired with a Mac, would be interesting experiments. Neither is included here. You’re welcome to maintain a port in your own repository.

If you reuse AnyScribble code, the [license](LICENSE) still applies to that code on any platform. You can share a free, noncommercial port if you include the license, keep the notices, and identify your changes. Selling a port that incorporates AnyScribble requires separate written permission. If you build your own implementation from scratch using only the idea, this license doesn’t govern your independent code.

## License

You can use AnyScribble at work, charge clients for your own work, and share free noncommercial forks under the [AnyScribble Source-Available License 1.0](LICENSE). Selling the software, bundling it in a commercial product, or providing its features as a commercial service requires separate written permission. This includes modified versions.

For commercial licensing inquiries, contact [@QuentinQinkm](https://github.com/QuentinQinkm) through GitHub with a brief description of the intended distribution. Keep private business details out of public issues.
