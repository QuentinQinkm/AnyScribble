# Before making the repository public

The first release candidate is a source checkout. The following checks are separate from publishing signed binaries.

## Publication checks

- [ ] Confirm the right to redistribute the MacRemote-derived bridge in [VirtualScreen.m](Mac/VirtualScreen.m) and its header under the project license. Keep a record of the source and required notices. If rights are unclear, omit the bridge and disable Extend in the public build. Mirror does not require a virtual display.
- [ ] Confirm the copyright credit, the [license](LICENSE) and how people should request commercial permission. Review the custom terms with counsel before relying on them for paid licensing. Check permissions for any outside contributions separately.
- [ ] Review all commits and branches that will become public. Check author emails, screenshots, sample data, signing details, credentials and recorded media. Removing a file in a later commit leaves earlier versions in history.
- [ ] Have someone run the [quick start](README.md) from a fresh clone on another Mac with their own signing team. Try the first session without Codex installed.
- [ ] On a physical iPad and Mac, verify one-time pairing, permission denial and recovery, Mirror, Pencil alignment after zoom, audio sync, saved files, and disconnect during recording. Verify that Pencil clicks start off and turn off at session end.
- [ ] Check **Save only** and **Send All** separately with a disposable chat and synthetic content. Verify that retry cannot send twice, the destination stays fixed during a take, and queued files can be found and removed.
- [ ] Decide how to receive private security reports before opening public issues. Publish only after an explicit visibility decision.

## Improvements to prioritize

1. **Make the first pairing easier.** The one-time code has 20 characters. Try a QR option with a manual fallback. Keep the Mac's explicit Mirror action and avoid silently saving a device.
2. **Show exactly what will leave the device.** Preview the destination, audio duration and selected images before sending. Include a warning when earlier frames contain erased marks or hidden windows. Let users cancel without losing the local take.
3. **Give recordings a cleanup screen.** Show the storage used by movies and queued takes. Distinguish pending requests from completed ones before deleting any files.
4. **Separate experimental extension support.** Make a Mirror-only build possible without private display APIs. Test that build on a second Mac before considering binary distribution.
