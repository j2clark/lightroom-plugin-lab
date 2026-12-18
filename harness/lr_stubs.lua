--[[
    Lightroom SDK Mock/Stub Library

    Shared simulation for offline Lightroom plugin tests.

    Features:
    - Supply selected SDK modules, including LrApplication, LrDialogs and LrTasks
    - Simulate catalog operations with state tracking
    - Support both dependency injection and global import() patterns
    - Inject test scenarios to control method behavior
    - Track operations for assertions
    - Simulate supported SDK constraints with synchronous callbacks

    SDK Constraints Enforced:
    - Catalog locking: nested writes fail, write inside read fails
    - pcall anti-pattern: simulate explicitly with LrTasks:simulatePcall()
    - Photo reference lifetime: optional strict mode invalidates refs outside callbacks

    Usage Patterns:

    1. Dependency Injection (for modules that accept deps in init()):
        local LrMock = dofile(pathToMock)
        local env = LrMock.createEnvironment({
            files = { "/path/to/file.dng" },
            photos = { LrMock.createPhoto("/path/to/photo.jpg") },
        })
        MyModule.init(env)

    2. Global Import Pattern (for modules using import()):
        local LrMock = dofile(pathToMock)
        LrMock.setupGlobals({
            pluginPath = "/path/to/plugin",
            pluginId = "com.example.plugin",
        })
        local MyModule = dofile("/path/to/MyModule.lua")
        LrMock.teardownGlobals()

    3. Strict Reference Mode (catch reference lifetime issues):
        local env = LrMock.createEnvironment({ strictReferenceMode = true })
        -- Photos obtained inside withReadAccessDo become invalid outside
]]

local LrMock = {}

local function copyTable(value)
    local copy = {}
    for key, item in pairs(value) do
        copy[key] = item
    end
    return copy
end

local function removeValue(values, value)
    for i, item in ipairs(values) do
        if item == value then
            table.remove(values, i)
            return true
        end
    end
    return false
end

local function beforeMutation(catalog, operation, ...)
    if catalog then
        if catalog._enforceWriteAccess then
            assert(catalog._writeLockHeld and catalog._tasks
                and catalog._writeOwner == catalog._tasks:currentTask(),
                operation .. " requires catalog write access in the current task")
        end
        for i = 1, select("#", ...) do
            catalog:_remember(select(i, ...))
        end
    end
end

local function assertTask(catalog, operation, always)
    if catalog and catalog._enforceWriteAccess and (always or catalog._checkingPlugin) then
        assert(catalog._tasks and catalog._tasks:isRunning(), operation .. " requires an active LrTasks task")
    end
end

local function photoEqual(first, second)
    return first._valid and second._valid
        and rawequal(first._source or first, second._source or second)
end

local function assertReference(photo)
    if photo and photo._source then
        assert(photo._valid and photo._accessToken == photo._catalog._currentAccessToken,
            "Photo reference is no longer valid")
    end
end

--------------------------------------------------------------------------------
-- Path Utilities
--------------------------------------------------------------------------------

-- Cross-platform temp file creation
local scratchDirectory
local tempFileCounter = 0

local function allocateScratchDirectory()
    local sep = package.config:sub(1, 1)
    local tempDir = os.getenv("TEMP") or os.getenv("TMP") or "/tmp"
    for _ = 1, 10 do
        local temporaryName = assert(os.tmpname())
        if sep == "/" then assert(os.remove(temporaryName)) end
        local name = temporaryName:match("[^/\\]+$"):gsub("%.$", "")
        local directory = tempDir .. sep .. "lrmock_" .. name
        if sep == "\\" then
            assert(not directory:find('[%%!"\r\n]'), "Unsupported Windows temporary directory")
        end
        local command
        if sep == "\\" then
            command = 'mkdir "' .. directory .. '" >nul 2>&1'
        else
            command = "mkdir -m 700 -- '" .. directory:gsub("'", "'\\''") .. "' 2>/dev/null"
        end
        if os.execute(command) == 0 then return directory end
    end
    error("Could not allocate a unique mock scratch directory")
end

function LrMock.getTempFilePath(extension)
    extension = extension or ".tmp"
    assert(extension:match("^%.[%w_-]+$"), "Expected a temporary file extension")
    scratchDirectory = scratchDirectory or allocateScratchDirectory()
    tempFileCounter = tempFileCounter + 1
    return scratchDirectory .. package.config:sub(1, 1) .. tostring(tempFileCounter) .. extension
end

-- Create a temp file with content and return the path
-- This is a convenience wrapper that creates, writes, and returns the path
function LrMock.createTempFile(content, extension)
    local path = LrMock.getTempFilePath(extension)
    local existing = io.open(path, "rb")
    if existing then
        existing:close()
        error("Temporary file already exists: " .. path)
    end
    local f = assert(io.open(path, "wb"))
    local written, writeError = f:write(content or "")
    local closed, closeError = f:close()
    if not written or not closed then
        os.remove(path)
        error(writeError or closeError)
    end
    return path
end

function LrMock.normalizePath(path)
    if not path then return nil end
    return path:gsub("/", "\\")
end

function LrMock.toForwardSlash(path)
    if not path then return nil end
    return path:gsub("\\", "/")
end

function LrMock.pathsEqual(path1, path2)
    if not path1 or not path2 then return false end
    return LrMock.toForwardSlash(path1) == LrMock.toForwardSlash(path2)
end

--------------------------------------------------------------------------------
-- Stack Burial Detection
--
-- In Lightroom, when a stack is collapsed, only the stack leader (position 1)
-- is visible and selectable. All other photos in the stack are "buried" and
-- cannot be selected or removed from the catalog via the UI or SDK.
-- This simulates that real Lightroom behavior.
--------------------------------------------------------------------------------

--- Check if a photo is buried (in a collapsed stack, not the leader)
-- @param photo The photo object to check
-- @return boolean True if the photo is buried and cannot be selected/removed
function LrMock.isPhotoBuried(photo)
    if not photo then return false end
    local isInStack = photo._isInStack
    local isCollapsed = photo._stackIsCollapsed
    local position = photo._stackPosition or 1
    -- Buried = in a stack AND collapsed AND not the leader (position > 1)
    return isInStack and isCollapsed and position > 1
end

--- Assert that a photo is buried (for test assertions)
-- @param photo The photo object to check
-- @param message Optional assertion message
function LrMock.assertPhotoBuried(photo, message)
    if not LrMock.isPhotoBuried(photo) then
        local msg = message or "Expected photo to be buried in collapsed stack"
        local details = string.format(
            " (isInStack=%s, isCollapsed=%s, position=%s)",
            tostring(photo._isInStack),
            tostring(photo._stackIsCollapsed),
            tostring(photo._stackPosition or 1)
        )
        error(msg .. details)
    end
end

--- Assert that a photo is NOT buried (for test assertions)
-- @param photo The photo object to check
-- @param message Optional assertion message
function LrMock.assertPhotoNotBuried(photo, message)
    if LrMock.isPhotoBuried(photo) then
        local msg = message or "Expected photo to NOT be buried"
        error(msg)
    end
end

--- Create a stack of photos for testing
-- @param paths Array of file paths (first is stack leader)
-- @param opts Options: collapsed (default true), catalogRef
-- @return Array of photo objects representing the stack
function LrMock.createStack(paths, opts)
    opts = opts or {}
    local collapsed = (opts.collapsed ~= false)  -- Default true
    local catalogRef = opts.catalogRef

    local photos = {}
    local leader = nil

    for i, path in ipairs(paths) do
        local photo = LrMock.createPhoto(path, {
            isInStack = true,
            stackPosition = i,
            stackIsCollapsed = collapsed,
        }, catalogRef)

        if i == 1 then
            leader = photo
        end
        photo._stackLeader = leader

        table.insert(photos, photo)
    end

    -- Set stack members on all photos
    for _, photo in ipairs(photos) do
        photo._stackMembers = photos
    end

    return photos
end

--------------------------------------------------------------------------------
-- LrKeyword
--------------------------------------------------------------------------------

function LrMock.createKeyword(name, opts)
    opts = opts or {}
    return {
        _name = name,
        _synonyms = opts.synonyms or {},
        _photos = opts.photos or {},  -- Photos tagged with this keyword
        getName = function(self) return self._name end,
        getSynonyms = function(self) return self._synonyms end,
        getPhotos = function(self)
            assertTask(self._catalog, "getPhotos")
            local photos = {}
            for _, photo in ipairs(self._photos) do
                local catalog = photo._catalog
                assertTask(catalog, "getPhotos")
                if not (catalog and catalog._pendingPhotos and catalog._pendingPhotos[photo]) then
                    photos[#photos + 1] = catalog and catalog:_trackPhoto(photo) or photo
                end
            end
            return photos
        end,
    }
end

--------------------------------------------------------------------------------
-- LrPhoto (with reference lifetime tracking for strict mode)
--------------------------------------------------------------------------------

local nextPhotoIdentifier = 0
function LrMock.createPhoto(path, opts, catalogRef)
    opts = opts or {}
    nextPhotoIdentifier = nextPhotoIdentifier + 1

    -- Internal metadata storage (also exposed via _metadata for compatibility)
    local metadata = {
        path = path,
        fileFormat = opts.fileFormat or "DNG",
        isInStackInFolder = opts.isInStack or false,
        stackPositionInFolder = opts.stackPosition or 1,
        stackInFolderMembers = opts.stackMembers or nil,
        stackInFolderIsCollapsed = opts.stackIsCollapsed or false,
        topOfStackInFolderContainingPhoto = opts.stackLeader or nil,
        colorNameForLabel = opts.colorLabel or nil,
        pickStatus = opts.pickStatus or 0,
        rating = opts.rating or 0,
    }

    local photo = {
        localIdentifier = nextPhotoIdentifier,
        _path = path,
        _fileFormat = opts.fileFormat or "DNG",
        _isVirtualCopy = opts.isVirtualCopy or false,
        _cameraModel = opts.cameraModel or "Canon EOS R5",
        _cameraMake = opts.cameraMake or "Canon",
        _isInStack = opts.isInStack or false,
        _stackPosition = opts.stackPosition or 1,
        _stackMembers = opts.stackMembers or nil,
        _stackIsCollapsed = opts.stackIsCollapsed or false,
        _stackLeader = opts.stackLeader or nil,
        _colorLabel = opts.colorLabel or nil,
        _pickStatus = opts.pickStatus or 0,
        _rating = opts.rating or 0,
        _dateTimeOriginal = opts.dateTimeOriginal or nil,
        _keywords = copyTable(opts.keywords or {}),
        _removedKeywords = {},  -- Tracks keywords removed via removeKeyword for test assertions
        _pluginProperties = {},
        _propertiesByPlugin = {},
        _writtenPropertyKeys = {},
        _metadataChanges = {},
        _metadata = metadata,  -- Exposed for test assertions
        -- Reference lifetime tracking (for strict mode)
        _catalog = catalogRef,
        _valid = true,
        _accessToken = nil,
    }

    -- Helper to check if reference is still valid (for strict mode)
    local function assertValid(self, operation)
        assertTask(self._catalog, operation)
        if self._catalog and self._catalog._strictReferenceMode then
            if not self._valid then
                error("LrPhoto:" .. operation .. ": photo reference is no longer valid. " ..
                      "Photo objects obtained inside withReadAccessDo/withWriteAccessDo " ..
                      "may become invalid outside the callback. Extract primitives inside.")
            end
            if self._accessToken and self._accessToken ~= self._catalog._currentAccessToken then
                error("LrPhoto:" .. operation .. ": photo reference from different access block. " ..
                      "Do not hold LrPhoto references across catalog access calls.")
            end
        end
    end

    function photo:getRawMetadata(key)
        assertValid(self, "getRawMetadata")
        local pending = self._catalog and self._catalog._pendingPhotos
        if self._stackMembers and pending and not pending[self._source or self]
            and type(key) == "string" and key:lower():find("stack", 1, true) then
            local visible = {}
            local position = 1
            for _, member in ipairs(self._stackMembers) do
                if not pending[member] then
                    visible[#visible + 1] = self._catalog:_trackPhoto(member)
                    if member == self then position = #visible end
                end
            end
            if #visible < #self._stackMembers then
                local stacked = #visible > 1
                if key == "isInStackInFolder" then return stacked end
                if key == "stackPositionInFolder" then return position end
                if key == "stackInFolderMembers" then return stacked and visible or nil end
                if key == "countStackInFolderMembers" then return stacked and #visible or 0 end
                if key == "stackInFolderIsCollapsed" then return stacked and self._stackIsCollapsed end
                if key == "topOfStackInFolderContainingPhoto" then return stacked and visible[1] or nil end
            end
        end
        if key == "path" then return self._path end
        if key == "fileFormat" then return self._fileFormat end
        if key == "isVirtualCopy" then return self._isVirtualCopy end
        if key == "isInStackInFolder" then return self._isInStack end
        if key == "stackPositionInFolder" then return self._stackPosition end
        if key == "stackInFolderMembers" or key == "countStackInFolderMembers" then
            if key == "countStackInFolderMembers" and not self._stackMembers then return 0 end
            if not self._stackMembers then return nil end
            local members = {}
            local pending = self._catalog and self._catalog._pendingPhotos
            for _, member in ipairs(self._stackMembers) do
                if not (pending and pending[member]) then
                    members[#members + 1] = self._catalog and self._catalog:_trackPhoto(member) or member
                end
            end
            if key == "countStackInFolderMembers" then return #members end
            return members
        end
        if key == "stackInFolderIsCollapsed" then return self._stackIsCollapsed end
        if key == "topOfStackInFolderContainingPhoto" then
            return self._catalog and self._catalog:_trackPhoto(self._stackLeader) or self._stackLeader
        end
        if key == "colorNameForLabel" then return self._colorLabel end
        if key == "pickStatus" then return self._pickStatus end
        if key == "rating" then return self._rating end
        if key == "dateTimeOriginal" then return self._dateTimeOriginal end
        if key == "keywords" then
            local keywords = {}
            local pending = self._catalog and self._catalog._pendingKeywords
            for _, keyword in ipairs(self._keywords or {}) do
                if not (pending and pending[keyword]) then keywords[#keywords + 1] = keyword end
            end
            return keywords
        end
        return nil
    end

    function photo:getFormattedMetadata(key)
        assertValid(self, "getFormattedMetadata")
        if key == "cameraModel" then return self._cameraModel end
        if key == "cameraMake" then return self._cameraMake end
        return nil
    end

    function photo:setRawMetadata(key, value)
        assertValid(self, "setRawMetadata")
        assert(key == "rating" or key == "pickStatus" or key == "colorNameForLabel",
            "Read-only or unsupported mock metadata field: " .. tostring(key))
        beforeMutation(self._catalog, "setRawMetadata", self._source or self, self._metadata, self._metadataChanges)
        table.insert(self._metadataChanges, { key = key, value = value })
        -- Update both internal fields and _metadata table
        if key == "colorNameForLabel" then
            self._colorLabel = value
            self._metadata.colorNameForLabel = value
        end
        if key == "pickStatus" then
            self._pickStatus = value
            self._metadata.pickStatus = value
        end
        if key == "rating" then
            self._rating = value
            self._metadata.rating = value
        end
    end

    function photo:setPropertyForPlugin(plugin, key, value)
        assertValid(self, "setPropertyForPlugin")
        local id = type(plugin) == "table" and (plugin.id or plugin) or plugin or false
        local properties = self._propertiesByPlugin[id] or {}
        beforeMutation(self._catalog, "setPropertyForPlugin", self._propertiesByPlugin,
            properties, self._pluginProperties, self._writtenPropertyKeys)
        self._propertiesByPlugin[id] = properties
        properties[key] = value
        -- Keep the last-written value available to existing fixture assertions.
        self._pluginProperties[key] = value
        self._writtenPropertyKeys[key] = true
    end

    function photo:getPropertyForPlugin(plugin, key)
        assertValid(self, "getPropertyForPlugin")
        local id = type(plugin) == "table" and (plugin.id or plugin) or plugin or false
        local properties = self._propertiesByPlugin[id]
        if not self._writtenPropertyKeys[key] then return self._pluginProperties[key] end
        if properties then return properties[key] end
    end

    function photo:addKeyword(keyword)
        assertValid(self, "addKeyword")
        beforeMutation(self._catalog, "addKeyword", self._keywords, keyword._photos, keyword)
        if self._catalog then keyword._catalog = self._catalog end
        for _, existing in ipairs(self._keywords) do
            if existing == keyword then return end
        end
        table.insert(self._keywords, keyword)
        if keyword._photos then table.insert(keyword._photos, self._source or self) end
    end

    function photo:removeKeyword(keyword)
        assertValid(self, "removeKeyword")
        beforeMutation(self._catalog, "removeKeyword", self._keywords, self._removedKeywords, keyword._photos)
        for i, kw in ipairs(self._keywords) do
            if kw == keyword then
                -- Track what was removed for test assertions
                local name = keyword.getName and keyword:getName() or keyword._name or tostring(keyword)
                table.insert(self._removedKeywords, name)
                table.remove(self._keywords, i)
                if keyword._photos then removeValue(keyword._photos, self._source or self) end
                break
            end
        end
    end

    -- Test helper
    function photo:_getKeywords()
        return self._keywords
    end

    function photo:_invalidate()
        self._valid = false
    end

    function photo:_isValid()
        return self._valid
    end

    for _, keyword in ipairs(photo._keywords) do
        if keyword._photos then table.insert(keyword._photos, photo) end
    end
    return setmetatable(photo, { __eq = photoEqual })
end

--------------------------------------------------------------------------------
-- LrCatalog (with SDK constraint enforcement)
--------------------------------------------------------------------------------

function LrMock.createCatalog(opts)
    opts = opts or {}

    local catalog = {
        _photos = {},
        _photosByPath = {},
        _selectedPhotos = {},
        _targetPhoto = nil,
        _filmstripPhotos = opts.filmstripPhotos and copyTable(opts.filmstripPhotos),
        _keywords = opts.keywords or {},
        _operations = {},
        _addedPhotos = {},
        _removedPhotos = {},
        _writeAccessCalls = {},
        -- SDK Constraint Enforcement State
        _writeLockHeld = false,
        _readLockCount = 0,
        _insidePcall = false,
        _strictReferenceMode = opts.strictReferenceMode or false,
        _enforceWriteAccess = opts.enforceWriteAccess or false,
        _fileExists = opts.fileExists,
        _currentAccessToken = 0,
        _activeReferences = {},
        -- Error simulation for testing
        _addPhotoErrors = opts.addPhotoErrors or {},  -- path -> error message
    }

    function catalog:_remember(values)
        local undo = self._undo
        if values and undo and not undo[values] then
            undo[values] = copyTable(values)
        end
    end

    local function setStack(members, collapsed)
        local stacked = #members > 1
        for i, photo in ipairs(members) do
            catalog:_remember(photo)
            catalog:_remember(photo._metadata)
            photo._isInStack = stacked
            photo._stackPosition = i
            photo._stackMembers = stacked and members or nil
            photo._stackLeader = stacked and members[1] or nil
            photo._stackIsCollapsed = stacked and collapsed or false
            photo._metadata.isInStackInFolder = photo._isInStack
            photo._metadata.stackPositionInFolder = photo._stackPosition
            photo._metadata.stackInFolderMembers = photo._stackMembers
            photo._metadata.topOfStackInFolderContainingPhoto = photo._stackLeader
            photo._metadata.stackInFolderIsCollapsed = photo._stackIsCollapsed
        end
    end

    -- Helper to check pcall anti-pattern
    local function checkPcallAntiPattern(self, operation)
        if self._insidePcall then
            error("LrCatalog:" .. operation .. ": cannot be called from inside pcall(). " ..
                  "Catalog access operations may need to yield (wait) for the lock, " ..
                  "but Lua coroutines cannot yield from inside pcall(). " ..
                  "Use LrTasks.pcall() instead, or restructure to avoid pcall around catalog access.")
        end
    end

    function catalog:_trackPhoto(photo)
        if photo and self._strictReferenceMode and self._currentAccessToken > 0 then
            local reference = self._activeReferences[photo]
            if not reference then
                reference = setmetatable({ _source = photo, _valid = true, _accessToken = self._currentAccessToken }, {
                    __index = photo,
                    __newindex = photo,
                    __eq = photoEqual,
                })
                self._activeReferences[photo] = reference
            end
            return reference
        end
        return photo
    end

    function catalog:findPhotoByPath(path)
        assertTask(self, "findPhotoByPath")
        local photo = self._photosByPath[LrMock.toForwardSlash(path)]

        if photo and self._pendingPhotos and self._pendingPhotos[photo] then return nil end
        return self:_trackPhoto(photo)
    end

    function catalog:getTargetPhoto()
        assertTask(self, "getTargetPhoto")
        local photo = self._selectedPhotos[1]
        for _, selected in ipairs(self._selectedPhotos) do
            if selected == self._targetPhoto then
                photo = selected
                break
            end
        end
        return self:_trackPhoto(photo or self._targetPhoto)
    end

    local function visiblePhotos(self)
        local visible = {}
        for _, photo in ipairs(self._filmstripPhotos or self._photos) do
            if self._photosByPath[LrMock.toForwardSlash(photo._path)] == photo
                and not (self._pendingPhotos and self._pendingPhotos[photo])
                and not LrMock.isPhotoBuried(photo) then
                table.insert(visible, photo)
            end
        end
        return visible
    end

    function catalog:getTargetPhotos()
        assertTask(self, "getTargetPhotos")
        local photos
        if #self._selectedPhotos > 0 then
            photos = self._selectedPhotos
        else
            photos = visiblePhotos(self)
        end

        local targets = {}
        for i, photo in ipairs(photos) do targets[i] = self:_trackPhoto(photo) end
        return targets
    end

    function catalog:getMultipleSelectedOrAllPhotos()
        assertTask(self, "getMultipleSelectedOrAllPhotos")
        if #self._selectedPhotos > 1 then return self:getTargetPhotos() end
        local photos = visiblePhotos(self)
        for i, photo in ipairs(photos) do photos[i] = self:_trackPhoto(photo) end
        return photos
    end

    function catalog:getAllPhotos()
        assertTask(self, "getAllPhotos")
        local photos = {}
        for _, photo in ipairs(self._photos) do
            if not (self._pendingPhotos and self._pendingPhotos[photo]) then
                table.insert(photos, self:_trackPhoto(photo))
            end
        end

        return photos
    end

    local function selectPhotos(self, primary, additional)
        local allPhotos = copyTable(additional or {})
        assertReference(primary)
        primary = primary and (primary._source or primary)
        local seen = {}
        for i, photo in ipairs(allPhotos) do
            assertReference(photo)
            allPhotos[i] = photo._source or photo
            seen[allPhotos[i]] = true
        end
        if primary and not seen[primary] then table.insert(allPhotos, 1, primary) end
        local filteredPhotos = {}
        local buriedCount = 0

        seen = {}
        for _, photo in ipairs(allPhotos) do
            if LrMock.isPhotoBuried(photo) then
                buriedCount = buriedCount + 1
            elseif not seen[photo] and not (self._pendingPhotos and self._pendingPhotos[photo])
                and self._photosByPath[LrMock.toForwardSlash(photo._path)] == photo then
                table.insert(filteredPhotos, photo)
                seen[photo] = true
            end
        end

        return seen[primary] and primary or filteredPhotos[1], filteredPhotos, buriedCount, #allPhotos
    end

    function catalog:setSelectedPhotos(primary, all)
        assertTask(self, "setSelectedPhotos")
        local actualPrimary, filteredPhotos, buriedCount, requestedCount = selectPhotos(self, primary, all)
        self._targetPhoto = actualPrimary
        self._selectedPhotos = filteredPhotos

        table.insert(self._operations, {
            type = "setSelectedPhotos",
            requestedPrimary = primary,
            actualPrimary = actualPrimary,
            requestedCount = requestedCount,
            count = #filteredPhotos,
            buriedCount = buriedCount,
        })
    end

    function catalog:addPhoto(path, stackLeader, position)
        beforeMutation(self, "addPhoto", self._photos, self._photosByPath, self._addedPhotos, self._operations)
        local normalizedPath = LrMock.normalizePath(path)

        -- Check for simulated errors (like Lightroom's "could not be read" error)
        local errorMsg = self._addPhotoErrors[normalizedPath]
            or self._addPhotoErrors[LrMock.toForwardSlash(path)]
            or self._addPhotoErrors[path]
        if errorMsg then
            error(errorMsg)
        end
        assert(not self._photosByPath[LrMock.toForwardSlash(path)], "Photo already in catalog: " .. path)
        if self._fileExists then
            assert(self._fileExists(path) == "file", "Photo file does not exist: " .. path)
        end
        assertReference(stackLeader)
        stackLeader = stackLeader and (stackLeader._source or stackLeader)
        if stackLeader then
            assert(self._photosByPath[LrMock.toForwardSlash(stackLeader._path)] == stackLeader
                and not (self._pendingPhotos and self._pendingPhotos[stackLeader]),
                "Stack leader must be an existing catalog record")
        end

        local newPhoto = LrMock.createPhoto(path, {
            isInStack = stackLeader ~= nil,
        }, self)  -- Pass catalog ref for strict mode

        table.insert(self._photos, newPhoto)
        self._photosByPath[LrMock.toForwardSlash(path)] = newPhoto

        table.insert(self._addedPhotos, {
            path = normalizedPath,
            stackLeader = stackLeader,
            position = position,
        })
        table.insert(self._operations, {
            type = "addPhoto",
            path = normalizedPath,
            inWriteAccess = self._writeLockHeld,
            stackLeader = stackLeader and stackLeader._path,
            position = position,
        })

        if self._pendingPhotos then self._pendingPhotos[newPhoto] = true end
        if stackLeader then
            local members = copyTable(stackLeader._stackMembers or { stackLeader })
            if position == "above" then
                table.insert(members, 1, newPhoto)
            else
                table.insert(members, newPhoto)
            end
            setStack(members, stackLeader._stackIsCollapsed)
        end
        return self:_trackPhoto(newPhoto)
    end

    function catalog:removePhoto(photo)
        assertReference(photo)
        photo = photo._source or photo
        local fwdPath = LrMock.toForwardSlash(photo._path)
        if self._photosByPath[fwdPath] ~= photo then return false end
        self:_remember(self)
        self:_remember(self._photos)
        self:_remember(self._photosByPath)
        self:_remember(self._operations)
        self:_remember(self._removedPhotos)
        self:_remember(self._filmstripPhotos)
        self:_remember(self._selectedPhotos)
        removeValue(self._photos, photo)
        if self._filmstripPhotos then removeValue(self._filmstripPhotos, photo) end
        removeValue(self._selectedPhotos, photo)
        if self._targetPhoto == photo then self._targetPhoto = self._selectedPhotos[1] end
        if photo._stackMembers then
            local remaining = copyTable(photo._stackMembers)
            removeValue(remaining, photo)
            setStack(remaining, photo._stackIsCollapsed)
            setStack({ photo }, false)
        end
        for _, keyword in ipairs(photo._keywords) do
            if keyword._photos then
                self:_remember(keyword._photos)
                removeValue(keyword._photos, photo)
            end
        end
        self._photosByPath[fwdPath] = nil

        table.insert(self._removedPhotos, photo._path)
        table.insert(self._operations, { type = "removePhoto", path = photo._path })
        return true
    end

    function catalog:withReadAccessDo(fn)
        assertTask(self, "withReadAccessDo")
        -- Check pcall anti-pattern
        checkPcallAntiPattern(self, "withReadAccessDo")

        -- Check for write lock (read blocked during write from different context)
        if self._writeLockHeld then
            error("LrCatalog:withReadAccessDo: blocked by write access")
        end

        self._readLockCount = self._readLockCount + 1

        -- Track access token for reference lifetime
        local previousToken = self._currentAccessToken
        local previousReferences = self._activeReferences
        self._currentAccessToken = self._currentAccessToken + 1
        self._activeReferences = {}

        local success, err = pcall(fn)

        -- In strict mode, invalidate references obtained during this access block
        if self._strictReferenceMode then
            for _, ref in pairs(self._activeReferences) do
                ref:_invalidate()
            end
        end
        self._activeReferences = previousReferences
        self._currentAccessToken = previousToken

        self._readLockCount = self._readLockCount - 1

        if not success then
            error(err)
        end
    end

    function catalog:withWriteAccessDo(name, fn, callbackOpts)
        -- Check pcall anti-pattern
        checkPcallAntiPattern(self, "withWriteAccessDo")
        if self._enforceWriteAccess then
            assert(self._tasks and self._tasks:isRunning(), "Catalog write requires an active LrTasks task")
        end

        -- Write blocked if another write is in progress
        if self._writeLockHeld then
            error("LrCatalog:withWriteAccessDo: could not execute action '" ..
                  name .. "'. It was blocked by another write access call, " ..
                  "and no timeout parameters were provided.")
        end

        -- Write blocked if reads are in progress
        if self._readLockCount > 0 then
            error("LrCatalog:withWriteAccessDo: blocked by read access. " ..
                  "Cannot acquire write lock while read access is held.")
        end

        table.insert(self._writeAccessCalls, { name = name, opts = callbackOpts })
        self._writeLockHeld = true
        self._writeOwner = self._tasks and self._tasks:currentTask()
        local undo = {}
        self._undo = undo
        self._pendingPhotos = self._enforceWriteAccess and {} or nil
        self._pendingKeywords = self._enforceWriteAccess and {} or nil

        -- Track access token for reference lifetime
        local previousToken = self._currentAccessToken
        self._currentAccessToken = self._currentAccessToken + 1
        self._activeReferences = {}

        local success, err = pcall(LrMock._callWithContext, name, fn)

        -- In strict mode, invalidate references obtained during this access block
        if self._strictReferenceMode then
            for _, ref in pairs(self._activeReferences) do
                ref:_invalidate()
            end
        end
        self._activeReferences = {}
        self._currentAccessToken = previousToken

        self._writeLockHeld = false
        self._writeOwner = nil

        if not success then
            for values, snapshot in pairs(undo) do
                for key in pairs(values) do values[key] = nil end
                for key, value in pairs(snapshot) do values[key] = value end
            end
        end
        self._undo = nil
        self._pendingPhotos = nil
        self._pendingKeywords = nil
        self._activeReferences = {}
        self._currentAccessToken = previousToken
        self._writeLockHeld = false
        self._writeOwner = nil
        if not success then error(err, 0) end
        return "executed"
    end

    function catalog:withProlongedWriteAccessDo(opts, timeoutOpts)
        local status = self:withWriteAccessDo(opts.title or "Prolonged write", function(context)
            self._writeAccessCalls[#self._writeAccessCalls].prolonged = true
            local progress = LrMock.createLrProgressScope({ title = opts.title })
            if opts.func then opts.func(context, progress) end
        end, timeoutOpts)
        if timeoutOpts then return true, status end
        return true
    end

    function catalog:getKeywords()
        assertTask(self, "getKeywords")
        local keywords = {}
        for _, keyword in ipairs(self._keywords) do
            if not (self._pendingKeywords and self._pendingKeywords[keyword]) then
                keywords[#keywords + 1] = keyword
            end
        end
        return keywords
    end

    function catalog:createKeyword(name, synonyms, includeOnExport, parent, returnExisting)
        beforeMutation(self, "createKeyword", self._keywords)
        local keyword = LrMock.createKeyword(name, { synonyms = synonyms })
        keyword._catalog = self
        table.insert(self._keywords, keyword)
        if self._pendingKeywords then self._pendingKeywords[keyword] = true end
        return keyword
    end

    -- Test helpers
    function catalog:_setPhotos(photos)
        self._photos = copyTable(photos)
        self._photosByPath = {}
        for _, photo in ipairs(photos) do
            local fwdPath = LrMock.toForwardSlash(photo._path)
            assert(not self._photosByPath[fwdPath], "Duplicate catalog path: " .. photo._path)
            photo._catalog = self
            for _, keyword in ipairs(photo._keywords or {}) do keyword._catalog = self end
            self._photosByPath[fwdPath] = photo
        end
    end

    function catalog:_getKeywords()
        return self._keywords
    end

    -- SDK Constraint Control Methods

    --[[
        Enable/disable strict reference mode.
        When enabled, LrPhoto references obtained during withReadAccessDo/withWriteAccessDo
        will be invalidated after the callback completes. This catches code that holds
        photo references across access blocks.
    ]]
    function catalog:setStrictReferenceMode(enabled)
        self._strictReferenceMode = enabled
    end

    --[[
        Check if write lock is currently held.
    ]]
    function catalog:isWriteLockHeld()
        return self._writeLockHeld
    end

    --[[
        Check if read lock is currently held.
    ]]
    function catalog:isReadLockHeld()
        return self._readLockCount > 0
    end

    --[[
        Set whether we're currently inside a pcall.
        Used by LrTasks:simulatePcall() to test pcall anti-pattern.
    ]]
    function catalog:_setInsidePcall(inside)
        self._insidePcall = inside
    end

    function catalog:_isInsidePcall()
        return self._insidePcall
    end

    catalog:_setPhotos(opts.photos or {})
    for _, keyword in ipairs(catalog._keywords) do keyword._catalog = catalog end
    catalog._targetPhoto, catalog._selectedPhotos = selectPhotos(catalog, opts.targetPhoto, opts.selectedPhotos)
    return catalog
end

--------------------------------------------------------------------------------
-- LrFileUtils
--------------------------------------------------------------------------------

function LrMock.createLrFileUtils(existingFiles)
    existingFiles = existingFiles or {}

    local normalizedFiles = {}
    for path, exists in pairs(existingFiles) do
        if exists then
            normalizedFiles[LrMock.normalizePath(path)] = true
        end
    end

    local fileUtils = {
        _files = normalizedFiles,
        _operations = {},
    }

    function fileUtils.exists(path)
        local normalized = LrMock.normalizePath(path)
        if normalizedFiles[normalized] then
            return "file"
        end
        local prefix = normalized:gsub("\\+$", "") .. "\\"
        for filepath in pairs(normalizedFiles) do
            if filepath:sub(1, #prefix) == prefix then return "directory" end
        end

        return false
    end

    function fileUtils.delete(path)
        if fileUtils.exists(path) == "directory" then
            return false, "Deleting simulated directories is unsupported"
        end
        normalizedFiles[LrMock.normalizePath(path)] = nil
        return true
    end

    function fileUtils.move(src, dst)
        return true
    end

    function fileUtils.createAllDirectories(path)
        return true
    end

    function fileUtils.isReadable(path)
        return fileUtils.exists(path) ~= false
    end

    function fileUtils.isWritable(path)
        return true
    end

    -- Iterator function for directory entries
    function fileUtils.directoryEntries(path)
        -- Normalize the path (converts to backslashes on Windows)
        local normalizedPath = LrMock.normalizePath(path)
        if not normalizedPath:match("[/\\]$") then
            normalizedPath = normalizedPath .. "\\"  -- Use backslash since normalizePath uses backslashes
        end

        -- Collect files in this directory (deduplicated by normalized path)
        local seenFiles = {}  -- Track normalized paths we've already added
        local files = {}
        for filepath in pairs(normalizedFiles) do
            if filepath:sub(1, #normalizedPath) == normalizedPath then
                local leaf = filepath:sub(#normalizedPath + 1):match("^[^\\]+")
                local entry = leaf and normalizedPath .. leaf
                if entry and not seenFiles[entry] then
                    seenFiles[entry] = true
                    table.insert(files, entry)
                end
            end
        end
        table.sort(files)

        -- Return iterator function
        local i = 0
        return function()
            i = i + 1
            return files[i]
        end
    end

    return fileUtils
end

--------------------------------------------------------------------------------
-- LrPathUtils
--------------------------------------------------------------------------------

function LrMock.createLrPathUtils()
    return {
        parent = function(path)
            return path:match("^(.+)[/\\][^/\\]+$") or ""
        end,

        child = function(parent, name)
            if parent == "" then return name end
            if parent:sub(-1) == "/" or parent:sub(-1) == "\\" then
                return parent .. name
            end
            return parent .. "/" .. name
        end,

        leafName = function(path)
            return path:match("([^/\\]+)$") or path
        end,

        extension = function(path)
            return path:match("%.([^./\\]+)$")
        end,

        removeExtension = function(path)
            return path:match("(.+)%.[^./\\]+$") or path
        end,

        getStandardFilePath = function(name)
            if name == "temp" then return "/tmp" end
            if name == "home" then return "/home/user" end
            return "/standard/" .. name
        end,
    }
end

--------------------------------------------------------------------------------
-- LrTasks (with pcall anti-pattern simulation)
--------------------------------------------------------------------------------

function LrMock.createLrTasks(catalogRef)
    local tasks = {
        _catalog = catalogRef,
        _executedCommands = {},
        _executeExitCode = 0,
    }

    local stopped = {}
    local currentTask
    function tasks.startAsyncTask(fn)
        assert(type(fn) == "function", "startAsyncTask requires a function")
        local parent = currentTask
        local task = { sleeps = 0, root = parent and parent.root }
        task.root = task.root or task
        currentTask = task
        local success, err = pcall(fn)
        currentTask = parent
        if not success and err ~= stopped then error(err, 0) end
        if task.root.incomplete then
            tasks._incomplete = true
            return false, "Simulated task reached its sleep limit"
        end
        return true
    end

    function tasks.yield()
        assertTask(tasks._catalog, "LrTasks.yield")
        if currentTask and currentTask.root.incomplete then error(stopped, 0) end
    end

    function tasks:isRunning()
        return currentTask ~= nil
    end

    function tasks:currentTask()
        return currentTask
    end

    function tasks.sleep(seconds)
        assertTask(tasks._catalog, "LrTasks.sleep")
        if currentTask then
            local root = currentTask.root
            local catalog = tasks._catalog
            local progress = catalog and (#catalog._addedPhotos + #catalog._removedPhotos) or 0
            if root.progress ~= progress then
                root.progress = progress
                root.sleeps = 0
            end
            root.sleeps = root.sleeps + 1
            if root.sleeps >= 10 then
                root.incomplete = true
                error(stopped, 0)
            end
        end
    end

    --[[
        LrTasks.pcall - Unlike regular pcall, this CAN yield.
        In real Lightroom, you should use LrTasks.pcall instead of pcall
        when the protected function might need to yield (e.g., catalog access).

        In this mock, LrTasks.pcall does NOT set the _insidePcall flag,
        so catalog access is allowed.
    ]]
    function tasks.pcall(fn, ...)
        local function checked(success, ...)
            if not success and (...) == stopped then error(stopped, 0) end
            return success, ...
        end
        return checked(pcall(fn, ...))
    end

    function tasks.execute(cmd)
        table.insert(tasks._executedCommands, cmd)
        return tasks._executeExitCode
    end

    --[[
        Simulate regular Lua pcall behavior.
        Regular pcall CANNOT yield, so catalog access inside will fail
        if the catalog needs to wait for a lock.

        This is for testing that code properly uses LrTasks.pcall instead
        of regular pcall around catalog operations.

        Usage:
            -- This should fail if catalog access is attempted inside
            tasks:simulatePcall(catalog, function()
                catalog:withReadAccessDo(function() ... end)  -- ERROR!
            end)
    ]]
    function tasks:simulatePcall(catalog, fn)
        catalog:_setInsidePcall(true)
        local success, result = pcall(fn)
        catalog:_setInsidePcall(false)
        return success, result
    end

    -- Test helpers
    function tasks:setExecuteExitCode(code)
        self._executeExitCode = code
    end

    function tasks:getExecutedCommands()
        return self._executedCommands
    end

    function tasks:_setCatalog(catalog)
        self._catalog = catalog
    end

    return tasks
end

--------------------------------------------------------------------------------
-- LrSelection
--------------------------------------------------------------------------------

function LrMock.createLrSelection(catalog, opts)
    opts = opts or {}
    local stackedRemovalMode = opts.stackedRemovalMode or "works"

    local selection = {
        _catalog = catalog,
        _removeFromCatalogCalled = false,
        _stackedRemovalMode = stackedRemovalMode,
        -- Track removal statistics for test assertions
        _lastRemovalStats = nil,
    }

    function selection.removeFromCatalog()
        assertTask(catalog, "removeFromCatalog", true)
        if catalog and catalog._enforceWriteAccess then
            assert(not catalog._writeLockHeld, "removeFromCatalog requires selection outside catalog write access")
        end
        selection._removeFromCatalogCalled = true

        local stats = {
            requested = 0,
            removed = 0,
            buriedSkipped = 0,
            stackedSkipped = 0,
        }

        if not catalog or not catalog._selectedPhotos then
            selection._lastRemovalStats = stats
            return
        end

        stats.requested = #catalog._selectedPhotos
        if opts.cancelRemoval then
            selection._lastRemovalStats = stats
            return
        end

        local removable = {}
        for _, photo in ipairs(catalog._selectedPhotos) do
            -- Buried photos cannot be removed (Lightroom silently skips them)
            if LrMock.isPhotoBuried(photo) then
                stats.buriedSkipped = stats.buriedSkipped + 1
            else
                local isInStack = photo._isInStack
                local stackPos = photo._stackPosition or 1
                local isStackLeader = (stackPos == 1)

                if not isInStack or stackedRemovalMode == "works"
                    or (stackedRemovalMode == "partial" and isStackLeader) then
                    removable[#removable + 1] = photo
                else
                    stats.stackedSkipped = stats.stackedSkipped + 1
                end
            end
        end
        for _, photo in ipairs(removable) do
            if catalog:removePhoto(photo) then stats.removed = stats.removed + 1 end
        end

        selection._lastRemovalStats = stats
    end

    return selection
end

--------------------------------------------------------------------------------
-- LrDialogs (with message tracking for test assertions)
--------------------------------------------------------------------------------

function LrMock.createLrDialogs(opts)
    opts = opts or {}

    local dialogs = {
        _messages = {},
        _confirms = {},
        _errors = {},
        _confirmResponse = opts.confirmResponse or "ok",
        _modalResponse = opts.modalResponse or "ok",
    }

    -- SDK methods (use closure pattern for . syntax compatibility)
    function dialogs.message(title, message, style)
        table.insert(dialogs._messages, {
            title = title,
            message = message,
            style = style or "info"
        })
    end

    function dialogs.confirm(title, message, okButton, cancelButton)
        table.insert(dialogs._confirms, {
            title = title,
            message = message,
            okButton = okButton,
            cancelButton = cancelButton
        })
        return dialogs._confirmResponse
    end

    function dialogs.showError(message)
        table.insert(dialogs._errors, message)
    end

    function dialogs.runOpenPanel()
        return nil
    end

    function dialogs.presentModalDialog()
        return dialogs._modalResponse
    end

    -- Test helpers (use : syntax since called directly)
    function dialogs:setConfirmResponse(response)
        self._confirmResponse = response
    end

    function dialogs:getMessages()
        return self._messages
    end

    function dialogs:getConfirms()
        return self._confirms
    end

    function dialogs:getErrors()
        return self._errors
    end

    function dialogs:clear()
        self._messages = {}
        self._confirms = {}
        self._errors = {}
    end

    return dialogs
end

--------------------------------------------------------------------------------
-- LrProgressScope
--------------------------------------------------------------------------------

function LrMock.createLrProgressScope(opts)
    opts = opts or {}
    return {
        _title = opts.title,
        _caption = opts.caption,
        _complete = 0,
        _total = 100,
        _done = false,
        _canceled = opts.canceled or false,

        setCaption = function(self, caption) self._caption = caption end,
        setPortionComplete = function(self, complete, total)
            self._complete = complete
            self._total = total
        end,
        done = function(self) self._done = true end,
        isCanceled = function(self) return self._canceled end,
    }
end

--------------------------------------------------------------------------------
-- LrLogger
--------------------------------------------------------------------------------

function LrMock.createLrLogger(name)
    local logger = {
        _name = name or "Test",
        logs = { trace = {}, debug = {}, info = {}, warn = {}, error = {} },
    }

    function logger:enable(target) end
    function logger:trace(msg) table.insert(self.logs.trace, msg) end
    function logger:debug(msg) table.insert(self.logs.debug, msg) end
    function logger:info(msg) table.insert(self.logs.info, msg) end
    function logger:warn(msg) table.insert(self.logs.warn, msg) end
    function logger:error(msg) table.insert(self.logs.error, msg) end

    return logger
end

--------------------------------------------------------------------------------
-- LrBinding
--------------------------------------------------------------------------------

function LrMock.createLrBinding()
    return {
        makePropertyTable = function(context)
            local props = {}
            setmetatable(props, {
                __index = function(t, k) return rawget(t, k) end,
                __newindex = function(t, k, v) rawset(t, k, v) end,
            })
            return props
        end,
    }
end

--------------------------------------------------------------------------------
-- LrView
--------------------------------------------------------------------------------

function LrMock.createLrView()
    local viewFactory = {}
    setmetatable(viewFactory, {
        __index = function(t, k)
            return function(_, args) return { type = k, args = args } end
        end
    })
    viewFactory.control_spacing = function() return 5 end

    return {
        osFactory = function() return viewFactory end,
        bind = function(key) return { bind_to = key } end,
    }
end

--------------------------------------------------------------------------------
-- LrFunctionContext
--------------------------------------------------------------------------------

function LrMock._createFunctionContext(name)
    return {
        name = name,
        _failureHandlers = {},
        _cleanupHandlers = {},
        addFailureHandler = function(self, handler)
            table.insert(self._failureHandlers, handler)
        end,
        addCleanupHandler = function(self, handler)
            table.insert(self._cleanupHandlers, handler)
        end,
    }
end

function LrMock._callWithContext(name, fn, ...)
    local context = LrMock._createFunctionContext(name)
    local function finish(success, ...)
        local failure = ...
        local handlerError
        if not success then
            for i = #context._failureHandlers, 1, -1 do
                pcall(context._failureHandlers[i], context, tostring(failure))
            end
        end
        for i = #context._cleanupHandlers, 1, -1 do
            local ok, err = pcall(context._cleanupHandlers[i], context)
            if not ok and not handlerError then handlerError = err end
        end
        if not success then error(failure, 0) end
        if handlerError then error(handlerError, 0) end
        return ...
    end
    return finish(pcall(fn, context, ...))
end

function LrMock.createLrFunctionContext()
    return { callWithContext = LrMock._callWithContext }
end

--------------------------------------------------------------------------------
-- LrColor
--------------------------------------------------------------------------------

function LrMock.createLrColor()
    return function(r, g, b)
        return { r = r, g = g, b = b }
    end
end

--------------------------------------------------------------------------------
-- LrDate
--------------------------------------------------------------------------------

function LrMock.createLrDate()
    local epoch = 978307200
    return {
        currentTime = function() return os.time() - epoch end,
        timeToUserFormat = function(t, fmt) return os.date(fmt, t + epoch) end,
    }
end

--------------------------------------------------------------------------------
-- LrApplication
--------------------------------------------------------------------------------

function LrMock.createLrApplication(catalog)
    return {
        activeCatalog = function() return catalog end,
    }
end

--------------------------------------------------------------------------------
-- Complete Environment (Dependency Injection Pattern)
--------------------------------------------------------------------------------

function LrMock.createEnvironment(opts)
    opts = opts or {}

    local fileSet = {}
    -- Support both 'files' and 'existingFiles' options
    local filesOpt = opts.files or opts.existingFiles
    if filesOpt then
        if filesOpt[1] then
            -- Array format
            for _, path in ipairs(filesOpt) do
                fileSet[path] = true
            end
        else
            -- Table format (path -> bool)
            for path, exists in pairs(filesOpt) do
                if exists then
                    fileSet[path] = true
                end
            end
        end
    end

    if opts.photos then
        for _, photo in ipairs(opts.photos) do
            fileSet[photo._path] = true
        end
    end

    local fileUtils = LrMock.createLrFileUtils(fileSet)
    local catalog = opts.catalog or LrMock.createCatalog({
        photos = opts.photos,
        keywords = opts.keywords,
        selectedPhotos = opts.selectedPhotos,
        targetPhoto = opts.targetPhoto,
        filmstripPhotos = opts.filmstripPhotos,
        strictReferenceMode = opts.strictReferenceMode,
        enforceWriteAccess = opts.enforceWriteAccess,
        fileExists = opts.enforceWriteAccess and fileUtils.exists or nil,
        addPhotoErrors = opts.addPhotoErrors,
    })

    -- Create tasks and wire to catalog for pcall anti-pattern detection
    local tasks = LrMock.createLrTasks(catalog)
    tasks:_setCatalog(catalog)
    catalog._tasks = tasks

    return {
        catalog = catalog,
        LrApplication = LrMock.createLrApplication(catalog),
        LrFileUtils = fileUtils,
        LrPathUtils = LrMock.createLrPathUtils(),
        LrTasks = tasks,
        LrSelection = LrMock.createLrSelection(catalog, {
            stackedRemovalMode = opts.stackedRemovalMode or "works",
            cancelRemoval = opts.cancelRemoval,
        }),
        LrDialogs = LrMock.createLrDialogs({
            confirmResponse = opts.confirmResponse,
            modalResponse = opts.modalResponse,
        }),
        LrProgressScope = function(scopeOpts)
            return LrMock.createLrProgressScope(scopeOpts)
        end,
        LrLogger = function(name)
            return LrMock.createLrLogger(name)
        end,
        LrBinding = LrMock.createLrBinding(),
        LrView = LrMock.createLrView(),
        LrFunctionContext = LrMock.createLrFunctionContext(),
        LrColor = LrMock.createLrColor(),
        LrDate = LrMock.createLrDate(),
        logger = opts.logger or LrMock.createLrLogger("Test"),
    }
end

--------------------------------------------------------------------------------
-- Global Import Pattern Support
--------------------------------------------------------------------------------

local savedGlobals = {}
local sharedPath = nil

function LrMock.createImportFunction(opts)
    opts = opts or {}
    local environment = LrMock.createEnvironment(opts)

    return function(moduleName)
        local override = opts.overrides and opts.overrides[moduleName]
        if override ~= nil then return override end
        return assert(environment[moduleName], "No simulator supplied for SDK module " .. tostring(moduleName))
    end
end

function LrMock.setupGlobals(opts)
    opts = opts or {}

    savedGlobals.import = _G.import
    savedGlobals._PLUGIN = _G._PLUGIN
    savedGlobals._TEST = _G._TEST  -- Save _TEST state for restoration
    savedGlobals.packagePath = package.path
    savedGlobals.loaded = copyTable(package.loaded)

    _G.import = LrMock.createImportFunction(opts)

    -- Allow tests to NOT set _PLUGIN (for loading shared modules directly)
    -- Use noPlugin = true to prevent setting _PLUGIN
    if opts.noPlugin then
        _G._PLUGIN = nil
    else
        _G._PLUGIN = {
            path = opts.pluginPath or "/mock/plugin",
            id = opts.pluginId or "com.mock.plugin",
        }
    end

    -- Store sharedPath for loadSharedFile
    sharedPath = opts.sharedPath

    if opts.pluginPath then
        package.path = opts.pluginPath .. "/?.lua;" .. package.path
    end
    if opts.sharedPath then
        package.path = opts.sharedPath .. "/?.lua;" .. package.path
    end
    if opts.additionalPaths then
        for _, path in ipairs(opts.additionalPaths) do
            package.path = path .. "/?.lua;" .. package.path
        end
    end
end

function LrMock.teardownGlobals()
    _G.import = savedGlobals.import
    _G._PLUGIN = savedGlobals._PLUGIN
    _G._TEST = savedGlobals._TEST  -- Restore _TEST state (usually nil)
    if savedGlobals.packagePath then
        package.path = savedGlobals.packagePath
    end

    if savedGlobals.loaded then
        for name in pairs(package.loaded) do
            package.loaded[name] = savedGlobals.loaded[name]
        end
        for name, module in pairs(savedGlobals.loaded) do package.loaded[name] = module end
    end

    savedGlobals = {}
    sharedPath = nil
end

-- Clear all plugin module caches to ensure fresh state
-- Call this before tests that use require() without setupGlobals
function LrMock.clearModuleCache()
    -- Shared modules
    package.loaded["LightroomSDK"] = nil
    package.loaded["PhotoUtils"] = nil
    package.loaded["KeywordUtils"] = nil
    package.loaded["StackingUtils"] = nil
    package.loaded["PathParseUtils"] = nil
    package.loaded["JSONUtils"] = nil
    package.loaded["FileIOUtils"] = nil
    package.loaded["SimilarityUtilsCore"] = nil
    -- Plugin-specific modules
    package.loaded["PhoneRAWStackerCore"] = nil
    package.loaded["PhoneRAWStackerUtils"] = nil
    package.loaded["PhoneRAWStacker"] = nil
    package.loaded["HeroUtilsCore"] = nil
    package.loaded["HeroUtils"] = nil
    package.loaded["HDRStackerCore"] = nil
    package.loaded["HDRStacker"] = nil
    package.loaded["HDRUtils"] = nil
    package.loaded["HDRValidationCore"] = nil
    package.loaded["HDRValidationUtils"] = nil
    package.loaded["SimilarityUtils"] = nil
    package.loaded["PhotoVaultCore"] = nil
    package.loaded["PhotoVaultUtils"] = nil
    package.loaded["QueueBridge"] = nil
    package.loaded["EventPublisher"] = nil
    package.loaded["StackSync"] = nil
    package.loaded["CollectionSync"] = nil
    package.loaded["JSON"] = nil
end

-- Reset _PLUGIN global to nil to prevent pollution between tests
-- Call this at the start of tests that don't use setupGlobals
function LrMock.resetPluginGlobal()
    _G._PLUGIN = nil
    LrMock.clearModuleCache()
end

--------------------------------------------------------------------------------
-- File Loading Helper
--------------------------------------------------------------------------------

function LrMock.loadPluginFile(pluginDir, filename)
    local filepath = pluginDir .. "/" .. filename

    local f = io.open(filepath, "r")
    if not f then
        return nil, "Cannot open file: " .. filepath
    end

    local content = f:read("*all")
    f:close()

    -- Use @filepath as chunk name so LuaCov can track coverage
    -- The @ prefix tells Lua this is a filename (standard convention)
    -- Lua 5.1: loadstring(content, chunkname)
    -- Lua 5.2+: load(content, chunkname)
    local loadFunc = loadstring or load
    local chunk, compileErr = loadFunc(content, "@" .. filepath)
    if not chunk then
        return nil, "Compile error: " .. (compileErr or "unknown")
    end

    local success, result = pcall(chunk)
    if not success then
        return nil, "Runtime error: " .. tostring(result)
    end

    return result, nil
end

-- Load a file from the shared directory (set via setupGlobals({ sharedPath = ... }))
function LrMock.loadSharedFile(filename)
    if not sharedPath then
        return nil, "sharedPath not set. Call setupGlobals({ sharedPath = ... }) first"
    end
    return LrMock.loadPluginFile(sharedPath, filename)
end

--------------------------------------------------------------------------------
-- Assertion Helpers
--------------------------------------------------------------------------------

function LrMock.assertPhotoAdded(catalog, path, message)
    for _, added in ipairs(catalog._addedPhotos) do
        if LrMock.pathsEqual(added.path, path) then
            return true
        end
    end
    error(message or ("Photo not added: " .. path))
end

function LrMock.assertPhotoRemoved(catalog, path, message)
    for _, removed in ipairs(catalog._removedPhotos) do
        if LrMock.pathsEqual(removed, path) then
            return true
        end
    end
    error(message or ("Photo not removed: " .. path))
end

function LrMock.assertPhotoMetadata(photo, key, expected, message)
    local actual = photo:getRawMetadata(key)

    if actual ~= expected then
        error(message or string.format("Expected %s=%s, got %s", key, tostring(expected), tostring(actual)))
    end
    return true
end

function LrMock.countOperations(catalog, opType)
    local count = 0
    for _, op in ipairs(catalog._operations) do
        if op.type == opType then
            count = count + 1
        end
    end
    return count
end

--------------------------------------------------------------------------------
-- Backwards Compatibility Aliases
--------------------------------------------------------------------------------

-- Aliases for "Mock" prefix naming convention (from old mock_sdk.lua)
LrMock.createMockPhoto = LrMock.createPhoto
LrMock.createMockCatalog = LrMock.createCatalog
LrMock.createMockKeyword = LrMock.createKeyword
LrMock.createMockLogger = LrMock.createLrLogger
LrMock.createMockLrFileUtils = LrMock.createLrFileUtils
LrMock.createMockLrPathUtils = LrMock.createLrPathUtils
LrMock.createMockLrTasks = LrMock.createLrTasks
LrMock.createMockLrSelection = LrMock.createLrSelection
LrMock.createMockLrDialogs = LrMock.createLrDialogs
LrMock.createMockProgressScope = LrMock.createLrProgressScope
LrMock.createDependencies = LrMock.createEnvironment
LrMock.setupEnvironment = LrMock.setupGlobals
LrMock.teardownEnvironment = LrMock.teardownGlobals

return LrMock
