assert(_VERSION == "Lua 5.1", "Use Lua 5.1 for this check")

local mock = dofile("harness/lr_stubs.lua")
local path = "fixtures/test.jpg"
local photo = mock.createPhoto(path, { rating = 2, colorLabel = "red" })
local env = mock.createEnvironment({
    photos = { photo },
    selectedPhotos = { photo },
    targetPhoto = photo,
    confirmResponse = "cancel",
})

assert(env.LrApplication.activeCatalog() == env.catalog, "Expected the fixture catalog")
assert(env.catalog:getTargetPhoto() == photo, "Expected the fixture's active photo")
assert(photo:getRawMetadata("rating") == 2, "Expected initial rating")
assert(photo:getRawMetadata("colorNameForLabel") == "red", "Expected initial color")
assert(env.LrDialogs.confirm("Question") == "cancel", "Expected scripted confirmation")
assert(env.LrFileUtils.exists(path), "Expected the fixture path")
env.LrFileUtils.delete(path)
assert(not env.LrFileUtils.exists(path), "Expected delete to update the simulated file list")

print("PASS: shared mock check")
