# lr2photos

Moves a Lightroom (cloud) library into Apple Photos on macOS. Each photo becomes **one** item in Photos: the
untouched original, with the Lightroom edit attached as a normal Photos edit, so *Revert to Original* works.

> **Status: in testing.** Importing and reverting have not yet been proven end to end. Do not use it on a library you care about.

## How it works

1. **Inventory.** Reads Lightroom's local catalog, strictly read-only. It records a SHA-256 for every original.
2. **Originals.** Files are accepted only if their SHA-256 matches the catalog. Names are never trusted.
3. **Edits.** Photos cannot read Adobe settings, so each edited photo needs a full-size render. `scripts/render.sh`
   makes these with Photoshop's Camera Raw from the exported settings. JPEGs exported from Lightroom also work.
4. **Import.** PhotoKit adds the original and attaches the render as an edit, tagged with the source hash.
5. **Settings.** XMP and `.acr` files are kept in `work/adobe-settings`, named by content hash.

## What "Original + Settings" exports

- It contains **no rendered edits**, only originals and settings.
- RAW files were byte-identical to the originals in our samples.
- HEIC, JPEG and PNG files are **not** byte-identical: Lightroom writes metadata into them. The pictures are unchanged.
  For exact originals, turn on *Store a copy of all originals locally* in Lightroom and use its `originals` folder.

## Safeguards

- Never deletes anything, and never edits an asset it did not create.
- Refuses to touch the main library unless you type the exact number of photos to add.
- Tests run in a separate library. PhotoKit has no public API for that, so an undocumented one is used, for tests only.
- Duplicates are blocked by content hash within the batch, against a crash-safe ledger, and against the library itself.
- Anything uncertain is held and reported, not guessed.

## Use

Needs macOS 14 or later and the Swift command line tools.

    scripts/test.sh
    SIGN_IDENTITY="Apple Development: ..." scripts/bundle.sh
    scripts/lr2photos plan --catalog "…/Managed Catalog.mcat" --originals "…/originals" --export /Volumes/Drive --work work
    scripts/render.sh work/renders COPIES_OF_EDITED_FILES...
    scripts/lr2photos plan … --renders work/renders
    scripts/lr2photos duplicates --work work
    scripts/lr2photos import --work work --test-library Test.photoslibrary
    scripts/lr2photos verify --work work --test-library Test.photoslibrary
    scripts/lr2photos revert-test --work work --test-library Test.photoslibrary

Not affiliated with Adobe or Apple.
