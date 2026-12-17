local function checkBracket(run, mock, paths, approve)
    local photos = {}
    for index, path in ipairs(paths) do
        photos[index] = mock.createPhoto(path)
    end
    local env = mock.createEnvironment({
        photos = photos,
        selectedPhotos = photos,
        targetPhoto = photos[1],
        confirmResponse = approve and "ok" or "cancel",
    })
    local catalog = env.catalog
    local anchor = catalog:findPhotoByPath("ridge-hdr.jpg")

    run(env)

    local messages = env.LrDialogs:getMessages()
    return catalog, anchor, messages[1] and messages[1].title
end

return function(run, mock)
    local complete = { "ridge-3.dng", "ridge-1.dng", "ridge-hdr.jpg", "ridge-2.dng" }
    local catalog, anchor, message = checkBracket(run, mock, complete, true)
    assert(message == "Example bracket stacked.")
    assert(catalog:findPhotoByPath("ridge-hdr.jpg") == anchor)
    assert(#catalog._removedPhotos == 3 and #catalog._addedPhotos == 3)
    assert(#catalog._writeAccessCalls == 3, "Each re-import should run inside catalog write access")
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
        end
    end
    for index, added in ipairs(catalog._addedPhotos) do
        assert(mock.pathsEqual(added.path, "ridge-" .. index .. ".dng"))
        assert(added.stackLeader == anchor and added.position == "below")
        assert(catalog:findPhotoByPath(added.path), "Re-imported DNG should be in the catalog")
    end

    local incomplete, incompleteAnchor, incompleteMessage =
        checkBracket(run, mock, { "ridge-hdr.jpg", "ridge-1.dng", "ridge-3.dng" }, true)
    assert(incompleteMessage == "Select the four unstacked example photos.")
    assert(#incomplete._removedPhotos == 0 and #incomplete._addedPhotos == 0)
    assert(incomplete:findPhotoByPath("ridge-hdr.jpg") == incompleteAnchor)
    assert(incomplete:findPhotoByPath("ridge-1.dng") and incomplete:findPhotoByPath("ridge-3.dng"))

    local canceled = checkBracket(run, mock, complete, false)
    assert(#canceled._removedPhotos == 0 and #canceled._addedPhotos == 0)
end
