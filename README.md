# Clean Cuts for VLC

Watch movies and shows your way. Clean Cuts is a free add-on for [VLC](https://www.videolan.org/vlc/) that:

- **Skips scenes** you mark (violence, sexual content, nudity, drugs, or anything else).
- **Mutes swear words automatically.** It reads the video's subtitle file and mutes each word as it's spoken.
- **Masks swear words in subtitles**, so they show as `****`.
- **Lets you mark things while you watch.** Press *Mark start* / *Mark end*, or *Mute last 3s* when something slips by.
- **Lets you share your work.** Export a filter and send it to friends, or add it to the community library here so anyone can download it. Filters line up automatically even if someone else's copy of the video has slightly different timing.

Your original video file is never changed. Filtering happens live as it plays.

---

## Contents

- [Installation](#installation)
- [Usage](#usage)
  - [Watching with a filter](#watching-with-a-filter)
  - [Swear words and subtitles](#swear-words-and-subtitles)
  - [Marking scenes while you watch](#marking-scenes-while-you-watch)
  - [Choosing what to filter](#choosing-what-to-filter)
  - [Finding filters online](#finding-filters-online)
  - [Sharing a filter](#sharing-a-filter)
  - [Fixing timing](#fixing-timing)
- [Contributing a filter](#contributing-a-filter)
- [How it works](#how-it-works)
- [Troubleshooting](#troubleshooting)
- [Development](#development)

---

## Installation

You need **VLC 3.0 or newer** (Windows, Mac or Linux). There's nothing to build; Clean Cuts is a set of Lua scripts that VLC runs itself.

1. **Download** this repository: click **Code → Download ZIP** on GitHub and unzip it, or run:
   ```sh
   git clone https://github.com/greentree8/vlc-clean-cuts.git
   ```
2. **Quit VLC** if it's running.
3. **Run the installer** from the downloaded folder:
   - **Mac / Linux:** open Terminal in the folder and run
     ```sh
     ./install.sh
     ```
   - **Windows:** right-click `install.ps1` → **Run with PowerShell**. If Windows blocks it, open PowerShell in the folder and run
     ```powershell
     powershell -ExecutionPolicy Bypass -File install.ps1
     ```
4. **Start VLC.**

The installer copies three scripts into your VLC folder. It also turns on Clean Cuts' background script in VLC's settings, which is what does the skipping and muting during playback. A backup of your VLC settings is saved next to the original as `vlcrc.cleancuts-backup`.

To **update**, download the new version and run the installer again. To **uninstall**, run `./install.sh --uninstall` (or `install.ps1 -Uninstall` on Windows).

<details>
<summary><b>Manual installation</b> (if you'd rather not run the installer)</summary>

1. Copy the files from this repo's `lua` folder into your VLC user Lua folder, keeping the sub-folders:

   | System | VLC user Lua folder |
   |---|---|
   | Windows | `%APPDATA%\vlc\lua\` |
   | Mac | `~/Library/Application Support/org.videolan.vlc/lua/` |
   | Linux | `~/.local/share/vlc/lua/` (Snap: `~/snap/vlc/current/.local/share/vlc/lua/`, Flatpak: `~/.var/app/org.videolan.VLC/data/vlc/lua/`) |

   You should end up with `lua/extensions/cleancuts.lua`, `lua/intf/cleancuts_intf.lua` and `lua/modules/cleancuts.lua`.
2. Turn on the background script. In VLC, open **Preferences**, switch to **Show settings: All** (bottom left), and go to **Interface → Main interfaces**. In **Extra interface modules**, enter:
   ```
   luaintf{intf=cleancuts_intf}
   ```
   (If something is already there, add it to the end with a `:` in between.) Save, then restart VLC.
</details>

## Usage

Open the Clean Cuts window while a video is playing:

- **Windows / Linux:** **View → Clean Cuts**
- **Mac:** **VLC → Extensions → Clean Cuts** (look for an *Extensions* submenu)

The window can stay open while you watch. Filters still play when it's closed, because the background script does the work.

When a video with a filter or subtitle file starts, a message such as *"Clean Cuts: 4 skips, 2 mutes; 17 words muted from subtitles"* appears briefly in the corner of the video.

### Watching with a filter

Clean Cuts loads a filter automatically when you play a video, from either:

- **A file next to the video** with the same name and `.cleancuts.json` on the end. Example: `Movie.mkv` + `Movie.cleancuts.json`. This is how you use a filter someone sent you: put it in the same folder as the video and rename it to match.
- **Your personal library.** Filters you make or download are saved there and found automatically the next time you play that file.

### Swear words and subtitles

If the video has a subtitle file (`.srt`) with the same name in the same folder, Clean Cuts:

- **mutes each swear word** when it's spoken. You don't need to mark anything.
- **loads a masked copy of the subtitles**, with the words shown as `****`. If VLC shows both subtitle tracks, pick the masked one under **Subtitle → Sub Track**.

**No subtitle file?** Use VLC's built-in subtitle downloader: **View → VLSub** (Mac: **VLC → Extensions → VLSub**). Search, then download. It saves the `.srt` next to the video with the right name.

For an `.mkv`, Clean Cuts can scan the subtitle track selected in VLC when [MKVToolNix](https://mkvtoolnix.download/) command-line tools (`mkvmerge` and `mkvextract`) are installed and discoverable by Clean Cuts (macOS/Linux). On Mac with Homebrew, install them with `brew install mkvtoolnix`. Text SubRip and ASS/SSA tracks are supported. Bitmap tracks such as PGS and VobSub, unavailable tools, and tracks Clean Cuts cannot identify are skipped; it won't scan a different embedded language as a substitute. This automatic scan adds mute events and can create a masked sidecar track when masking is enabled.

Options in the **Subtitles & swear words** section:

| Option | What it does |
|---|---|
| Mute swear words automatically | On by default. |
| Mask them in subtitles | On by default. |
| Mute just the word / the whole line | *Word* (default) estimates when the word is spoken and mutes about a second. *Whole line* mutes the entire subtitle line: safer, but you lose more dialogue. |
| Add subtitle swear words to this filter | Saves the mutes into the filter itself, so you can fine-tune them and share them with people who don't have subtitles. |

**The word list** is a plain text file you can edit; its location is shown in the window. One word or phrase per line, and `damn*` matches *damn, damned, damnit*. It comes with common profanity, milder words and slurs. Religious exclamations are included but turned off; remove the `#` in front of the ones you want.

### Marking scenes while you watch

1. Choose **Skip scene** or **Mute audio**, and a category (Language, Sexual content, Nudity, Violence/gore, Drugs/alcohol, Other).
2. Press **Mark start** when it begins and **Mark end** when it's over.
3. Or use a shortcut when something catches you off guard:
   - **Mute last 3s:** mutes the 3 seconds you just heard.
   - **Skip last 10s:** skips the 10 seconds you just saw, using the selected category.

Each item appears in the list. Select one to:

- **Go to:** jump to 3 seconds before it, to check it.
- **Start / End ±½s:** fine-tune the edges.
- **Delete:** remove it.

Changes are saved and take effect immediately.

Use **Test mute (2s)** and **Test skip (+5s)** beside the marking status to check that playback filtering is active. These temporary checks do not add events to your filter; Clean Cuts shows a brief on-screen message when each one runs.

Optionally, fill in **Title / season / episode** and press **Save info** (it's guessed from the file name). This matters when you share.

> **Tip:** while marking, uncheck **Filtering on** (under *What to filter*) and press *Apply settings*, so earlier skips don't jump you around. Turn it back on when you're done.

### Choosing what to filter

Under **What to filter**, check the categories *you* want filtered and press **Apply settings**. For example, you might mute language but not skip violence. These settings are yours and aren't part of shared filters, so one filter works for families with different preferences.

### Finding filters online

1. Play the video.
2. In **Find & share filters**, check the search text (it's filled in from the file name) and press **Search online**.
3. Pick a result and press **Download**. Results marked *✓ exact match for your file* were made from an identical copy.

The filter is saved to your library and lined up with your copy automatically (see [Fixing timing](#fixing-timing)).

### Sharing a filter

Press **Export to share**. Clean Cuts saves a clean copy (without your personal settings) and shows where it is. Then either:

- **Send it** by email, text, Google Drive and so on. The other person puts it next to their video and renames it to `<video name>.cleancuts.json`.
- **Add it to the community library** so anyone can find it with *Search online*. See [Contributing a filter](#contributing-a-filter).

For the best results, have the video's `.srt` next to it when you export. Clean Cuts then includes the subtitle timing, which lets other people's copies line up automatically.

### Fixing timing

Different copies of the same episode (streaming, DVD, Blu-ray, different rips) often start a few seconds apart, or run at slightly different speeds. When a filter made from someone else's copy is loaded, Clean Cuts:

1. **Uses it as-is** if your file is identical to the author's.
2. **Auto-aligns** if both of you have subtitles. It compares the filter's subtitle timing with your `.srt` and works out the offset (and any speed difference, such as 25 vs 23.976 fps).
3. **Falls back to a manual offset** otherwise.

The **Timing** line shows which one it used, e.g. *"auto-aligned +3.52s"*. If skips land early or late, use the **−1s / −0.1s / +0.1s / +1s** buttons to nudge the whole filter. Use **Go to** on an item to check the result. Press **Auto-align** to redo the automatic alignment (for example, after adding a subtitle file).

## Contributing a filter

Filters live in the [`filters/`](filters/) folder, one file per movie or episode:
`filters/<title>/<s01e02 or year>.json`. The exact path is shown when you press **Export to share**.

**The easy way (no git):**

1. In this repository on GitHub, go to the `filters` folder and click **Add file → Upload files**.
2. Upload your exported file. In the file-name box, type the path shown in Clean Cuts (e.g. `the-office/s02e05.json`).
3. Choose **Create a new branch … and start a pull request**, and submit.

**With git:** fork the repo, copy your file into `filters/…`, run `python3 tools/build_index.py --check`, and open a pull request.

An automatic check validates every pull request. Once a filter is merged, the search index (`index.json`) is rebuilt automatically, and the filter shows up in **Search online**.

Guidelines:

- **Categorize honestly** so viewers can choose what to filter.
- **Keep skips tight.** Skip what needs skipping, not whole scenes when a few seconds will do.
- **Export with a subtitle file** next to the video, so others can auto-align.
- **Use notes.** The `notes` field in the JSON is a good place to say which version you used (e.g. "Disney+ stream", "Blu-ray").

<details>
<summary>Filter file format</summary>

```json
{
  "format": "cleancuts",
  "version": 1,
  "title": "The Office",
  "season": 2,
  "episode": 5,
  "author": "your name (optional)",
  "notes": "Made from the Blu-ray release",
  "media": { "duration": 1312.4, "oshash": "8e245d9679d31e12", "filename": "The.Office.S02E05.mkv" },
  "sync": { "cues": [12.34, 15.02, 18.9] },
  "events": [
    { "start": 61.2, "end": 75.0, "action": "skip", "category": "violence", "note": "" },
    { "start": 402.1, "end": 403.3, "action": "mute", "category": "language" }
  ]
}
```

- Times are in seconds on the author's copy of the video.
- `action` is `skip` or `mute`.
- `category` is one of `language`, `sexual`, `nudity`, `violence`, `drugs`, `other`.
- `sync.cues` holds the subtitle line start times, used for auto-alignment.
- `media.oshash` is an [OpenSubtitles-style hash](https://trac.opensubtitles.org/projects/opensubtitles/wiki/HashSourceCodes) of the author's file, used to detect identical copies.
</details>

## How it works

Clean Cuts has two parts, because VLC add-ons can't run continuously on their own:

| File | What it does |
|---|---|
| `lua/extensions/cleancuts.lua` | The **Clean Cuts window**: marking, editing, timing, settings, search and export. |
| `lua/intf/cleancuts_intf.lua` | The **background script** VLC starts with every launch. It checks the playback position 20 times a second, jumps past skips, mutes audio during mutes, and loads masked subtitles. |
| `lua/modules/cleancuts.lua` | Shared code: filter files, subtitle parsing, word matching, auto-alignment, file hashing, online search. |

Your data is kept in VLC's user folder under `cleancuts/`:

- `library/`: your filters
- `export/`: files for sharing
- `subs/`: masked subtitles
- `words.txt`: the word list
- `settings.json`: your preferences

Muting uses VLC's mute switch, so your volume level isn't changed. If you had already muted VLC yourself, Clean Cuts leaves it muted.

## Troubleshooting

- **The window says "Background script not running."**
  - Run the installer again with VLC closed, or follow the manual setup above.
  - Then fully quit and restart VLC.
- **Nothing gets skipped.**
  - Make sure **Filtering on** is checked and the item's category is checked under *What to filter*.
  - Check the **Timing** line. If it says *manual offset* and things are off, nudge it or add a subtitle file and press **Auto-align**.
- **Swear words aren't muted.**
  - For regular video files, Clean Cuts needs a matching `.srt` file next to the video. For `.mkv`, select a text subtitle track in VLC and install MKVToolNix command-line tools. Image-based tracks such as PGS/VobSub aren't readable by this scan.
  - Also check that the word is in your word list.
- **Muting is a little early or late.**
  - *Mute just the word* estimates timing from the word's position in the subtitle line. Switch to *Mute the whole line* to be safe.
  - Or use *Add subtitle swear words to this filter* and fine-tune individual mutes.
- **The Clean Cuts window doesn't appear in the menu.**
  - Check that `cleancuts.lua` is in the `lua/extensions` folder (see the table under *Manual installation*), then restart VLC.
- **Streams and discs:** Clean Cuts works best with video files. Online streams and DVDs played straight from the disc can still use filters, but can't be identified or auto-aligned.

## Development

The tests run inside a real VLC (headless, with no window and with a throwaway settings folder, so your setup is untouched). They cover:

- word matching and subtitle handling;
- auto-alignment;
- the extension's buttons (with a simulated window);
- real playback, checking that skips and mutes happen at the right moments.

```sh
./tests/run_tests.sh
```

Requirements: VLC 3 and Python 3. Set `VLC=/path/to/vlc` if VLC isn't in the default location.

`python3 tools/build_index.py` validates `filters/` and rebuilds `index.json`. A GitHub Action does this on every push.
