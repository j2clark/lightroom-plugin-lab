local LrApplication = import "LrApplication"
local LrTasks = import "LrTasks"

LrTasks.startAsyncTask(function()
    local catalog = LrApplication.activeCatalog()
    local photo = catalog:getTargetPhoto()
    if not photo then
        return
    end

    catalog:withWriteAccessDo("Rate active photo", function()
        photo:setRawMetadata("rating", 3)
    end)
end)
