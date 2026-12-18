return function(runEntry, mock)
    local function check(selectActive)
        local active = mock.createPhoto("active.jpg", { fileFormat = "JPG", rating = 0 })
        local other = mock.createPhoto("other.jpg", { fileFormat = "JPG", rating = 1 })
        local photos = { other, active }
        local env = mock.createEnvironment({
            photos = photos,
            selectedPhotos = selectActive and photos or {},
            targetPhoto = selectActive and active or nil,
            enforceWriteAccess = true,
        })
        runEntry(env)
        assert(active:getRawMetadata("rating") == (selectActive and 3 or 0),
            selectActive and "Active photo should get three stars" or "No selection should leave rating alone")
        assert(other:getRawMetadata("rating") == 1, "Other photo should keep its rating")
    end

    check(true)
    check(false)
end
