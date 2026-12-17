-- A small offline runner for trusted Lua 5.1 plugin code and consumer checks.
local function main(pluginDir, entryFile, checkPath)
    assert(_VERSION == "Lua 5.1", "Use Lua 5.1 for this runner")
    assert(pluginDir and entryFile and checkPath and not arg[4],
        'Usage: lua run.lua "<plugin directory>" "<entry file>" "<check.lua>"')
    assert(entryFile:match("^[%w_.%-]+%.lua$"), "Use a Lua filename from the plugin directory")

    local runnerDir = arg[0]:match("^(.*[/\\])") or "./"
    local mock = dofile(runnerDir .. "harness/lr_stubs.lua")
    local runs = 0
    local function runEntry(sdk)
        assert(type(sdk) == "table", "Provide the simulated Lightroom modules as a table")
        local modules, loading = {}, {}
        local runtime = {
            _VERSION = _VERSION,
            assert = assert, error = error, ipairs = ipairs, next = next, pairs = pairs,
            pcall = pcall, print = print, rawequal = rawequal, rawget = rawget, rawset = rawset,
            select = select, setmetatable = setmetatable, getmetatable = getmetatable,
            tonumber = tonumber, tostring = tostring, type = type, unpack = unpack, xpcall = xpcall,
            coroutine = coroutine, io = io, math = math, string = string, table = table,
            os = { clock = os.clock, date = os.date, difftime = os.difftime, time = os.time },
        }
        local entryRuntime = setmetatable({ _PLUGIN = { path = pluginDir } }, { __index = runtime })
        runtime._G = runtime
        entryRuntime._G = entryRuntime

        runtime.import = function(name)
            assert(sdk[name] ~= nil, "No simulator supplied for SDK module " .. tostring(name))
            return sdk[name]
        end

        local function loadChunk(path, environment)
            local chunk, loadError = loadfile(path)
            assert(chunk, loadError)
            return setfenv(chunk, environment)
        end

        local function dofileWith(environment)
            return function(path)
                return loadChunk(path, environment)()
            end
        end
        runtime.dofile = dofileWith(runtime)
        entryRuntime.dofile = dofileWith(entryRuntime)

        runtime.require = function(name)
            assert(type(name) == "string" and name:match("^[%w_][%w_.%-]*$")
                and not name:find("..", 1, true) and name:sub(-1) ~= ".", "Invalid Lua module name")
            if modules[name] then
                return modules[name]
            end
            assert(not loading[name], "Circular require: " .. name)
            local path = pluginDir .. "/" .. name:gsub("%.", "/") .. ".lua"
            local module = loadChunk(path, runtime)
            loading[name] = true
            local ok, result = pcall(module, name)
            loading[name] = nil
            if not ok then
                error(result, 0)
            end
            modules[name] = result == nil and true or result
            return modules[name]
        end

        local path = pluginDir .. "/" .. entryFile
        print("Running plugin entry: " .. path)
        local result = loadChunk(path, entryRuntime)()
        runs = runs + 1
        return result
    end

    local checkChunk, checkError = loadfile(checkPath)
    assert(checkChunk, checkError)
    local check = checkChunk()
    assert(type(check) == "function", "The consumer check must return a function accepting runEntry")
    check(runEntry, mock)
    assert(runs > 0, "The consumer check did not complete a plugin entry point")
    print("PASS: consumer check (" .. runs .. " plugin entry run(s))")
end

local ok, failure = xpcall(function()
    main(arg[1], arg[2], arg[3])
end, debug.traceback)
if not ok then
    io.stderr:write(failure, "\n")
    os.exit(1)
end
