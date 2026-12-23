# lr2photos

Moves a Lightroom (cloud) library into Apple Photos on macOS. Each photo becomes **one** item in Photos: the
untouched original, with the Lightroom edit attached as a normal Photos edit, so *Revert to Original* works.

> **Status: pilot passed.** On macOS 27.3, 20 real photos were imported into a separate test library, checked against
> their sources, and 10 edits reverted to byte-identical originals. Not yet tested: iCloud sync, Optimise Mac Storage,
> and a full-size run.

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

- Never deletes anything, and never edits an existing photo unless you confirm with `attach-edits`.
- Refuses to touch the main library unless you type the exact number of photos to add.
- Tests run in a separate library. PhotoKit has no public API for that, so an undocumented one is used, for tests only.
- Duplicates are blocked by content hash within the batch, against a crash-safe ledger, and against the library itself.
- If an original is already in Photos, `import` leaves it alone and reports any Lightroom edit it lacks. `attach-edits`
  lists those photos, and adds the edits only when you repeat it with the exact count. Photos edits are never replaced.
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
