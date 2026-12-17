local LrApplication = import "LrApplication"
local LrDialogs = import "LrDialogs"
local LrSelection = import "LrSelection"
local LrTasks = import "LrTasks"

-- The example accepts a single unstacked bracket with explicit fixture names.
local function identifyBracket(photos)
    local anchor, members, paths = nil, {}, {}
    if #photos ~= 4 then
        return nil
    end
    for _, photo in ipairs(photos) do
        if photo:getRawMetadata("isInStackInFolder") then
            return nil
        end
        local path = photo:getRawMetadata("path")
        local name = path:match("([^/\\]+)$")
        if name == "ridge-hdr.jpg" and not anchor then
            anchor = photo
        else
            local index = tonumber(name and name:match("^ridge%-([1-3])%.dng$"))
            if not index or members[index] then
                return nil
            end
            members[index], paths[index] = photo, path
        end
    end
    if anchor and members[1] and members[2] and members[3] then
        return anchor, members, paths
    end
end

LrTasks.startAsyncTask(function()
    local catalog = LrApplication.activeCatalog()
    local anchor, members, paths = identifyBracket(catalog:getTargetPhotos())
    if not anchor then
        LrDialogs.message("Select the four unstacked example photos.")
        return
    end
    if LrDialogs.confirm("Stack the example bracket?",
        "This removes three DNGs from the catalog and adds them back below the JPEG.",
        "Stack", "Cancel") ~= "ok" then
        return
    end
    for i, member in ipairs(members) do
        catalog:setSelectedPhotos(member, { member })
        LrTasks.yield()
        local selected = catalog:getTargetPhotos()
        assert(#selected == 1 and selected[1] == member, "Could not select " .. paths[i])
        LrSelection.removeFromCatalog()
        LrTasks.yield()
        assert(not catalog:findPhotoByPath(paths[i]), "Photo was not removed: " .. paths[i])
        catalog:withWriteAccessDo("Stack example exposure", function()
            assert(catalog:addPhoto(paths[i], anchor, "below"), "Photo was not re-added: " .. paths[i])
        end)
    end
    LrDialogs.message("Example bracket stacked.")
end)
