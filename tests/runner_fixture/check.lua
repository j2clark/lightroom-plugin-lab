return function(runEntry, mock)
    local seed = 12345
    math.randomseed(seed)
    local expectedFirst, expectedSecond = math.random(), math.random()
    local function environment(marker, fail)
        local env = mock.createEnvironment()
        env.RunnerProbe = { marker = marker, seed = seed, fail = fail }
        return env
    end

    local function assertHostRestored()
        assert(table.runnerProbe == nil)
        assert(string.runnerProbe == nil)
        assert(("photo").runnerProbe == nil)
    end

    for i = 1, 2 do
        local oldTable, oldString, randomValue, output = runEntry(environment(i))
        assert(oldTable == nil and oldString == nil)
        assert(randomValue == expectedFirst)
        -- Lua 5.1 random state and open streams belong to the host process.
        assert(math.random() == expectedSecond)
        assert(output == io.output())
        assertHostRestored()
    end

    local ok, failure = pcall(runEntry, environment(3, true))
    assert(not ok and tostring(failure):find("intentional runner failure", 1, true))
    assertHostRestored()
end
