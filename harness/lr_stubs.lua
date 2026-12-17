--[[
    Lightroom SDK Mock/Stub Library

    THE single source for all Lightroom SDK mocks and stubs.
    All tests (hero picker, similarity, HDR, etc.) use this module.

    Features:
    - Mock all LR SDK modules (LrApplication, LrDialogs, LrTasks, etc.)
    - Simulate catalog operations with state tracking
    - Support both dependency injection and global import() patterns
    - Inject test scenarios to control method behavior
    - Track operations for assertions
    - ENFORCE SDK CONSTRAINTS (catch bugs before production!)

    SDK Constraints Enforced:
    - Catalog locking: nested writes fail, write inside read fails
    - pcall anti-pattern: catalog access inside pcall() fails (can't yield)
    - Photo reference lifetime: optional strict mode invalidates refs outside callbacks

    Usage Patterns:

    1. Dependency Injection (for modules that accept deps in init()):
        local LrMock = require("stubs.lr_stubs")
        local env = LrMock.createEnvironment({
            files = { "/path/to/file.dng" },
            photos = { LrMock.createPhoto("/path/to/photo.jpg") },
        })
        MyModule.init(env)

    2. Global Import Pattern (for modules using import()):
        local LrMock = require("stubs.lr_stubs")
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

--------------------------------------------------------------------------------
-- Path Utilities
--------------------------------------------------------------------------------

-- Cross-platform temp file creation
-- os.tmpname() on Windows returns paths like "\s1234." at drive root (C:\s1234.)
-- which requires admin privileges. This helper uses the proper temp directory.
local tempFileCounter = 0
function LrMock.getTempFilePath(extension)
    extension = extension or ".tmp"
    tempFileCounter = tempFileCounter + 1

    -- Get temp directory (Windows uses TEMP or TMP, Unix uses /tmp)
    local tempDir = os.getenv("TEMP") or os.getenv("TMP") or "/tmp"

    -- Generate unique filename using counter and time
    local filename = string.format("lrmock_%d_%d%s", os.time(), tempFileCounter, extension)

    -- Build path with appropriate separator
    local sep = package.config:sub(1, 1)  -- First char is path separator
    return tempDir .. sep .. filename
end

-- Create a temp file with content and return the path
-- This is a convenience wrapper that creates, writes, and returns the path
function LrMock.createTempFile(content, extension)
    local path = LrMock.getTempFilePath(extension)
    local f = io.open(path, "w")
    if not f then
        error("Could not create temp file: " .. path)
    end
    if content then
        f:write(content)
    end
    f:close()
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
        getPhotos = function(self) return self._photos end,
    }
end

--------------------------------------------------------------------------------
-- LrPhoto (with reference lifetime tracking for strict mode)
--------------------------------------------------------------------------------

function LrMock.createPhoto(path, opts, catalogRef)
    opts = opts or {}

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
        _path = path,
        _fileFormat = opts.fileFormat or "DNG",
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
        _keywords = opts.keywords or {},
        _removedKeywords = {},  -- Tracks keywords removed via removeKeyword for test assertions
        _pluginProperties = {},
        _metadataChanges = {},
        _metadata = metadata,  -- Exposed for test assertions
        -- Reference lifetime tracking (for strict mode)
        _catalog = catalogRef,
        _valid = true,
        _accessToken = nil,
    }

    -- Helper to check if reference is still valid (for strict mode)
    local function assertValid(self, operation)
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
        if key == "path" then return self._path end
        if key == "fileFormat" then return self._fileFormat end
        if key == "isInStackInFolder" then return self._isInStack end
        if key == "stackPositionInFolder" then return self._stackPosition end
        if key == "stackInFolderMembers" then return self._stackMembers end
        if key == "stackInFolderIsCollapsed" then return self._stackIsCollapsed end
        if key == "topOfStackInFolderContainingPhoto" then return self._stackLeader end
        if key == "colorNameForLabel" then return self._colorLabel end
        if key == "pickStatus" then return self._pickStatus end
        if key == "rating" then return self._rating end
        if key == "dateTimeOriginal" then return self._dateTimeOriginal end
        if key == "keywords" then return self._keywords end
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
        if key == "stackPositionInFolder" then
            self._stackPosition = value
            self._metadata.stackPositionInFolder = value
        end
        if key == "isInStackInFolder" then
            self._isInStack = value
            self._metadata.isInStackInFolder = value
        end
    end

    function photo:setPropertyForPlugin(plugin, key, value)
        assertValid(self, "setPropertyForPlugin")
        self._pluginProperties[key] = value
    end

    function photo:getPropertyForPlugin(plugin, key)
        assertValid(self, "getPropertyForPlugin")
        return self._pluginProperties[key]
    end

    function photo:addKeyword(keyword)
        assertValid(self, "addKeyword")
        table.insert(self._keywords, keyword)
    end

    function photo:removeKeyword(keyword)
        assertValid(self, "removeKeyword")
        for i, kw in ipairs(self._keywords) do
            if kw == keyword or (kw._name and keyword._name and kw._name == keyword._name) then
                -- Track what was removed for test assertions
                local name = keyword.getName and keyword:getName() or keyword._name or tostring(keyword)
                table.insert(self._removedKeywords, name)
                table.remove(self._keywords, i)
                break
            end
        end
    end

    -- Test helper
    function photo:_getKeywords()
        return self._keywords
    end

    -- Stacking method (Lightroom SDK API)
    function photo:stackWithPhotos(otherPhotos)
        assertValid(self, "stackWithPhotos")
        -- In real LR, this stacks self with other photos, self becomes leader
        self._isInStack = true
        self._stackPosition = 1
        self._metadata.isInStackInFolder = true
        self._metadata.stackPositionInFolder = 1
        -- Mark other photos as in stack
        for i, other in ipairs(otherPhotos or {}) do
            other._isInStack = true
            other._stackPosition = i + 1
            other._stackLeader = self
            if other._metadata then
                other._metadata.isInStackInFolder = true
                other._metadata.stackPositionInFolder = i + 1
                other._metadata.topOfStackInFolderContainingPhoto = self
            end
        end
    end

    -- Reference lifetime helpers (for strict mode)
    function photo:_setAccessToken(token)
        self._accessToken = token
        -- Re-validate the photo when given a new access token
        -- This happens when doing a fresh lookup via findPhotoByPath in a new access block
        self._valid = true
    end

    function photo:_invalidate()
        self._valid = false
    end

    function photo:_isValid()
        return self._valid
    end

    return photo
end

--------------------------------------------------------------------------------
-- LrCatalog (with SDK constraint enforcement)
--------------------------------------------------------------------------------

function LrMock.createCatalog(opts)
    opts = opts or {}

    local catalog = {
        _photos = {},
        _photosByPath = {},
        _selectedPhotos = opts.selectedPhotos or {},
        _targetPhoto = opts.targetPhoto or nil,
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
        _currentAccessToken = 0,
        _activeReferences = {},
        -- Error simulation for testing
        _addPhotoErrors = opts.addPhotoErrors or {},  -- path -> error message
    }

    -- Initialize with provided photos (pass catalog ref for strict mode)
    if opts.photos then
        for _, photo in ipairs(opts.photos) do
            -- Link photo to catalog for strict mode
            photo._catalog = catalog
            table.insert(catalog._photos, photo)
            local fwdPath = LrMock.toForwardSlash(photo._path)
            local bwdPath = LrMock.normalizePath(photo._path)
            catalog._photosByPath[fwdPath] = photo
            catalog._photosByPath[bwdPath] = photo
            catalog._photosByPath[photo._path] = photo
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

    function catalog:findPhotoByPath(path)
        local photo = self._photosByPath[path]
        if not photo then
            local fwdPath = LrMock.toForwardSlash(path)
            photo = self._photosByPath[fwdPath]
        end
        if not photo then
            local bwdPath = LrMock.normalizePath(path)
            photo = self._photosByPath[bwdPath]
        end

        -- In strict mode, track this reference
        if photo and self._strictReferenceMode and self._currentAccessToken > 0 then
            photo:_setAccessToken(self._currentAccessToken)
            table.insert(self._activeReferences, photo)
        end

        return photo
    end

    function catalog:getTargetPhoto()
        -- Return explicitly set target if available
        if self._targetPhoto then
            return self._targetPhoto
        end
        -- Fall back to first selected photo
        local photos = self:getTargetPhotos()
        return photos[1]
    end

    function catalog:getTargetPhotos()
        local photos
        if #self._selectedPhotos > 0 then
            photos = self._selectedPhotos
        else
            photos = self._photos
        end

        -- In strict mode, track these references
        if self._strictReferenceMode and self._currentAccessToken > 0 then
            for _, photo in ipairs(photos) do
                photo:_setAccessToken(self._currentAccessToken)
                table.insert(self._activeReferences, photo)
            end
        end

        return photos
    end

    function catalog:getMultipleSelectedOrAllPhotos()
        return self:getTargetPhotos()
    end

    function catalog:getAllPhotos()
        local photos = {}
        for _, photo in ipairs(self._photos) do
            table.insert(photos, photo)
        end

        -- In strict mode, track these references
        if self._strictReferenceMode and self._currentAccessToken > 0 then
            for _, photo in ipairs(photos) do
                photo:_setAccessToken(self._currentAccessToken)
                table.insert(self._activeReferences, photo)
            end
        end

        return photos
    end

    function catalog:setSelectedPhotos(primary, all)
        -- Simulate Lightroom's burial behavior: buried photos cannot be selected
        local allPhotos = all or { primary }
        local filteredPhotos = {}
        local buriedCount = 0

        for _, photo in ipairs(allPhotos) do
            if LrMock.isPhotoBuried(photo) then
                buriedCount = buriedCount + 1
            else
                table.insert(filteredPhotos, photo)
            end
        end

        -- If primary is buried, pick first non-buried photo (or nil)
        local actualPrimary = primary
        if primary and LrMock.isPhotoBuried(primary) then
            actualPrimary = filteredPhotos[1]  -- May be nil if all buried
        end

        self._targetPhoto = actualPrimary
        self._selectedPhotos = filteredPhotos

        table.insert(self._operations, {
            type = "setSelectedPhotos",
            requestedPrimary = primary,
            actualPrimary = actualPrimary,
            requestedCount = #allPhotos,
            count = #filteredPhotos,
            buriedCount = buriedCount,
        })
    end

    function catalog:addPhoto(path, stackLeader, position)
        local normalizedPath = LrMock.normalizePath(path)

        -- Check for simulated errors (like Lightroom's "could not be read" error)
        local errorMsg = self._addPhotoErrors[normalizedPath]
            or self._addPhotoErrors[LrMock.toForwardSlash(path)]
            or self._addPhotoErrors[path]
        if errorMsg then
            error(errorMsg)
        end

        local newPhoto = LrMock.createPhoto(normalizedPath, {
            isInStack = stackLeader ~= nil,
        }, self)  -- Pass catalog ref for strict mode

        table.insert(self._photos, newPhoto)
        self._photosByPath[normalizedPath] = newPhoto
        self._photosByPath[LrMock.toForwardSlash(path)] = newPhoto
        self._photosByPath[path] = newPhoto

        table.insert(self._addedPhotos, {
            path = normalizedPath,
            stackLeader = stackLeader,
            position = position,
        })
        table.insert(self._operations, {
            type = "addPhoto",
            path = normalizedPath,
            stackLeader = stackLeader and stackLeader._path,
            position = position,
        })

        return newPhoto
    end

    function catalog:removePhoto(photo)
        for i, p in ipairs(self._photos) do
            if p == photo then
                table.remove(self._photos, i)
                break
            end
        end

        local fwdPath = LrMock.toForwardSlash(photo._path)
        local bwdPath = LrMock.normalizePath(photo._path)
        self._photosByPath[fwdPath] = nil
        self._photosByPath[bwdPath] = nil
        self._photosByPath[photo._path] = nil

        table.insert(self._removedPhotos, photo._path)
        table.insert(self._operations, { type = "removePhoto", path = photo._path })
    end

    function catalog:withReadAccessDo(fn)
        -- Check pcall anti-pattern
        checkPcallAntiPattern(self, "withReadAccessDo")

        -- Check for write lock (read blocked during write from different context)
        if self._writeLockHeld then
            error("LrCatalog:withReadAccessDo: blocked by write access")
        end

        self._readLockCount = self._readLockCount + 1

        -- Track access token for reference lifetime
        local previousToken = self._currentAccessToken
        self._currentAccessToken = self._currentAccessToken + 1
        self._activeReferences = {}

        local success, err = pcall(fn)

        -- In strict mode, invalidate references obtained during this access block
        if self._strictReferenceMode then
            for _, ref in ipairs(self._activeReferences) do
                ref:_invalidate()
            end
        end
        self._activeReferences = {}
        self._currentAccessToken = previousToken

        self._readLockCount = self._readLockCount - 1

        if not success then
            error(err)
        end
    end

    function catalog:withWriteAccessDo(name, fn, callbackOpts)
        -- Check pcall anti-pattern
        checkPcallAntiPattern(self, "withWriteAccessDo")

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

        -- Track access token for reference lifetime
        local previousToken = self._currentAccessToken
        self._currentAccessToken = self._currentAccessToken + 1
        self._activeReferences = {}

        local success, err = pcall(fn)

        -- In strict mode, invalidate references obtained during this access block
        if self._strictReferenceMode then
            for _, ref in ipairs(self._activeReferences) do
                ref:_invalidate()
            end
        end
        self._activeReferences = {}
        self._currentAccessToken = previousToken

        self._writeLockHeld = false

        if not success then
            error(err)
        end
    end

    function catalog:withProlongedWriteAccessDo(opts, timeoutOpts)
        -- Same constraints as withWriteAccessDo
        checkPcallAntiPattern(self, "withProlongedWriteAccessDo")

        if self._writeLockHeld then
            error("LrCatalog:withProlongedWriteAccessDo: blocked by another write access")
        end
        if self._readLockCount > 0 then
            error("LrCatalog:withProlongedWriteAccessDo: blocked by read access")
        end

        table.insert(self._writeAccessCalls, { name = opts.title, prolonged = true })
        self._writeLockHeld = true

        local previousToken = self._currentAccessToken
        self._currentAccessToken = self._currentAccessToken + 1
        self._activeReferences = {}

        local success, err
        if opts.func then
            success, err = pcall(opts.func)
        else
            success = true
        end

        if self._strictReferenceMode then
            for _, ref in ipairs(self._activeReferences) do
                ref:_invalidate()
            end
        end
        self._activeReferences = {}
        self._currentAccessToken = previousToken
        self._writeLockHeld = false

        if not success then
            error(err)
        end
    end

    function catalog:getKeywords()
        return self._keywords
    end

    function catalog:createKeyword(name, synonyms, includeOnExport, parent, returnExisting)
        local keyword = LrMock.createKeyword(name, { synonyms = synonyms })
        table.insert(self._keywords, keyword)
        return keyword
    end

    -- Test helpers
    function catalog:_setPhotos(photos)
        self._photos = photos
        self._photosByPath = {}
        for _, photo in ipairs(photos) do
            local fwdPath = LrMock.toForwardSlash(photo._path)
            local bwdPath = LrMock.normalizePath(photo._path)
            self._photosByPath[fwdPath] = photo
            self._photosByPath[bwdPath] = photo
            self._photosByPath[photo._path] = photo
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
            normalizedFiles[path] = true
            normalizedFiles[LrMock.toForwardSlash(path)] = true
            normalizedFiles[LrMock.normalizePath(path)] = true
        end
    end

    local fileUtils = {
        _files = normalizedFiles,
        _operations = {},
    }

    function fileUtils.exists(path)
        -- Check if exact file exists
        if normalizedFiles[path] == true
            or normalizedFiles[LrMock.toForwardSlash(path)] == true
            or normalizedFiles[LrMock.normalizePath(path)] == true then
            return true
        end

        -- Check if path is a directory containing files
        -- Normalize the directory path and ensure it ends with separator
        local normalizedDir = LrMock.normalizePath(path)
        if not normalizedDir:match("[/\\]$") then
            normalizedDir = normalizedDir .. "\\"
        end
        local fwdDir = LrMock.toForwardSlash(path)
        if not fwdDir:match("[/\\]$") then
            fwdDir = fwdDir .. "/"
        end

        for filepath in pairs(normalizedFiles) do
            local normalizedFile = LrMock.normalizePath(filepath)
            local fwdFile = LrMock.toForwardSlash(filepath)
            if normalizedFile:find(normalizedDir, 1, true) == 1
                or fwdFile:find(fwdDir, 1, true) == 1 then
                return true  -- Found a file inside this directory
            end
        end

        return false
    end

    function fileUtils.delete(path)
        normalizedFiles[path] = nil
        normalizedFiles[LrMock.toForwardSlash(path)] = nil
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
        return fileUtils.exists(path)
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
            local normalizedFile = LrMock.normalizePath(filepath)
            -- Check if file is directly in this directory (not in subdirectory)
            if normalizedFile:find(normalizedPath, 1, true) == 1 then
                local remainder = normalizedFile:sub(#normalizedPath + 1)
                if not remainder:match("[/\\]") then  -- No subdirectory separator
                    -- Deduplicate by normalized path
                    if not seenFiles[normalizedFile] then
                        seenFiles[normalizedFile] = true
                        -- Return normalized path (consistent format for sorting)
                        table.insert(files, normalizedFile)
                    end
                end
            end
        end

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
            return path:match("%.([^%.]+)$")
        end,

        removeExtension = function(path)
            return path:match("(.+)%.[^.]+$") or path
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

    local sleepCallCount = 0
    function tasks.startAsyncTask(fn)
        -- Run synchronously for tests
        if type(fn) == "function" then
            sleepCallCount = 0  -- Reset counter for each new async task
            local success, err = pcall(fn)
            sleepCallCount = 0  -- Reset after task completes
            -- Ignore SLEEP_BREAK errors (used to exit monitoring loops in tests)
            if not success and not string.find(tostring(err), "SLEEP_BREAK") then
                error(err)
            end
        end
    end

    function tasks.yield() end

    function tasks.sleep(seconds)
        -- In tests, break infinite monitoring loops after many sleeps
        -- Monitoring loops will call sleep() hundreds of times in while-true loops
        -- Regular code might sleep 2-5 times sequentially, which is fine
        -- Threshold of 10 catches infinite loops but allows normal code
        sleepCallCount = sleepCallCount + 1
        if sleepCallCount >= 10 then
            error("SLEEP_BREAK")
        end
    end

    --[[
        LrTasks.pcall - Unlike regular pcall, this CAN yield.
        In real Lightroom, you should use LrTasks.pcall instead of pcall
        when the protected function might need to yield (e.g., catalog access).

        In this mock, LrTasks.pcall does NOT set the _insidePcall flag,
        so catalog access is allowed.
    ]]
    function tasks.pcall(fn)
        return pcall(fn)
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

        for _, photo in ipairs(catalog._selectedPhotos) do
            -- Buried photos cannot be removed (Lightroom silently skips them)
            if LrMock.isPhotoBuried(photo) then
                stats.buriedSkipped = stats.buriedSkipped + 1
            else
                local isInStack = photo._isInStack
                local stackPos = photo._stackPosition or 1
                local isStackLeader = (stackPos == 1)

                if stackedRemovalMode == "works" then
                    catalog:removePhoto(photo)
                    stats.removed = stats.removed + 1
                elseif stackedRemovalMode == "fails" then
                    stats.stackedSkipped = stats.stackedSkipped + 1
                elseif stackedRemovalMode == "partial" then
                    if not isInStack or isStackLeader then
                        catalog:removePhoto(photo)
                        stats.removed = stats.removed + 1
                    else
                        stats.stackedSkipped = stats.stackedSkipped + 1
                    end
                end
            end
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
            return function(args) return { type = k, args = args } end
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

function LrMock.createLrFunctionContext()
    return {
        callWithContext = function(name, fn)
            local failureHandler = nil
            local context = {
                name = name,
                addFailureHandler = function(_, handler)
                    failureHandler = handler
                end,
                addCleanupHandler = function(_, handler)
                    -- Cleanup handlers run after context ends
                end,
            }
            -- Execute the function with error handling
            local success, err = pcall(fn, context)
            if not success and failureHandler then
                failureHandler(nil, tostring(err))
            elseif not success then
                error(err)
            end
        end,
    }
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
    return {
        currentTime = function() return os.time() end,
        timeToUserFormat = function(t, fmt) return os.date(fmt, t) end,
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

    local catalog = LrMock.createCatalog({
        photos = opts.photos,
        keywords = opts.keywords,
        selectedPhotos = opts.selectedPhotos,
        targetPhoto = opts.targetPhoto,
        strictReferenceMode = opts.strictReferenceMode,
    })

    -- Create tasks and wire to catalog for pcall anti-pattern detection
    local tasks = LrMock.createLrTasks(catalog)
    tasks:_setCatalog(catalog)

    return {
        catalog = catalog,
        LrApplication = LrMock.createLrApplication(catalog),
        LrFileUtils = LrMock.createLrFileUtils(fileSet),
        LrPathUtils = LrMock.createLrPathUtils(),
        LrTasks = tasks,
        LrSelection = LrMock.createLrSelection(catalog, {
            stackedRemovalMode = opts.stackedRemovalMode or "works",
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
    local catalog = opts.catalog or LrMock.createCatalog({
        strictReferenceMode = opts.strictReferenceMode,
        photos = opts.photos,
    })

    -- Create tasks and wire to catalog for pcall anti-pattern detection
    local tasks = LrMock.createLrTasks(catalog)
    tasks:_setCatalog(catalog)

    -- Cache for singleton modules (ensures same instance across imports)
    local moduleCache = {}

    -- Normalize existingFiles to table format (like createEnvironment does)
    local fileSet = {}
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

    return function(moduleName)
        -- Allow custom overrides
        if opts.overrides and opts.overrides[moduleName] then
            return opts.overrides[moduleName]
        end

        if moduleName == "LrApplication" then
            return LrMock.createLrApplication(catalog)
        elseif moduleName == "LrDialogs" then
            -- Cache LrDialogs so all callers get the same instance
            if not moduleCache.LrDialogs then
                moduleCache.LrDialogs = LrMock.createLrDialogs(opts)
            end
            return moduleCache.LrDialogs
        elseif moduleName == "LrTasks" then
            return tasks  -- Return the same instance, wired to catalog
        elseif moduleName == "LrProgressScope" then
            return function(scopeOpts)
                return LrMock.createLrProgressScope(scopeOpts)
            end
        elseif moduleName == "LrPathUtils" then
            return LrMock.createLrPathUtils()
        elseif moduleName == "LrFileUtils" then
            return LrMock.createLrFileUtils(fileSet)
        elseif moduleName == "LrLogger" then
            return function(name)
                return LrMock.createLrLogger(name)
            end
        elseif moduleName == "LrDate" then
            return LrMock.createLrDate()
        elseif moduleName == "LrBinding" then
            return LrMock.createLrBinding()
        elseif moduleName == "LrView" then
            return LrMock.createLrView()
        elseif moduleName == "LrFunctionContext" then
            return LrMock.createLrFunctionContext()
        elseif moduleName == "LrColor" then
            return LrMock.createLrColor()
        elseif moduleName == "LrSelection" then
            return LrMock.createLrSelection(catalog, opts)
        else
            return {}
        end
    end
end

function LrMock.setupGlobals(opts)
    opts = opts or {}

    savedGlobals.import = _G.import
    savedGlobals._PLUGIN = _G._PLUGIN
    savedGlobals._TEST = _G._TEST  -- Save _TEST state for restoration
    savedGlobals.packagePath = package.path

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

    -- Clear cached modules to ensure fresh state in next test
    -- This is critical for tests that use require() to load shared modules
    LrMock.clearModuleCache()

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
    local actual
    if key == "colorNameForLabel" then actual = photo._colorLabel
    elseif key == "pickStatus" then actual = photo._pickStatus
    elseif key == "rating" then actual = photo._rating
    else actual = photo["_" .. key]
    end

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
