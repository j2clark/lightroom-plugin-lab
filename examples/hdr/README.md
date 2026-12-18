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

The expected result is `PASS: consumer check (14 plugin entry run(s))`. The check verifies the JPEG identity, simulated stack membership, DNG re-import order, task and write access, and source file survival. It runs the complete bracket with and without strict photo references and tests no selection, missing catalog records or source files, mixed folders, virtual copies, changes during confirmation or selection, cancellation, delayed removal, errors during removal, and failed re-import.

## What we learned while getting stacking to work

- **Keep the existing JPEG as the leader.** The SDK can add a photo under an existing stack leader when it imports the photo. It does not expose the equivalent action for two photos already in the catalog. Keep the JPEG record and re-import each DNG below it. Identify the leader explicitly. An early version picked a DNG when it inferred the leader from the latest timestamp. The example uses exact filenames so the test isolates stacking from bracket detection.
- **Check what Lightroom selected.** Lightroom's target list can contain the entire filmstrip when there is no selection. Require an active photo before reading the target list. Photos buried in a collapsed stack can be silently skipped, so verify the active photo and full selection immediately before removal. Look up the source path again to confirm removal and verify the new record before moving to the next exposure.
- **Keep selection changes and catalog writes in the right context.** One early run stacked zero of 23 groups. The log reported a write call outside an `LrTask` followed by calls blocked by another write. The example runs in `LrTasks.startAsyncTask`, changes the selection and removes the record outside the write gate, then re-imports inside a write gate. The original development tried different delays. Verify the selection and catalog state instead of assuming that a fixed sleep means Lightroom is ready. [Catalog access standard](../../LUA_STANDARDS.md#catalog-and-photo-access)
- **Test the boundaries before processing a batch.** Start with one complete bracket, then test a missing exposure and cancellation. For a batch plugin, also test rejected selection and failed re-import. A failure after removal can leave a DNG file on disk with no matching catalog record, and re-import can affect catalog-only metadata and edits. The example stops on an error, so check the affected path and catalog before retrying.

## Verify in Lightroom

The simulation records the order of `addPhoto` calls. Lightroom determines the visible stack order and what happens to metadata when catalog entries are re-created. A live test needs a [disposable catalog](../../QUICKSTART.md#set-up-a-catalog-for-a-live-lightroom-test), four disposable photo files in one folder with the example filenames, and the user's permission to run the action. Use Lightroom Classic with SDK support for 14.3 or later. In Library Grid, select the four imported, unstacked originals and choose **Library > Plug-in Extras > Stack Example Bracket**. Record the JPEG leader, visible order and membership, whether the source files remain, and any metadata or edits lost during removal and re-import.
