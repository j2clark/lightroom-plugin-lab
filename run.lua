-- A small offline runner for trusted Lua 5.1 plugin code and consumer checks.
local function copyLibrary(library)
    local copy = {}
    for name, value in pairs(library) do copy[name] = value end
    return copy
end

local function traceback(err)
    return debug.traceback(tostring(err), 2)
end

local function main(pluginDir, entryFile, checkPath)
    assert(_VERSION == "Lua 5.1", "Use Lua 5.1 for this runner")
    assert(pluginDir and entryFile and checkPath and not arg[4],
        'Usage: lua run.lua "<plugin directory>" "<entry file>" "<check.lua>"')
    assert(entryFile:match("^[%w_.%-]+%.lua$"), "Use a Lua filename from the plugin directory")

    local runnerDir = arg[0]:match("^(.*[/\\])") or "./"
    local mock = dofile(runnerDir .. "harness/lr_stubs.lua")
    local runs = 0
    local function runEntry(sdk, options)
        assert(type(sdk) == "table", "Provide the simulated Lightroom modules as a table")
        options = options or {}
        local modulePaths = { pluginDir }
        for _, directory in ipairs(options.modulePaths or {}) do
            assert(type(directory) == "string", "Module search paths must be directory names")
            modulePaths[#modulePaths + 1] = directory
        end
        local modules, loading = {}, {}
        local runtime = {
            _VERSION = _VERSION,
            assert = assert, error = error, ipairs = ipairs, next = next, pairs = pairs,
            pcall = pcall, print = print, rawequal = rawequal, rawget = rawget, rawset = rawset,
            select = select, setmetatable = setmetatable, getmetatable = getmetatable,
            tonumber = tonumber, tostring = tostring, type = type, unpack = unpack, xpcall = xpcall,
            coroutine = copyLibrary(coroutine), io = copyLibrary(io), math = copyLibrary(math),
            string = copyLibrary(string), table = copyLibrary(table),
            os = { clock = os.clock, date = os.date, difftime = os.difftime, time = os.time },
        }
        local entryRuntime = setmetatable({ _PLUGIN = { path = pluginDir, id = options.pluginId } }, { __index = runtime })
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
            local suffix = "/" .. name:gsub("%.", "/") .. ".lua"
            local path
            for _, directory in ipairs(modulePaths) do
                local candidate = directory .. suffix
                local file = io.open(candidate, "rb")
                if file then
                    file:close()
                    path = candidate
                    break
                end
            end
            assert(path, "Cannot find Lua module " .. name .. " in configured module paths")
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
        local entry = loadChunk(path, entryRuntime)
        -- Lua 5.1 string method lookup uses a metatable shared by the VM.
        -- Point it at this invocation's string library and restore it on error.
        local originalStringMetatable = debug.getmetatable("")
        local stringMetatable = copyLibrary(originalStringMetatable)
        stringMetatable.__index = runtime.string
        debug.setmetatable("", stringMetatable)
        local catalog = sdk.catalog
        if not catalog and sdk.LrApplication and sdk.LrApplication.activeCatalog then
            catalog = sdk.LrApplication.activeCatalog()
        end
        if type(catalog) ~= "table" then catalog = nil end
        local priorChecking = catalog and catalog._checkingPlugin
        if catalog then catalog._checkingPlugin = true end
        local function finish(success, ...)
            debug.setmetatable("", originalStringMetatable)
            if catalog then catalog._checkingPlugin = priorChecking end
            if not success then error((...), 0) end
            local result, reason = ...
            assert(result ~= false, tostring(reason or "Plugin entry reported failure"))
            assert(not (sdk.LrTasks and sdk.LrTasks._incomplete), "Simulated task reached its sleep limit")
            runs = runs + 1
            return ...
        end
        return finish(xpcall(entry, traceback))
    end

    local checkChunk, checkError = loadfile(checkPath)
    assert(checkChunk, checkError)
    local check = checkChunk()
    assert(type(check) == "function", "The consumer check must return a function accepting runEntry")
    local result, reason = check(runEntry, mock)
    assert(result ~= false, tostring(reason or "Consumer check reported failure"))
    assert(runs > 0, "The consumer check did not complete a plugin entry point")
    print("PASS: consumer check (" .. runs .. " plugin entry run(s))")
end

local ok, failure = xpcall(function()
    main(arg[1], arg[2], arg[3])
end, traceback)
if not ok then
    io.stderr:write(failure, "\n")
    os.exit(1)
end
