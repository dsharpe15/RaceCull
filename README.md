# RaceCull

CullMaster sorts marathon JPEGs on an iPad. You point it at a Sony a6400 card, it scores every frame once, and it **copies** the files into tier folders. The card is never modified. A copied reject can be deleted from the Rejects viewer; that removes only the iPad copy. **Clear Rejects** and **Delete Production Copies** do the same for the whole active folder. The home screen and Files app show **CullMaster**. The Xcode target, bundle id (`com.<TEAMID>.RaceCull`), and the build workflows stay RaceCull.

It is an iPad-only SwiftUI app (iPadOS 17 or later). Face measurements come from Apple’s Vision framework. The tier rules, logs, manifest, and the small on-device grade model live in the `RaceCullCore` Swift package so they can be tested without an iPad.

Each JPEG that still needs scoring is read **once** off the card. The EXIF header and the scoring thumbnail come from that memory, and those same bytes are written into the tier folder. A photo already in the log is skipped from the filename, the file size, and the small EXIF header, without reading the whole JPEG again. On iPad, sharpness uses Accelerate. The built-in default runs 3 photos at a time so the USB read overlaps scoring. The summary file still records seconds per photo. Lower `maxConcurrent` in Thresholds if the iPad gets hot in a backpack.

## What a run produces

The default destination is the app’s Documents folder, which the Files app shows as:

`On My iPad → CullMaster`

Leave **Event / Race name** blank and the copies land directly in that folder:

```
T1/
T1Rescue/
T2/
T3/
Rejects/
  Blur/
  Exposure/
  FocusMiss/
  Empty/
  NearMiss/
logs/
  cull-features.csv
  cull-summary.txt
  cull-manifest.jsonl
  racecull-config.used.json
```

Type a name when back-to-back races should stay apart. Each card of that race gets its own folder, so a second SD card does not mix into the first card’s T1, T1Rescue, T2, T3, and Rejects. `Philadelphia Marathon` becomes:

`On My iPad → CullMaster → Philadelphia-Marathon → Card 1 → T1, T1Rescue, T2, T3, Rejects, logs`

The first card is created when you tap Start. No extra question. When you pick a new card for a race that already has a card, CullMaster asks first, for example “New card for Philadelphia Marathon?” and “Create Card 2 folders?”. Create makes those folders. Cancel leaves the cards you already have.

A race folder from an earlier version, with T1, T2, T3, and Rejects sitting directly inside the race, still opens. Those older folders do not need a `T1Rescue` directory until the first Keep or crop. A new SD card for that race gets its own card folder instead of mixing in.

`T1`, `T2`, and `T3` are the auto-cull keepers. `T1Rescue` holds Wave 2 Keep and crop saves. Rejects are filed by the main reason. A file that almost passed the last keeper test goes in `Rejects/NearMiss` so you can glance at it later. Exposure rejects are marked under, over, or both in the CSV and the summary.

If `DSC00001.JPG` is already in the destination, the copy is named `DSC00001_2.JPG`. The original on the card is left alone. a6400 names repeat across cards and after the counter rolls over, so the log is **not** keyed by filename. The key is filename + EXIF DateTimeOriginal + file size.

### Logs

`logs/cull-features.csv` has one row per scoring, including all 14 features, the 0–100 grade, the tier, the destination folder, and for rejects a primary reason, secondary reasons, closeness to T3 (0–100), and the exposure direction.

The 14 features are:

| Group | Columns |
| --- | --- |
| Face | `face_found`, `face_sharpness`, `frontal`, `both_eyes`, `face_size`, `face_exposure`, `edge_cut_or_blocked` |
| Sharpness | `sharpest_tile`, `background_sharpness`, `subject_background_ratio` |
| Exposure | `mean_brightness`, `highlight_clip`, `shadow_clip` |
| Frame | `misfire_empty` |

`logs/cull-summary.txt` is the human read. It has this run’s elapsed time, seconds per photo, and photos per second, then a waterfall of everything in the manifest:

```
  2000 in
  55 T1    1945 left
  500 T2    1445 left
  800 T3    645 left
  645 rejects
```

Rejects are then split into Blur, Exposure (under / over / both), FocusMiss, Empty, and NearMiss.

`logs/cull-manifest.jsonl` is one JSON object per line. A crash cannot tear up earlier lines. Re-open the app and tap Start: files already in the manifest are skipped.

In the Rejects viewer, **Delete** removes that copied JPEG from the iPad immediately, with no confirmation. The original on the card is left alone. The manifest keeps the row and clears the copy path, so a later run on the same folder does not copy the deleted photo back. Keep and Move are unchanged.

A dry run writes the same logs and does not copy. A later real run on the same card still copies those files. A real run is not repeated.

## How a photo gets its tier

Each photo is decoded once, down to a long edge of about 1800 pixels (ImageIO thumbnail, not the full 24 megapixel bitmap), scored once, and then the rules run in order. The first tier it qualifies for wins.

When more than one face is in the frame, CullMaster scores every face and keeps the best one. A sharp runner looking at the camera can put the photo in T1 even when a closer runner is turned away or soft. Ties go to the sharper face, then the larger face. A frame with no visible face is still a reject.

1. **T1** — a usable face, sharp, decent size, decent exposure, both eyes open, and yaw/roll inside the frontal limits (looking at the camera).
2. **T2** — a usable face that meets the T2 sharpness, size, and exposure bars. Profiles, eyes down, and sunglasses land here, and so does a runner looking at the camera who missed one T1 gate.
3. **T3** — a visible face or head that is not cut off and not blocked, at least `t3MinFaceSharpness`, on a frame that is sharp, sharper than the background, reasonably exposed, and not a misfire. A distant runner can land here when the face is smaller than T2. A frame with no face does not.
4. **Reject** — everything else. Nothing on the card is deleted.
   - **Empty** — no face was found, or a flat, black, or white frame (misfire). A no-face shot is not filed as NearMiss.
   - **Exposure** — too dark or too bright, or too much clipped shadow or highlight. The CSV says under, over, or both.
   - **FocusMiss** — the background is sharp and the subject is softer. Focus landed on the crowd. The subject region has to be sharper than the background (`t3MinSubjectBackgroundRatio`, default 1.10).
   - **Blur** — the frame or the face is soft. A blurry face does not pass because a sign or curb behind the runner is sharp.
   - **NearMiss** — it missed T3, but the worst failing gate is still within `nearMissMinCloseness` (default 70). Worth a look.

A face is “usable” when Vision finds it, it is larger than `usableFaceMinArea`, and it is not cut off by the frame edge or missing its landmarks. Tiny faces and edge-cut faces are not T1 or T2. A tiny face that is still visible and sharp can be T3, and the subject/background ratio is measured on that face. An edge-cut or blocked face is not T3. A frame with no face is Empty.

The 0–100 grade is separate from the folder. With no training it uses hand-set weights. After Train, it uses the saved logistic-regression weights. Changing the grade does not change which folder a photo is copied into. The thresholds do that.

Sharpness is the variance of a Laplacian over an 8×6 grid on the thumbnail. `sharpest_tile` in the CSV is that raw number. The defaults below are a starting point. After one race, sort the CSV by `sharpest_tile` and move `t3MinSharpestTile` to sit between the frames you consider sharp and the ones you consider soft.

## Using it on race day

1. Plug the card in through the hub. In CullMaster, tap **Pick card** and choose the card’s DCIM folder (or the folder of JPEGs). The bookmark is remembered if the app is killed while that card stays mounted. A new card needs a new pick; a6400 names are not unique.
2. Leave the destination on CullMaster, or pick another folder. Leave Event / Race name blank for flat T1, T1Rescue, T2, T3, and Rejects. Type a name when that race should get its own folder. The first card of a named race is Card 1. Picking another card later asks before it creates Card 2, Card 3, and so on.
3. Optional: turn on **Dry run** to fill the CSV without copying, tune the thresholds, then run for real.
4. Tap **Start**. The screen stays on while the run is going. Pause stops after the current photo. Start again to continue. Progress, tier counts, elapsed time, ETA, and photos per second stay on the Run screen.
5. Guided Access and minimum brightness are fine. Pick the folders before you turn Guided Access on. The type is large and the background is black so it can still be read dimmed.
6. When you get home, open Files → On My iPad → CullMaster and copy the run folder off the iPad. The card still has every original.

If you switch away for a moment, the run keeps going. If iPadOS later pauses it in the background, CullMaster continues where it left off when you come back. Pause still stops the run until you tap Start. The tiles keep the photos already filed, including T1Rescue, and already logged photos are skipped. If iOS kills the app, the manifest is already flushed after each photo. Tap Start again.

Close CullMaster and open it again. The last cull stays on the Run screen until those copies are wiped. The line above the tiles names the race and the card. Each tile also says, in one line, what that bucket is for. Tap T1, T1Rescue, T2, T3, or Rejects to open those copies in the app. Counts match the files still in the folders. When a race has more than one card left, the card names sit above the tiles. The newest card that still has copies is the one opened.

Auto-cull still files Wave 1 keepers in **T1**. After that upload, skim T2, T3, and Rejects. **Keep** moves that copy into **T1Rescue**, not T1, so Wave 2 rescues stay out of the folder already sent to Lumepic. **Move** can still send a photo to T1 when that is the explicit choice.

In the photo viewer, **Crop Runner** finds the runners in the photo on screen. If more than one face is there, tap the runner you want. The crop keeps the head and the chest bib, in a tall 2:3 frame. Drag the box to nudge it, or drag the corner to resize it. **Save Crop** writes a new file into the active cull run’s **T1Rescue** folder, named with `_crop1`, `_crop2`, and so on, even when the photo on screen is in T1, T2, T3, or Rejects. The original full-frame copy stays in its current folder, and the SD card is not changed. The confirmation reads “Saved to T1Rescue”. Cropping a T1 photo leaves that Wave 1 original in T1 and puts only the new crop in T1Rescue. After a save the viewer stays on the full photo so a second runner can be cropped too. Once a crop has been saved in that Crop Runner session, the exit button reads **Done**. A small crop shows “Small crop — may look soft if printed” and can still be saved.

**Grid** in the viewer shows medium thumbnails so a landscape iPad can scan a bucket quickly. Tap a thumbnail to return to that photo full screen. Grid uses the camera’s embedded preview when it is large enough, and otherwise downsamples the JPEG off the main thread. Orientation is applied the same way as the full-screen viewer. Crop Runner still opens the full upright photo.

Open **T1Rescue** in Files, or tap **Open in Files** and choose that folder, to export Wave 2 keepers into Lightroom iPad without re-exporting T1.

A JPEG that cannot be decoded is copied into `Rejects/Empty` and logged, so you can see it. If the card disappears (several reads fail in a row), the run pauses and does not mark those files done.

After a real run, or whenever that folder already has copied JPEGs, the Run screen shows **Clear Rejects** and **Delete Production Copies**. Each one asks once, with the file count and the space to be freed, and says the SD card is untouched.

- **Clear Rejects** removes copied JPEGs under `Rejects/` only. T1, T1Rescue, T2, T3, and `logs/` stay. The manifest records `copy_deleted` so a resume does not copy those rejects again. Rejects drops off the tiles. The keepers stay open.
- **Delete Production Copies** removes copied JPEGs in T1, T1Rescue, T2, T3, and Rejects, then archives the active manifest and CSV under `logs/archive/` so the next race starts fresh and does not skip files. That card drops off the Run screen. If another card of the race still has copies, that card opens instead.

Neither button follows a symlink out of the card folder, and neither opens the card. Folders outside that card, including anything named `T1 Edited`, are left alone.

## Tuning the thresholds

Open **Thresholds** in the app, edit the numbers, and tap **Save thresholds**. That writes:

`On My iPad → CullMaster → racecull-config.json`

The next run uses that file. If a run folder already contains its own `racecull-config.json`, that copy wins for that folder. The file actually used is also written to `logs/racecull-config.used.json`.

The same defaults are in `Config/racecull-config.default.json`. Reset in the app puts those back. You do not need a new TestFlight build to change a number.

Values worth touching after you have a CSV:

| Key | Default | What it does |
| --- | --- | --- |
| `maxConcurrent` | 3 | Photos in flight. 3 overlaps the card read with scoring. Lower it if the iPad gets hot. |
| `thumbnailMaxPixel` | 1800 | Decode size. Smaller is faster and a rougher sharpness number. |
| `t1MaxYawDegrees` | 18 | How far off-axis a face can be and still be T1. |
| `t1MinFaceSharpness` | 0.42 | Vision face quality required for T1 (0–1). |
| `t1MinFaceArea` | 0.01 | Minimum face area as a fraction of the frame for T1. |
| `usableFaceMinArea` | 0.006 | Below this, a face is too small for T1 and T2. A sharp visible one can still be T3. |
| `t3MinSharpestTile` | 400 | Blur line, in Laplacian variance. Set this from your CSV. |
| `t3MinFaceSharpness` | 0.22 | A visible face softer than this is Blur, even when the background is sharp. |
| `t3MinSubjectBackgroundRatio` | 1.10 | The subject has to be sharper than the background. Below this, with a sharp background, the frame is FocusMiss. |
| `t3MinBrightness` / `t3MaxBrightness` | 0.16 / 0.86 | Exposure window for the whole frame. |
| `nearMissMinCloseness` | 70 | How close a miss has to be to land in NearMiss. |

## Training the grade

**Train** asks for two folders you already sorted by hand: keepers and rejects (your Philadelphia sets work). CullMaster computes the same 14 features, holds out 20% of each set, and fits a logistic regression on the iPad. No network and no extra machine-learning library.

It shows holdout accuracy and writes `racecull-model.json` next to the config in Files. The Run screen then says it is using trained weights. **Reset to built-in weights** deletes that file. You need at least 8 keepers and 8 rejects.

Tiers still follow the thresholds. Training only replaces the 0–100 grade.

## Install it without a Mac

This is the same browser-build path as Loop: GitHub Actions on a Mac runner, fastlane, and match. Certificates stay in your existing private `Match-Secrets` repository. You do not create a second one.

The bundle id is `com.<TEAMID>.RaceCull`. `TEAMID` is your 10-character Apple team id, the same value Loop uses.

### 1. Add the repository secrets

On GitHub, open this repository → **Settings → Secrets and variables → Actions → New repository secret**. Create these six. Copy the values from your Loop repository secrets. The names have to match exactly:

| Secret | What it is |
| --- | --- |
| `TEAMID` | 10-character Apple Developer team id. |
| `FASTLANE_ISSUER_ID` | App Store Connect API issuer id. |
| `FASTLANE_KEY_ID` | App Store Connect API key id. |
| `FASTLANE_KEY` | The whole `.p8` file, including the BEGIN and END lines. |
| `GH_PAT` | GitHub personal access token with the **repo** and **workflow** scopes, able to read your private `Match-Secrets` repo. |
| `MATCH_PASSWORD` | The password that decrypts `Match-Secrets`. The same one Loop uses. |

Do not put these values in the repository files. The workflows trim spaces and line breaks around each value before using it, including a newline left on the end when a token is copied from a text file. The `.p8` key keeps the line breaks inside the file.

### 2. Run the workflows in this order

On the repository **Actions** tab, run them with **Run workflow**. Wait for each one to finish green before the next.

1. **1. Validate Secrets** — checks the token, the Apple key, and that `Match-Secrets` decrypts.
2. **2. Add Identifiers** — creates the bundle id and the RaceCull app in App Store Connect if they are not there yet.
3. **3. Create Certificates** — adds a RaceCull App Store profile to `Match-Secrets`. It reuses the distribution certificate Loop already has.
4. **4. Build RaceCull** — archives the app and uploads it to TestFlight. Later builds are just this workflow. It checks the certificate first.

The TestFlight build runs on the `xcode-27` runner (Xcode 27 and the iOS 27 SDK). The other Apple steps still default to `macos-26-intel`. The token check stays on `ubuntu-latest`. To use a different Mac runner, set the repository variable `MACOS_RUNNER`. You do not need a Mac, Xcode, or a local fastlane install.

If step 2 fails because the name “RaceCull” is already taken on the App Store, create the app yourself in [App Store Connect](https://appstoreconnect.apple.com): any available name, bundle id `com.<TEAMID>.RaceCull`, SKU `racecull` plus your team id. Then run step 2 again (it will see the app) and continue with step 3.

### 3. Install from TestFlight

When the build finishes processing, open TestFlight on the iPad and install the app. It appears as CullMaster. The App Store Connect record is still named RaceCull. The upload is for internal testing, so the Apple ID on the iPad needs to be a user on your developer team. The first processing wait is on Apple’s side, after the GitHub job has already gone green.

There is a separate **Tests** workflow. It runs the Swift package tests on Linux. It does not need the Apple secrets and it does not build the iPad app.

### Certificate renewal

`Match-Secrets` holds one distribution certificate shared with Loop. Workflow 3 does not revoke it.

Renewal runs only if the certificate is missing or expired **and** you have set the repository variable `ENABLE_NUKE_CERTS` to `true` (Settings → Secrets and variables → Actions → Variables). That revoke affects Loop too. After it happens, run Loop’s **Create Certificates** workflow before you build Loop again. Builds already in TestFlight keep working.

## What’s in the repo

- `Sources/RaceCullCore` — scoring, tiers, grade, manifest, CSV, summary, and logistic regression. Vision is behind `FaceDetecting`. The package does not import Vision.
- `Tests/RaceCullCoreTests` — unit tests for those rules. `swift test` runs them.
- `App/` — the iPad app: Run, Train, and Thresholds. The Xcode project links the local package.
- `Config/racecull-config.default.json` — the built-in thresholds.
- `fastlane/` and `.github/workflows/` — the browser build.

The iPad app itself was not compiled in this repository’s Linux environment. The package tests were.
