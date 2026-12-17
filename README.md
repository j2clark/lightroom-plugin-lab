# Lightroom Plugin Lab

Test Lightroom Classic plugins offline with the [shared Lightroom SDK harness](harness/lr_stubs.lua). It simulates the catalog, photos, selections, dialogs, file paths, tasks, and catalog access rules. The runner in [run.lua](run.lua) loads a plugin's menu script against that harness.

## Why a harness?

Run the plugin against a small synthetic catalog you can recreate in seconds. That makes it practical to check the same selection, catalog changes, and failure cases after each edit. Open Lightroom for the checks only the app can answer, such as what happens to the real stack order and metadata after re-import.

[Testing philosophy, coverage, and how to extend the harness](TESTING.md)

## I have a Lightroom task

Copy this prompt and replace the bracketed task description. Give it to a coding agent that can work with local files and run terminal commands.

> I use Lightroom Classic and want to [describe what you want to happen]. Follow this guide: https://github.com/j2clark/lightroom-plugin-lab/blob/main/AGENT_GUIDE.md First check whether Lightroom already does this. If it needs a plugin, build and test it in a separate project folder. Tell me what the plugin would change in my catalog, what you checked offline, and what still needs checking in Lightroom. Ask me before touching any catalog.

## I have a plugin

Use Lua 5.1 and run the lab with the plugin directory, the Lightroom entry filename, and a check from your plugin project. Keep the lab and plugin in separate folders.

```text
lua "/path/to/lightroom-plugin-lab/run.lua" "/path/to/MyPlugin.lrplugin" "Run.lua" "/path/to/tests/check.lua"
```

Use the entry that `Info.lua` lists for the action you want to exercise. The runner reports the entry it loaded and exits with a nonzero status on errors or failed assertions. The [agent guide](AGENT_GUIDE.md) shows how to write a check.

Try the [HDR stacking walkthrough](examples/hdr/README.md) to see a runnable example with a simulated catalog.
