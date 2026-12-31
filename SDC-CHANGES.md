# LrMediaWiki2 – SDC extensions (Cammello alignment) + security/robustness fixes

## Version 2.1.25

The remaining findings of source review no. 11. Tested in a simulated Lightroom
only, not in a real Lightroom or against Commons.

- **No more edits without a login.** All writing requests carry `assert=user`.
  With user name and password, a lost session could otherwise have saved the
  gallery page anonymously; now the wiki refuses and a message says so.
- Bridge: if a sync request gets lost, the photo change is sent again. The page
  used to stay on the previous photo.
- A busy catalog no longer causes an immediate error: every write waits up to
  30 seconds, and a message says so if nothing was written.
- `Retry-After` above 120 seconds is capped at 120 instead of being ignored.
- Empty `depicts=`, `gallery=` etc. lines no longer end up in the description.
- A file name the wiki does not accept is reported as such, instead of asking
  whether to overwrite an existing file.
- "Generate … from persons": the check boxes next to the fields work (ticked
  when the dialog opens; an unticked field stays as it is), and photos without a
  capture time no longer stop the tool.
- `utils.log` is no longer written next to the plug-in folder; those lines go to
  the normal log, if logging is on.

## Version 2.1.24

Source review no. 10. Upload and bridge findings were reproduced with the
2.1.23 code in a simulated Lightroom; none of this has been tried in a real
Lightroom or against Commons yet.

- **Fix: structured data went to the wrong file.** After "File name already in
  use" and "Rename", captions and statements were written to the EXISTING file,
  not to the new one; after "Cancel" they were written to it as well, and the
  photo got its color label and a gallery entry. Now only the name the file
  was really uploaded under is used; "Cancel" means nothing is written, and the
  photo is listed as not uploaded.
- **One failing photo no longer ends the export.** It is reported, the others
  carry on, and the gallery is updated for everything that was uploaded. If
  only the structured data failed, the message says so.
- Gallery: `</gallery>` directly behind the last entry no longer glues the
  first new entry to it.
- "Other fields" from the export dialog reaches the upload (only the preview
  had it). Preview and upload now read the same table.
- Bridge: an error in the sync loop no longer leaves the bridge "active" but
  dead until Lightroom is restarted; the loop starts again, and if writing to
  the catalog failed, a message says so. Stop and start in quick succession no
  longer leaves two loops. A result is no longer written to the photo seen last
  when no photo is active.
- Upload: a file the server stored although it answered 5xx is recognised and
  counts as uploaded, so its structured data follows.
- **"To all selected photos": empty fields change nothing on the other photos.**
  Until now they emptied them. Captions are treated language by language. The
  active photo still gets exactly what the editor shows.
- Long exports: the login is renewed before a photo when it is about to expire.
- Updating an existing file no longer adds statements it already has; the same
  check runs before a write is repeated after a 5xx.
- Editor: the file name suggestion moved to the right column, above "What will
  be saved", in compact form. Answers from Wikidata that arrive after a switch
  to another photo are discarded (categories of the previous photo could end up
  on the new one). Unused comparison code removed.
- `A; ` in a category field no longer gives `[[Category:]]`; coordinates alone
  no longer count as a description; "Thusday" is "Thursday".
- The User-Agent names the version and the project page, as Wikimedia's policy
  asks.
- `packe.sh` refuses background apps that are far too small (the 2.1.23 full
  package contained 1-byte dummies instead of the Mac bridge).
- Messages of the bridge, the file route and the login are translated (they
  were German only).

## Version 2.1.23

- **Fix: "forbidden" in the browser instead of the editor (reported after the
  upgrade to Lightroom 16).** Two starts of the bridge could run side by side -
  the autostart at plug-in load and a click on the menu a moment later. Each
  made its own session token and launched its own helper, but both used the
  SAME port file: the session ended up with the port of one helper and the
  token of the other, so every request was refused (403), Lightroom's own
  `/sync` included. Reproduced with the real `MediaWikiSdcBridge.lua` and a
  simulated Lightroom (2.1.22: two helpers, token mismatch). Now only ONE
  start runs at a time (a second caller waits and takes the result), only one
  sync loop is started, and a helper is accepted only if it answers to this
  session's token; a start flag left standing for more than 60 s no longer
  blocks later starts. Whether this is what happened on the reporter's machine
  is not proven - it fits the symptom (a restart of Lightroom cured it).
- Editor, before the first state from Lightroom has arrived: "Save as set" and
  "Delete set" are refused (saving then sent a list with only the new set and
  Lightroom replaced all stored sets with it); the first real state is always
  taken over, even if something was typed before (the tab could get stuck with
  "Save" refused for good).
- Sample data in the editor page is neutral now (no real name, no real event);
  it only shows when the HTML file is opened on its own.
- The bezel "Event sets saved" goes through the translation; unused editor
  string removed.

## Version 2.1.22

- **Fix: `{{Information}}` and `[[Category:Photographs by Harald Krichel]]`
  landed in real photos (reported, uploads with 2.1.20).** Both come from the
  SAMPLE payload built into the editor page. In bridge mode the page started
  with that sample; when the first state from Lightroom arrived over the event
  stream BEFORE the answer to `/state`, "Satz im Tab behalten" (on by default)
  laid the sample over the real photo. Reproduced in jsdom with the 2.1.21 page.
  Now: in bridge mode the page starts EMPTY, "keep" only applies after a real
  state has arrived, and "Save" is refused until then.
- Upload: a line consisting only of `{{Information}}` is dropped from the
  description (it is always wrong there), so photos already carrying it upload
  cleanly. The category line is NOT removed automatically - it may be wanted.

## Version 2.1.21

- **Person categories stay out of event sets.** "Save as set" leaves out the
  categories of the depicted items (person, film …): recognised by the chip
  label, by P373 and by the item's Commons link to a category (looked up on
  Wikidata; without an answer within 4 s the labels alone decide). The status
  line says how many were left out.
- Loading a set never removes a category of a depicted item, even if an older
  set still contains it.
- "Person tauschen" keeps swapping the person category (list and "Weiterer
  Text"), unchanged since 2.1.8; now covered by a test together with sets.
- The status after saving/deleting a set keeps its first part ("… saved, N
  left out") when the hand-over to Lightroom is confirmed.

## Version 2.1.20

- **Fix: event sets were lost on reopening the editor (reported).** In bridge
  mode the page starts with the built-in SAMPLE payload, which has no sets;
  since 2.1.13 the sets were taken only from that FIRST load, so the real
  sets from Lightroom (arriving with the first state) were never shown - and
  the next save wrote the empty list back over the stored sets. Now the sets
  are taken from every state Lightroom sends, as long as nothing was changed
  in this tab.
- **Sets are stored at once.** "Save as set" and "Delete set" hand the sets to
  Lightroom immediately (a result with `setsOnly`, no photo is written); before
  they were stored only with the next photo save. The bridge holds one waiting
  result, so such a hand-over waits 3 s after a photo save instead of
  replacing it. Without the bridge (file route) sets still travel with "Save".
- A tab in which no set was changed no longer sends the sets with a photo
  save, so an old tab can no longer overwrite newer sets.

## Version 2.1.19

Editor
- Heading "Der SDC-Editor von LrMediaWiki2" / "The SDC editor of LrMediaWiki2"
  with the plug-in version in small type (from Info.lua, sent as
  `pluginVersion`); small WikiPortraits logo at the top right (embedded as a
  data URI, no request leaves the page).
- **Event sets swap only set categories.** Loading a set removes every category
  that belongs to ANY saved set - from the category list and as
  `[[Category:…]]` from "Weiterer Text" (a line that held only such links goes
  away) - and puts in those of the chosen set. Other categories (person, hand
  entries) stay. This replaces 2.1.14 ("replace all categories"), which also
  dropped the person category. Names compare like Commons: `_` = space, first
  letter case-insensitive.
- "Save as set" also takes the `[[Category:…]]` links of "Weiterer Text" (the
  photographer category of an event often lives there).
- With 30 sets, saving a new one now says so instead of claiming success.

Upload
- **Warning before upload:** if a category of the export dialog belongs to a
  different event set than the photo's own categories (list or "Weiterer
  Text"), Lightroom asks once per export: "Upload anyway" / "Do not upload";
  skipped photos are listed at the end. Only categories that belong to exactly
  one set count. Pure check `MediaWikiUtils.setCategoryConflict`.
- File name check (2.1.10) no longer refuses single-name people: one word of
  four or more letters (`Madonna-1234`, `Cher-0042`) or two or more non-Latin
  characters (`北京-1`) is enough; a camera name now needs at least three
  digits after the prefix (`Sam_2` is not one). Word length counts characters,
  not bytes.
- Gallery: the label taken from the caption is cleaned (`|`, `[[`, `]]`, line
  breaks), so a caption can no longer add a category to the gallery page or
  swallow the name; gallery titles that differ only by `_`/space or the first
  letter are one page and one edit; a page that exists but reads empty now
  says so (instead of "could not be read") and how to fix it.
- Copy source (Windows): the temporary file path is quoted (a profile folder
  with a space split the command), and a failed temp file gives a message
  instead of Lightroom's "internal error". Same check on the Mac.

Tooling (no effect on the plug-in)
- `release.sh`: without `LRMW_MACOS_IDENTITY` the question "Release jetzt
  anlegen?" is skipped - the local packages are unsigned and would replace the
  runner's signed ones (`--clobber`).

## Version 2.1.18

- **Gallery page overwritten (reported, Windows, 2.1.14): probable cause.**
  Old page ~200 lines ending in `</gallery>`, new revision = only the new
  entries plus `</gallery>`, no opening tag. That is exactly what the code
  writes when the page is read back EMPTY. The XML reader took a text node
  with an empty name for an element and filed the page text under the key
  `''`; the text then was missing and the page counted as empty. (Whether the
  Windows XML parser really reports an empty name is not verified; the
  symptom fits.) Fixed in the XML parser; pages are additionally read as JSON
  first (2.1.16) and an empty read is never written (2.1.15).

## Version 2.1.17

- The edit summary of a gallery edit now says "Added to the gallery with
  LrMediaWiki2 …" instead of "Uploaded with …" (files are added to the page,
  not uploaded to it). The summary of real file uploads is unchanged.

## Version 2.1.16

- **Gallery page: more robust reading.** Reported with 2.1.14 (Windows): the
  new revision of an existing gallery page contained only the new entry and
  the closing tag. The exact cause is NOT proven; an empty read of the page
  matches the symptom. Pages are now read as JSON (`formatversion=2`, no dependence on how the
  Lightroom XML parser hands out text nodes); the XML reader remains as a
  fallback only when the JSON answer is unusable. Together with the guards
  of 2.1.15 (empty read is never written) a failed read can no longer cost a
  page. NOT verified against the live Commons API from here (no network);
  verified with the answer shapes as documented by MediaWiki.

## Version 2.1.15

- **Gallery page can no longer be overwritten as a whole.** Reported: an
  upload replaced the entire gallery page. The cause could not be reproduced
  from the code, so the write path is now guarded on every side:
  - an existing page that reads back EMPTY is not written at all (reported
    instead);
  - editing an existing page uses `nocreate` and `baserevid` (an edit made
    in between is merged or reported as conflict, never silently replaced);
  - creating a page uses `createonly` (a wrong "missing" cannot replace a
    page);
  - the new text must not be shorter than the old one;
  - a failed write is reported with a message instead of aborting the export.
- Fix: a page that has text but no `<gallery>` tag got only entries and a
  closing tag appended; now a complete `<gallery>` block is appended.

## Version 2.1.14

- **Event sets: loading a set now REPLACES the categories** (2.1.13 added
  them to the existing ones).

## Version 2.1.13

- **Event sets.** New section "Event set" at the top of the editor: event
  (P10408 item), event template, gallery page and categories are stored
  together under a name, loaded with one click, overwritten (same name) or
  deleted. Loading a set sets item, template and gallery and ADDS its
  (superseded: 2.1.14 replaced the categories, 2.1.19 swaps only set categories)
  categories to the existing ones (never replaces). Sets live in the Lightroom
  preferences as one JSON text (`sdcEventSets`, max. 30 sets) and travel with
  the result, so they survive the new port of every bridge start. They are
  stored when you save in Lightroom, not when you click "Save as set".
- **Gallery per photo.** New optional field "Gallery" (stored as a
  `gallery=` line in the description block, like the event template). On
  upload the files are added to that page; photos without one use the gallery
  field of the export dialog as before. Files are grouped per target page.

## Version 2.1.12

- **Fix: "Suggest from item numbers" no longer invents categories.** Without
  P373 it used the English label (e.g. "76th Berlin International Film
  Festival") as a category name. Now: P373, else the item's Commons link
  if it points to a `Category:` page, else nothing; items without a category
  are listed in the status line.

## Version 2.1.11

- **Fix: "Copy source" in the preview failed with `attempt to call field
  'remove' (a nil value)`.** Lightroom's sandboxed `os` table has no
  `os.remove`; the temporary clipboard file is now deleted with
  `LrFileUtils.delete` (Mac and Windows branch). The text was copied
  before the error, but the error dialog appeared and the temp file stayed.

## Version 2.1.10

- **File names are checked for meaning before a NEW file is uploaded.** A file
  whose name has no descriptive meaning is **not uploaded**; instead the
  export reports it (Lightroom lists the message with the failed files at the
  end of the export), the other files carry on. Refused are:
  - names starting with an underscore (`_DSC1234`, `_MG_5678`);
  - camera names: `IMG`, `IMGP`, `DSC`, `DSCF`, `DSCN`, `DSF`, `MVI`, `GOPR`,
    `DJI`, `PXL`, `PICT`, `SAM`, `SDC`, `CIMG`, `DCP`, `IMAG` followed by a
    number (`IMG_1234`, `DSC01234`);
  - names without meaning: fewer than two words of two or more letters, or no
    word of three or more letters - this catches camera counters such as
    `A7R04312`, `20260101` and `KRI_2026_1834`. Words may be separated by
    spaces, underscores or hyphens; umlauts count as letters.
  Files that already exist on Commons are only updated under their existing
  name and are not checked. A name entered via "Rename" is checked as well.
  New German texts for the three messages are in `TranslatedStrings_de.txt`.

## Version 2.1.9

- **Copy the German or the English caption as a file name.** Two more
  buttons in the "File name" section copy the cleaned caption of exactly that
  language, independent of which one the suggestion picked. A button is
  disabled while that language has no caption.

## Version 2.1.8

- **Swap person finds the person's category more reliably.** The category is
  now recognised when it matches any of: the Commons category of the old
  item (P373), the title of its Commons sitelink if that is a category, any
  label fetched from Wikidata (all caption languages and English) or the label
  on the chip - compared without case and with underscore equal to space. A
  trailing parenthetical is NOT guessed away: "Name (film)" stays a different
  category from "Name".
  The new person's category is taken from P373, otherwise from the Commons
  sitelink, otherwise the English label.
- If no category could be matched, the status line now says so instead of
  staying silent, so a missed rename is visible.

## Version 2.1.7

- **Swapping a person is now a big, labelled button.** Every chip in
  "Depicts" has a **"Swap person"** button next to it (the small arrows icon
  is gone). Pressing it strikes the old person out and puts the focus into the
  search field; the next person you pick replaces the struck-out one in
  captions, categories and wikitext. The button then reads "Cancel swap";
  Esc cancels as well.
- **File name suggestion.** New section "File name (suggestion)": the English
  caption (otherwise the first caption present), cleaned for Commons - no
  `# < > [ ] | { } : / \`, no control characters, no `%xx`, link markup
  reduced to its text, whitespace collapsed, at most 200 characters, cut at a
  word boundary - with a **Copy** button. No file extension (the output format
  is not known here) and no running number.

## Version 2.1.6

Switching from one group of photos to the next, in the same browser tab.

- **"Keep the set in this tab" is now ticked by default.** Before, it was off
  in every new tab, so after saving person A the set was simply replaced by the
  (empty) data of person B's photos, and there was nothing left to swap.
- A **new selection** in Lightroom now counts as a switch when the active
  photo changes **or** the number of selected photos changes (extending the
  selection around the same active photo used to replace the page content).
- After such a switch the set belongs to **all** newly selected photos: "to
  all N selected photos" is ticked, and every non-empty field of the set is
  written to all of them on save, not only the fields that differ from the
  active photo. Empty fields are left alone, so existing entries of the other
  photos are not wiped by accident.
- Nothing is saved and nothing is asked: the switch bar ("Switch, discard
  changes / Stay here") does not appear while the box is ticked. Clearing and
  "Discard changes" only happen when you press them.
- The new status line names the number of photos and the active file.

## Version 2.1.5

- **Swap person now also changes the wikitext.** Until now only captions and
  categories were rewritten, so the generated `{{de|1=[[:de:Old Name|Old
  Name]] at ...}}` lines still named the old person. Now, in the wikitext
  field:
  - an interwiki link pointing exactly at the old person's article becomes a
    link to the new person's article in the same language (with the new
    label as text); if the new person has no article there, the plain label
    is written instead of a wrong link;
  - the old label in plain text is replaced by the new label of the language
    of the surrounding `{{xx|1=...}}` line (chip label on other lines);
  - `[[Category:...]]` lines naming the old person's category are renamed;
  - links to anything else are left untouched, and text that was just
    inserted is never searched a second time.
  The status line reports the number of places changed in the wikitext.

## Version 2.1.4

- **Wikidata links.** Every Q number in the editor now opens its Wikidata
  item in a new tab: on the chips of Depicts and Created during (the number
  carries an arrow) and, as a separate arrow, on each search result and each
  entry of the recently-used list. Meant for checking people who share a
  name before one of them is picked. The address is built only from the fixed
  prefix and a Q number that passed a strict pattern check; the link opens
  with `noopener noreferrer`.
- "Clear all entries" moved from the footer to the top bar, next to the
  bridge status.

## Version 2.1.3

Reusing one browser tab across photos. Select new photos in Lightroom, switch
to the tab you already have, change only what differs.

- **"Keep the set in this tab"** (footer, only while the bridge is live).
  When ticked and Lightroom moves to another photo, Depicts, Created during,
  categories, captions and wikitext stay as they are; only the file name and
  photo count change. The set counts as unsaved for the new photo and is
  written when you press the save button - nothing is saved by switching.
  Unticked, the behaviour is the same as before. The tick is not remembered
  between sessions.
- **Swap person** (the arrows button on each Depicts chip). Press it, search
  the new person, pick: in every caption the old name is replaced by the
  new person's label **in that caption's language** (fetched from Wikidata;
  falls back to the label shown on the chip), the category named like the
  old person (Commons category P373 or English label) is renamed to the new
  person's category, and the Depicts entry is exchanged. Everything else
  stays. Esc or the same button again cancels. If the old name does not occur
  anywhere, only Depicts changes and the status line says so.
- **Clear all entries** (footer). Empties Depicts, Created during, template,
  categories, captions and wikitext. "Discard changes" restores the state
  from Lightroom.
- Ten new interface strings (de/en), no change to the field definitions
  (schemaVersion unchanged).

## Version 2.1.2

- The two HTML comments the editor puts around the generated description
  block no longer travel to Commons. They do have a job inside Lightroom:
  "Compose captions" finds its own block by them and REPLACES it instead of
  appending a second copy, and anything written by hand around it stays
  untouched. On a file page they are nothing but clutter that no one there
  expects, so the description is now built without them. They stay in the
  description_all field, where they are needed.
  - Lines that consist only of a marker are dropped the same way the editor's
    "# Structured Data" and "# Wikitext" headings already were.
  - A marker that does not sit alone on its line - after someone rearranged
    the block by hand - is removed by a second pass over the whole text,
    matched literally rather than as a pattern.
  - Gaps of three or more line breaks left behind by the removal are reduced
    to one blank line.
- New check stage 4d compares the markers in the editor page with the ones in
  MediaWikiInterface.lua and fails when they differ. Each side carries the
  wording separately, so renaming one of them alone would silently leave the
  comments in the file description again - which is exactly how this kind of
  fault stays unnoticed.

## Version 2.1.1

- The search for Depicts now ends with a way out: **"Person missing from
  Wikidata? Create a new item"**, below the results, opening the New Q5 tool
  on Toolforge in a new tab. Photographing a festival regularly turns up
  people who have no Wikidata item at all, and no amount of searching helps
  there - one has to be created first. The line appears as soon as a search
  has run, not only when nothing was found: the awkward case is usually three
  wrong people with a similar name, not an empty list.
  - The tool cannot take values, only the choice of fields it offers, in the
    form ?property=P1|P2|P3. The name that was typed does not travel with it
    and has to be entered again over there.
  - The preset fields are aimed at portraits of people working in film: sex
    or gender, date of birth, occupation, country of citizenship, IMDb ID.
    They sit in one line near the top of the editor page (NEU_ITEM_FELDER)
    and are meant to be changed there.
  - "Created during" means an event, not a person, so it deliberately does
    not carry the hint.
  - The address is built from a fixed constant plus field identifiers checked
    against ^P[1-9][0-9]*$, so nothing foreign can end up in the link.

## Version 2.1.0

Two real faults found in a full code review, one of them the reason the other
went unnoticed for a whole release.

- **The check script reported a failure and carried on regardless.** Stage 5
  compares the editor page with the Lua template it is generated from. It ran
  `check-template.lua | sed`, and `pruefe-alles.sh` sets `set -e` but not
  `pipefail` - so the exit code counted was sed's, which is always 0. The
  stage printed "FEHLGESCHLAGEN" in the middle of a run that ended green, and
  the CI check saw nothing wrong. The same trap sat in the helper that runs
  the test suites, which means stages 6 and 7a-7g could not fail a run
  either. Both now enable `pipefail` in their own subshell - deliberately not
  globally, where it would break pipelines ending in head or grep -q.
- **Consequence in release 2.0.74: an outdated editor page shipped.**
  `editor/sdc-editor.html` in that release is the 2.0.71 state - no event
  template field, the compose button still in its old row - while the
  generated `SdcEditorTemplate.lua` beside it is current. The plug-in itself
  behaved correctly, because Lightroom only ever reads the template. The
  danger was for the next change: editing the page and running
  `gen-template.lua` would have silently reverted both features. This release
  restores the page, and the two files are byte-identical again.
- `packe.sh` refuses to build a package when page and template disagree, the
  same way it already refuses merge conflict markers. It is the one place
  every package passes through, locally and in CI, so a skipped check run
  cannot get past it either.

Further findings from the same review:

- The recently-used history treated all four fields alike, which was wrong
  twice. A leading Q number decided whether two entries were the same - also
  for CATEGORIES, so the real Commons categories "Q1 Tower, Gold Coast" and
  "Q1 Building" counted as one and one of them vanished. And every value was
  split at semicolons - also the event TEMPLATE, which is a single value, so
  a semicolon inside a template parameter tore it into two history lines.
  Each history now knows what kind of value it holds.
- The background app was started through a shell line that put the plug-in
  path in double quotes, where the shell still evaluates `$` and a backtick.
  Plug-ins live in folders the user named, and a folder called "Fotos
  $(whoami)" is perfectly legal on a Mac. All paths now go through single
  quotes with proper escaping.
- Check stage 8 built the background app straight into the folder that gets
  shipped. Two consequences: the separate arm64 and x86_64 slices stayed
  behind next to the universal file and rode along in the packages - 11.6 MB
  of ballast, demonstrably so in release 2.0.74 - and an already signed
  binary would have been overwritten by anyone running the checks after
  signing. The stage builds into a scratch folder now; what ships is what
  `baue-bruecke.sh` put there.
- The macOS background app is signed and notarised from version 2.1 on, so
  the manual `xattr` step is no longer needed. Installation.md says so.

## Version 2.0.74

Note: 2.0.73 was published from a working copy that did not yet contain all
of the changes below, and its release notes were empty. This release carries
the complete set.

- The macOS background app (SDC bridge) is now signed and notarised on the
  release runner, so a first start no longer has to be waved past Gatekeeper
  by hand. Signing needs six repository secrets (MACOS_CERT_P12,
  MACOS_CERT_PASSWORD, MACOS_SIGN_IDENTITY, MACOS_NOTARY_APPLE_ID,
  MACOS_NOTARY_PASSWORD, MACOS_NOTARY_TEAM_ID); without them everything runs
  as before and the programs stay unsigned. No ticket can be stapled to a
  plain command line binary, so Gatekeeper asks Apple online on first start.
- Notarisation no longer uses `notarytool submit --wait`, neither in the
  workflow nor in release.sh. One network hiccup killed the whole call, and
  Apple's queue has taken more than five hours on a sibling project. Both
  places now submit, print the submission ID and poll every 30 seconds; a
  failed query is retried for about 15 minutes before giving up. A verdict of
  Invalid fails the run, while merely running out of patience does not: the
  binary is signed either way, and it passes Gatekeeper as soon as Apple
  accepts it. LRMW_NOTARY_HOURS sets the patience for release.sh, four hours
  by default.
- The workflow verifies the signature again after packing, inside the user
  package, and checks that the execute bit survived the ZIP.
- release.sh pushes only the NEW tag instead of every local tag. A single
  local tag that differs from its counterpart on origin made git reject the
  whole command, so a tag that had in fact gone through looked like a
  failure.
- release.sh names the likely cause when the changelog section for the
  version is missing (usually only mediawiki.lrdevplugin was replaced, so
  SDC-CHANGES.md in the repository root stayed behind) and asks before
  creating a release without notes.
- All menu entries are English now. Two of them ("Hintergrund-App
  (SDC-Bruecke)") had always been German regardless of the chosen language.
  A first attempt to route the titles through the localisation files was
  withdrawn: Info.lua is read in an environment of its own, and the code
  needed for that kept the plug-in from loading at all.
- The complete package is labelled "with source code" on the release page
  instead of the German "mit Quelltext".
- Release notes are written in English from this version on.
- "Compose captions" now sits in the captions section, on the left of the
  same row as "Add a language", which is right-aligned. The button still
  belongs to the sentence-building section and disappears with it when a
  workflow hides that section.
- Temporary server errors no longer abort an export. Wikimedia answers with
  503 (sometimes 502, 504 or 429) when a server is busy or restarting; the
  same request usually succeeds seconds later. Requests and uploads are now
  repeated up to three times, waiting 3, 8 and 20 seconds, and a longer
  Retry-After from the server is honoured. Permanent errors such as 400 or
  404 are not repeated.
- New field "Event template" in the browser editor: the Commons template for
  the event, e.g. {{WikiPortraits Venice Film Festival 2026}}. It is stored
  as its own key, so on upload it lands after the infobox where templates
  belong - not inside the description. Braces are added when missing, and the
  field keeps a history like the other fields.

## Version 2.0.72

- „Auf alle markierten Fotos" verteilt wieder den GANZEN Feldsatz, nicht nur
  die im Editor geänderten Felder. Die feinere Regel aus 2.0.68 war zu
  streng: Wer den Editor öffnet, nichts ändert und speichert, will damit die
  vorhandenen Angaben des aktiven Fotos auf die übrigen übertragen – und
  bekam nichts.

## Version 2.0.71

- Auch die Kategorien haben jetzt einen Verlauf: Klick ins leere Feld zeigt
  die zuletzt benutzten, Tippen engt sie ein (Teiltreffer, Groß- und
  Kleinschreibung egal), Pfeiltasten und Enter übernehmen. Enter auf freiem
  Text legt wie bisher eine neue Kategorie an. Was schon als Chip hängt,
  wird nicht noch einmal angeboten.

## Version 2.0.70

- Zuletzt benutzte Einträge: Ein Klick ins leere Suchfeld von „Zeigt" oder
  „Entstanden bei" zeigt die letzten acht Auswahlen; ab dem dritten Zeichen
  übernimmt wie bisher die Wikidata-Suche. Der Verlauf liegt in den
  Voreinstellungen, überlebt also Fotowechsel und Neustart, und wird beim
  Speichern fortgeschrieben – zuletzt Benutztes steht oben, Dubletten werden
  über die Q-Nummer erkannt. Beide Felder führen getrennte Listen.

## Version 2.0.69

- Behoben: „Galerie-Seite konnte nicht gelesen werden (HTTP-Status 400)".
  Der Seiteninhalt wurde über index.php?action=raw geholt, und dabei ging
  der OAuth-Token mit. Wikimedia wertet Bearer-Token nur auf api.php und
  rest.php aus; auf index.php führt der Authorization-Kopf zu HTTP 400.
  Folge: eine bestehende Galerie wurde nie ergänzt und eine fehlende nie
  angelegt. Gelesen wird jetzt über die API.
- Ob eine Seite fehlt, sagt jetzt die API-Antwort selbst, statt aus dem
  HTTP-Status geraten zu werden. Ein vom Wiki abgelehnter Seitentitel wird
  als solcher gemeldet – mit dem Titel und dem Grund in der Meldung, nicht
  nur einer Zahl. Eine vorhandene, aber leere Seite gilt als lesbar.

## Version 2.0.68

- „Auf alle markierten Fotos" verteilt jetzt nur noch die Felder, die seit
  dem Öffnen des Editors WIRKLICH geändert wurden. Bisher schrieb der Haken
  immer den ganzen Satz – bei drei verschiedenen Motiven überschrieb er
  damit auf den anderen Fotos, was dort richtig stand. Das aktive Foto
  bekommt weiterhin alles.
- Der Haken ist bei mehreren markierten Fotos jetzt voreingestellt. Bei
  einem einzelnen Foto bleibt er aus und unsichtbar.
- packe.sh nimmt node_modules nicht mehr ins Paket auf (Testwerkzeug).

## Version 2.0.67

- Behoben: Der Export brach mit „The saved Wikimedia login is no longer
  valid" ab, obwohl die Anmeldung in Ordnung war. Ursache war ein `pcall`
  um die Abfrage „wer bin ich?": in Lua 5.1 kann ein pausierender Aufruf
  nicht über eine C-Funktion hinweg pausieren, und `pcall` ist eine – die
  HTTP-Anfrage scheiterte deshalb immer, und der Fehler wurde zu einem
  stummen nil verschluckt. Aus demselben Grund zeigte die Statuszeile nach
  der Anmeldung nie den Kontonamen.
- Fehler dieser Abfrage werden jetzt gemeldet, statt zu einer irreführenden
  Meldung zu werden; das Protokoll hält Ergebnis und Fehler fest.
- Der Anmeldezustand wird nach dem Namensabruf wiederhergestellt statt
  gelöscht – ein parallel laufender Export verliert so nicht mitten im
  Hochladen seine Berechtigung.
- Prüfstufe 4 erkennt jetzt auch mittelbare Fälle: ein `pcall` um eine
  Funktion, die selbst HTTP macht, fällt künftig sofort auf.

## Version 2.0.65

- Kategorien stehen jetzt in der Vorschau „Das wird gespeichert" – abgesetzt
  unter einer eigenen Überschrift, weil sie nicht in den Wikitext gehören,
  sondern in ihr eigenes Lightroom-Feld. Bisher blieben sie dort unsichtbar,
  obwohl sie gespeichert wurden.
- Kategorien werden nur noch am Semikolon getrennt, nicht mehr auch am Komma.
  Kategorienamen mit Komma („Films by Harald Krichel, Berlin") zerfielen
  sonst in zwei falsche Kategorien. Für Zeigt/Entstanden bei bleibt das
  Komma als Trenner erhalten.
- Der Abschnitt „Kategorien" steht jetzt unter „Entstanden bei".
- Knopf „Unterschriften erzeugen" heißt jetzt „Bildunterschriften erzeugen".

## Version 2.0.64

- Lizenz übernommen: LICENSE.txt (X11) und CREDITS.txt des Vorgängerprojekts
  liegen jetzt im Repo und in beiden Paketen; eigene Copyright-Zeile ergänzt,
  die der Vorautoren unverändert. Die Verweise in README und Dateiköpfen
  zeigen damit nicht mehr ins Leere.
- Browser für die Anmeldung wählbar (Zusatzmodul-Manager → Konfiguration):
  Firefox, Google Chrome, Microsoft Edge, Safari (macOS), Vivaldi oder Brave.
  Voreinstellung bleibt der Standardbrowser; lässt sich der gewählte Browser
  nicht starten, öffnet der Standardbrowser.
- Anmeldestatus nennt den Account auch bei Anmeldungen aus älteren
  Versionen: fehlt der gespeicherte Name, wird er einmalig im Hintergrund
  von der API geholt.
- Werkzeugkette: packe.sh legt LICENSE.txt und CREDITS.txt ins Nutzerpaket
  (mit Gegenprobe) und verträgt jetzt auch absolute Zielpfade; release.sh mit
  optionaler Signierstufe (macOS codesign+notarytool, Windows über eigenen
  Befehl oder PFX); release.yml prüft die Notarisierung auf "Accepted" und
  hat einen optionalen Windows-Signierschritt (Geheimnis WIN_SIGN_CMD);
  pruefe-alles.sh nutzt einen eigenen mktemp-Ordner statt fester /tmp-Namen.

## Version 2.0.63

- Der Windows-Zweig von "Wikitext in die Zwischenablage" ließ seine
  Temporärdatei mit dem kompletten Vorschau-Wikitext liegen - sie wird jetzt
  nach dem Kopieren gelöscht, wie im Mac-Zweig seit 2.0.62. (Aus dem
  Originalprojekt geerbt.)

## Version 2.0.62 (July 2026)

Code review (security, performance, tidiness), three real findings.

**Shell-command injection on macOS, fixed.** "Copy wikitext to clipboard"
built the command line `echo "<text>" | pbcopy` with the preview wikitext
inlined - and that text holds the freely typed description and fields. A `"`
or `$(...)` in there would have run in the shell. It now writes the text to a
temporary file and lets `pbcopy` read from it, exactly as the Windows branch
already did; nothing from the content reaches the command line. Inherited from
the upstream plug-in.

**The metadata sets read the wrong file.** `MediaWikiWorkflows.load` read
`~/LrMediaWiki2/workflows.toml` - already the wrong place before 2.0.61, and
it never saw the user's own file at all. So Lightroom's six workflow metadata
sets could show completely different workflows than the editor. They now go
through the same `readWorkflowsToml` the editor uses (shipped + own file,
merged).

**Six reads collapsed into one.** Building the six tagset slots called the
loader six times, reading and parsing the same file each time. A one-second
cache serves the repeated calls from a single read; a check asserts it reads
only once within the window. Removed a dead `path()` function that pointed at
the old location and its now-unused import.

The browser page was clean: every `innerHTML` takes a literal, and the only
foreign data (Wikidata hits) goes in through `textContent` - no injection
path. The Go helper serves its page from a fixed launch path, not from the
request, and its `/` route rejects anything but exactly `/`.

## Version 2.0.61 (July 2026)

**The user's own workflow file lives in the settings folder now**, not in the
plug-in folder: `<appData>/LrMediaWiki2/workflows-eigene.toml`, which is
`~/Library/Application Support/Adobe/Lightroom/LrMediaWiki2/` on macOS and
`%APPDATA%\Adobe\Lightroom\LrMediaWiki2\` on Windows. That folder survives
updates, so the mirroring introduced in 2.0.60 is gone again - it existed only
to work around the plug-in folder being wiped.

A file left at any of the three earlier locations is adopted once, in order:
the plug-in folder (2.0.60), the 2.0.60 mirror, and `~/LrMediaWiki2/
workflows.toml` (up to 2.0.59). The editor's path line now shows the USER
file - that is the one to edit - so the resolved path is always visible.

**No field is called "Wikitext" any more.** The metadata provider still gave
`description_all` that title, so the Metadata panel showed it whatever the
tagsets said; it is "Raw Metadata" now, as is the preview hint in the editor
and the tooltip of its copy button. Field titles are read fresh by Lightroom,
so no version bump was needed and no values are at risk. "Description (en)"
and "Description (de)" keep their labels, but the explanations attached to
them no longer point at a field called "Wikitext".

The German translation file had its own copy of the label, and a translation
wins over the default in the LOC string - renaming it in the provider alone
would have looked done and changed nothing on a German Lightroom. New check
stage 7g watches all of it: no visible field name "Wikitext", no explanation
referring to one, and the new label really present in the translation too.

**Raw Metadata is the last field of every metadata set.** The tagset builder
takes it out of wherever the file lists it and appends it, so it always sits
below the individual fields whose raw form it is.

## Version 2.0.60 (July 2026)

**The workflow file ships with the plug-in.** `workflows.toml` now lives in
the plug-in folder and is part of the package, so a fresh installation has the
six workflows immediately - no file to copy first. It is replaced by every
update, and it says so in its own header.

**Own changes go in `workflows-eigene.toml`**, in the same folder, never
shipped. A block whose `schluessel` already exists replaces the shipped one at
its position; a new key is appended. Both readers get this for free: the two
files are simply concatenated, and a repeated `schluessel` now replaces the
earlier block instead of being an error.

Since the plug-in folder is wiped by every update, the user file is mirrored
to `~/LrMediaWiki2/workflows-eigene.toml` after each successful read, and
restored from there when it is missing in the plug-in folder. An update
therefore cannot lose it. A file left over from 2.0.59 at
`~/LrMediaWiki2/workflows.toml` is adopted once as the user file, so edits
made there are not silently ignored.

`packe.sh` now fails if the shipped file is missing from the package, or if
the user file ever ends up in it.

`workflows-eigene.toml.beispiel` is included as a commented starting point.

## Version 2.0.59 (July 2026)

**The `description_all` field is now split by two headings**, `# Structured
Data` and `# Wikitext`. They are written into the stored value, because
Lightroom's Metadata panel shows that value verbatim and nothing else would be
visible there. The editor preview shows the same two headings, highlighted.

Both are removed again on the way in and on the way out: the payload parser
drops them, so they cannot multiply with each round trip, and the export drops
them, because "# ..." would be a list bullet in the file description on
Commons. A user who writes one of these two lines by hand loses it.

**The metadata set formerly called "Wikitext" is now "Raw Metadata"**, and so
is the field label - the field holds the key=value lines for structured data
as well as the free wikitext, so the old name understated it.

**The six workflows carry the metadata set names of LrMediaWiki 1.x**:
Information, Information (de), Artwork, Object Photo - so anyone coming from
there recognises them - plus the two new ones, Events/Portraits and
Landscapes/Monuments. Their field lists come from the 1.x sets, extended with
Raw Metadata and the structured-data fields.

New check stage 7f asserts the heading handling against the parser cut fresh
from the source.

## Version 2.0.58 (July 2026)

**The plug-in calls itself LrMediaWiki2 everywhere it is visible.** Metadata
panel section header, all metadata set titles and labels, the window titles of
the three tools, the user agent sent to the API, the preset file name, and the
temporary and download file names (`lrmediawiki2-sdc-*`). The Go helper takes
every path as a command line flag, so renaming those was a Lua-side change
only - but a bridge still running from an older version writes the old port
file and will simply be replaced by a new one.

Two real faults surfaced while going through this:

The update check pointed at the release feed of the ORIGINAL plug-in
(Hasenlaeufer/LrMediaWiki). It would have advised updating from 2.0.57 to
1.8.0. It now points at krichel89/LrMediaWiki2.

Three description templates contained a hard-coded
`[[Category:Uploaded with LrMediaWiki]]` while `trackingCategory` adds
`Uploaded with LrMediaWiki2` on top - so every uploaded file was landing in
BOTH categories. The hard-coded line is gone; the tracking category stays.

**Not changed: `LrToolkitIdentifier`.** It is still the identifier of the
original plug-in, and that is what actually prevents a parallel installation
alongside 1.x. Changing it would make every existing per-photo value, every
preference and the stored OAuth tokens invisible to the plug-in, because
Lightroom keys all of them by that identifier. That needs a migration path and
a deliberate decision, not a rename.

## Version 2.0.57 (July 2026)

**Metadata sets and editor workflows are now one thing.** Both sides read
`~/LrMediaWiki2/workflows.toml`: the browser editor as before, and Lightroom's
Metadata panel through six prepared tagset slots that take their title and
their field list from the same file. Renaming a workflow renames the metadata
set; reordering the fields reorders the panel. Slots beyond the number of
workflows report themselves as unassigned.

Each workflow now carries two lists, kept deliberately separate: `felder_aus`
hides sections in the EDITOR, `felder` names the fields of the metadata SET.
Every set gets a Wikitext field whether or not the file asks for it, and the
Lightroom block (filename, capture date, location, people) is always appended.

The Lua side needs its own reader for the file, since the editor's parser is
JavaScript. It accepts the same subset but is deliberately forgiving: an
unknown key is skipped and collected as a warning rather than thrown, because
a tagset that dies at plug-in load would be far worse for the user than a
skipped line - and the editor reports the error with its line number anyway.
A file from an older version has no `felder` at all; those sets fall back to
the fields of the former "Information" set rather than showing nothing.

**Seven fields are declared again**: author, date, description_other,
otherFields, otherVersions, source, templates - with the original version
numbers, so existing values survive. They had been dropped from the provider
while remaining listed in the Artwork and Object Photo sets, so they showed
in the panel and did nothing. Source, author, templates and other fields are
read per photo again and override the batch value from the export dialog,
which is what the {{Artwork}} and {{Object photo}} templates need.

The sets Information, Information (de), Artwork and Object Photo are no longer
registered; their field lists live in the shipped workflows.toml. The files
remain in the folder for reference.

Note on `wikidata`: it feeds the Wikidata parameter of {{Artwork}} and names
the depicted work - the pre-SDC ancestor of depicts. {{Object photo}} has no
such parameter, so the field belongs in the artwork workflow only.

## Version 2.0.56 (July 2026)

**The path to workflows.toml is shown at all times.** In 2.0.55 the line only
appeared when the list was empty - which is precisely when it was least
needed: a file created by 2.0.53 was sitting there with workflows in it, so
the line stayed hidden and the file stayed unfindable. The path is now always
visible under the header, marked up so a single click selects the whole thing
for copying.

Note for existing installations: the file is never overwritten, so the two
placeholder workflows from 2.0.53 remain in place. Replacing the file by hand
with the shipped template is what brings in the five bilingual ones.

## Version 2.0.55 (July 2026)

**The workflows file could fail to appear without saying so.** Every failure
path in `readWorkflowsToml` returned an empty string, which the page could not
tell apart from "no workflows configured" - so a file that was never created
left no trace anywhere. Each path now returns a reason as well; the page shows
it, and whenever there are no workflows the page also prints the full path
where the file belongs, so it can be found or created by hand.

**Workflows are bilingual and carry no icons.** A block may hold both `name`
(German) and `name_en` (English); the dropdown picks by interface language and
falls back to whichever is present, then to the key. The shipped template is
commented in both languages and now contains the five scenarios documented in
SDC-Workflow.md - portrait at a film festival, artwork, group picture,
landscape, museum or archive - instead of the two placeholders. The emoji in
the SDC-Workflow.md headings are gone, and a test asserts the template stays
free of them.

## Version 2.0.54 (July 2026)

**Write back to every selected photo.** With more than one photo selected, the
editor footer shows a checkbox "to all N selected photos"; ticked, saving
writes description_all, categories, depicts, created_during and the English
caption to the whole selection in a SINGLE undo step. The setting is
remembered like the interface language, and the box only ever appears when
Lightroom reports more than one photo.

This restores what was lost with the built-in dialog in 2.0.36, where the
depicts "apply to all" tick disappeared.

The selection is re-read at write time, never taken from the payload. If its
size no longer matches what the page was showing when the box was ticked,
NOTHING is written and the user is told both numbers: writing to a different
set than the one in front of them is exactly the mistake the checkbox is
meant to prevent. The bridge now also pushes a fresh state when only the
SIZE of the selection changes, so the number beside the checkbox stays true
without a photo switch.

The decision itself is a pure function (`applyScope`) checked outside
Lightroom, and the photoKey guard on the active photo is unchanged.

## Version 2.0.53 (July 2026)

**Workflows in the browser editor, configured by a plain text file** - the same
mechanism as in Cammello. `~/LrMediaWiki2/workflows.toml` is created once from
a commented template and never overwritten afterwards, so it survives updates.
Each `[[workflow]]` block names hidden sections (`felder_aus`: depicts,
kategorien, veranstaltung, unterschriften, satzbau, wikitext), presets that
fill only EMPTY fields (`[workflow.vorbelegung]`) and a grey example text
(`[workflow.beispiel]`, wikitext only). A dropdown in the page header picks
the workflow; the choice is remembered like the interface language.

Hiding never touches data: a hidden section's contents travel and save
unchanged. Only when switching to a workflow that would hide FILLED sections
does the page ask once whether to clear them - never silently. The file is
parsed by the page (one parser, tested outside the browser with the shipped
template); with the bridge running, an edited file takes effect on the next
photo switch, no restart needed. A broken file reports its line number and
simply yields no workflows.

Release assets now show their real file names again
("LrMediaWiki2-VERSION.zip", the complete bundle labelled "... mit
Quelltext") in release.sh and the release workflow.

## Version 2.0.52 (July 2026)

Two problems with the composed description, both reported from real output.

**Interwiki links were not piped.** `linked()` used the short form
`[[:de:Sophie Wilde]]` whenever the article title and the display text were
identical. An interwiki link with a leading colon renders its target verbatim,
prefix included, so that reads as "de:Sophie Wilde" on the file page. The short
form is gone; every link is now written as `[[:de:Article|Text]]`.

**German needed inflection.** "bei den Internationale Filmfestspiele von Venedig
2024" is wrong; it has to be "bei den Internationalen Filmfestspielen von
Venedig 2024" - but only in the visible text, never in the link target, which
has to stay the article title.

Wikidata does not carry the inflected forms, so this is learned the same way the
connecting words already are: a second field per event and language holds the
display form, stored in `sdcEventForms` (same key shape `Qid|lang`, same pure
merge, an emptied field forgets the entry). Left empty, the Wikidata label is
used exactly as before.

The inflection is bound to the connector: it carries the case the connector
governs, so when no connector is learned and the event stands as an apposition
after a comma, the plain label is used instead of the inflected form.

## Version 2.0.51 (July 2026)

**Clicking a search hit did not apply the QID** (reported on Windows; keyboard
selection with the arrow keys and Enter was unaffected).

Pressing the mouse button on a hit moves the focus away from the search input.
That fires the input's `blur`, which schedules `close()` 180 ms later, and
`close()` empties the result list. A `click` event only exists if the element is
still in the document when the button is released - so whenever press and
release together took longer than 180 ms, the button was gone and the click was
never delivered. On macOS the same code works because buttons there do not take
focus on click at all, so no `blur` ever fires.

The hit buttons now call `preventDefault()` on `mousedown`, which suppresses the
focus change entirely; the input keeps focus and the list is never torn down
underneath the pointer. The `blur` handler additionally ignores focus moves that
land inside the result list.

## Version 2.0.50 (July 2026)

**Check stage 9 only ever worked on Linux.** It built the helper with a fixed
`GOOS=linux` and then tried to run it, which on a Mac fails with "cannot execute
binary file". The functional test now builds natively, without `GOOS`/`GOARCH`,
and writes into `$TMPDIR` rather than a hardcoded `/tmp`.

## Version 2.0.49 (July 2026)

**The check script assumed `luac5.1` existed.** On a fresh Mac it does not:
Homebrew disabled the `lua@5.1` formula in February 2024 because the 5.1 branch
is no longer maintained upstream, so `brew install lua@5.1` fails.

The script now looks for a Lua 5.1 interpreter among `lua5.1`, `lua-5.1`,
`lua51`, `luajit` and plain `lua`, and accepts a candidate only if it reports
`Lua 5.1`. That check matters: a newer Lua is worse than none, because it
accepts syntax Lightroom will later reject, and the whole point of pinning 5.1
is that it is the version inside the SDK. LuaJIT qualifies - it is slightly more
permissive about extensions, but anything it rejects Lightroom rejects too.

For the syntax check `luac5.1 -p` is still preferred where present; otherwise
the interpreter does the same job through `loadfile`. Both paths were tried
against a deliberately broken file, and the missing-Lua path prints what to
install: `brew install luajit`, or the four lines that build 5.1.5 from source.

## Version 2.0.48 (July 2026)

**2.0.47 shipped an Info.lua with merge conflict markers in it.** The plug-in
would not load at all: `Info.lua:111: unexpected symbol near '<'`. Line 111 is
the `revision` line, which is exactly the line that conflicts when two clones
disagree about the version number. Reproducing it locally gives that error
message character for character.

Nothing about the message points at a merge conflict, which is the real
problem: a user sees a syntax error in a file they never touched.

Two barriers, because one was clearly not enough:

- Check stage 0, ahead of the syntax check, refuses any tree containing
  conflict markers and says so in those words, with the `grep` that lists the
  places.
- `packe.sh` refuses to build a package from a plug-in folder containing them.
  It is the single gate every package passes through, locally and in CI, so a
  skipped check run cannot get past it.

Both were verified against a genuinely damaged `Info.lua`.

Worth stating plainly: the existing check suite would have caught this. Stage 1
runs `luac5.1 -p` over every file and stage 2 loads `Info.lua`. Whatever
produced that release did not run it.

**Also in this version, from the notes list:**

The stale-page banner now appears at the bottom of the editor as well as the
top. On a long page the top one is off screen, and saving happens at the
bottom - which is the moment it matters. Only the upper one carries
`role="alert"` so screen readers do not announce the same text twice.

Both scripts accept `y` as well as `j`.

## Version 2.0.47 (July 2026)

**Restores the origin check that 2.0.46 lost.** When `release.sh` moved into the
repository it was rewritten from scratch, and the divergence check added after
the rejected push did not come along. Without it the situation that cost an
afternoon returns: the mismatch only surfaces at push time, by which point the
commit and the tag are already set and have to be unpicked.

Stage 0b runs before building, committing and tagging. It fetches, counts both
directions, and stops if origin is ahead - listing the foreign commits and
suggesting `merge --ff-only` or `pull --rebase` depending on whether anything is
open locally, with the reminder that a tag set before a rebase keeps pointing at
the old commit.

The push step no longer dies silently under `set -e` either: a rejection now
names the state and what to do about it.

Both packages are copied back to the download folder again, which is where the
deployment script on the other machine picks them up.

## Version 2.0.46 (July 2026)

**`release.sh` now lives in the repository**, next to `baue-bruecke.sh`,
`packe.sh` and `pruefe-alles.sh`. It defaults to its own directory as the
repository to publish, and it no longer builds the archive itself - that job
went to `packe.sh`, which is now the single place where packages are made,
locally and in CI alike. Both packages are attached to the release and both are
copied back to the download folder.

**The local deployment script does nothing with git any more.** It syncs a
package into a test installation, clears the macOS quarantine flag, and stops
there. No commit, no tag, no release, not even a `git status`. The split is
clean now: one script moves files, the other publishes.

**A hazard that the second package format introduced, caught before shipping.**
The deployment script mirrors with `--delete`. A user package contains only
`mediawiki.lrdevplugin`, so mirroring one onto a full repository tree would have
deleted `README.md`, `bridge/`, `editor/` and `tools/` along the way. The script
now recognises which of the two package types it has and pairs it with the
target layout: a user package landing on a repository tree is written into the
`mediawiki.lrdevplugin` subfolder only, never over the root. All four
combinations were run through.

## Version 2.0.45 (July 2026)

*(2.0.44 was built but never published: the release attempt ran into a diverged
remote, and it was simpler to skip the number than to untangle a half-set tag.
Everything below was written for 2.0.44 and ships here.)*


**Two release packages instead of one.** `LrMediaWiki2-<version>.zip` contains
exactly one folder, `mediawiki.lrdevplugin`, and nothing else. Unpack, add it in
Lightroom, done. The old single archive also carried the Go source, the editor
page, the build scripts and four developer documents - a user had to work out
which of eleven entries was the plug-in. `LrMediaWiki2-complete-<version>.zip`
still contains everything.

`packe.sh` builds both, so local and CI produce the same thing. It refuses to
finish if the user package has more than one top-level entry, if `Info.lua` is
missing, or if the Go source leaked into it.

**Building in GitHub Actions.** Two workflows. `pruefung.yml` runs the check
script on every push. `release.yml` runs on a `v*` tag: it builds the bridge,
verifies that `lipo` really produced a universal binary, assembles both
packages, cuts the notes out of this file and creates the release. It runs on
macOS because `lipo` exists nowhere else; Go cross-compiles the Windows build on
the same runner.

Signing and notarisation are wired up but only run when the secrets are set.
Without them everything still passes and the binaries are simply unsigned. Note
`--options runtime` on the codesign call: notarisation rejects a command-line
binary without the hardened runtime.

`pruefe-alles.sh` moved into the repository so that CI and a local run use the
same script. The three test suites are still kept outside the repository, so
each of those stages is now skipped with a note rather than failing. Six stages
run in CI today; putting the test files under `tests/` would bring the rest with
no further change.

**Installation.md rewritten.** It documented v2.0.0, recommended a bot password
that OAuth replaced in 2.0.15, and carried 44 emoji. The new text has none, and
it states plainly that the background app is optional - which is the honest
answer to "the installation feels complicated": the file route needs no setup at
all.

**Still open, and it needs a decision.** The macOS quarantine flag is applied by
the browser when the user downloads the archive, so nothing done at build time
removes it. Only notarisation does. Until the secrets exist, the instructions
have to carry that step.

## Version 2.0.43 (July 2026)

**Why the stale-tab banner never appeared.** The keepalive in the event stream
was a comment line, `: ping`, sent every 20 seconds. It kept the connection
alive, which was its job - but `EventSource` does not deliver comment lines to
the page. So the page had nothing to notice, no `error` fired, and after a
Lightroom restart the old tab still looked current. The 2.0.42 banner was
correct code wired to an event that could never arrive.

Worse, the interesting case was invisible by design: when Lightroom quits, the
helper keeps running for three more minutes. The stream stays open the whole
time, so "bridge alive" and "Lightroom alive" are not the same thing and the
page was only ever able to observe the first.

The keepalive is now a named `hb` event every five seconds carrying `lrIdle` -
how long since Lightroom last called in. The page keeps its own watchdog: no
heartbeat for twelve seconds means the bridge is gone; heartbeats arriving with
`lrIdle` above ten seconds mean Lightroom is gone while the bridge lives on.
Both get a banner, with different text, because the situations differ: a dead
bridge can be restarted, whereas a restarted Lightroom is already on a new port
and that tab is beyond saving.

The decision is a pure function, `staleVerdict`, tested outside the browser with
twelve assertions - including the case that was previously undetectable.

**The Mac no longer tries both binaries.** Until now, with no architecture
detection, the arm64 build was started first and the x86_64 build after it if no
port file appeared. That is nonsense: a build for the wrong architecture cannot
run, and the attempt only costs seconds.

Two changes. `baue-bruecke.sh` now runs `lipo` over the two slices and ships a
single universal `sdcbridge-mac`, so on a Mac there is only one program and
nothing to detect. If `lipo` is unavailable the slices stay, and the plug-in
picks the right one from `uname -m`. With a known architecture exactly one
candidate is offered; two are tried only when the architecture cannot be
determined at all. `macOrder` is pure and has fifteen assertions.

**A latent crash caught on the way.** The new architecture code called
`readFile()` from line 107, but `readFile` is a `local function` defined at line
156. A `local function` is only visible from its definition onwards, so that
call would have reached for a global, found `nil`, and aborted at runtime -
something `luac -p` does not detect. New check stage 4c scans every plug-in file
for exactly this pattern; it was verified against the real defect before the
fix went in.

## Version 2.0.42 (July 2026)

**The bridge dialog said two things that read like a contradiction.** "Zustand:
eingeschaltet" right above "Läuft gerade nicht", with buttons labelled
"Ausschalten" and "Jetzt starten" that gave no hint which of the two they
touched. The two states are genuinely different things and the text never said
so:

- *dauerhaft eingeschaltet* is a preference. It survives a restart and decides
  whether the app comes up automatically when Lightroom starts.
- *jetzt aktiv* is whether the process is running in this Lightroom session.

Switched on but not active is a perfectly normal combination - after a failed
start, or after stopping it for this session. The dialog now spells both lines
out with a parenthesis explaining what each means, and the buttons name the
level they act on: "Dauerhaft einschalten und jetzt starten", "Dauerhaft
ausschalten und anhalten", "Jetzt starten (bleibt eingeschaltet)".

**A stale browser tab now says so.** The page cannot be closed when Lightroom
quits, so it has to be honest about its own state instead. There is a small pill
in the header - connected / connection lost / file route - and, when the stream
breaks, a red banner above the content explaining what happened, that the page
no longer follows the photo selection, and that saving now writes a file instead
of going into the catalogue. A stale tab that looks like a live one is the most
dangerous display of all, which is why this is deliberately loud rather than
subtle.

**Autostart was already there and is now traceable.** `MediaWikiInit.lua` has
launched the bridge on plug-in load since 2.0.37 whenever it was switched on.
What was missing was any way to tell whether it had run: it now writes to the
trace log in every case - off, started, or failed with the reason. It also waits
three seconds first, so it does not compete with the rest of Lightroom's
startup, and it deliberately shows no dialog on failure: an error box in front
of a just-opened Lightroom would be a nuisance while the file route keeps
working.

## Version 2.0.41 (July 2026)

**Captions and description composed from depicts and created_during.** A new
"Satzbau" section with a compose button. Captions are filled for every language
that already has one - Harald's choice, no fixed list - and the description gets
one `{{lang|1=...}}` block per language with interwiki links.

The linking uses Wikidata sitelinks, so a link appears only where the article
actually exists; nothing is guessed from the label. The form follows the Commons
layout guide: `[[:de:Article|Label]]`, with the leading colon. Where title and
label are identical the short `[[:de:Article]]` is used.

**Inflection.** A connector is learned per event and language ("Q3003|de" ->
"bei der"), shown as one editable row per target language. Where no connector is
known the case-free form "Name, Event" is used - being plain beats being
grammatically wrong. Labels are frozen into the wikitext rather than resolved
live by a template, because a learned connector has to agree with the label that
actually ends up on the page: if Wikidata's label changed later, live resolution
would silently break the grammar of files uploaded long ago.

Persons come first in the sentence, identified by P31 = Q5 from the same API
call that fetches labels and sitelinks. List conjunctions are per language ("und"
/ "and" / "et"), falling back to commas for languages not in the table.

**The connectors live in the Lightroom preferences**, travel to the page in the
payload and come back with the result. Deliberately not in browser storage: the
bridge gets a new port on every start, the port is part of the origin, so that
store would be empty every time.

`mergeConnectors` validates every key against `Qn|lang` and drops anything else,
so a malformed page cannot write junk into the preferences. An emptied value
means "forget this one".

**The description block is fenced by markers** and only that region is replaced,
so hand-written wikitext around it always survives. `merge` now sets the markers
itself instead of trusting the caller - a test showed that a caller who forgets
them loses them permanently, after which every run appends instead of replacing.

New test stage 7b: 44 assertions against the composition logic, cut verbatim
from the page. Fourteen more in the Lua tests for `mergeConnectors`.

## Version 2.0.40 (July 2026)

**Copy button under the preview.** The "what will be saved" panel now has a
small icon button that copies the wikitext to the clipboard. Icon only; the
label lives in `title` and in `aria-label`, both filled from the string table,
so it is translated and not silent for screen readers. `applyStrings` learned a
new marker, `data-i18n-title`, for exactly that.

All copying now goes through one function that prefers
`navigator.clipboard.writeText` and falls back to the old
textarea-plus-`execCommand` trick. The clipboard API only exists in a secure
context: `http://127.0.0.1` counts as secure, a page opened as a file does not
always. The existing button in the save panel was rewired to the same function,
which also fixes it for the file route.

**Also fixed: test stage 7 was reading the wrong file.** It read a copy of
`sdc-editor.html` that sat in the working directory rather than the one in the
repository. The copy had been frozen since 2.0.37, so the stage was passing
against a page three versions old - exactly the failure that building extracts
fresh is supposed to prevent. The path now points into the repository and the
stale copy is gone. It immediately reported the new string key, which the old
path had missed.

## Version 2.0.39 (July 2026)

**The helper now logs what it is asked.** Until now the bridge log held only
the startup line, which made "the request was rejected" indistinguishable from
"the request never arrived". Two rounds of debugging hung on exactly that gap.

Every request is logged with method, path, status and size, plus an explicit
line when a result is accepted from the page and another when it is handed to
Lightroom. Successful, uneventful `/sync` calls stay silent - they arrive once
a second and would bury everything else within the hour. Every non-200 is
logged, including the 403s from a missing token.

The wrapper needed for this passes `Flush` through. Without that the
Server-Sent-Events stream would have gone dead, because `/events` depends on
the response writer being an `http.Flusher` and an ordinary wrapper hides that.
The functional test counts stream events and would have caught it.

No behaviour changed otherwise.

## Version 2.0.38 (July 2026)

**The bridge never started, and the bridge was innocent.** 2.0.37 always
reported "the background app is running but does not answer on port N" and fell
back to the file route. The helper was answering correctly the whole time; the
Lightroom side misread the answer.

`LrHttp.get` returns `(body, headers)`, not `(body, status)`. The probe named
the second value `status` and compared it to 200 - a table against a number,
which is never equal, so the check failed every single time. The POST helper
twelve lines above got it right, and `MediaWikiApi.lua` has been doing it right
for years: the status lives in `headers.status`.

The same broken probe was also used to detect an already-running helper, so
that path was dead too and a stale bridge would have been launched a second
time.

The probe now also writes to the trace log when it fails, with the status it
actually saw and, if the status was fine, the body it did not recognise. The
original failure gave no clue which of the two had gone wrong.

**A lint rule so this class of bug cannot ship again.** `pruefe-alles.sh` grew
a stage that rejects any `local x, status = LrHttp.` in the plug-in folder. It
was verified in both directions: it passes on the fixed file and fails on the
2.0.37 line.

## Version 2.0.37 (July 2026)

**The background bridge.** The browser editor can now stay open and follow the
photo selection in Lightroom. A small helper (`bridge/sdcbridge.go`, one Go
file, standard library only) serves the editor page from
`http://127.0.0.1:PORT/`. Because the page then has a real origin, it can use
fetch and Server-Sent-Events without CORS and without the Private-Network
block that killed the earlier loopback attempt from a `file://` page.

Lightroom never listens. Once a second it calls `POST /sync`, which pushes the
current photo's data when the selection changed, collects any pending result in
the same response, and doubles as the heartbeat. Both directions are outgoing
`LrHttp` calls, which are long proven in this plugin; `LrSocket` is not used at
all.

New files: `MediaWikiSdcBridge.lua` (Lightroom side), `ToolSdcBridge.lua`
(switch it on and off), `MediaWikiSdcData.lua`. The last one is a genuine
de-duplication: the payload building and result applying logic used to exist
twice, once in `ToolEditSdcWeb.lua` and once in the bridge, so a change to the
data model could land in only one of them. Both routes now share one module.
`schemaVersion` is unchanged.

**The file route stays.** Anyone who does not run the helper keeps the download
mechanism from 2.0.31 exactly as it was. The bridge is off until switched on.

**Safety.** The helper binds to 127.0.0.1 only, never to all interfaces. Every
request must carry a session token that Lightroom generates fresh on each
start; the comparison is constant-time. The Host header must name a loopback
address, which defeats DNS rebinding from a hostile page. There is no SDK hook
for unloading a plug-in, so the helper terminates itself after three minutes
without a heartbeat and removes its port file.

**A result is never written to the wrong photo.** If the user moved on in
Lightroom between opening the page and pressing save, the photo key no longer
matches and nothing is written; a dialog says so.

**Architecture selection without guessing.** Both macOS builds ship. Rather
than detecting the CPU (there is no documented SDK call, and shelling out to
`uname -m` would be another unverifiable moving part), the launcher simply
tries the arm64 build first with a short timeout and moves on to the x86_64
build if no port file appears. A build the machine cannot run therefore costs a
few seconds once instead of failing outright.

**Not signed.** The shipped binaries carry no signature or notarisation, so
macOS will ask once on first launch and Windows SmartScreen may warn. That has
to be sorted out before wider distribution.

**The binaries are not versioned.** `mediawiki.lrdevplugin/bin/` is ignored;
the Go source is in the repository and `./baue-bruecke.sh` produces the three
builds before packing. Git cannot delta-compress binaries, so committing them
would add roughly five megabytes of new objects per platform per release to a
history that can never be trimmed without rewriting every hash. A notarised
binary is also not byte-identical to the built one, so a committed binary would
only look like provenance.

**Fixed while we were in there: `.gitignore` never worked.** Every rule was
wrapped in double quotes (`".DS_Store"` and so on). Git treats quotes as
literal characters, so the file matched nothing and `.DS_Store` had been
shipping inside the release ZIPs. The rules are now unquoted and verified
against `git check-ignore`.

## Version 2.0.36 (July 2026)

**The built-in SDC dialog is gone.** `ToolEditSdc.lua` has been removed and
with it both menu entries ("Edit Structured Data (SDC)"). The browser editor
is now the only SDC editor. The dialog had been kept as a no-browser
fallback, but it duplicated a growing amount of behaviour - two search
implementations, two ways of writing the same two stores - and the browser
editor has overtaken it in every respect except one (see below). Nothing
else referenced the file: it was reachable only from `Info.lua`, so the
removal touches no shared code and no metadata field definition.
`schemaVersion` is unchanged.

**Known regression.** The dialog had a checkbox that copied `depicts` to the
entire selection; the browser editor works on the active photo only and has
no equivalent. Until that is rebuilt, distributing a QID across many photos
has to be done photo by photo, or through the export dialog's batch
defaults.

**Menu order.** The browser editor is now the first entry in both the
Library and the File plug-in menus, so it sits at the top of the submenu.
The titles in the two menus remain identical, so a single macOS app shortcut
bound to the title still reaches it from either menu.

## Version 2.0.35 (July 2026)

**Tracking category on every upload.** Every uploaded file now gets
`[[Category:Uploaded with LrMediaWiki2]]`, the way upload tools on Commons
conventionally mark their work. It is added last, so it sits at the bottom
of the category list, and never twice - if it is already in the category
field or written by hand in the wikitext, nothing is added. The name lives
in a single constant, `MediaWikiInterface.trackingCategory`; emptying it
switches the feature off.

**The browser editor speaks English as well, and is prepared for more
languages.** All interface texts moved into one table with `de` and `en`;
a picker in the header switches between them, and the choice is remembered
in the plug-in preferences for the next call. Adding a language means
adding one more table and nothing else - it appears in the picker by
itself. A missing key falls back to English and then to the key name, so
an incomplete translation cannot break the page.

**The search now covers several languages at once.** For people this
rarely matters - a name reads the same everywhere - but for things it
does: "Kamera", "camera" and "appareil photo" are three different strings,
and Wikidata's prefix search only finds what exists in the language it is
asked about. The editor now queries the interface language, English, and
every language this photo already has a caption in (up to four), plus the
cross-language full-text search - all in PARALLEL, so the broader search
costs barely more time than the old single-language one. Labels are shown
in the interface language, then English, then whatever exists, so a row
stays readable either way.

## Version 2.0.34 (July 2026)

The two "anhängen" buttons in the browser editor are now one, labelled
"SDC zu Wikitext". It appends both at once - captions as
{{language|1=…}} blocks and categories as [[Category:…]] lines - and
reports how many lines were added. Clicking it repeatedly is still
harmless: whatever is already in the wikitext is not added again.

## Version 2.0.33 (July 2026)

Wording: the button in the browser editor now reads "Bildunterschriften
als Vorlagen anhängen" instead of "Unterschriften" - a signature is not a
caption. No other changes.

## Version 2.0.32 (July 2026)

Documentation only, in preparation for the release. README.md now covers
the browser editor, the browser login (OAuth 2.0) including the "ok" page
users will see, the one-line-per-QID depicts format, and the two new
files in the architecture listing. No code changes.

## Version 2.0.31 (July 2026)

**Completely new return path: a file download instead of a network
callback.** The loopback approach (LrSocket on 127.0.0.1) failed on this
machine - the browser sent, but nothing arrived. A downloaded file has
none of these failure modes: no port, no fetch, no firewall rule.

"Speichern" in the browser triggers a download of
`lrmediawiki-sdc-result.json`. A background watcher in Lightroom polls
the Downloads folder every two seconds, picks up the file, applies the
changes and deletes it. Lightroom is NOT blocked while the page is open -
the watcher runs in its own async task. Stale result files from earlier
runs are removed before the browser opens.

The entire LrSocket / port / chunk machinery is gone from this tool.
The old built-in SDC dialog is unchanged and still in the menu.

## Version 2.0.30 (July 2026)

Diagnostics and a second delivery path, after a save that the browser
reported as sent never arrived in Lightroom.

The browser cannot tell whether its request was delivered (see 2.0.29),
so "sent" from the page means nothing on its own. Lightroom now shows
what it actually sees, live in the progress bar: how many request lines
reached the port and how many chunks were accepted. A transfer that goes
nowhere is visible within seconds instead of after the timeout, and the
two failure modes - nothing arrives at all, versus something arrives and
is rejected - are distinguishable while it happens.

The page sends each request twice, as a `fetch` and as an image load.
Either can be blocked independently depending on the browser; a chunk
that arrives twice is harmless, because the receiving side files chunks
by index. A "Verbindung testen" button sends a bare ping, which shows up
in the request counter without touching any data - the quickest way to
tell a blocked port from a problem with the payload.

The timeout is down from 600 to 180 seconds, so a failure reports itself
promptly; the page can simply send again.

Also fixed, before it could bite: a `</script>` anywhere in the wikitext
would have ended the page's script block early and broken the whole
editor. The injected JSON now escapes `<`.

## Version 2.0.29 (July 2026)

Fixes the browser reporting "Lightroom hat nicht geantwortet" on save.

The page treated a rejected `fetch()` as a failed transfer. It is not:
LrSocket answers every received line with "ok" and no HTTP status line, so
a browser accepts that as a response for a navigation (which is why the
OAuth callback works and shows a page full of "ok") but rejects it for a
`fetch()`. The request itself is delivered either way - the browser simply
cannot tell. Because the requests were chained on `.then()`, the first
rejection also stopped everything after it.

The page now ignores the rejection as the expected case and no longer
claims success: it reports how many requests went out and that Lightroom
confirms the outcome, which is where the real confirmation has always
been. The finished wikitext stays on screen, and a "Nochmal an Lightroom
senden" button sits next to the copy button.

Two changes reduce the number of moving parts in that transfer:

- A short payload - the normal case - now goes out as ONE request, which
  is exactly the shape the loopback probe verified. Splitting only starts
  above 3000 encoded characters, and the Lua side treats a request
  without `i`/`n` as a complete single chunk.
- The port moved to 8129, the one the probe demonstrably got through on.
  (8128 stays reserved for the OAuth callback.)

`POST` is accepted alongside `GET`, so a different sending method in the
browser cannot fail at this point.

Lightroom's side now reports precisely instead of "nothing arrived". It
counts request lines separately from accepted chunks and so tells three
cases apart: nothing reached the port at all, something arrived but
belonged to another run (usually an older editor page still open), or the
transfer started and broke off. Every request line goes to the log.

## Version 2.0.28 (July 2026)

Fixes a plug-in that would not load after 2.0.27.

The page template was embedded as one long-bracket string
(`[==[ … ]==]`). That parses correctly in Lua 5.1 and passed every check
here, but the page contains `[[` and `]]` from wikitext category links,
and a parser that treats those as bracket syntax inside the string would
reject the file - which would make Lightroom refuse the whole plug-in.

`SdcEditorTemplate.lua` is now generated as ordinary quoted strings, one
per line, joined at the end. Quoted strings have no bracket semantics at
all, so this class of problem cannot occur. The result is verified
byte-identical to `sdc-editor.html`; the file is machine-generated and
should be regenerated from the HTML rather than edited by hand.

`ToolEditSdcWeb.lua` now loads the template lazily and inside a pcall, so
even a broken template can only produce a clear message in that one tool
instead of taking anything else with it.

NOTE: this is a fix for the most plausible cause, not a confirmed one -
the failure could not be reproduced outside Lightroom, where all files
parse and load cleanly. If the plug-in still refuses to load, the error
text in the Plug-in Manager will name the file responsible.

## Version 2.0.27 (July 2026)

**New: the structured data can be edited in a browser.** New menu entry
"Edit Structured Data in browser" next to the existing dialog, which
stays exactly as it was and remains the fallback.

Why: LrView cannot show or hide rows, cannot open a dropdown from code,
has no tooltips, and needs a fixed number of rows built up front - all
measured on this installation over the past releases, not assumed. A
browser page has none of those limits. What that buys: a result list that
simply appears and is steerable with the arrow keys, applied entries as
wrapping chips instead of a fixed block of rows, freely addable caption
languages, and a live preview of the wikitext exactly as it will be
stored.

How it works: the tool writes the photo's values into a copy of the page
template (`SdcEditorTemplate.lua`, the HTML embedded as a long string so
that nothing has to be located on disk at runtime), opens it with
`LrHttp.openUrlInBrowser`, and listens on port 8130. "Speichern und zu
Lightroom" sends the result back in percent-encoded chunks, which the
tool reassembles, decodes and writes to the catalog - description_all,
categories, caption_en and the two sidebar fields, so both stores stay in
step. A per-run token means a browser tab left open from an earlier run
cannot overwrite the photo being edited now, and the temporary page is
deleted afterwards.

All of this rests on measurements, not documentation: of four ways to
open a local file, `LrHttp.openUrlInBrowser('file:///…')` is the only one
that works here (`LrShell.openFilesInApp` throws nothing but opens
nothing; `LrTasks.execute` and `LrShell.openPathsViaCommandLine` raise
"Yielding is not allowed within a C or metamethod call"), and a fetch()
from a file:// page to 127.0.0.1 does reach the listening socket.

Port 8130 is deliberately not 8128: that one belongs to the OAuth
callback registered with Wikimedia and has to stay free.

Known limits of this first version: it edits the ACTIVE photo only -
there is no equivalent of the "distribute depicts" checkbox yet - and
while the page is open Lightroom waits, showing a progress bar that can
be cancelled where the SDK provides one.

## Version 2.0.26 (July 2026)

**depicts is written one line per QID.** With inline comments a single
semicolon-separated line had become unreadable; the wikitext now holds

    depicts=Q640 # Harald Krichel
    depicts=Q42 # Douglas Adams

This required a change on the EXPORT side as well: the extractor in
MediaWikiInterface took only the first line for each key, so multiple
lines would have uploaded one QID and silently dropped the rest. It now
collects every occurrence of a key and joins them. Both formats are
read: an existing single semicolon line still works and is rewritten to
the new layout on the next save.

**Four caption slots instead of twelve, no "➕ Sprache" button.** All four
are shown from the start and their ISO codes are freely editable, so
there was nothing left to reveal. Captions in other languages are still
NOT lost - they are carried through as overflow and written back
unchanged, which the tests cover with six languages through four slots.

**Sections reordered:** depicts, categories, created during, captions,
free wikitext.

**The `visible` bindings added in 2.0.25 are gone again.** They were
measured not to reclaim the rows' vertical space on this installation,
so they were dead weight; the row counts do the work instead.

No metadata field definitions changed; schemaVersion stays at 13.

## Version 2.0.25 (July 2026)

**The dialog fits on the screen again.** It had grown taller than the
display, with no way to scroll and the lower sections simply out of
reach. The whole content is now wrapped in an `f:scrolled_view` with a
bounded height. If this SDK version has no such view or rejects the
attributes, a pcall falls back to the plain view - i.e. exactly the
previous behaviour, noted in the log.

**Unused rows no longer sit there empty.** Result rows and applied-entry
rows carry a bound `visible` that is false while the row has no text, on
the row AND on its controls. Row-level `visible` was measured as ignored
on this installation, so this may only blank the rows rather than
reclaim their space - in which case nothing is worse than before, and
the row counts below do the actual work.

**Fewer rows.** Result rows drop from six to five per search section,
applied-entry rows from eight to six. Entries beyond the sixth are still
stored and uploaded and are counted underneath ("… und n weitere"); the
text field above stays the full, hand-editable truth.

Both row counts are constants (`VISIBLE_RESULT_ROWS`, `APPLIED_ROWS`) and
the scroll area's height is one number, so all three are easy to retune
once it has been seen on a real screen.

No metadata field definitions changed; schemaVersion stays at 13.

## Version 2.0.24 (July 2026)

**A search hit is applied by clicking its text.** The probe shipped with
2.0.23 showed that a `mouse_down` handler on `static_text` fires on this
installation - and bound static_text titles were already proven to
update, so that control is the one that can do both. The result rows now
carry the handler on the text itself, and the "⬅" button next to each row
is gone: it did the same job with a smaller target to aim at.

"⬅ QID" next to the search field stays, for applying a QID typed straight
in. The "✕" buttons on the applied-entry rows stay as buttons on purpose:
removing an entry should need a deliberate click on its own target, not
the same gesture that adds one.

No metadata field definitions changed; schemaVersion stays at 13.

## Version 2.0.23 (July 2026)

**Applied entries are listed individually and can be taken back out with
one click.** Under the depicts field, every entry now has its own row -
"Q640 – Harald Krichel", so the comment finally serves as the explanation
it was meant to be - with a "✕" at the end that removes exactly that
entry. Created during has the same, for its single value. Up to eight
rows are shown; anything beyond that is counted ("… und n weitere"), and
the text field above stays the full, hand-editable truth. The rows are
only a view of it, so typing in the field keeps working and updates the
rows immediately.

An accidental apply is now one click to undo instead of hunting for the
right semicolon.

Note on clicking the RESULT text itself to apply it: not shipped, because
it cannot be done reliably with what has been measured so far. A
push_button is clickable but its bound title provably does not update in
this SDK, and static_text updates but is not documented as clickable. A
separate throwaway probe plug-in ships alongside this version to settle
which control, if any, can do both.

No metadata field definitions changed; schemaVersion stays at 13.

## Version 2.0.22 (July 2026)

**Faster search.** The live search now starts at three characters instead
of two, and the debounce between the last keystroke and the request drops
from 0.6 to 0.25 seconds, so hits appear almost while typing. The
debounce is not removed entirely - that would fire one request per
keystroke - and the generation counter still discards any answer a newer
keystroke has overtaken.

**Shorter labels, shorter placeholders.** The section headings are now
just "Depicts (P180)", "Created during (P10408)", "Bildunterschriften
(SDC-Captions)" and "Kategorien". The value fields show "Q1234567" as
their placeholder and the search fields "Suchen", instead of the long
commented examples.

**Help behind "?" buttons.** Each of the four sections has a "?" button
next to its heading that opens the explanation the headings and
placeholders used to carry: syntax with examples, what the "#" comments
do, how the search and the "⬅" buttons work, and what "Vorschlagen
(P373)" actually does. Implemented as a dialog rather than a tooltip: the
SDK has no tooltip attribute for metadata fields (established in 2.0.12),
and whether LrView dialog controls accept one is unverified - a button
that opens a dialog needs no such assumption.

No metadata field definitions changed; schemaVersion stays at 13.

## Version 2.0.21 (July 2026)

**The search hits are simply visible now - no dropdown to open.**

Both dropdown designs shared the same flaw: the SDK offers no way to open
a popup_menu or combo_box from code, so the results existed but stayed
hidden behind an arrow that had to be clicked before anything could be
seen. That cost a click on every single search, in 2.0.18 as much as in
2.0.19.

The dropdown is gone. Each search section now has a plain search field
plus six ALWAYS-VISIBLE result rows: a bound static_text carrying the hit
("Label – description  (Q123)") and a fixed-caption "⬅" button that
applies exactly that row. Bound static_text titles are proven to update
in this SDK, and the buttons keep fixed captions because bound button
titles are proven NOT to update - so the design relies only on measured
behaviour, with nothing left to open, select, or confirm. Typing shows
"Suche…" in the first row and "Keine Treffer." when the search comes back
empty, so the state is always readable.

The search field additionally accepts a QID typed straight in ("Q640",
"q640 # Kommentar"), applied with the "⬅ QID" button next to it.

Removed with the dropdown: the combo item formatter, its selection parser
and membership test, and the result/choice properties. What survives is
the fuzzy search itself, unchanged.

No metadata field definitions changed; schemaVersion stays at 13.

## Version 2.0.20 (July 2026)

The registered OAuth 2.0 client ID is now built in, so "Log in with
browser…" is enabled out of the box and no longer has to be filled in by
hand after every update. The consumer is a PUBLIC client: the ID is not
confidential (it travels in the query string of every authorisation URL
the browser opens), and `clientSecret` stays empty on purpose - PKCE
replaces it. No secret is shipped in this plug-in.

Note for other users: until the consumer is approved by the Wikimedia
OAuth admins, only its owner can authorise it. Everyone else keeps using
username and password until then.

## Version 2.0.19 (July 2026)

**Search box and result list merged into one control.**

The depicts and created-during searches each used a separate query field
plus a result popup. Both are now a single editable `combo_box`: typing
runs the debounced live search (with the CirrusSearch fallback), the
dropdown holds the current hits, and PICKING a hit applies it to the
target field immediately - selection is detected by exact match against
the current item strings, which typed text cannot collide with because
of the trailing "(Q123)" marker. "⬅ Übernehmen" stays as a fallback that
never depends on dropdown events, and additionally accepts a hand-typed
bare QID ("Q640", "q640 # Kommentar") - pasting a known QID is now a
two-keystroke operation. The obsolete popup formatter, the choice
properties and the label lookup tables are gone; combo items are plain
strings, and QID + label are recovered from the selected string itself
(round-trip covered by tests, including labels that contain parentheses).

UNVERIFIED on a live Lightroom (combo_box behaviour is not measurable
headless): that bound `items` update while typing, and that picking an
item sets `value` and fires the observer. If either fails, the fallback
button still works off whatever the box holds. The dropdown also cannot
be OPENED programmatically - the SDK offers no such call - so the list
sits behind the arrow until clicked; what the merge saves is the second
field, the extra click on it, and the pick-then-confirm step.

No metadata field definitions changed; schemaVersion stays at 13.

## Version 2.0.18 (July 2026)

Closes the two remaining audit items: the raw-pattern use in
ToolGenerateFromPersons and the broken utils.lua helpers.

**ToolGenerateFromPersons.lua.** The caption was built with
`des:gsub(fname.preName, '')`, feeding the FILE NAME into gsub as a
pattern. Measured with real names: parentheses or a '-' (as in
"Krichel (Cannes) 2026-1234") make the pattern silently miss its own
text, so the caption keeps the prefix it was supposed to lose; a name
ending in '%' raises "malformed pattern". The name now goes through the
new `u.escapePattern`. A second, unrelated crash sat a few lines up:
the pattern `"^(Benutzerin:"` had an unclosed capture and raised
"unfinished capture" for every parenthesized region name that was not
"User:…" (demonstrated in Lua 5.1). Now closed. A file-wide sweep found
no further variable-as-pattern uses; both search-and-replace tools
already escape their input correctly.

**utils.lua.** `u.join` could never have worked: it indexed `a[0]`
(Lua lists start at 1), called `table.unpack` (Lua 5.2+, nil on the 5.1
this plug-in runs on), removed the wrong element for the last delimiter
and concatenated an undefined global. It has no callers today; it is
rewritten to the semantics its documentation always promised, in 5.1.
`u.copyProps` crashed on a nil source (`prefs.generator` on a fresh
installation) and copied table values BY REFERENCE, silently aliasing
dialog state with stored preferences; it now guards nil and deep-copies
tables. `u.getNameParts` crashed on file names without digits or without
an extension; its parsing lives in the new pure `u.parseFileNameParts`
(nil-safe, standalone-tested), and the number is escaped via
`u.escapePattern` instead of a hand-rolled substitute. The dead
`u.searchAndReplaceTitle` (raw pattern, blind 4-character cut that
mangled ".jpeg") was brought in line with the corrected local version in
ToolSearchAndReplaceFilename.lua.

New standalone test file covering escapePattern, join, copyProps (deep
copy, nil source, stringsOnly, excludeKeys) and parseFileNameParts,
including the crash inputs above.

No metadata field definitions changed; schemaVersion stays at 13.

## Version 2.0.17 (July 2026)

Code review pass (performance, security, aesthetics) over the recently
added code. Behaviour changes:

**OAuth loopback listener no longer trips over stray browser requests.**
The listener used to accept the FIRST GET request line arriving on the
port. A favicon.ico request or a speculative preconnect would have
aborted the login with "no authorisation code" while the real redirect
arrived a moment later. `parseRequestLine` now also returns the request
path, and the new `isCallbackRequest` helper only accepts a request to
the registered callback path that actually carries a code, error, or
state parameter - everything else is ignored and the listener keeps
waiting.

Smaller items from the same pass: the PKCE random source is seeded once
per module load instead of on every call (re-seeding twice within the
same second would restart the identical sequence); the three OAuth dialog
functions in the export service provider are proper locals instead of
globals; `require 'MediaWikiOAuth'` is hoisted to the file heads instead
of being repeated inside five functions; the SDC editor parses
description_all once instead of three times when opening; the
tests-only export hook in MediaWikiInit was dropped (the standalone tests
copy the functions verbatim and never needed it). Checked and found
clean: no token, secret, or Authorization header ever reaches the log;
the bearer header goes only to the configured wiki, never to the GitHub
version check; the metadata field audit (both call forms) passes.

No metadata field definitions changed; schemaVersion stays at 13.

## Version 2.0.16 (July 2026)

**The two stores for depicts / created during are kept in step.**

These two values live in two places: the sidebar metadata fields in the
Metadata panel, and the `depicts=` / `created_during=` lines inside
`description_all`. At export time the sidebar field wins. The SDC editor,
however, only ever read and wrote `description_all`, so editing in the
tool after having filled in the sidebar meant the older sidebar value was
uploaded silently.

The editor now reads the same effective value the export would use (the
sidebar field if it holds anything, otherwise the wikitext line), says so
once in a dialog if the two disagreed, and on save writes BOTH stores -
including for every photo touched by the "distribute depicts" checkbox,
where the merged list goes to the sidebar field as well. After one pass
through the dialog the two representations cannot drift apart again.

**Version check no longer misses updates from revision 10 onwards.**

`MediaWikiInit.lua` compared version STRINGS with ">", so "v2.0.9" counted
as newer than "v2.0.15" - the '9' sorts after the '1'. Every update notice
was suppressed once a version part reached two digits. The comparison is
now numeric, part by part, with missing parts counting as zero, so "0.5"
and "0.5.0" still compare as equal (which is what the original comment
was worried about).

No metadata field definitions changed; schemaVersion stays at 13.

## Version 2.0.15 (July 2026)

Optional support for a CONFIDENTIAL OAuth consumer: the new constant
`MediaWikiOAuth.clientSecret` is sent as `client_secret` on both the
authorization-code exchange and the refresh request whenever it is
filled in. It stays empty for the intended public-client setup, where
PKCE replaces the secret. The token request body is never written to the
log.

## Version 2.0.14 (July 2026)

**Log in with a Wikimedia account (OAuth 2.0), no BotPassword needed.**

New module `MediaWikiOAuth.lua` implementing the OAuth 2.0 authorization
code flow with PKCE and a loopback redirect. The export dialog gained a
"Log in with browser…" button; while a token is stored for the wiki in
question, the username and password fields are ignored and no longer
required for export.

The plug-in is registered as a PUBLIC client - an installed application
cannot keep a client secret, so there is none, and PKCE (S256) takes its
place. The redirect URI is matched exactly by Wikimedia (unlike OAuth
1.0a there is no prefix mode), so the port is fixed at 8128 and the
spelling in `MediaWikiOAuth.redirectUri` must match the registration
character for character.

Tokens (access and refresh) are stored in the OS keychain via
LrPasswords, never in preferences and never in export presets. The access
token is refreshed automatically five minutes before it expires; the
`Authorization: Bearer` header is added only to requests aimed at the
configured API path, never to the GitHub version check.

Implementation notes from the empirical loopback probe (these are
measured, not assumed): LrSocket delivers a real TCP stream line by line,
one `onMessage` per line without CRLF, terminated by an empty string for
the blank line after the headers. In `receive` mode LrSocket acknowledges
every received line with "ok" on the same connection, which is what the
browser ends up displaying - the response page cannot be styled from the
plug-in. The login dialog therefore warns about the "ok" page beforehand
and reports success inside Lightroom instead.

`MediaWikiApi` gained `setAccessToken`, `addAuthHeader` and
`getLoggedInUser`. `MediaWikiInterface.prepareUpload` prefers a stored
token over username/password and verifies it against `meta=userinfo`
before the first upload, so an expired login fails with a clear message
rather than a wall of permission errors.

No metadata field definitions changed; schemaVersion stays at 13.

## Version 2.0.13 (July 2026)

**Fuzzy Wikidata search in the SDC editor (ported from Cammello 0.11.7).**

The live search (depicts and created-during) used `wbsearchentities` only,
which is a prefix search and fails on word-order or ordinal variants
("78th Cannes Film Festival"). Now, whenever the prefix search returns fewer
than 5 hits, a CirrusSearch full-text query on wikidata.org fills the
dropdown up: `action=query&list=search` (namespace 0, titles ARE QIDs),
followed by one `wbgetentities` call for labels/descriptions (German
preferred, English fallback). Results are merged (prefix hits first,
deduplicated by QID, capped at 8) and the query is whitespace-normalized
before searching. All list/merge/extract logic is pure Lua and covered by
standalone Lua 5.1 tests; network or parse errors degrade gracefully to
whatever partial list exists.

**Commons category suggestions from depicts/created-during (P373).**

New button "Vorschlagen (P373)" next to the categories field in the SDC
editor: collects the bare QIDs from the depicts AND created_during fields
(inline "# comments" tolerated), fetches their P373 (Commons category)
claims in a single `wbgetentities` call - skipping deprecated and
non-value snaks, falling back to the English label where P373 is missing -
and merges the resulting names into the semicolon-separated categories
field (case-insensitive dedupe, existing entries untouched). Feedback
("n categories added", "nothing found", ...) is shown in a bound
static_text status line under the row - deliberately NOT via
LrDialogs.message from inside the async task, and NOT via a bound button
title (proven not to update). The suggestion is a suggestion: nothing is
written to the catalog until the dialog is saved.

No metadata field definitions changed; schemaVersion stays at 13.

## Version 2.0.12 (July 2026)

**Fixes: created_during (and creator/copyright/license) from the Wikitext
field were silently dropped when they carried an inline comment.**

Cause: the "# comment" stripping added in 2.0.7 was only applied to `depicts`,
not to the other four QID fields. A value like
`created_during=Q124692383 # Berlinale 2026` therefore reached
MediaWikiApi.wbEditEntity unstripped, failed its `^Q%d+$` validation, and the
claim was skipped without an error message - which is exactly why depicts
worked and created_during did not. All four QID fields (P170, P6216, P275,
P10408) now go through the same comment-stripping helper. Covered by tests,
including a regression test proving the old behaviour failed validation.

**Consistency/security review (same delivery):**

- Second crash candidate of the otherFields class found and defused:
  ToolGenerateFromPersons wrote image notes for multi-person photos into the
  undeclared 'otherFields' field - the tool would have aborted with the same
  "not declared" error as the export. The write was removed; the image-notes
  feature is disabled until the field is declared again (noted in the code).
- Full audit re-run: every get/setPropertyForPlugin call now targets a
  declared field; password masking, JSON-encoded wbeditentity, HTTPS
  enforcement and the removal of 'password' from export presets are all
  verified intact.
- .bak/.orig leftovers removed from the distributed package.
- 31 now-unused tooltip LOC keys remain in TranslatedStrings_de.txt on
  purpose - they are harmless and would be needed again if field tooltips
  ever return.

**Fixes the cluttered Synchronize Metadata dialog** (an extra, field-less
text line under every field).

Cause: 25 of the 26 fields packed BOTH the label and the help text into the
`title`, separated by `^n^n` ("Caption (en)^n^nA short description in
English"). That is a known Lightroom workaround - the SDK has no separate
tooltip attribute for metadata fields, so the long string in the provider
serves as the tooltip while the plug-in's own metadata sets supply the short
label. The Synchronize dialog does not use those sets, so it rendered the
whole string, producing a second line with no input field.

Fix: all 26 field titles are now the short label only (reusing the label keys
the metadata sets already define, so all German translations are in place -
verified). Trade-off, stated plainly: the long help texts in the Metadata
panel are gone. Keeping both is not possible in the SDK. No `version` bump was
needed - Lightroom refreshes the title from the provider (proven: "Wikitext"
already showed up correctly under the old label in the catalogue), so no field
values are at risk.

Also repaired: a broken indentation in the 'categories' field block.

**Fixes the export abort "Attempt to access property otherFields not declared
in Info.lua"** - a regression introduced in 2.0.10.

Cause: 2.0.10 added a per-file override that read the 'otherFields' property.
That field exists in the ORIGINAL LrMediaWiki (and therefore in old catalogs),
but this fork does not declare it in MediaWikiMetadataProvider.lua - the
Artwork / Object photo metadata sets were dropped along the way. Reading an
undeclared property is a hard error and aborts the whole export.

Fix: the per-file override was removed. "Other fields" is now purely a
batch-level field of the export dialog (as originally requested); its tooltip
and the German translation no longer promise a per-file override.

Audited at the same time: every get/setPropertyForPlugin call in the plug-in
was checked against the declared field list. No other access to an undeclared
field remains (the dynamic 'description_' .. lang access only ever resolves to
description_en / description_de, both declared).

## Version 2.0.11 (July 2026)

**Fixes the Windows catalog error "Could not upgrade your catalog for plug-in
metadata".**

Root cause (found by dumping the catalog's AgPhotoPropertySpec table): the
per-field `version` of `description_en` and `description_de` was declared as
`1` in MediaWikiMetadataProvider.lua, but the original LrMediaWiki already
registered these two fields with `version = 2`. Any catalog that had ever
seen the original plug-in therefore stores them at version 2 - and a plug-in
declaring version 1 is a DOWNGRADE, which Lightroom refuses with exactly that
message. It is NOT the `schemaVersion` and NOT the toolkit identifier: raising
schemaVersion to 22/23/500 changed nothing, and an empty catalog worked fine,
because it had no version-2 fields to conflict with.

Fix: `description_en` and `description_de` now declare `version = 2`,
matching the original. `schemaVersion` bumped 12 -> 13.

Side observation: the catalog also holds seven orphaned fields from the
original plug-in that this fork no longer defines (`source`, `author`,
`date`, `templates`, `otherFields`, `otherVersions`, `description_other`).
Orphaned fields are harmless - Lightroom ignores them.

**IMPORTANT before updating on a machine where the fields still hold data:**
per the Lightroom SDK, raising a field's `version` causes Lightroom to
discard that field's existing values. On the Mac these two fields are still
at version 1, so the bump to 2 may clear them. If you have content in
"Description (en)" / "Description (de)", run the converter tool
(Library > Plug-in Extras > Description fields <-> Wikitext) FIRST, so the
content is moved into the Wikitext field, which is unaffected.

## Version 2.0.10 (July 2026)

1. **New export dialog row "Other fields"** (batch default, its own row below
   "Other Templates"), with NO hard-coded example value (default is empty).
   Its content is inserted after the infobox, at the same position as
   "Other Templates". **Side finding:** the per-photo "Other fields" field of
   the Artwork / Object photo metadata sets (`otherFields`) had NEVER been
   wired into the export – a dead field since the beginning of this fork.
   It is active now: a value there overrides the batch default for that one
   photo.
2. **Depicts extraction hardened (CRLF/whitespace):** The reported case
   "depicts=Q2579483 # Lies Van Gasse was not written" could not be
   reproduced with clean `\n` text – the core logic was already correct in
   tests. Plausible gap found and closed: the line-anchored extraction
   (`^depicts=` / `\ndepicts=`) previously required exactly `\n` right
   before the key and NO leading whitespace. With Windows line endings
   (`\r\n`, e.g. from pasting out of a Windows editor) or an accidentally
   indented line, the line was NOT recognized – it stayed visible as plain
   text in the wikitext (which is why it could be seen in the field) but was
   never turned into a P180 claim. Now: CRLF/CR is normalized to `\n` at the
   start of `buildFileDescription`, and all line anchors tolerate optional
   leading whitespace (`%s*`). Covered by test cases for CRLF, CR, indented
   key, and a no-anomaly regression.

   **If the problem persists:** enable logging in the Plug-in Manager
   (plug-in author tools), repeat the export once, and check whether the
   diagnostic log shows a `P180` claim in the `wbeditentity` call for the
   affected file (the log has masked passwords/tokens since 2.0.x, so it is
   safe to share). This distinguishes "extraction from description_all
   fails" from "extraction OK, but publishing fails".
3. **SDC editor: new "Categories" row.** Reads and writes the per-photo
   'categories' field (semicolon-separated, without `[[Category:]]`
   brackets). Placed between "Created during" and the free wikitext field.
   The "apply depicts to all selected photos" checkbox does NOT touch
   categories – they remain strictly per photo.
4. **Windows: "Wikitext" missing from the Metadata panel dropdown.** No code
   cause found: the tagset file is valid Lua (luac-checked), clean UTF-8
   without BOM, LF line endings, and its title uses the same en dash as the
   base sets that do show up on Windows. The strongest hypothesis is the
   same as the earlier identical macOS incident: the file
   `MediaWikiMetadataSetDescriptionAll.lua` is missing (or outdated) in the
   Windows plug-in folder. To verify on the Windows machine: check that the
   file exists in `mediawiki.lrdevplugin/`, and look at the Plug-in Manager
   diagnostics ("last message") – a missing tagset file produces a message
   like "No script by the name …". Recommended sync path for the Windows
   machine: `git pull` from the repository instead of copying single files.
5. README rewritten in English (this file).

## Version 2.0.9 (July 2026)

Corrections after field-testing 2.0.8 – rebuilt on top of ONLY bindings that
demonstrably work in this Lightroom installation:

1. **Search results visible again.** Finding: push_buttons with a BOUND
   title do not update (in the base plug-in, bound titles exist only on
   static_text), and `visible` on row containers is ignored – which is why
   the result buttons stayed invisible. New: results appear in a **dropdown
   with bound items** (this mechanism demonstrably worked in 2.0.7), the
   first hit is **preselected**, and "Übernehmen" (static title, proven)
   takes it over – the common case remains a SINGLE click. A direct click
   on a list entry cannot be implemented reliably in the LrView SDK: there
   is no list control, the selection observer was demonstrably unreliable
   (2.0.7), and bound button titles demonstrably invisible (2.0.8).
2. **Empty language rows hidden:** `visible` is now bound on the FIELDS of
   the caption rows instead of (only) the row – row containers have no
   non-layout properties of their own according to the SDK docs. VERIFY:
   control-level visible is still untested in this installation; if the
   empty rows are still visible, the fallback is to show all 12 rows
   permanently and remove + – please report back.

## Version 2.0.8 (July 2026)

1. **Search results as a clickable list in the dialog** (instead of a
   dropdown): after 0.6 s of typing rest, up to 5 hits appear as buttons
   directly below the search field ("Label – description (QID)"); **one
   click takes it over**. No "plus" button, no dropdown, no selection observer –
   the unreliable click observer from 2.0.7 was replaced. (A popup_menu
   cannot be opened programmatically via the SDK; the open button list is
   the desired behavior.) — superseded by 2.0.9, see above.
2. **Comments now visible:** clicking a search result enters
   `Q640 # Harald Krichel` into the field; the line lands 1:1 as
   `depicts=…` in the wikitext field. In the **export dialog** the defaults
   are now annotated (`Q73566113 # copyrighted`, `Q18199165 # CC BY-SA 4.0`)
   and the license picker shows `Q18199165 # CC BY-SA 4.0` /
   `Q6938433 # CC0`. The export still strips `# …` before uploading.
3. **Color highlighting removed** (LrColor/text_color gone).
4. **Languages as free ISO code fields:** the first 4 slots are pre-filled
   with en/de/fr/it; "+ Sprache" reveals an **empty** slot, the code is
   typed by hand (12 slots total). Parsed captions in further languages are
   distributed onto the slots automatically (alphabetically); with more
   than 12 languages, surplus caption_XX= lines are preserved losslessly
   (overflow logic, tested). Invalid codes (< 2 letters, whitespace) are
   discarded on save instead of uploading broken labels.

ToolEditSdc.lua was rewritten from scratch in this version.

## Version 2.0.7 (July 2026)

1. **QID labels in soft blue.** Per-field background colors are not
   possible in the Lightroom SDK (`background_color` exists only on
   `scrolled_view`, min. 80 px height + scroll bars). Instead the **label
   texts** of the QID fields were colored – removed again in 2.0.8 on
   request.
2. **+ Sprache adds up to 12 languages** beyond the initial 4
   (en/de/fr/it/es/nl/pl/ru/zh/pt/ja/uk) – replaced by free ISO code
   fields in 2.0.8.
3. **Click on a search result takes it over directly** (no "plus" button) via an
   observer on the dropdown selection with a guard flag – proved unreliable
   in practice, replaced in 2.0.8/2.0.9.
4. **QID comments:** a search result is entered as `Q640 # Harald Krichel`;
   manual entries like `Q18199165 # CC BY-SA 4.0` also work. The export
   strips the `# …` part cleanly when splitting/normalizing (depicts loop,
   normalizeSdcQid for batch fields). Comments are stored in
   `description_all` and round-trip losslessly. The export dialog fields
   (creator, copyright, license, created during) also accept `Q640 # name`.

## Version 2.0.6 (July 2026)

1. **Distribute checkbox: merge instead of replace, checked by default.**
   When applying to the selection, missing QIDs are appended; each photo's
   own depicts are kept. Duplicate detection also works across legacy
   comma lists (edge case caught by a test: previously `Q1, Q2` + `Q2`
   would have produced a duplicate).
2. **Upload format verified:** the export already creates **one separate
   P180 statement per QID** (confirmed by a test against the JSON
   assembly); the semicolon/comma list is only the input format and is
   split before uploading. No change needed.
3. **Layout:** QID field and search field on one row each; the result
   dropdown uses the full width below (depicts and created during).
4. **Only 5 languages** in the caption dropdown (en, de, fr, it, es; 4
   visible, + reveals the fifth) – superseded in 2.0.7/2.0.8.
5. **New button "Captions -> Wikitext":** takes all filled captions as
   `{{lang|1=…}}` blocks to the beginning of the wikitext field
   (idempotent: identical blocks and duplicate languages are skipped); the
   captions themselves remain untouched as SDC labels.
6. **Rename: "Description (all)" is now called "Wikitext" everywhere** –
   set title "LrMediaWiki – Wikitext", field label, menu entry
   ("Description fields ↔ Wikitext"), tooltips, translation. The field
   ID `description_all` is unchanged (no schema bump, no data migration).

## Version 2.0.5 (July 2026)

1. **Live search while typing:** search fields for depicts AND created
   during – the Wikidata search starts automatically after 0.6 s of typing
   rest (debounce via a generation counter; a new keystroke invalidates
   older queries, including ones whose HTTP response is still pending);
   minimum 2 characters.
2. **Semicolon instead of comma** as the depicts separator (clearer with
   person names containing commas). The export (`MediaWikiInterface.lua`)
   accepts **both** – comma and semicolon – so existing lines keep working.
3. **Created during with its own search row** – same live search as
   depicts, writes a single QID.

## Version 2.0.4 (July 2026)

- Tools registered under Library > Plug-in Extras (LrLibraryMenuItems), so
  the SDC editor and the converter are reachable from the Library module
  (e.g. for a macOS Shortcuts app command; exact menu title:
  "Edit Structured Data (SDC)").

## Version 2.0.3 (July 2026)

- Wikidata name search reinstated in the SDC editor (wbsearchentities,
  public/unauthenticated, `language=de`).

## Version 2.0.2 (July 2026)

1. Duplicate "color label on export" row removed (combo_box duplicate with a
   nil item crashed the export dialog).
2. Color-label setting additionally available in the export dialog itself
   (global preference via startDialog/endDialog).
3. Wikitext metadata set slimmed to the single field (25 lines).
4. ~28 German translations added, 3 trailing-comma defects in
   TranslatedStrings_de.txt repaired.
5. ToolEditSdc task fix ("We can only wait from within a task") – the whole
   flow runs inside one async task.

## Version 2.0.1 (July 2026)

1. depicts/created_during visible in the metadata sets (the sets determine
   visibility, not the provider).
2. New single-line fields description_en/description_de (schema 11 → 12) and
   a dedicated tagset for the all-in-one wikitext field.
3. Converter tool `ToolConvertDescriptionAll.lua`: moves content between the
   single-language fields and `{{en|1=…}}`/`{{de|1=…}}` blocks (move
   semantics, conflict protection: differently filled targets are skipped
   instead of overwritten, identical content is deduplicated; balanced
   `%b{}` parsing because of nested templates like `{{w|…}}`).
4. On export, filled single-language fields are merged into the wikitext as
   blocks automatically (duplicate protection via plain find).
5. SDK fact: there is no hook when the user switches tagsets – content
   cannot be moved automatically on switching; hence the explicit converter
   tool.

## Audit fixes (security/robustness, July 2026)

1. **Passwords/tokens no longer in the log file** (MediaWikiApi):
   request-body and response traces mask `password`/`lgpassword`/`token`/
   `logintoken`/`lgtoken` as well as `…token="…"` values. Previously the
   clear-text password was written to `Documents/LrMediaWikiLogger.log`
   whenever logging was enabled (upstream even documented it that way).
   **Delete old log files!**
2. **wbeditentity JSON via JSON:encode** instead of string concatenation:
   captions containing `"`, `\` or control characters could break the JSON
   or inject structure. Empty parts are omitted (no `[]` for `labels`).
3. **Gallery overwrite protection:** a read error (e.g. HTTP 429 right
   after the batch) used to be treated as "page does not exist" → the
   existing gallery page was replaced wholesale. Now a page is only created
   on 404; anything else is skipped (bezel notice + trace).
4. **Password no longer in export presets:** `password` is no longer an
   exportPresetField; saving a preset used to write it to disk in clear
   text. **Re-save or delete old presets.**
5. **HTTPS enforced:** `http://` API paths are rejected before login.
6. **badtoken retry for the multipart upload** (prevents batch abort on an
   expired CSRF token).
7. **Rename-upload errors no longer swallowed** (the recursion's return
   value is propagated).
8. **Placeholder check:** whitelist of common tags (`<sub>`, `<ref>`,
   `<gallery>` …), checks all occurrences; previously a legitimate `<sub>`
   aborted the whole export.
9. **Artwork/Object-photo placeholders repaired** (`<artArtist>` etc. were
   dropped by a table reassignment).
10. **Gallery name extraction:** the French " à " mangled to `\x01 95p` was
    replaced with the correct UTF-8 sequence (`\195\160`).
11. **Search & Replace tools: user input is now treated literally**
    (`ToolSearchAndReplaceMetadata.lua`, `ToolSearchAndReplaceFilename.lua`).
    Previously the input was interpreted as a Lua pattern: search texts
    ending in `%` (e.g. "50%") or containing an unbalanced `[` threw a
    runtime error mid-batch; `( ) . * + - ? ^ $` silently changed the
    semantics (e.g. "(Test)" never matched the literal). Additionally: a
    guard against an empty search string (which would have inserted the
    replacement between every character).
12. **Further fixes in the S&R tools:** metadata tool: dead, doubly broken
    helper function removed. Filename tool: binding typo `replacStr`
    corrected; the file extension is now split off correctly (previously a
    fixed last-4-characters cut – wrong for `.jpeg`/`.tiff`/no extension);
    one catalog write transaction for the whole batch instead of one per
    photo (faster, single undo step).

## Installation

Copy the files into `mediawiki.lrdevplugin/` (overwrite existing ones), then
restart Lightroom or reload the plug-in in the Plug-in Manager.

Because `MediaWikiMetadataProvider.lua` now has `schemaVersion = 12`,
Lightroom registers the new fields on reload. **The new fields appear in the
Metadata panel when you select the corresponding "LrMediaWiki" metadata set
at the top of the panel.** Plug-in fields do not show up in the default view
automatically – that is normal Lightroom behavior.

## Changed files (overview)

- **MediaWikiMetadataProvider.lua** – per-photo sidebar fields, including
  Depicts (P180) and Created during (P10408); schemaVersion 12.
- **MediaWikiExportServiceProvider.lua** – batch SDC section
  (creator/copyright/license/created during, annotated QID defaults),
  "Other fields" row, per-photo overrides, priority order:
  sidebar field → `description_all` line → batch default.
- **MediaWikiInterface.lua** – dynamic caption_XX extraction, depicts/
  created_during claims (one statement per QID, comments stripped),
  CRLF/whitespace-robust line anchors, gallery overwrite protection,
  other_fields block assembly.
- **MediaWikiApi.lua** – JSON-encoded wbeditentity, credential masking in
  traces, badtoken retry, QID normalization (skip invalid values instead of
  aborting the request).
- **ToolEditSdc.lua** – the SDC editor (see version history).
- **ToolConvertDescriptionAll.lua** – single-language fields ↔ wikitext
  blocks converter.
- **MediaWikiMetadataSet\*.lua / TranslatedStrings_de.txt / Info.lua** –
  tagsets, German translations, registration/version.

## Open question (deliberately not changed without asking)

`depicts` and `created_during` now exist **both** in the sidebar **and** in
the modal tool. On export, the sidebar field wins. Whether the two fields
should be removed from the modal tool entirely (leaving it a pure
captions/wikitext tool) is still open.

## Please verify in Lightroom (not testable remotely)

1. That the metadata fields appear correctly after the schemaVersion bump
   (select the "LrMediaWiki" metadata set). Existing data should be
   preserved.
2. Hiding/revealing the caption rows via control-level bound `visible`
   (fallback: remove the `visible` lines, then all slots are permanently
   visible).
3. That label language codes used are valid Wikibase codes – an invalid
   code would make the `wbeditentity` call fail.
4. **Password field after fix 4:** when the export dialog opens, the saved
   password (from LrPasswords via startDialog) must reappear in the field
   and the export must work.
5. **Claims-only upload** (photo without captions, only
   depicts/created_during): verify once live that `wbeditentity` accepts
   the `data` JSON without a `labels` part.
6. **Windows:** that `MediaWikiMetadataSetDescriptionAll.lua` exists in the
   plug-in folder and the "Wikitext" metadata set appears (see 2.0.10,
   item 4).

## Not independently verified

- `Q18199165 = CC BY-SA 4.0`, `Q6938433 = CC0`, `Q73566113` (copyright
  default) come from the Cammello code base, not from independent checking.
  `P10408 = created during` has been verified against Wikidata.
