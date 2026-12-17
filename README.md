# Lightroom Plugin Lab

Test Lightroom Classic plugins with the [shared Lightroom SDK harness](harness/lr_stubs.lua).

- **Run an offline test.** Your Lua check creates a simulated catalog in memory. Use made-up photo names, set their starting metadata and selection, and run the plugin in a terminal. Lua and the lab are all you need for the [first runnable check](QUICKSTART.md#try-it-with-a-minimal-plugin).
- **Test in Lightroom itself.** Use a new Lightroom catalog with copies of a few photos. Follow the [live catalog setup](QUICKSTART.md#set-up-a-catalog-for-a-live-lightroom-test) to create it, import the copies, and load the plugin.

## Why a harness?

Run the plugin against a small synthetic catalog you can recreate in seconds. That makes it practical to check the same selection, catalog changes, and failure cases after each edit. Open Lightroom for the checks only the app can answer, such as what happens to the real stack order and metadata after re-import.

[Testing philosophy, coverage, and how to extend the harness](TESTING.md)

## I have a Lightroom task

Copy this prompt and replace the bracketed task description. Give it to a coding agent that can work with local files and run terminal commands. Open the [agent guide](AGENT_GUIDE.md) directly if you have a local checkout.

> I use Lightroom Classic and want to [describe what you want to happen]. Follow this guide: https://github.com/j2clark/lightroom-plugin-lab/blob/main/AGENT_GUIDE.md First check whether Lightroom already does this. If it needs a plugin, build and test it in a separate project folder. Tell me what the plugin would change in my catalog, what you checked offline, and what still needs checking in Lightroom. Ask me before touching any catalog.

## I have a plugin

Use Lua 5.1 and run the lab with the plugin directory, the Lightroom entry filename, and a check from your plugin project. Keep the lab and plugin in separate folders.

```text
lua "/path/to/lightroom-plugin-lab/run.lua" "/path/to/MyPlugin.lrplugin" "Run.lua" "/path/to/tests/check.lua"
```

[Start with the harness quickstart](QUICKSTART.md) to find your plugin's entry script, set up a simulated catalog, and write and run a check.

## Examples

[HDR stacking walkthrough](examples/hdr/README.md)
