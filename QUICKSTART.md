# Run a plugin with the harness

You need Lua 5.1, a checkout of Lightroom Plugin Lab, and a separate folder for the plugin and its tests. Run `lua -v` to verify the version. If your executable is called `lua5.1`, use that name in the commands below.

For an offline harness test, the Lua check creates the simulated catalog for you. The photo names in the check are placeholders, and the catalog starts fresh each time the check creates an environment. You only make a real Lightroom catalog for a [live test](#set-up-a-catalog-for-a-live-lightroom-test).

## Test an existing plugin

1. Find your action under `LrLibraryMenuItems` in the plugin's `Info.lua`. Use the filename in its `file` field as the entry script.
2. Create a check file in your plugin project. The check returns a function that receives `runEntry` and the shared SDK mock. Make synthetic photos with `mock.createPhoto`, then pass the photos and selection to `mock.createEnvironment`. Call `runEntry(env)` and check what changed.
3. Give the runner the plugin directory, entry filename, and path to your check. Use the full paths if you are running from another directory.

```text
lua "/path/to/lightroom-plugin-lab/run.lua" "/path/to/MyPlugin.lrplugin" "Run.lua" "/path/to/check.lua"
```

The runner prints the entry it executed and a PASS line when the check succeeds. A loading error or failed assertion gives a nonzero exit code.

## Try it with a minimal plugin

This example gives the active photo three stars and checks that another catalog photo keeps its original rating. Create the three files below. The paths are relative to the same parent directory as the `lightroom-plugin-lab` checkout.

### rating-example/RatePhoto.lrplugin/Info.lua

```lua
return {
    LrSdkVersion = 14.3,
    LrToolkitIdentifier = "org.lightroompluginlab.ratephoto",
    LrPluginName = "Rate Photo Example",
    LrLibraryMenuItems = { { title = "Give active photo three stars", file = "Run.lua" } },
}
```

### rating-example/RatePhoto.lrplugin/Run.lua

```lua
local LrApplication = import "LrApplication"
local LrTasks = import "LrTasks"

LrTasks.startAsyncTask(function()
    local catalog = LrApplication.activeCatalog()
    local photo = catalog:getTargetPhoto()
    if not photo then
        return
    end

    catalog:withWriteAccessDo("Rate active photo", function()
        photo:setRawMetadata("rating", 3)
    end)
end)
```

### rating-example/check.lua

```lua
return function(runEntry, mock)
    local active = mock.createPhoto("active.jpg", { rating = 0 })
    local other = mock.createPhoto("other.jpg", { rating = 1 })
    local env = mock.createEnvironment({
        photos = { active, other },
        selectedPhotos = { active },
        targetPhoto = active,
    })

    runEntry(env)

    assert(active:getRawMetadata("rating") == 3, "Active photo should get three stars")
    assert(other:getRawMetadata("rating") == 1, "Other photo should keep its rating")
end
```

From the parent directory containing both `lightroom-plugin-lab` and `rating-example`, run:

```text
lua lightroom-plugin-lab/run.lua rating-example/RatePhoto.lrplugin Run.lua rating-example/check.lua
```

Expected output:

```text
Running plugin entry: rating-example/RatePhoto.lrplugin/Run.lua
PASS: consumer check (1 plugin entry run(s))
```

To see a failure, change the expected active rating in `check.lua` from `3` to `4` and rerun. The check reports the assertion that failed. Set it back to `3` to restore the passing check.

Both photo names are synthetic catalog records. For other metadata, check `createPhoto` for fixture options and `getRawMetadata` for the keys your plugin reads. For example, the option `colorLabel` supplies the metadata key `colorNameForLabel`. See the [shared mock source](harness/lr_stubs.lua). Set `targetPhoto` explicitly when testing an active photo. If you leave it and the selection unset in a nonempty mock catalog, `getTargetPhoto()` falls back to the first catalog photo. Use an empty catalog to exercise the example's no-photo case. When adapting this to your plugin, check the behavior the user cares about and include a case that should leave the catalog alone. See the [coverage and extension guide](TESTING.md) for features that need a custom simulation or a live Lightroom check.

## Set up a catalog for a live Lightroom test

1. Copy a few representative photo files into a folder dedicated to this test. Keep the copies separate from the originals.
2. In Lightroom Classic, use **File > New Catalog**. Save it in a new folder with a name you can recognize, such as `Plugin Lab Test`. Check that the new Library is empty and that this is the catalog you have open. [Adobe catalog instructions](https://helpx.adobe.com/lightroom-classic/desktop/manage-catalogs-and-files/create-catalogs.html)
3. Import the test copies with **Add**, which leaves the files in the test folder. Set the starting labels, ratings, or selection that your test needs and record what you expect to change. [Adobe import instructions](https://helpx.adobe.com/lightroom-classic/desktop/import-photos/import-photos-video-catalog.html)
4. Use **File > Plug-In Manager > Add** and select the plug-in folder. Run the menu action on the test selection and compare the result with your recorded expectations. For catalog operations that remove or re-add records, check both the catalog and the copies on disk. [Adobe plug-in instructions](https://helpx.adobe.com/lightroom-classic/desktop/export-photos/export-presets-settings-plug-ins.html)

For a repeatable live check, start each run from the same catalog and file state. Record the Lightroom version, plugin revision, test inputs, and observed result.
