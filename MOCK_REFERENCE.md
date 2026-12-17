# Mock and runner reference

A **check** is the Lua file that sets up a fixture and asserts the result. The **mock** is the shared simulated Lightroom SDK in [harness/lr_stubs.lua](harness/lr_stubs.lua). The **runner** in [run.lua](run.lua) loads your actual menu script and passes your check `runEntry` and the mock. A **consumer project** is the plugin and its checks kept in a separate folder from the lab.

## mock.createPhoto(path, opts)

`path` identifies a synthetic photo. Common options:

| Options | What they supply |
| --- | --- |
| `fileFormat`, `rating`, `pickStatus`, `colorLabel` | Starting metadata. `fileFormat` defaults to `DNG`; ratings and flags default to 0. The photo exposes the label as `colorNameForLabel`. |
| `dateTimeOriginal`, `cameraMake`, `cameraModel`, `keywords` | Capture date, formatted camera metadata, and keywords. |
| `isInStack`, `stackPosition`, `stackMembers`, `stackIsCollapsed`, `stackLeader` | Starting folder stack state. |

## mock.createEnvironment(opts)

This returns a new catalog and simulated SDK modules for each scenario. Create fresh photo objects for each scenario so their metadata changes and catalog references stay local to that test.

| Options | What they supply |
| --- | --- |
| `photos`, `selectedPhotos`, `targetPhoto`, `keywords` | Catalog contents, selected photo objects, active photo, and catalog keywords. With no selection or target, a nonempty mock catalog can supply its first photo as the target. Use an empty fixture or explicitly override the needed selection behavior to test a no-target case. |
| `files` or `existingFiles` | Synthetic paths that should exist, as a list or a path-to-boolean table. Paths for seeded photos are added automatically. |
| `confirmResponse`, `modalResponse` | Dialog replies, both defaulting to `"ok"`. |
| `stackedRemovalMode`, `strictReferenceMode` | Removal policy (`"works"`, `"fails"`, or `"partial"`) and optional invalidation of photo references after catalog callbacks. |
| `logger` | A custom test logger for code that takes one through the environment. |

Default SDK modules are `LrApplication`, `LrFileUtils`, `LrPathUtils`, `LrTasks`, `LrSelection`, `LrDialogs`, `LrProgressScope`, `LrLogger`, `LrBinding`, `LrView`, `LrFunctionContext`, `LrColor`, and `LrDate`. Inspect the specific mock constructor before depending on a method's return value or side effects.

Useful assertions include `env.LrDialogs:getMessages()`, `env.LrTasks:getExecutedCommands()`, `mock.assertPhotoAdded(catalog, path)`, `mock.assertPhotoRemoved(catalog, path)`, and `mock.countOperations(catalog, "addPhoto")`. Use `env.LrDialogs:setConfirmResponse("cancel")` for a confirmed-action boundary case.

For a check that specifically needs a missing-file scenario, change just that method on the fixture before running the plugin:

```lua
return function(runEntry, mock)
    local env = mock.createEnvironment()
    env.LrFileUtils.exists = function() return false end
    runEntry(env)
end
```

Add an assertion for how your plugin responds, such as checking that it reports the missing file or leaves the catalog alone.

## Plugin runtime

- The runner executes a top-level Lua 5.1 script. The entry sees `_PLUGIN.path`; `require` loads plugin-local Lua files by module name in an environment without the entry's `_PLUGIN`. `dofile` loads a chunk in the calling environment. `import` succeeds only for SDK names present in the supplied environment.
- Plugin globals are `_G`, `_VERSION`, `assert`, `error`, `ipairs`, `next`, `pairs`, `pcall`, `print`, `rawequal`, `rawget`, `rawset`, `select`, `setmetatable`, `getmetatable`, `tonumber`, `tostring`, `type`, `unpack`, `xpcall`, `coroutine`, `io`, `math`, `string`, `table`, and the loading and SDK functions above. `os` supplies only `clock`, `date`, `difftime`, and `time`. Checks run in host Lua with its ordinary globals. Use trusted code because host file access is real.
- The explicit environment passed to `runEntry` is the recommended path. The mock retains `createImportFunction`, `setupGlobals`, and `loadPluginFile` for older tests that configure imports or load plugin files themselves. The portable runner does not call those helpers. If changing module registration, check both `createEnvironment` and `createImportFunction`.

## Task timing

`LrTasks.startAsyncTask` runs synchronously. The mock stops a task at its tenth `LrTasks.sleep` call and suppresses that stop error to prevent polling loops from hanging tests. A PASS can therefore mean only that the entry returned. Assert the final state or result you expected the polling task to reach. Check actual timing and cancellation in Lightroom.
