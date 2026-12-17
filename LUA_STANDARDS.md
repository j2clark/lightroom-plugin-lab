# Lua standards for Lightroom Classic

Read this before writing or changing a Lightroom Classic plugin. Apply the Lua 5.1 rules to offline checks as well. The SDK, module-loading, and catalog-access rules govern code that ships in the plugin.

## Lua 5.1 compatibility

Run checks with Lua 5.1. Verify the interpreter version with `-v` for a native run, or use the [Docker commands](QUICKSTART.md#run-your-first-test).

| Incompatible with Lua 5.1 | Use in a plugin |
| --- | --- |
| `\xNN` escapes and patterns built from them | Build bytes with `string.char`, use `%z` for a NUL byte, and exercise the pattern with real control bytes. |
| `table.unpack` | Use the global `unpack`. |
| `goto` and `_ENV` | Use ordinary control flow and pass dependencies into modules explicitly. |
| `//` and native bitwise operators | Use `math.floor(a / b)` for integer division with equivalent rounding. For bit operations, use arithmetic or a verified Lua 5.1-compatible helper. |
| The built-in `utf8` library | Use a Lua 5.1-compatible implementation when you need Unicode code points. |

## Module loading

Read `_PLUGIN.path` in the file Lightroom runs directly. Use that path with `dofile` to load shared production Lua modules, and pass the directory to helpers that need to locate other files. Keep the functions and state each module needs explicit. Each `dofile` evaluates a fresh copy of the chunk.

```lua
local pluginPath = _PLUGIN.path
local helpers = dofile(pluginPath .. "/Helpers.lua")
```

Use `require` for modules in offline tests when the test runner or test setup provides their lookup path. Its cache and module environment differ from `dofile`. The lab's test loader does not establish that `require` for shared production code or changes to `package.path` will work in Lightroom.

## Lightroom SDK availability

Check each SDK call in the [Adobe Lightroom Classic SDK](https://developer.adobe.com/lightroom-classic) for the app version you support. Verify version-specific calls and return values. An available mock method only establishes the behavior implemented by the mock.

- Use `LrFileUtils` for documented operations such as moving or deleting a file. Lightroom's plugin sandbox does not provide `os.rename`, `os.getenv`, or `os.execute`.
- Use `LrPathUtils.child` to join paths and `LrPathUtils.getStandardFilePath` for supported locations. Read and write permitted files with `io.open`, handle open errors, and close the file.
- Use SDK facilities such as `LrLogger` for logging. Confirm any external command, platform path, or file-permission behavior in the supported Lightroom environment.

## Catalog and photo access

- Run catalog lookups, target selection reads, and photo metadata reads in an asynchronous `LrTasks` task. The documented Lightroom 3.0+ read APIs do not need a read gate. Avoid depending on `withReadAccessDo`, even though the mock implements it.
- Put write-gated catalog and photo mutations in the appropriate documented write callback, such as `catalog:withWriteAccessDo`. Use one gate for a coherent batch of writes. Keep access gates flat and wait until a write callback returns before looking up items it created.
- Use `LrTasks.pcall` to protect code that can yield. Run it inside a task that can yield, since the protected call itself does not create that context. Verify behavior in export providers or property observers on the supported version when you rely on those contexts.
- A photo reference can be passed from a read task or phase into a later write gate. Re-establish it if its catalog record might have been removed or replaced. The mock's optional strict reference mode is a test setting and does not define Lightroom object lifetimes.

## Checks and fixtures

Run the actual plugin entry and let its Lua logic execute. Substitute the smallest Lightroom SDK boundary that the test needs. Create fresh photos, catalog state, and module overrides per scenario. Assert the resulting state and important failure behavior. Assert SDK interactions when the interaction itself is what you can observe offline, such as the leader and placement passed to a stack re-import.

When changing a shared stub, reproduce the difference first and preserve the verified return values, errors, and side effects of the supported API. Keep controls for forced errors or test timing in the fixture. Compare shared behavior with a repeatable live check when the SDK reference leaves it unclear. Use a temporary directory you own for tests of real file operations, and use a disposable catalog for authorized tests in Lightroom. [Testing and coverage](TESTING.md) · [Mock and runner reference](MOCK_REFERENCE.md)
