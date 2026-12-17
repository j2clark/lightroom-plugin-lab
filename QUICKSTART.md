# Run a plugin with the harness

**Use code you trust.** The catalog and its photo records are simulated. The plugin and test code still run on your computer, where ordinary Lua file operations can read or change real files.

## Get the lab and Lua 5.1

1. Open the [GitHub repository](https://github.com/j2clark/lightroom-plugin-lab), select **Code > Download ZIP**, and extract it. For an existing local copy, skip the download. If Git is available, you can instead run `git clone https://github.com/j2clark/lightroom-plugin-lab.git`. During the private preview, the GitHub account you use needs repository access. [GitHub download instructions](https://docs.github.com/en/repositories/working-with-files/using-files/downloading-source-code-archives)
2. Get Lua **5.1** for your computer. Use the matching launcher for the commands on this page.

| System | Install and verify |
| --- | --- |
| Windows (x64) | Extract the Lua 5.1.5 Windows x64 ZIP into a folder such as `C:\Tools\Lua51`. Keep the executable and its DLLs together. In PowerShell, run `& "C:\Tools\Lua51\lua5.1.exe" -v` and use that same launcher in place of `lua` below. [LuaBinaries 5.1.5 downloads](https://sourceforge.net/projects/luabinaries/files/5.1.5/Tools%20Executables/) |
| macOS | With MacPorts installed, run `sudo port install lua51`, then `lua5.1 -v`. Use `lua5.1` in place of `lua` below. [MacPorts lua51](https://ports.macports.org/port/lua51/) |
| Debian or Ubuntu | Run `sudo apt install lua5.1`, then `lua5.1 -v`. Use `lua5.1` in place of `lua` below. [Debian lua5.1 package](https://packages.debian.org/search?keywords=lua5.1) |

If you already have a `lua` command, run `lua -v`. The runner expects output beginning with `Lua 5.1`. An agent can help with installation if you tell it your operating system.

## Run your first test

Open PowerShell or Terminal, then use `cd` to enter the extracted lab folder that contains `run.lua`. Run this command using your Lua launcher from the previous step:

```text
lua run.lua examples/quickstart/RatePhoto.lrplugin Run.lua examples/quickstart/check.lua
```

Expected output:

```text
Running plugin entry: examples/quickstart/RatePhoto.lrplugin/Run.lua
PASS: consumer check (1 plugin entry run(s))
```

The [included check](examples/quickstart/check.lua) creates two fake photo records, selects one in a simulated catalog, runs the [plugin's menu script](examples/quickstart/RatePhoto.lrplugin/Run.lua), and checks that only the selected photo gets three stars. The names `active.jpg` and `other.jpg` are placeholders. You do not need photo files or an open Lightroom catalog for this run.

To see a failure, make a copy of `examples/quickstart/check.lua` as `examples/quickstart/check-failure.lua`. In the copy, change the expected active rating from `3` to `4`, and use the copied check as the last argument in the command. Start with the first error line above `stack traceback:`:

```text
examples/quickstart/check-failure.lua:12: Active photo should get three stars
```

The check expected four stars but the plugin set three. That is an assertion failure, and the command exits with status 1. Rerun the original command to see it pass again.

## Test your plugin

1. Find the Library menu command in your plugin's `Info.lua` under `LrLibraryMenuItems`. Use the filename in its `file` field. The runner accepts a `.lua` file directly in the plugin folder, with letters, numbers, dots, dashes, or underscores in its name. It rejects subfolders and spaces in the entry filename. The plugin folder path itself may contain spaces if quoted.
2. Create a check in your plugin project. It returns a function that receives `runEntry` and `mock`. Use `mock.createPhoto` and `mock.createEnvironment` to define the catalog contents and selection. Pass the resulting environment to `runEntry(env)`, then assert what happened. Start with the [included check](examples/quickstart/check.lua) and use the [mock reference](MOCK_REFERENCE.md) to choose fixture options. Set `targetPhoto` explicitly for an active-photo case. An empty environment models an empty catalog.
3. Pass the plugin folder, entry filename, and check file to the runner. Quote full paths if the lab and plugin are in different folders.

```text
lua "/path/to/lightroom-plugin-lab/run.lua" "/path/to/MyPlugin.lrplugin" "Run.lua" "/path/to/check.lua"
```

The directly run entry has `_PLUGIN.path`. Pass that path into modules loaded with `require` if they need it. Here, a different self-contained script can be run explicitly if it meets the same filename and SDK constraints. Lightroom's menu registration, startup and export callbacks, and plug-in lifecycle need separate testing in the app. See the [runner and SDK limits](MOCK_REFERENCE.md#plugin-runtime).

## Troubleshoot a run

| What you see | What to check |
| --- | --- |
| The Lua command is missing, or `Use Lua 5.1 for this runner` | Verify the launcher with `-v`. Use the installed 5.1 command or the full path to the 5.1 executable. |
| `Use a Lua filename from the plugin directory` | Check the third command argument after the Lua executable. It should be a top-level filename such as `Run.lua`. |
| `cannot open ...` | Check that the files are extracted, the working directory is the lab folder, and paths with spaces are quoted. |
| `No simulator supplied for SDK module ...` | Check the module name and the [default modules](MOCK_REFERENCE.md#mockcreateenvironmentopts). Supply a fixture-specific module when needed and verify its actual behavior in Lightroom. |
| `attempt to call ... (a nil value)` | Trace the named call to the plugin or an SDK stub. Compare the [lab runtime](MOCK_REFERENCE.md#plugin-runtime) and the target Lightroom API before deciding which needs a change. |
| `The consumer check did not complete a plugin entry point` | Make the check call `runEntry(env)` and let errors propagate. Use the [direct mock check](TESTING.md#run-a-check-against-the-mock-itself) when testing the shared mock on its own. |
| A fixture assertion fails | Start with the first error line, then compare the fixture's initial state and expected result with what the entry script did. |

## Set up a catalog for a live Lightroom test

1. Make scratch copies of a few representative photos. Keep an untouched set to use for later runs.
2. In Lightroom Classic, use **File > New Catalog**. Save it in a separate folder with a recognizable name such as `Plugin Lab Test`. Check that the new Library is empty and that this is the catalog you have open. [Adobe catalog instructions](https://helpx.adobe.com/lightroom-classic/desktop/manage-catalogs-and-files/create-catalogs.html)
3. Import only the scratch copies with **Add**, which leaves them in the scratch folder. Record the selection, labels or ratings, and other starting conditions. [Adobe import instructions](https://helpx.adobe.com/lightroom-classic/desktop/import-photos/import-photos-video-catalog.html)
4. Use **File > Plug-In Manager > Add** and select the plug-in folder. Run the action in the test catalog and compare its result with what you expected. When an action removes or re-adds records, check both the catalog and the scratch files. [Adobe plug-in instructions](https://helpx.adobe.com/lightroom-classic/desktop/export-photos/export-presets-settings-plug-ins.html)
5. To reset, start with fresh scratch copies and a new test catalog, then reapply the recorded starting conditions. When finished, remove or disable the test plug-in in **Plug-In Manager** before opening your usual catalog via **File > Open Recent** or **File > Open Catalog**.

Record the Lightroom version, plugin revision, input files, and observed result. Ask before opening or writing to a live catalog.
