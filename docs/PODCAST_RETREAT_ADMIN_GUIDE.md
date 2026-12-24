# ALIVE Nigeria Podcasts & Retreats — Admin Upload Guide

This guide explains how admins upload both:
1. **Grouped Events (Retreats, Conferences, MEC, Camp Meetings)** with multiple speakers (e.g., 8 speakers) under one Theme.
2. **Single Standalone Programs / Sermons** (one speaker, one audio message).

---

## Architecture at a Glance

| Level | Represents | Fields |
|---|---|---|
| **Podcast (Series / Program)** | A Retreat, Conference Theme, or Standalone Program | Theme Title, Category (`Retreat`, `MEC`, `Youth`, etc.), Theme Cover Image, Theme Description, Lead Speaker / Ministry, optional Intro/Trailer audio |
| **Episode (Speaker Session)** | Each individual Speaker's message under that Theme | Session Title, **Speaker Photo**, **Speaker Name**, **Short Speaker Bio / Role**, Session Description, Duration, Publish Date, **Audio File** (auto-optimized to 80 kbps `.m4a`), **Synced WebVTT (`.vtt`) Transcript**, and **Study Notes** |

Every speaker/session under a Retreat gets **its own dedicated audio slot, its own synced `.vtt` transcript, and its own study notes**.

---

## Scenario A: Uploading a Grouped Retreat / Conference (e.g., 8 Speakers under One Theme)

### Step 1 — Create the Retreat / Conference Theme (Once)
1. Open **Admin → Tracts & Podcasts → Podcasts**.
2. Tap **Add Podcast**.
3. Fill in the Retreat / Conference details:
   - **Title:** e.g., `The Loud Cry Retreat 2026`
   - **Category:** `Retreat` (or `MEC`, `Youth`, etc.)
   - **Speaker / Ministry:** e.g., `ALIVE Nigeria Retreat Speakers`
   - **Description:** Full overview of the retreat theme and Scripture focus.
   - **Cover Image:** Upload the Retreat Theme banner/flyer.
   - **Intro / Trailer Audio (optional):** Upload a short retreat promo or leave blank.
4. Tap **Add Podcast** to save the theme container.

### Step 2 — Add Each of the 8 Speakers as Episodes under That Theme
1. On the newly created Retreat card (`The Loud Cry Retreat 2026`), tap **Manage Episodes → Add Episode**.
2. For **Speaker 1** (and repeat for Speakers 2 through 8):
   - **Episode Title:** e.g., `Session 1: Standing Strong in Today's Battle`
   - **Session / Message Description:** Brief summary of that session.
   - **Speaker / Preacher section:**
     - Tap **Photo** to upload the speaker's portrait (`jpg` / `png` / `webp`).
     - **Speaker Name:** e.g., `Pastor Samuel Adeyemi`
     - **Short Speaker Bio / Role:** e.g., `Guest Speaker • ALIVE Nigeria Youth Director`
   - **Duration & Publish Date:** Enter session duration (e.g., `42:15`) and date.
   - **Audio File:** Pick the speaker's audio file (`.mp3`, `.m4a`, `.mpeg`, `.wav`, `.aac`, `.ogg`, etc., up to 200 MB).
     - Large files are automatically compressed server-side by `media.alivenigeria.org` to **80 kbps AAC `.m4a`** to save storage and listener data.
   - **Synced Transcript (WebVTT `.vtt`):**
     - Leave blank with **"Auto-generate synced WebVTT on save"** turned **ON** (or click **Auto-Generate `.vtt`** to preview before saving).
     - Powered by Gemini AI (`gemini-3.5-flash-lite` → `gemini-3.1-flash-lite-preview`) on `media.alivenigeria.org`.
   - **Study Notes (optional):** Paste sermon outline, key Bible verses, or reflection questions.
3. Tap **Add Episode**. Repeat until all 8 speakers are added.

### What the Listener Sees (Grouped Retreat)
1. On the **Podcasts** tab, the listener sees **one clean Retreat Card** showing the **Theme Cover Image**, **Theme Title**, category badge, and episode count (`8 Episodes`).
2. When they tap the Retreat Card, a sheet opens showing:
   - The **Retreat Theme Cover & Description** at the top.
   - The list of all **8 Speaker Sessions** below — each row displaying the **Speaker's circular photo** (with play/pause overlay), **Session Title**, **Speaker Name & Short Bio**, and **Duration / Date**.
3. Tapping any session opens the **Modern Podcast Player** featuring:
   - The **Speaker's photo** (or Retreat cover if no photo was uploaded).
   - **Synced Live Transcript (`.vtt`)** that highlights and scrolls word-by-word in sync with playback (tapping any line jumps straight to that timestamp).
   - **Study Notes** tab displaying that speaker's outline/verses.
   - **Download** for offline listening and **Share**.

---

## Scenario B: Uploading a Single Standalone Program / Sermon

You can upload a standalone message in one of two ways:

### Option 1 (Recommended — Full Player, Synced `.vtt`, and Study Notes)
1. Create a Podcast for the ongoing series (e.g., `Sabbath Sermons` or `Weekly Devotionals`) with a general cover image, **or** create a dedicated Podcast for that one special program.
2. Add the sermon as an **Episode** under it with the speaker's photo, name, bio, audio file, auto-generated `.vtt`, and notes.
   - *Why recommended:* Gives listeners the full episode list, speaker card, synced `.vtt` transcript, study notes, offline download, and audio compression.

### Option 2 (Quick Single-Audio Program)
1. Tap **Add Podcast** and upload the Cover Image, Title, Speaker, Description, and **Audio File** directly on the Podcast form (with **Auto-Generate `.vtt`** enabled).
2. Listeners can play it directly from the Podcast card without creating a separate episode.

---

## Quick Troubleshooting
- **Long sermons (> 20 MB):** Automatically split into 10-minute chunks by `ffmpeg` on `media.alivenigeria.org` and stitched back into one seamless `.vtt` file.
- **Updating a Speaker Photo or Transcript later:** Open **Admin → Podcasts → Manage Episodes**, tap **Edit** on that episode, replace the photo/notes/transcript, and save.
