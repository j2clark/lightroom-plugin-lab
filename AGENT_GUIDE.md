# Working on a Lightroom Classic task

1. Check whether Lightroom already has a suitable built-in workflow. Clarify which photos the user means to affect and what should happen to their files, metadata, selections, and stacks.
2. For a plugin, use Lua 5.1. Check the SDK reference for the Lightroom Classic version you intend to support. Keep existing plugin entry points. Read `_PLUGIN.path` in the directly run entry file and pass it into helpers that need it. An imported SDK module or a Lua module loaded through `require` does not automatically receive that entry's `_PLUGIN` in the lab.
3. Exercise the actual menu script named in the plugin's `Info.lua`. Keep the check and its synthetic data in the consumer project. Supply only the SDK modules and behavior needed for the case. Check the outcome and exercise at least one relevant failure or boundary condition.
4. Treat differences between the simulator and Lightroom as gaps to verify. The lab runs ordinary Lua in-process and is for code you trust. It supports plugin-local Lua modules and explicit SDK simulations. Its runtime omits host-only calls such as `os.getenv` and `os.execute`. For a needed filesystem location, look for the relevant Lightroom path API and verify it for the target platform.
5. Report what you checked and the observed result. List any outstanding live checks. Get permission before using a disposable test catalog. Catalog operations such as removing and re-adding photos require checking selection, membership, order, and metadata in Lightroom.

## Write a consumer check

The check file returns a function. The runner calls it with `runEntry`, which takes a table of simulated SDK modules indexed by import name. Assert something observable about the real entry's behavior.

For a menu action that imports `LrDialogs` and reports completion with `LrDialogs.message`, a check could look like this:

```lua
return function(runEntry)
    local title
    runEntry({
        LrDialogs = {
            message = function(value)
                title = value
            end,
        },
    })
    assert(title == "Done", "Expected the completed action to report Done")
end
```

Use the command in the [README](README.md). Record the Lua version, the command, the consumer and lab revisions, and the result. If either folder has no Git revision, record SHA-256 hashes of the runner, plugin files, and checks you used. A passing check exercises the behavior your simulated modules and assertions cover.
