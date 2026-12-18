# Lightroom Plugin Lab

Run Lightroom Classic plugin code against a simulated catalog. The **harness** is the Lua runner and the shared mock Lightroom SDK it uses.

- **Try an offline test.** Download the lab and run the included photo rating check in Docker. Lua 5.1 runs inside the container. The check creates its own test catalog in memory. [Download and run your first test](QUICKSTART.md#get-the-lab)
- **Test in Lightroom itself.** Create a disposable catalog and import copies of a few photos. [Live catalog setup](QUICKSTART.md#set-up-a-catalog-for-a-live-lightroom-test)
- **Fix or extend the harness.** Start with the testing guide and the mock API. [Lua standards](LUA_STANDARDS.md) · [Testing and coverage](TESTING.md) · [Mock and runner reference](MOCK_REFERENCE.md)

## Why a harness?

A small synthetic catalog can be recreated for every run. That makes it practical to check the same selection, catalog changes, and failure cases after each edit. Use Lightroom to verify app behavior such as visible stack order and metadata after re-import.

## Give an agent a Lightroom task

Give the agent access to the lab and a folder where it can create the plugin. It may ask to download the lab or run a Docker command. It should explain what it needs before touching a real catalog.

Copy this prompt and replace the bracketed task description:

> I use Lightroom Classic and want to [describe what you want to happen]. Follow the Lightroom Plugin Lab guide at https://github.com/j2clark/lightroom-plugin-lab/blob/main/AGENT_GUIDE.md. First check whether Lightroom already does this. If it needs a plugin, build and test it in a separate folder. Tell me what the plugin would change, what you checked offline, and what still needs checking in Lightroom. Ask me before opening or changing a real catalog.

For a local copy, put the full path to its [AGENT_GUIDE.md](AGENT_GUIDE.md) in the prompt in place of the GitHub URL. For a repeatable handoff from GitHub, use the guide link from the specific commit you want the agent to test.

## I already have a plugin

Use the [existing plugin instructions](QUICKSTART.md#test-your-plugin) to find its menu script, set up a simulated catalog, and write and run a check.

## Optional walkthrough

[HDR stacking walkthrough](examples/hdr/README.md)

## License

Lightroom Plugin Lab is licensed under the [MIT License](LICENSE).
