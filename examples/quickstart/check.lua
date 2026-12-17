return function(runEntry, mock)
    local active = mock.createPhoto("active.jpg", { rating = 0 })
    local other = mock.createPhoto("other.jpg", { rating = 1 })
    local env = mock.createEnvironment({
        photos = { active, other },
        selectedPhotos = { active },
        targetPhoto = active,
    })

    runEntry(env)

    assert(active:getRawMetadata("rating") == 3, "Active photo should get three stars")
    assert(other:getRawMetadata("rating") == 1, "Other photo should keep its rating")
end
