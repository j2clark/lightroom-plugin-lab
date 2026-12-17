# Stack an example HDR bracket

The lab example uses four synthetic photo records: `ridge-hdr.jpg` and `ridge-1.dng` through `ridge-3.dng`. The action keeps the existing JPEG as the leader. For each DNG it selects the source, removes the catalog entry, and re-adds the same path beneath the JPEG. The example handles one bracket at a time.

From the lab directory:

```text
lua run.lua examples/hdr/HdrExample.lrdevplugin Run.lua examples/hdr/check.lua
```

The expected result is `PASS: consumer check (3 plugin entry run(s))`. The check runs the menu entry named in `Info.lua`. The [shared Lightroom SDK harness](../../harness/lr_stubs.lua) supplies the simulated catalog. The check verifies the JPEG identity, the DNG re-add calls and their order, and no remove or re-add calls if a photo is missing or the user cancels.

The simulation records the order of `addPhoto` calls. Lightroom determines the visible stack order and what happens to metadata when catalog entries are re-created. A live test needs a [disposable catalog](../../QUICKSTART.md#set-up-a-catalog-for-a-live-lightroom-test), four disposable photo files with the example filenames, and the user's permission to run the action. Use Lightroom Classic with SDK support for 14.3 or later. In Library Grid, select all four unstacked copies and choose **Stack Example Bracket** from the plug-in menu. Record the JPEG leader, visible order and membership, whether the original files remain, and any metadata or edits lost during removal and re-import. If a catalog operation errors midway, inspect the affected paths before retrying.
