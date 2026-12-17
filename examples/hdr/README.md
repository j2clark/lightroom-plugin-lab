# Stack an example HDR bracket

The lab example uses four synthetic photo records: `ridge-hdr.jpg` and `ridge-1.dng` through `ridge-3.dng`. The menu action stacks one complete bracket under its existing JPEG.

With Docker running, use this command from the lab folder:

```text
docker run --rm --mount "type=bind,source=${PWD},target=/lab,readonly" --workdir /lab alpine:3.22 sh -c "apk add --no-cache lua5.1 && exec lua5.1 run.lua examples/hdr/HdrExample.lrdevplugin Run.lua examples/hdr/check.lua"
```

With native Lua:

```text
lua run.lua examples/hdr/HdrExample.lrdevplugin Run.lua examples/hdr/check.lua
```

The expected result is `PASS: consumer check (3 plugin entry run(s))`. The check runs the menu entry named in `Info.lua`. The [shared Lightroom SDK harness](../../harness/lr_stubs.lua) supplies the simulated catalog. The check verifies the JPEG identity, the DNG re-add calls and their order, and no remove or re-add calls if a photo is missing or the user cancels.

## What we learned while getting stacking to work

- **Keep the existing JPEG as the leader.** The SDK can add a photo under an existing stack leader when it imports the photo. It does not expose the equivalent action for two photos already in the catalog. Keep the JPEG record and re-import each DNG below it. Identify the leader explicitly. An early version picked a DNG when it inferred the leader from the latest timestamp. The example uses exact filenames so the test isolates stacking from bracket detection.
- **Check what Lightroom selected.** The removal command acts on the current selection. In the original debugging, photos buried in a collapsed stack could be silently skipped by the selection API. Read the selection back before removing anything. After removal, look up the source path again to confirm its old catalog record is gone before trying to re-add it. The example accepts only a complete, unstacked bracket.
- **Keep selection changes and catalog writes in the right context.** One early run stacked zero of 23 groups. The log reported a write call outside an `LrTask` followed by calls blocked by another write. The example runs in `LrTasks.startAsyncTask`, changes the selection and removes the record outside the write gate, then re-imports inside a write gate. The original development tried different delays. Verify the selection and catalog state instead of assuming that a fixed sleep means Lightroom is ready. [Catalog access standard](../../LUA_STANDARDS.md#catalog-and-photo-access)
- **Test the boundaries before processing a batch.** Start with one complete bracket, then test a missing exposure and cancellation. For a batch plugin, also test rejected selection and failed re-import. A failure after removal can leave a DNG file on disk with no matching catalog record, and re-import can affect catalog-only metadata and edits. The example stops on an error, so check the affected path and catalog before retrying.

## Verify in Lightroom

The simulation records the order of `addPhoto` calls. Lightroom determines the visible stack order and what happens to metadata when catalog entries are re-created. A live test needs a [disposable catalog](../../QUICKSTART.md#set-up-a-catalog-for-a-live-lightroom-test), four disposable photo files with the example filenames, and the user's permission to run the action. Use Lightroom Classic with SDK support for 14.3 or later. In Library Grid, select all four unstacked copies and choose **Stack Example Bracket** from the plug-in menu. Record the JPEG leader, visible order and membership, whether the original files remain, and any metadata or edits lost during removal and re-import.
