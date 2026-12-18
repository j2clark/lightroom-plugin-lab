# Run a plugin with the harness

**Use code you trust.** The catalog and photos are simulated. Native Lua still gives the plugin and check real file access. The Docker commands below mount the lab and plugin folders read-only.

## Get the lab

Open the [GitHub repository](https://github.com/j2clark/lightroom-plugin-lab), select **Code > Download ZIP**, and extract it. For an existing local copy, skip the download. If Git is available, you can instead run `git clone https://github.com/j2clark/lightroom-plugin-lab.git`. During the private preview, the GitHub account you use needs repository access. [GitHub download instructions](https://docs.github.com/en/repositories/working-with-files/using-files/downloading-source-code-archives)

## Run your first test

Start Docker Desktop, or use a running Docker Engine with Linux containers. In PowerShell or Terminal, go to the extracted lab folder containing `run.lua` and run:

```text
docker run --rm --mount "type=bind,source=${PWD},target=/lab,readonly" --workdir /lab alpine:3.22 sh -c "apk add --no-cache lua5.1 && exec lua5.1 run.lua examples/quickstart/RatePhoto.lrplugin Run.lua examples/quickstart/check.lua"
```

Docker downloads the Alpine image if needed and installs Lua 5.1 inside the temporary container. The lab folder is mounted read-only. Start Docker or check it with `docker info` if the command cannot reach the engine. [Docker setup](https://docs.docker.com/get-started/get-docker/) · [Alpine Lua 5.1 package](https://pkgs.alpinelinux.org/package/v3.22/main/armv7/lua5.1)

If you already have [native Lua 5.1](#optional-native-lua-51), the same check is:

```text
lua run.lua examples/quickstart/RatePhoto.lrplugin Run.lua examples/quickstart/check.lua
```

Expected output:

```text
Running plugin entry: examples/quickstart/RatePhoto.lrplugin/Run.lua
Running plugin entry: examples/quickstart/RatePhoto.lrplugin/Run.lua
PASS: consumer check (2 plugin entry run(s))
```

The [included check](examples/quickstart/check.lua) runs the [plugin's menu script](examples/quickstart/RatePhoto.lrplugin/Run.lua) with two selected photos and then with no selection. Only the active photo gets three stars in the first run. Both ratings stay unchanged in the second. The names `active.jpg` and `other.jpg` are placeholders. You do not need photo files or an open Lightroom catalog for this run.

To see a failure, make a copy of `examples/quickstart/check.lua` as `examples/quickstart/check-failure.lua`. In the copy, change the expected active rating from `3` to `4`, and use the copied check as the last argument in the command. Start with the first error line above `stack traceback:`:

```text
examples/quickstart/check-failure.lua:13: Active photo should get three stars
```

The check expected four stars but the plugin set three. That is an assertion failure, and the command exits with status 1. Edit the copy on your computer, then rerun the container to pick up the change. Rerun the original command to see it pass again.

## Test your plugin

1. Find the Library menu command in your plugin's `Info.lua` under `LrLibraryMenuItems`. Use the filename in its `file` field. The runner accepts a `.lua` file directly in the plugin folder, with letters, numbers, dots, dashes, or underscores in its name. It rejects subfolders and spaces in the entry filename. The plugin folder path itself may contain spaces if quoted.
2. Create a check in your plugin project. It returns a function that receives `runEntry` and `mock`. Use `mock.createPhoto` and `mock.createEnvironment` to define the catalog contents and selection. Pass the resulting environment to `runEntry(env)`, then assert what happened. Start with the [included check](examples/quickstart/check.lua) and use the [mock reference](MOCK_REFERENCE.md) to choose fixture options. Set `targetPhoto` explicitly for an active-photo case. An empty environment models an empty catalog.
3. Pass the plugin folder, entry filename, and check file to the runner. Quote full paths if the lab and plugin are in different folders.

To use Docker, run from the lab folder. Replace `/absolute/path/to/plugin-project` with the path to the folder that contains both `MyPlugin.lrplugin` and `check.lua`. Use a Windows path such as `C:\Projects\My Plugin` for that source in PowerShell. Use the `/project` paths in the command to refer to files inside that folder.

```text
docker run --rm --mount "type=bind,source=${PWD},target=/lab,readonly" --mount "type=bind,source=/absolute/path/to/plugin-project,target=/project,readonly" --workdir /lab alpine:3.22 sh -c "apk add --no-cache lua5.1 && exec lua5.1 run.lua /project/MyPlugin.lrplugin Run.lua /project/check.lua"
```

Both project folders are mounted read-only. Use native Lua or a dedicated writable scratch mount for checks that need to create local files. [Docker bind mounts](https://docs.docker.com/engine/storage/bind-mounts/)

With native Lua:


```text
lua "/path/to/lightroom-plugin-lab/run.lua" "/path/to/MyPlugin.lrplugin" "Run.lua" "/path/to/check.lua"
```

The directly run entry has `_PLUGIN.path`. Use it with `dofile` for production helpers as described in the [module-loading standard](LUA_STANDARDS.md#module-loading). The lab also supplies `require` for offline Lua, with optional explicit shared-module directories. Lightroom's menu registration, startup and export callbacks, and plug-in lifecycle need separate testing in the app. See the [runner and SDK limits](MOCK_REFERENCE.md#plugin-runtime).

## Troubleshoot a run

| What you see | What to check |
| --- | --- |
| Docker cannot reach the daemon | Start Docker Desktop or the local Docker Engine and run `docker info`. Use Linux containers. |
| The Lua command is missing, or `Use Lua 5.1 for this runner` | Verify the launcher with `-v`. Use the installed 5.1 command or the full path to the 5.1 executable. |
| `Use a Lua filename from the plugin directory` | Check the third command argument after the Lua executable. It should be a top-level filename such as `Run.lua`. |
| `cannot open ...` | Check that the files are extracted, the working directory is the lab folder, and paths with spaces are quoted. |
| `No simulator supplied for SDK module ...` | Check the module name and the [default modules](MOCK_REFERENCE.md#mockcreateenvironmentopts). Supply a fixture-specific module when needed and verify its actual behavior in Lightroom. |
| `attempt to call ... (a nil value)` | Trace the named call to the plugin or an SDK stub. Compare the [lab runtime](MOCK_REFERENCE.md#plugin-runtime) and the target Lightroom API before deciding which needs a change. |
| `The consumer check did not complete a plugin entry point` | Make the check call `runEntry(env)` and let errors propagate. Use the [direct mock check](TESTING.md#run-a-check-against-the-mock-itself) when testing the shared mock on its own. |
| A fixture assertion fails | Start with the first error line, then compare the fixture's initial state and expected result with what the entry script did. |

## Optional native Lua 5.1

If you prefer to run without Docker, use a Lua 5.1 launcher.

| System | Install and verify |
| --- | --- |
| Windows (x64) | Extract the Lua 5.1.5 Windows x64 ZIP into a folder such as `C:\Tools\Lua51`. Keep the executable and its DLLs together. In PowerShell, run `& "C:\Tools\Lua51\lua5.1.exe" -v` and use that same launcher in place of `lua` below. [LuaBinaries 5.1.5 downloads](https://sourceforge.net/projects/luabinaries/files/5.1.5/Tools%20Executables/) |
| macOS | With MacPorts installed, run `sudo port install lua51`, then `lua5.1 -v`. Use `lua5.1` in place of `lua` below. [MacPorts lua51](https://ports.macports.org/port/lua51/) |
| Debian or Ubuntu | Run `sudo apt install lua5.1`, then `lua5.1 -v`. Use `lua5.1` in place of `lua` below. [Debian lua5.1 package](https://packages.debian.org/search?keywords=lua5.1) |

If you already have a `lua` command, run `lua -v`. The runner expects output beginning with `Lua 5.1`. An agent can help with installation if you tell it your operating system.

## Set up a catalog for a live Lightroom test

1. Make scratch copies of a few representative photos. Keep an untouched set to use for later runs.
2. In Lightroom Classic, use **File > New Catalog**. Save it in a separate folder with a recognizable name such as `Plugin Lab Test`. Check that the new Library is empty and that this is the catalog you have open. [Adobe catalog instructions](https://helpx.adobe.com/lightroom-classic/desktop/manage-catalogs-and-files/create-catalogs.html)
3. Import only the scratch copies with **Add**, which leaves them in the scratch folder. Record the selection, labels or ratings, and other starting conditions. [Adobe import instructions](https://helpx.adobe.com/lightroom-classic/desktop/import-photos/import-photos-video-catalog.html)
4. Use **File > Plug-In Manager > Add** and select the plug-in folder. Run the action in the test catalog and compare its result with what you expected. When an action removes or re-adds records, check both the catalog and the scratch files. [Adobe plug-in instructions](https://helpx.adobe.com/lightroom-classic/desktop/export-photos/export-presets-settings-plug-ins.html)
5. To reset, start with fresh scratch copies and a new test catalog, then reapply the recorded starting conditions. When finished, remove or disable the test plug-in in **Plug-In Manager** before opening your usual catalog via **File > Open Recent** or **File > Open Catalog**.

Record the Lightroom version, plugin revision, input files, and observed result. Ask before opening or writing to a live catalog.
