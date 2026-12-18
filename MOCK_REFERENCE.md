# Mock and runner reference

A **check** is the Lua file that sets up a fixture and asserts the result. The **mock** is the shared simulated Lightroom SDK in [harness/lr_stubs.lua](harness/lr_stubs.lua). The **runner** in [run.lua](run.lua) loads your actual menu script and passes your check `runEntry` and the mock. A **consumer project** is the plugin and its checks kept in a separate folder from the lab.

## mock.createPhoto(path, opts)

`path` identifies a synthetic photo. Common options:

| Options | What they supply |
| --- | --- |
| `fileFormat`, `rating`, `pickStatus`, `colorLabel` | Starting metadata. `fileFormat` defaults to `DNG`; ratings and flags default to 0. The photo exposes the label as `colorNameForLabel`. |
| `dateTimeOriginal`, `cameraMake`, `cameraModel`, `keywords` | Capture date, formatted camera metadata, and keywords. |
| `isInStack`, `stackPosition`, `stackMembers`, `stackIsCollapsed`, `stackLeader`, `isVirtualCopy` | Starting folder stack state and whether the record is a virtual copy. Give each mock catalog record a unique source path. |

## mock.createEnvironment(opts)

This returns a new catalog and simulated SDK modules for each scenario. Create fresh photo objects for each scenario so their metadata changes and catalog references stay local to that test.

| Options | What they supply |
| --- | --- |
| `photos`, `selectedPhotos`, `targetPhoto`, `filmstripPhotos`, `keywords` | Catalog contents, explicit selection, active photo, optional filmstrip subset, and catalog keywords. With no selection, `getTargetPhoto()` returns nil and `getTargetPhotos()` returns the simulated filmstrip. The filmstrip defaults to visible catalog photos. |
| `files` or `existingFiles` | Synthetic paths that should exist, as a list or a path-to-boolean table. Paths for seeded photos are added automatically. |
| `confirmResponse`, `modalResponse` | Dialog replies, both defaulting to `"ok"`. |
| `stackedRemovalMode`, `cancelRemoval` | Policy for removing stacked photos (`"works"`, `"fails"`, or `"partial"`) and a separate switch for cancelling removal entirely. |
| `enforceWriteAccess`, `strictReferenceMode` | Enable task and catalog write access checks, including task ownership and deferred visibility of new photos and keywords through catalog and relationship queries. During `runEntry`, catalog and photo reads, selection, and simulated sleeps and yields require a task. The runner uses the fixture's catalog or the catalog returned by its simulated application. Host fixture assertions remain available outside a task. Strict references expire after an access callback and valid references to the same record compare equal. Both options default to false for older fixtures. |
| `addPhotoErrors` | Map file paths to errors to raise during import while the synthetic source file still exists. |
| `logger` | A custom test logger for code that takes one through the environment. |

Default SDK modules are `LrApplication`, `LrFileUtils`, `LrPathUtils`, `LrTasks`, `LrSelection`, `LrDialogs`, `LrProgressScope`, `LrLogger`, `LrBinding`, `LrView`, `LrFunctionContext`, `LrColor`, and `LrDate`. Inspect the specific mock constructor before depending on a method's return value or side effects.

Useful assertions include `env.LrDialogs:getMessages()`, `env.LrTasks:getExecutedCommands()`, and `mock.countOperations(catalog, "addPhoto")`. `mock.assertPhotoAdded(catalog, path)` and `mock.assertPhotoRemoved(catalog, path)` inspect operation history. Use `catalog:findPhotoByPath(path)` for current membership. Use `env.LrDialogs:setConfirmResponse("cancel")` to cancel an action confirmation.

For a missing-file scenario, remove the source from the simulated filesystem while keeping its catalog record:

```lua
return function(runEntry, mock)
    local photo = mock.createPhoto("missing.dng")
    local env = mock.createEnvironment({ photos = { photo }, targetPhoto = photo, enforceWriteAccess = true })
    env.LrFileUtils.delete("missing.dng")
    runEntry(env)
end
```

Add an assertion for how your plugin responds, such as checking that it reports the missing file or leaves the catalog alone.

`LrFileUtils.exists` returns `"file"`, `"directory"`, or false. Simulated deletion supports files. Catalog callbacks execute synchronously, and failed writes roll back supported changes. The mock does not simulate lock queues or timeouts, and plain Lua `pcall` checks are available only through the fixture's `env.LrTasks:simulatePcall` helper.

## Plugin runtime

- The runner executes a top-level Lua 5.1 script. The entry sees `_PLUGIN.path`; `require` loads plugin-local Lua files by module name in an environment without the entry's `_PLUGIN`. `dofile` loads a chunk in the calling environment. `import` succeeds only for SDK names present in the supplied environment. Use assertions to signal failure. An entry or check returning false also fails the run. Other entry return values are forwarded to the check.
- Plugin globals are `_G`, `_VERSION`, `assert`, `error`, `ipairs`, `next`, `pairs`, `pcall`, `print`, `rawequal`, `rawget`, `rawset`, `select`, `setmetatable`, `getmetatable`, `tonumber`, `tostring`, `type`, `unpack`, `xpcall`, `coroutine`, `io`, `math`, `string`, `table`, and the loading and SDK functions above. `os` supplies only `clock`, `date`, `difftime`, and `time`. Checks run in host Lua with its ordinary globals. Use trusted code because host file access is real.
- The explicit environment passed to `runEntry` is the recommended path. The mock retains `createImportFunction`, `setupGlobals`, and `loadPluginFile` for older tests that configure imports or load plugin files themselves. The portable runner does not call those helpers. If changing module registration, check both `createEnvironment` and `createImportFunction`.
- A consumer with shared Lua modules outside its plugin folder can call `runEntry(env, { modulePaths = { "/project/plugins/shared" }, pluginId = "com.example.plugin" })`. The runner searches the plugin folder first, then the supplied directories in order. Required modules still have no `_PLUGIN`. These explicit paths are for offline testing and do not establish Lightroom's module search behavior.
- Each invocation gets its own Lua library tables and string-method table. The VM still shares state such as the random number generator, file handle metatables, real files, and I/O streams. Supply fresh SDK fixtures, avoid changing process-wide state in a plugin, and start a separate Lua process when a check needs independent host state.

Offline temp-file helpers allocate a unique directory under TEMP, TMP, or the platform temporary directory using an atomic directory creation. Each module instance uses sequential filenames inside its own directory. `getTempFilePath` returns an unused filename, while `createTempFile` writes and closes it. The caller owns cleanup of its temporary files and scratch directory.

## Task timing

`LrTasks.startAsyncTask` runs synchronously. Ten consecutive simulated sleeps without an intervening catalog add or removal mark the root task incomplete, and the runner reports a failure. Progress through catalog removal and import resets the idle-sleep counter, so a legitimate multi-bracket operation can run to completion. Keep polling scenarios bounded by arranging for the plugin's own exit condition. Assert the expected final state and check actual scheduling and cancellation in Lightroom.
