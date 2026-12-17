# Working on a Lightroom Classic task

1. Check the [Lightroom Classic user guide](https://helpx.adobe.com/lightroom-classic/user-guide.html) for a suitable built-in workflow. Clarify which photos the user means to affect and what should happen to their files, metadata, selections, and stacks.
2. Before writing or changing Lua, read and apply the [Lua standards for Lightroom Classic](LUA_STANDARDS.md). They cover Lua 5.1, module loading, SDK availability, catalog access, and fixtures. If the target Lightroom Classic version is available, record it from Help > System Info and check the API reference included with the [Adobe Lightroom Classic SDK](https://developer.adobe.com/lightroom-classic). If the version or reference is unavailable, record that gap and mark the SDK behavior as unverified in Lightroom. Keep existing plugin entry points and follow the [production module-loading rules](LUA_STANDARDS.md#module-loading) when wiring helpers.
3. Clone or download the lab if you only have a URL. Verify access and run the [first check with Docker or Lua 5.1](QUICKSTART.md#run-your-first-test). Then exercise the actual menu script named in the plugin's `Info.lua`. Keep the check and its synthetic data in the consumer project. Start with the shared Lightroom SDK mock and prepare the catalog state needed for the case. Check the outcome and exercise at least one relevant failure or boundary condition.
4. Treat differences between the simulator and Lightroom as gaps to verify. The lab runs ordinary Lua in-process and is for code you trust. It supports plugin-local Lua modules and explicit SDK simulations. Its runtime omits host-only calls such as `os.getenv` and `os.execute`. For a needed filesystem location, look for the relevant Lightroom path API and verify it for the target platform.
5. Report what you checked and the observed result. List any outstanding live checks. Get permission before using a disposable test catalog. Catalog operations such as removing and re-adding photos require checking selection, membership, order, and metadata in Lightroom.

See [how we test Lightroom Classic plugins](TESTING.md) for coverage, live checks, and how to extend or repair the mock.

## Write a consumer check

Follow the [harness quickstart](QUICKSTART.md) for the complete setup, runner command, and expected output. The check file returns a function that receives `runEntry` and the [shared Lightroom SDK mock](harness/lr_stubs.lua). Seed catalog state with `mock.createEnvironment`, call `runEntry(env)`, and assert what changed.

Use the shared mock for catalog, selection, dialogs, and other supported SDK behavior. For a feature the mock does not cover, supply a case-specific SDK module on the environment and document which behavior still needs a live check. The [mock and runner reference](MOCK_REFERENCE.md) lists fixture options, default modules, and an override example.

Use the command in the [quickstart](QUICKSTART.md#test-your-plugin). Record the Lua version, the command, the consumer and lab revisions, and the result. If either folder has no Git revision, record SHA-256 hashes of the runner, SDK mock, plugin files, and checks you used. A passing check exercises the behavior your simulated modules and assertions cover.
