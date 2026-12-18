local LrApplication = import "LrApplication"
local LrDialogs = import "LrDialogs"
local LrFileUtils = import "LrFileUtils"
local LrPathUtils = import "LrPathUtils"
local LrSelection = import "LrSelection"
local LrTasks = import "LrTasks"

local function samePhoto(first, second)
    return first ~= nil and second ~= nil
        and (first == second or (first.localIdentifier ~= nil and first.localIdentifier == second.localIdentifier))
end

local function validOriginal(catalog, photo, path, folder, allowStacked)
    return samePhoto(catalog:findPhotoByPath(path), photo)
        and LrPathUtils.parent(path) == folder
        and not photo:getRawMetadata("isVirtualCopy")
        and (allowStacked or not photo:getRawMetadata("isInStackInFolder"))
        and LrFileUtils.exists(path) == "file"
        and LrFileUtils.isReadable(path)
end

local function identifyBracket(catalog)
    local target = catalog:getTargetPhoto()
    if not target then return nil end
    local photos = catalog:getTargetPhotos()
    if #photos ~= 4 then return nil end

    local anchor, anchorPath, members, paths = nil, nil, {}, {}
    local folder = LrPathUtils.parent(target:getRawMetadata("path"))
    local hasTarget = false
    for _, photo in ipairs(photos) do
        hasTarget = hasTarget or samePhoto(photo, target)
        local path = photo:getRawMetadata("path")
        if not validOriginal(catalog, photo, path, folder, false) then return nil end
        local name = LrPathUtils.leafName(path)
        if name == "ridge-hdr.jpg" and photo:getRawMetadata("fileFormat") == "JPG" and not anchor then
            anchor, anchorPath = photo, path
        else
            local index = tonumber(name:match("^ridge%-([1-3])%.dng$"))
            if not index or members[index] or photo:getRawMetadata("fileFormat") ~= "DNG" then return nil end
            members[index], paths[index] = photo, path
        end
    end
    if hasTarget and anchor and members[1] and members[2] and members[3] then
        return anchor, anchorPath, members, paths, folder
    end
end

LrTasks.startAsyncTask(function()
    local catalog = LrApplication.activeCatalog()
    local anchor, anchorPath, members, paths, folder = identifyBracket(catalog)
    if not anchor then
        LrDialogs.message("Select the four unstacked originals in one folder with readable source files.")
        return
    end
    if LrDialogs.confirm("Stack the example bracket?",
        "This removes each DNG from the catalog and re-imports it below the JPEG. Re-import can lose catalog-only edits and metadata.",
        "Stack", "Cancel") ~= "ok" then
        return
    end

    local currentAnchor, _, currentMembers = identifyBracket(catalog)
    if not samePhoto(currentAnchor, anchor) then
        LrDialogs.message("Stacking stopped", "The selected bracket changed during confirmation.", "warning")
        return
    end
    for i, member in ipairs(members) do
        if not samePhoto(currentMembers[i], member) then
            LrDialogs.message("Stacking stopped", "The selected bracket changed during confirmation.", "warning")
            return
        end
    end

    for i, member in ipairs(members) do
        local path = paths[i]
        local removed = false
        local ok, failure = LrTasks.pcall(function()
            catalog:setSelectedPhotos(member, {})
            LrTasks.yield()
            local selected = catalog:getTargetPhotos()
            assert(samePhoto(catalog:getTargetPhoto(), member) and #selected == 1 and samePhoto(selected[1], member),
                "Could not select the requested photo")
            assert(validOriginal(catalog, anchor, anchorPath, folder, i > 1), "The JPEG leader changed")
            assert(validOriginal(catalog, member, path, folder, false), "The source photo changed or is unreadable")

            LrSelection.removeFromCatalog()
            for attempt = 1, 6 do
                LrTasks.yield()
                if not catalog:findPhotoByPath(path) then
                    removed = true
                    break
                end
                if attempt < 6 then LrTasks.sleep(0.5) end
            end
            assert(removed, "Removal could not be verified. Check the catalog before retrying.")

            local status = catalog:withWriteAccessDo("Stack example exposure", function()
                assert(samePhoto(catalog:findPhotoByPath(anchorPath), anchor), "The JPEG leader changed")
                assert(catalog:addPhoto(path, anchor, "below"), "Lightroom did not re-import the photo")
            end, { timeout = 30 })
            assert(status == "executed", "Catalog write did not execute")
            assert(catalog:findPhotoByPath(path), "Re-imported record is missing")
        end)
        if not ok then
            local message = path .. ": " .. tostring(failure)
            local checked, present = LrTasks.pcall(function() return catalog:findPhotoByPath(path) end)
            if removed or (checked and not present) then
                message = message .. "\nCheck this catalog record before retrying. Later photos were left in the catalog."
            elseif not checked then
                message = message .. "\nCatalog state could not be confirmed. Check the record before retrying."
            end
            LrDialogs.message("Stacking stopped", message, "warning")
            return
        end
    end

    LrDialogs.message("Example bracket stacked.")
end)
