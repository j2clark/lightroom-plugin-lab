assert(_VERSION == "Lua 5.1", "Use Lua 5.1 for this check")

local mock = dofile("harness/lr_stubs.lua")
local path = "fixtures/test.jpg"
local photo = mock.createPhoto(path, { fileFormat = "JPG", rating = 2, colorLabel = "red" })
local env = mock.createEnvironment({
    photos = { photo },
    selectedPhotos = { photo },
    targetPhoto = photo,
    confirmResponse = "cancel",
    enforceWriteAccess = true,
    strictReferenceMode = true,
    files = { "fixtures/sub/import.jpg" },
})

assert(env.LrApplication.activeCatalog() == env.catalog, "Expected the fixture catalog")
assert(env.catalog:getTargetPhoto() == photo, "Expected the fixture's active photo")
assert(photo:getRawMetadata("rating") == 2, "Expected initial rating")
assert(photo:getRawMetadata("colorNameForLabel") == "red", "Expected initial color")
assert(env.LrDialogs.confirm("Question") == "cancel", "Expected scripted confirmation")
local catalog, tasks, files = env.catalog, env.LrTasks, env.LrFileUtils
assert(files.exists(path) == "file")
assert(files.exists("fixtures") == "directory")
local entries = {}
for entry in files.directoryEntries("fixtures") do entries[mock.toForwardSlash(entry)] = true end
assert(entries[path] and entries["fixtures/sub"] and not entries["fixtures/sub/import.jpg"])
assert(not files.delete("fixtures"), "Simulated directory deletion should fail explicitly")
assert(files.delete("fixtures\\test.jpg"))
assert(files.exists(path) == false)
assert(env.LrPathUtils.extension("dir.v1/photo") == nil)
assert(env.LrPathUtils.removeExtension("dir.v1/photo") == "dir.v1/photo")

catalog:setSelectedPhotos(nil, {})
assert(catalog:getTargetPhoto() == nil and #catalog:getTargetPhotos() == 1)
local targets = catalog:getTargetPhotos()
targets[1] = nil
assert(#catalog:getAllPhotos() == 1)
assert(not catalog:removePhoto(mock.createPhoto(path)), "Foreign same-path fixture must leave the catalog alone")
assert(catalog:findPhotoByPath(path) == photo)
assert(not pcall(photo.setRawMetadata, photo, "rating", 5))
assert(not pcall(catalog.withWriteAccessDo, catalog, "outside task", function() end))
local expired
tasks.startAsyncTask(function()
    local ok, err = tasks.pcall(function()
        catalog:withWriteAccessDo("Rollback check", function(context)
            assert(type(context.addCleanupHandler) == "function")
            expired = catalog:findPhotoByPath(path)
            expired:setRawMetadata("rating", 5)
            catalog:addPhoto("fixtures/sub/import.jpg")
            assert(not catalog:findPhotoByPath("fixtures/sub/import.jpg"))
            error("rollback this write")
        end)
    end)
    assert(not ok and tostring(err):find("rollback this write", 1, true))
    assert(photo:getRawMetadata("rating") == 2)
    assert(not catalog:findPhotoByPath("fixtures/sub/import.jpg") and #catalog._addedPhotos == 0)
    local status = catalog:withWriteAccessDo("Successful check", function()
        local fresh = catalog:findPhotoByPath(path)
        assert(fresh ~= expired and not pcall(expired.getRawMetadata, expired, "rating"))
        fresh:setRawMetadata("rating", 3)
        local new = catalog:addPhoto("fixtures/sub/import.jpg")
        assert(new:getRawMetadata("path"))
        local firstKeyword = catalog:createKeyword("same", {}, true)
        local secondKeyword = catalog:createKeyword("same", {}, true)
        assert(#catalog:getKeywords() == 0)
        assert(#catalog:getTargetPhotos() == 1 and #catalog:getMultipleSelectedOrAllPhotos() == 1)
        catalog:setSelectedPhotos(new, {})
        assert(catalog:getTargetPhoto() == nil)
        fresh:addKeyword(firstKeyword)
        fresh:addKeyword(secondKeyword)
        assert(#fresh:getRawMetadata("keywords") == 0)
    end)
    assert(status == "executed" and photo:getRawMetadata("rating") == 3)
    assert(catalog:findPhotoByPath("fixtures/sub/import.jpg"))
    local first, second = unpack(catalog:getKeywords())
    assert(first:getPhotos()[1] == photo and second:getPhotos()[1] == photo)
    catalog:withWriteAccessDo("Remove through fresh reference", function()
        catalog:findPhotoByPath(path):removeKeyword(second)
    end)
    assert(first:getPhotos()[1] == photo and #second:getPhotos() == 0)
    assert(photo:getRawMetadata("keywords")[1] == first)
    local keywords = photo:getRawMetadata("keywords")
    keywords[1] = nil
    assert(photo:getRawMetadata("keywords")[1] == first)
end)

local mixed = mock.createEnvironment({ files = { "d/f\\photo.jpg" }, enforceWriteAccess = true })
mixed.LrTasks.startAsyncTask(function()
    local catalog = mixed.catalog
    catalog:withWriteAccessDo("Import mixed path", function()
        catalog:addPhoto("d/f\\photo.jpg")
    end)
    local old = catalog:findPhotoByPath("d/f\\photo.jpg")
    assert(old == catalog:findPhotoByPath("d/f/photo.jpg"))
    catalog:setSelectedPhotos(old, {})
    mixed.LrSelection.removeFromCatalog()
    assert(not catalog:findPhotoByPath("d/f\\photo.jpg"))
    catalog:withWriteAccessDo("Re-import", function() catalog:addPhoto("d/f/photo.jpg") end)
    local new = catalog:findPhotoByPath("d/f\\photo.jpg")
    assert(new and new ~= old and new == catalog:findPhotoByPath("d/f/photo.jpg"))
end)
assert(not pcall(mixed.LrSelection.removeFromCatalog))
assert(not pcall(tasks.startAsyncTask, function() error("SLEEP_BREAK") end))
assert(not pcall(tasks.startAsyncTask, "not a function"))
local ok, value = tasks.pcall(function(arg) return arg end, 42)
assert(ok and value == 42)

local order = {}
assert(not pcall(env.LrFunctionContext.callWithContext, "error", function(context)
    for i = 1, 2 do context:addCleanupHandler(function() table.insert(order, i) end) end
    context:addFailureHandler(function() table.insert(order, "error") end)
    error("original error")
end))
assert(table.concat(order, ",") == "error,2,1")

assert(photo.stackWithPhotos == nil)
assert(not pcall(photo.setRawMetadata, photo, "stackPositionInFolder", 1))
assert(env.LrView.osFactory():static_text { title = "Fixture" }.args.title == "Fixture")
assert(math.abs(os.time() - env.LrDate.currentTime() - 978307200) <= 1)
local legacyImport = mock.createImportFunction({ photos = { mock.createPhoto("legacy.jpg") } })
assert(legacyImport("LrFileUtils").exists("legacy.jpg") == "file")
assert(legacyImport("LrFileUtils") == legacyImport("LrFileUtils"))
assert(not pcall(legacyImport, "LrUnknownModule"))
local anotherMock = dofile("harness/lr_stubs.lua")
assert(mock.getTempFilePath() ~= anotherMock.getTempFilePath())

print("PASS: shared mock check")
