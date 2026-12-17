local function checkBracket(run, paths, approve)
    local expected = { "ridge-1.dng", "ridge-2.dng", "ridge-3.dng" }
    local selected, photos, added, removed = {}, {}, {}, {}
    local anchor, message, writing

    for _, path in ipairs(paths) do
        local photo = { path = path }
        function photo:getRawMetadata(key)
            assert(key == "path" or key == "isInStackInFolder", "Unsupported fixture metadata: " .. key)
            return key == "path" and self.path or false
        end
        photos[path] = photo
        selected[#selected + 1] = photo
    end
    anchor = photos["ridge-hdr.jpg"]

    local catalog = {}
    function catalog:getTargetPhotos() return selected end
    function catalog:setSelectedPhotos(photo, nextSelection)
        assert(#nextSelection == 1 and nextSelection[1] == photo)
        selected = nextSelection
    end
    function catalog:findPhotoByPath(path) return photos[path] end
    function catalog:withWriteAccessDo(_, work)
        writing = true
        work()
        writing = false
    end
    function catalog:addPhoto(path, leader, position)
        assert(writing and position == "below")
        assert(leader == anchor and photos[anchor.path] == anchor, "JPEG must remain the leader")
        assert(not photos[path], "The exposure must be removed before re-import")
        assert(path == expected[#added + 1], "Unexpected import sequence")
        photos[path] = { path = path, leader = leader }
        added[#added + 1] = path
        return photos[path]
    end

    run({
        LrApplication = { activeCatalog = function() return catalog end },
        LrDialogs = {
            confirm = function() return approve and "ok" or "cancel" end,
            message = function(title) message = title end,
        },
        LrSelection = {
            removeFromCatalog = function()
                assert(#selected == 1 and selected[1] ~= anchor, "Only remove the selected DNG")
                removed[#removed + 1] = selected[1].path
                photos[selected[1].path] = nil
                selected = {}
            end,
        },
        LrTasks = {
            startAsyncTask = function(work) work() end,
            yield = function() end,
        },
    })
    return { photos = photos, anchor = anchor, added = added, removed = removed, message = message }
end

return function(run)
    local complete = { "ridge-3.dng", "ridge-1.dng", "ridge-hdr.jpg", "ridge-2.dng" }
    local result = checkBracket(run, complete, true)
    assert(result.message == "Example bracket stacked.")
    assert(result.photos["ridge-hdr.jpg"] == result.anchor)
    assert(#result.removed == 3 and #result.added == 3)
    for index, path in ipairs(result.added) do
        assert(result.removed[index] == path and result.photos[path].leader == result.anchor)
    end

    local incomplete = checkBracket(run, { "ridge-hdr.jpg", "ridge-1.dng", "ridge-3.dng" }, true)
    assert(incomplete.message == "Select the four unstacked example photos.")
    assert(#incomplete.removed == 0 and #incomplete.added == 0)
    assert(incomplete.photos["ridge-1.dng"] and incomplete.photos["ridge-3.dng"])

    local canceled = checkBracket(run, complete, false)
    assert(#canceled.removed == 0 and #canceled.added == 0)
end
