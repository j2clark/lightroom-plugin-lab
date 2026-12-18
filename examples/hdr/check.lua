local bracket = { "ridge-3.dng", "ridge-1.dng", "ridge-hdr.jpg", "ridge-2.dng" }

local function runScenario(run, mock, opts)
    local photos = {}
    for i, path in ipairs(opts.paths or bracket) do
        photos[i] = mock.createPhoto(path, {
            fileFormat = path:match("%.jpg$") and "JPG" or "DNG",
            isVirtualCopy = opts.virtualCopy and i == 2,
        })
    end
    local env = mock.createEnvironment({
        photos = photos,
        selectedPhotos = opts.noSelection and {} or photos,
        targetPhoto = not opts.noSelection and photos[3] or nil,
        confirmResponse = opts.cancel and "cancel" or "ok",
        addPhotoErrors = opts.addPhotoErrors,
        enforceWriteAccess = true,
        strictReferenceMode = opts.strict,
        cancelRemoval = opts.cancelRemoval,
    })
    if opts.missing then env.LrFileUtils.delete(opts.missing) end
    if opts.changeSelection then
        env.LrTasks.yield = function() env.catalog:setSelectedPhotos(nil, {}) end
    end
    if opts.changeDuringConfirmation then
        env.LrDialogs.confirm = function()
            photos[1]._isInStack = true
            return "ok"
        end
    end
    if opts.delayRemoval or opts.removalError then
        local original = env.LrSelection.removeFromCatalog
        local pending = 0
        env.LrSelection.removeFromCatalog = function()
            if opts.delayRemoval then pending = 2
            else original(); error("injected error after removal") end
        end
        if opts.delayRemoval then
            env.LrTasks.yield = function()
                if pending > 0 then
                    pending = pending - 1
                    if pending == 0 then original() end
                end
            end
        end
    end
    local anchor = env.catalog:findPhotoByPath("ridge-hdr.jpg")
    run(env)
    local messages = env.LrDialogs:getMessages()
    return env, anchor, messages[1]
end

return function(run, mock)
    local env, anchor, message = runScenario(run, mock, {})
    local catalog = env.catalog
    assert(message.title == "Example bracket stacked.")
    assert(catalog:findPhotoByPath("ridge-hdr.jpg") == anchor)
    assert(anchor:getRawMetadata("isInStackInFolder"))
    assert(anchor:getRawMetadata("countStackInFolderMembers") == 4)
    assert(#catalog:getAllPhotos() == 4)
    assert(#catalog._removedPhotos == 3 and #catalog._addedPhotos == 3)
    local removals, imports = 0, 0
    for _, operation in ipairs(catalog._operations) do
        if operation.type == "removePhoto" then
            removals = removals + 1
            assert(removals == imports + 1, "Remove only the next DNG")
            assert(mock.pathsEqual(operation.path, "ridge-" .. removals .. ".dng"))
        elseif operation.type == "addPhoto" then
            imports = imports + 1
            assert(imports == removals, "Remove the DNG before re-importing it")
            assert(mock.pathsEqual(operation.path, "ridge-" .. imports .. ".dng"))
            assert(operation.inWriteAccess, "Actual re-import requires write access")
        end
    end
    for index, added in ipairs(catalog._addedPhotos) do
        assert(mock.pathsEqual(added.path, "ridge-" .. index .. ".dng"))
        assert(added.stackLeader == anchor and added.position == "below")
        local member = assert(catalog:findPhotoByPath(added.path))
        assert(member:getRawMetadata("topOfStackInFolderContainingPhoto") == anchor)
        assert(member:getRawMetadata("stackPositionInFolder") > 1)
        assert(member:getRawMetadata("countStackInFolderMembers") == 4)
        assert(env.LrFileUtils.exists(added.path) == "file", "The source DNG must survive removal")
    end
    assert(env.LrFileUtils.exists("ridge-hdr.jpg") == "file")
    assert(catalog:getTargetPhoto() == nil, "Removed records must not remain selected")

    local strict, strictAnchor, strictMessage = runScenario(run, mock, { strict = true })
    assert(strictMessage.title == "Example bracket stacked.")
    assert(strict.catalog:findPhotoByPath("ridge-hdr.jpg") == strictAnchor)
    assert(#strict.catalog._removedPhotos == 3 and #strict.catalog._addedPhotos == 3)
    local delayed, _, delayedMessage = runScenario(run, mock, { delayRemoval = true })
    assert(delayedMessage.title == "Example bracket stacked.")
    assert(#delayed.catalog._removedPhotos == 3 and #delayed.catalog._addedPhotos == 3)

    local blockedCases = {
        { paths = { "ridge-hdr.jpg", "ridge-1.dng", "ridge-3.dng" } },
        { noSelection = true },
        { missing = "ridge-2.dng" },
        { paths = { "ridge-3.dng", "elsewhere/ridge-1.dng", "ridge-hdr.jpg", "ridge-2.dng" } },
        { virtualCopy = true },
        { cancel = true },
        { cancelRemoval = true },
        { changeDuringConfirmation = true },
        { changeSelection = true },
    }
    for _, scenario in ipairs(blockedCases) do
        local blocked, _, result = runScenario(run, mock, scenario)
        assert(not result or result.title ~= "Example bracket stacked.")
        assert(#blocked.catalog._removedPhotos == 0 and #blocked.catalog._addedPhotos == 0)
        assert(#blocked.catalog:getAllPhotos() == #(scenario.paths or bracket))
        for _, path in ipairs(scenario.paths or bracket) do
            assert(blocked.catalog:findPhotoByPath(path))
            if path ~= scenario.missing then assert(blocked.LrFileUtils.exists(path) == "file") end
        end
    end

    local failed, _, warning = runScenario(run, mock, {
        addPhotoErrors = { ["ridge-2.dng"] = "Injected import failure" },
    })
    assert(warning.title == "Stacking stopped" and warning.message:find("ridge-2.dng", 1, true))
    assert(#failed.catalog._removedPhotos == 2 and #failed.catalog._addedPhotos == 1)
    assert(not failed.catalog:findPhotoByPath("ridge-2.dng"))
    assert(failed.catalog:findPhotoByPath("ridge-3.dng"))
    for _, path in ipairs(bracket) do assert(failed.LrFileUtils.exists(path) == "file") end
    local interrupted, _, interruption = runScenario(run, mock, { removalError = true })
    assert(interruption.title == "Stacking stopped" and interruption.message:find("Check this catalog record", 1, true))
    assert(#interrupted.catalog._removedPhotos == 1 and #interrupted.catalog._addedPhotos == 0)
    assert(interrupted.catalog:findPhotoByPath("ridge-2.dng"))
end
