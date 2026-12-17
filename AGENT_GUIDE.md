# Working on a Lightroom Classic task

1. Check whether Lightroom already has a suitable built-in workflow. Clarify which photos the user means to affect and what should happen to their files, metadata, selections, and stacks.
2. For a plugin, use Lua 5.1. Check the SDK reference for the Lightroom Classic version you intend to support. Keep existing plugin entry points. Read `_PLUGIN.path` in the directly run entry file and pass it into helpers that need it. An imported SDK module or a Lua module loaded through `require` does not automatically receive that entry's `_PLUGIN` in the lab.
3. Exercise the actual menu script named in the plugin's `Info.lua`. Keep the check and its synthetic data in the consumer project. Start with the shared Lightroom SDK mock and prepare the catalog state needed for the case. Check the outcome and exercise at least one relevant failure or boundary condition.
4. Treat differences between the simulator and Lightroom as gaps to verify. The lab runs ordinary Lua in-process and is for code you trust. It supports plugin-local Lua modules and explicit SDK simulations. Its runtime omits host-only calls such as `os.getenv` and `os.execute`. For a needed filesystem location, look for the relevant Lightroom path API and verify it for the target platform.
5. Report what you checked and the observed result. List any outstanding live checks. Get permission before using a disposable test catalog. Catalog operations such as removing and re-adding photos require checking selection, membership, order, and metadata in Lightroom.

See [how we test Lightroom Classic plugins](TESTING.md) for coverage, live checks, and how to extend or repair the mock.

## Write a consumer check

The check file returns a function. The runner passes it `runEntry` and the [shared Lightroom SDK mock](harness/lr_stubs.lua). Call `mock.createEnvironment` to build a fresh catalog and simulated SDK modules. Pass that environment to `runEntry` and assert something observable about the real entry.

For a menu action that reports completion through `LrDialogs.message`:

```lua
return function(runEntry, mock)
    local photo = mock.createPhoto("example.jpg")
    local env = mock.createEnvironment({
        photos = { photo },
        selectedPhotos = { photo },
        targetPhoto = photo,
    })
    runEntry(env)
    local message = env.LrDialogs:getMessages()[1]
    assert(message and message.title == "Done", "Expected the action to report Done")
end
```

Use the shared mock for catalog, selection, dialogs, and other supported SDK behavior. For a feature the mock does not cover, supply a case-specific SDK module on the environment and document which behavior still needs a live check.

Use the command in the [README](README.md). Record the Lua version, the command, the consumer and lab revisions, and the result. If either folder has no Git revision, record SHA-256 hashes of the runner, SDK mock, plugin files, and checks you used. A passing check exercises the behavior your simulated modules and assertions cover.
