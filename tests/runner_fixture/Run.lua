local config = import "RunnerProbe"
local previousTable = table.runnerProbe
local previousString = ("photo").runnerProbe
table.runnerProbe = config.marker
string.runnerProbe = function() return config.marker end
assert(("photo"):runnerProbe() == config.marker)
if config.fail then error("intentional runner failure") end
math.randomseed(config.seed)
return previousTable, previousString, math.random(), io.output()
