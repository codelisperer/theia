# Screen recordings and app demos

## Bringing a recording in
1. **Where it lives**: on shared storage (SharePoint, Drive), synced or linked into `inputs/media/`. Not in git and not in LFS. If a frame turns out to be sensitive, deleting the file removes it, but git history would keep it.
2. **Check it arrived intact**: compare the sha256 with the sender's (`shasum -a 256`).
3. **Probe it** for size, fps and duration. Recordings arrive at odd sizes (2554×1348 at 58 fps, 1.892:1) and need normalising (see `ffmpeg-recipes.md`).
4. **Screen it**: step through it (a contact sheet every few seconds, then frame by frame around anything doubtful) looking for credentials, connection strings, host names, IP addresses, personal data, customer data and CUI. Record against mock data only.
   - Product and program names shown on purpose are a decision for the owner, so ask the owner rather than decide yourself. Record the answer in the manifest notes so it isn't asked again.
   - Claude can screen frames, but the owner confirms. The manifest says so (`screened_by: "frames screened by Claude; <owner> to confirm"`, later the owner's name).
5. **List it** in `inputs/manifest.json`: `file, sha256, bytes, source, owner, screened_by, screened_on, notes`. A derived file (converted, cut, sped up, built by `composite.py`) gets its own entry saying what it was made from.
6. **Never overwrite or delete a recording.** Converted files get a new name (`demo-2-1080p.mp4`, `demo-4-part2-2x.mp4`).

## Finding the cut points
- Pull a frame every second around the moment (`-ss T -frames:v 1` in a loop), then look at the frames. Cut on the last still frame before the motion starts, not on the motion.
- Write the cut points and speeds in the notes or the change list (setup screen 0:00–0:30 at 1x, main view 0:30–1:05 at 2x), so a re-record can reuse them.
- When a re-record has the same flow, check whether the old cut points still hold before reusing them.

## Recording a demo of your own app
- Pull the latest fixes and restart the local server before recording. Check the running build is the one you think it is.
- Watch a test recording for visual bugs before the real take: things that don't disappear, stuck tracks, effects that misbehave.
- **Effects tied to wall-clock time break when the simulation runs fast.** In a 3D simulation viewer, rocket trails and smoke lived for a fixed number of seconds, so at a high sim rate they piled up and looked stuck. The fix was to divide particle life by the playback rate (`rate = max(1, simDelta / wallDelta)`). Look for this whenever a demo is recorded at more than 1x.
- If you fix someone else's code so you can record, commit it on their branch with a clear message, and write them a short note on what changed and why (the owner may be away).
- Record the full scenario through to its end state (the app's own completion screen). A take that stops early limits the edit later.
- For a proof of concept while the real recordings are pending, split an existing recording into stand-ins and say so in the file names (`poc-*`) and the manifest.
