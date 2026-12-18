# How we test Lightroom Classic plugins

## Why use a harness?

The harness lets you run the plugin's real menu script against a catalog you can set up in a few lines of Lua. Every run can start with the same photos, metadata, and selection. The [harness quickstart](QUICKSTART.md) shows the setup, command, and expected result from scratch. You can make the next operation fail on purpose and check what the plugin does. That's useful when a bug takes several steps to reproduce in Lightroom or when an agent needs to rerun a check after each change.

Testing directly in Lightroom is how we verify Adobe's behavior. It needs the app, a known catalog and selection, and a way to reset the starting state. An action that removes and re-imports photos can also change catalog records. Use the harness for repeated checks against synthetic data. Use Lightroom with a [disposable catalog and disposable files](QUICKSTART.md#set-up-a-catalog-for-a-live-lightroom-test) for the behavior that depends on the app.

## What the harness can tell you

| Area | What you can check offline | What to verify in Lightroom |
| --- | --- | --- |
| Plugin entry and modules | Run a menu script with Lua 5.1, load its Lua helpers, check SDK imports, and catch selected unavailable calls such as `os.getenv()`. | Installation and menu wiring, the actual SDK and Lua behavior for the Lightroom version you support, and any features the runner does not model. |
| Catalog, selection, and stacks | Seed photos, select them, check how buried photos are handled, and inspect calls to remove or re-add catalog records. Check which JPEG was passed as stack leader, the requested placement, and the sequence of calls. | The visible selection and stack order, catalog persistence, metadata and collection membership after re-import, and whether the source files survive. |
| Photo metadata and keywords | Check supported values such as rating, pick status, color label, and keyword add or remove operations. | Other metadata fields, sidecar writes, develop settings, and app-specific effects such as metadata retention. |
| Catalog access and tasks | Enable write-access enforcement to check task context and mutation gates. Test rollback and optional photo-reference checks. Async tasks run synchronously, and reaching the [simulated sleep limit](MOCK_REFERENCE.md#task-timing) fails the runner. Assert the expected final state. | Scheduling, concurrent activity, UI timing, real task cancellation, and behavior across Lightroom versions. |
| Dialogs, files, and external commands | Record messages and confirmation requests, choose responses, simulate file existence, and verify the command a plugin asks Lightroom to run. | Real dialog layout and interaction, filesystem permissions and changes, external process execution, thumbnail generation, exports, and image rendering. |

Coverage depends on the fixture and what it checks. The mock records the position passed to `catalog:addPhoto` and models stack membership, leader, and position for synthetic records. Lightroom determines actual visible stack order. Some stubs deliberately do less than the real API. The file move stub currently returns success without moving anything in the simulated file list.

## Add or repair a behavior

1. **Make the difference reproducible.** Capture the smallest case that shows the behavior and the outcome the plugin relies on. For an SDK behavior, use the reference for the target Lightroom version and, where necessary, a repeatable check in an authorized disposable catalog. Record the app version, OS, initial catalog state, call, return value or error, and observed changes.
2. **Choose where the change belongs.** If one plugin needs a scenario, start by configuring its fixture with `mock.createPhoto` and `mock.createEnvironment`. You can [override a method or SDK module](MOCK_REFERENCE.md#mockcreateenvironmentopts) on that environment before calling `runEntry(env)`. Keep a plugin's own fixture and expectations in its project. If an SDK behavior is generally applicable and verified, implement it in [the shared mock](harness/lr_stubs.lua).
3. **Add a check that fails first.** Exercise the actual plugin entry when the outcome depends on its workflow. For a shared mock change, also check the SDK call directly, including the return value, state change, or failure the caller depends on. If you're repairing file move behavior, for example, assert that the source disappears and the destination appears. A success return by itself would miss the current gap.
4. **Wire it into the normal entry point.** Extend the existing mock constructor for that SDK module. For a new module, expose it in `createEnvironment` and check whether [older tests using `createImportFunction`](MOCK_REFERENCE.md#plugin-runtime) also need it. Preserve the behavior other fixtures depend on. A new failure scenario should be explicit so ordinary fixtures keep their current defaults.
5. **Rerun and record the result.** Run the new check, the [direct mock check](#run-a-check-against-the-mock-itself), the [rating example](QUICKSTART.md#run-your-first-test), the [HDR example](examples/hdr/README.md), and any consumer checks that exercise the changed behavior. Update this coverage table when its claims change. If the real behavior is still uncertain, carry that question into the live test and report it separately from the offline result.

When filing a harness bug, include the smallest fixture, the command, the expected and actual results, and the lab revision. If the problem is a mismatch with Lightroom, include the Lightroom version and the observation or SDK reference that shows the difference. [Agent guide](AGENT_GUIDE.md)

## Run a check against the mock itself

Shared mock checks live in [tests/](tests/). Run this from the lab folder containing `run.lua`.

From the lab folder, use Docker with Lua 5.1 inside the container:

```text
docker run --rm --mount "type=bind,source=${PWD},target=/lab,readonly" --workdir /lab alpine:3.22 sh -c "apk add --no-cache lua5.1 && exec lua5.1 tests/check_mock.lua"
```

With native Lua:

```text
lua tests/check_mock.lua
```

It loads the shared mock with `dofile("harness/lr_stubs.lua")` and prints `PASS: shared mock check`. Add direct assertions here when changing a shared method, or add a separate check beside it for a larger behavior. Run a direct check with Lua itself, since the plugin runner requires a completed plugin entry. Use the [mock reference](MOCK_REFERENCE.md) to set up an environment and override behavior.

Changes to runner state or module loading can also exercise the runner fixture:

```text
lua run.lua tests/runner_fixture Run.lua tests/runner_fixture/check.lua
```

Use the same Docker command pattern from the quickstart for this fixture. It checks library and string-method isolation across entries and after an intentional error, and verifies the documented shared random and I/O state.

## Test the instructions with a first-time reader

Give a Lightroom user the README without coaching. Watch where they stop while obtaining the lab, starting Docker or finding an available Lua 5.1 runtime, running the first check, and explaining the result of the intentional failure. Also try the agent handoff, and check that the reader understands the report and the request for permission before any catalog work. A separate Lightroom session can verify whether someone can create, reset, and then leave a disposable catalog. For contributor onboarding, ask a new reader to reproduce one mock issue using the direct check. Record the OS, lab revision, and where the reader needed help.
