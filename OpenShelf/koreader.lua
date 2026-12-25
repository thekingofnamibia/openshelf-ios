--[[
Open Shelf compatibility layer for KOReader plugins.

KOReader plugins are Lua programs written for the KOReader Lua API.
This file gives Open Shelf a small part of that API, so simple plugins
can load and run: menus, messages, dialogs, downloads and file access.

The host app (LuaEngine.m) provides the os_bridge_* functions.
]]

-- Class system, the same as KOReader's Widget:extend / Widget:new.
local Widget = {}
Widget.__index = Widget

function Widget:extend(subclass)
    local o = subclass or {}
    setmetatable(o, self)
    self.__index = self
    return o
end

function Widget:new(o)
    o = self:extend(o)
    if o._init then o:_init() end
    if o.init then o:init() end
    return o
end

function Widget:free() end
function Widget:getSize() return self.dimen or { x = 0, y = 0, w = 0, h = 0 } end

function Widget:handleEvent(event)
    if type(event) == "table" and event.handler then
        local fn = self["on" .. tostring(event.handler)]
        if type(fn) == "function" then return fn(self, event) end
    end
    return false
end

local function register(name, module)
    package.preload[name] = function() return module end
end

-- gettext: Open Shelf does not translate plugin text.
local gettext = setmetatable({}, { __call = function(_, s) return s end })
gettext.ngettext = function(single, plural, n) if n == 1 then return single end return plural end
gettext.pgettext = function(ctx, s) return s end
gettext.context = function(ctx) return gettext end
register("gettext", gettext)

-- logger
local function os_log_at(level)
    return function(...)
        local parts = {}
        for i = 1, select("#", ...) do
            parts[#parts + 1] = tostring(select(i, ...))
        end
        os_bridge_log(level, table.concat(parts, " "))
    end
end
local logger = {
    dbg = os_log_at("dbg"),
    info = os_log_at("info"),
    warn = os_log_at("warn"),
    err = os_log_at("err"),
}
register("logger", logger)

-- Paths of the app sandbox.
local OS_PATHS = os_bridge_paths()
OS_PLUGIN_DIR = OS_PATHS.plugin_dir
local DATA_DIR = OS_PATHS.data_dir
local BOOKS_DIR = OS_PATHS.books_dir

-- Small helpers.
local function trim_str(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function split_str(s, sep)
    if s == nil then return {} end
    if sep == nil then sep = "%s" end
    local out = {}
    for part in string.gmatch(s, "([^" .. sep .. "]+)") do
        out[#out + 1] = part
    end
    return out
end

local function deep_copy(value, seen)
    if type(value) ~= "table" then return value end
    seen = seen or {}
    if seen[value] then return seen[value] end
    local copy = {}
    seen[value] = copy
    for k, v in pairs(value) do
        copy[deep_copy(k, seen)] = deep_copy(v, seen)
    end
    return copy
end

local function file_exists(path)
    if type(path) ~= "string" then return false end
    local f = io.open(path, "rb")
    if f then f:close(); return true end
    return false
end

local function read_file(path)
    if type(path) ~= "string" then return nil end
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end

local function write_file(path, data)
    if type(path) ~= "string" or type(data) ~= "string" then return false end
    local f = io.open(path, "wb")
    if not f then return false end
    f:write(data)
    f:close()
    return true
end

-- util
local util = {}
util.trim = trim_str
util.split = split_str
util.tableDeepCopy = deep_copy
util.tableDeepCompare = function(a, b) return deep_copy(a) ~= nil and a == b end
util.pathExists = file_exists
util.findString = function(t, s)
    for i, v in ipairs(t) do if v == s then return i end end
    return nil
end
util.makePath = function(path) return os_bridge_mkdir(path) end
register("util", util)

-- ffi/util
local ffiUtil = {}
function ffiUtil.template(str, ...)
    local args = { ... }
    return (tostring(str):gsub("%%(%d?)", function(d)
        if d == "" then return "%" end
        local arg = args[tonumber(d)]
        if arg == nil then return "" end
        return tostring(arg)
    end))
end

function ffiUtil.joinPath(...)
    local count = select("#", ...)
    local parts = {}
    for i = 1, count do
        local part = select(i, ...)
        if part ~= nil then parts[#parts + 1] = tostring(part) end
    end
    local path = table.concat(parts, "/")
    return (path:gsub("/+", "/"))
end

function ffiUtil.splitFilePathName(path)
    if type(path) ~= "string" then return "", "" end
    local dir, name = path:match("^(.*)/([^/]+)$")
    if dir then return dir, name end
    return "", path
end

function ffiUtil.splitFileName(name)
    if type(name) ~= "string" then return "", "" end
    local base, suffix = name:match("^(.*)(%.[^%.]+)$")
    if base then return base, suffix end
    return name, ""
end

function ffiUtil.getFileNameSuffix(name)
    local _, suffix = ffiUtil.splitFileName(name)
    if suffix == "" then return "" end
    return suffix:sub(2)
end

function ffiUtil.getLastDirName(path)
    local dir = ffiUtil.splitFilePathName(path)
    local _, name = ffiUtil.splitFilePathName(dir)
    return name
end

ffiUtil.fileExists = file_exists
ffiUtil.readFromFile = read_file
ffiUtil.writeToFile = write_file
function ffiUtil.getFileSize(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local size = f:seek("end")
    f:close()
    return size
end

function ffiUtil.splitToChars(text)
    local out = {}
    if type(text) ~= "string" then return out end
    for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        out[#out + 1] = ch
    end
    return out
end

function ffiUtil.getNonOSBuild() return false end
register("ffi/util", ffiUtil)

-- libs/libkoreader-lfs: a small part of LuaFileSystem.
local lfs = {}
function lfs.attributes(path, field)
    local st = os_bridge_stat(path)
    if not st then return nil end
    if field then return st[field] end
    return st
end
function lfs.dir(path)
    local names = os_bridge_dir(path)
    if not names then error("cannot open " .. tostring(path)) end
    local i = 0
    return function()
        i = i + 1
        if names[i] then return names[i] end
        return nil
    end
end
function lfs.mkdir(path) return os_bridge_mkdir(path) end
function lfs.currentdir() return OS_PLUGIN_DIR end
function lfs.chdir(path) return true end
function lfs.modification(path)
    local st = os_bridge_stat(path)
    if st then return { sec = st.modification, nsec = 0 } end
    return nil
end
register("libs/libkoreader-lfs", lfs)

-- datastorage
local DataStorage = {}
function DataStorage:getDataDir() return DATA_DIR end
function DataStorage:getFullDataDir() return DATA_DIR end
function DataStorage:getSettingsDir() return DATA_DIR end
function DataStorage:getFullSettingsDir() return DATA_DIR end
function DataStorage:getHistoryDir() return DATA_DIR .. "/history" end
function DataStorage:getStorageDir() return DATA_DIR end
function DataStorage:getDownloadDir() return BOOKS_DIR end
register("datastorage", DataStorage)

-- device
local Device = {
    isKindle = false, isKobo = false, isAndroid = false, isLinux = false,
    isOSX = false, isWin = false, isDesktop = false, isEink = false,
    isAlwaysPortrait = false, isTouchDevice = true, model = "OpenShelf",
    screen_saver_mode = false, hasBattery = true, hasKeyboard = false,
}
function Device:hasEinkScreen() return false end
function Device:hasFrontlight() return false end
function Device:hasNaturalLight() return false end
function Device:hasKeys() return false end
function Device:hasWifiToggle() return false end
function Device:hasColorScreen() return true end
function Device:canRestart() return false end
function Device:isCharging() return false end
function Device:getBatteryLevel() return 100 end
function Device:getDeviceScreenDpi() return 300 end
function Device:getModel() return "OpenShelf" end
function Device:getKeyRepeat() return 0.5 end
function Device:setIgnoreInput() end
register("device", Device)

-- NetworkMgr (old and new KOReader module names)
local NetworkMgr = {}
function NetworkMgr:isOnline() return os_bridge_online() end
function NetworkMgr:isConnected() return os_bridge_online() end
function NetworkMgr:isWifiOn() return true end
function NetworkMgr:runWhenOnline(callback)
    if self:isOnline() then
        if type(callback) == "function" then callback() end
    end
end
function NetworkMgr:beforeWifiAction(callback)
    if type(callback) == "function" then callback() end
end
function NetworkMgr:afterWifiAction(callback)
    if type(callback) == "function" then callback() end
end
function NetworkMgr:setWifiEnable() return true end
function NetworkMgr:getWifiMenuTable() return nil end
register("NetworkMgr", NetworkMgr)
register("ui/network/manager", NetworkMgr)

-- luasettings
local LuaSettings = {}
LuaSettings.__index = LuaSettings

local function serialize(value, depth)
    depth = depth or 0
    local t = type(value)
    if t == "string" then return string.format("%q", value)
    elseif t == "number" or t == "boolean" then return tostring(value)
    elseif t == "table" and depth < 12 then
        local parts = { "{" }
        local n = #value
        for i = 1, n do
            parts[#parts + 1] = serialize(value[i], depth + 1) .. ","
        end
        for k, v in pairs(value) do
            local numeric_item = type(k) == "number" and k >= 1 and k <= n and math.floor(k) == k
            if not numeric_item then
                local key
                if type(k) == "string" and k:match("^[%a_][%w_]*$") then
                    key = k
                else
                    key = "[" .. serialize(k, depth + 1) .. "]"
                end
                parts[#parts + 1] = key .. "=" .. serialize(v, depth + 1) .. ","
            end
        end
        parts[#parts + 1] = "}"
        return table.concat(parts)
    end
    return "nil"
end

function LuaSettings:extend(o)
    o = o or {}
    setmetatable(o, self)
    self.__index = self
    return o
end

function LuaSettings:new(o)
    o = self:extend(o or {})
    o.file = o.file or (DATA_DIR .. "/settings.lua")
    o.data = o.data or {}
    o:read()
    return o
end

function LuaSettings:read()
    local data = read_file(self.file)
    if data then
        local chunk = loadstring(data)
        if chunk then
            local ok, t = pcall(chunk)
            if ok and type(t) == "table" then self.data = t end
        end
    end
    return self
end

function LuaSettings:flush()
    os_bridge_mkdir(DATA_DIR)
    write_file(self.file, "return " .. serialize(self.data))
    return self
end

function LuaSettings:readSetting(key, default)
    local value = self.data[key]
    if value == nil then return default end
    return value
end

function LuaSettings:saveSetting(key, value)
    self.data[key] = value
    return self:flush()
end

function LuaSettings:delSetting(key)
    self.data[key] = nil
    return self:flush()
end

function LuaSettings:exists()
    return file_exists(self.file)
end

function LuaSettings:hasNotReaderSetting(key)
    return self.data[key] == nil
end

register("luasettings", LuaSettings)
G_reader_settings = LuaSettings:new{ file = DATA_DIR .. "/koreader_settings.lua" }

-- socket.http and ltn12: requests go through the app (NSURLSession).
local ltn12 = { source = {}, sink = {}, filter = {}, pump = {} }
function ltn12.source.string(s)
    local done = false
    return function()
        if done then return nil end
        done = true
        return s
    end
end
function ltn12.source.empty() return function() return nil end end
function ltn12.sink.table(t)
    return function(chunk)
        if chunk then table.insert(t, chunk) end
        return 1
    end
end
function ltn12.sink.concat()
    local parts = {}
    return function(chunk)
        if chunk then parts[#parts + 1] = chunk end
        return 1
    end
end
function ltn12.sink.null() return function() return 1 end end
function ltn12.pump.all(src, snk)
    while true do
        local chunk, err = src()
        if not chunk then break end
        local ok, pump_err = snk(chunk)
        if not ok then return nil, pump_err end
    end
    snk(nil)
    return 1
end
ltn12.pump.step = ltn12.pump.all
function ltn12.filter.chain(...)
    local filters = { ... }
    return function(chunk)
        for i = 1, #filters do
            local f = filters[i]
            if type(f) == "function" then chunk = f(chunk) end
        end
        return chunk
    end
end
register("ltn12", ltn12)

local function collect_source(src)
    if type(src) == "string" then return src end
    if type(src) == "function" then
        local parts = {}
        while true do
            local chunk = src()
            if not chunk then break end
            parts[#parts + 1] = chunk
        end
        return table.concat(parts)
    end
    return nil
end

local http = {}
http.TIMEOUT = 60
http.PORT = 80
http.USERAGENT = "OpenShelf"
function http.request(url_or_request, body, headers)
    local url, method, req_headers, sink, source
    if type(url_or_request) == "table" then
        url = url_or_request.url
        method = url_or_request.method
        req_headers = url_or_request.headers
        sink = url_or_request.sink
        source = url_or_request.source
        body = collect_source(source)
    else
        url = url_or_request
        req_headers = headers
    end
    local status, res = os_bridge_http(url or "", method or (body and "POST" or "GET"), body or "", req_headers or {})
    if not status then
        return nil, res
    end
    if type(sink) == "function" then
        sink(res)
        sink(nil)
    end
    local status_line = "HTTP/1.1 " .. tostring(status) .. (status == 200 and " OK" or "")
    return res, status, {}, status_line
end
register("socket.http", http)

local socket = {}
socket.http = http
socket.TIMEOUT = 60
function socket.sleep(seconds) os_bridge_sleep(tonumber(seconds) or 0) end
function socket.gettime() return os.time() end
function socket.tcp() return nil, "not supported" end
register("socket", socket)

-- Geometry, events, fonts.
local Geom = {}
Geom.__index = Geom
function Geom:new(o)
    o = o or {}
    setmetatable(o, self)
    return o
end
function Geom:copy()
    local c = {}
    for k, v in pairs(self) do c[k] = v end
    return setmetatable(c, Geom)
end
function Geom:add(other)
    local c = self:copy()
    c.x = (c.x or 0) + (other.x or 0)
    c.y = (c.y or 0) + (other.y or 0)
    return c
end
function Geom:join(other)
    local x1, y1 = self.x or 0, self.y or 0
    local x2, y2 = other.x or x1, other.y or y1
    return Geom:new{ x = math.min(x1, x2), y = math.min(y1, y2), w = math.max((self.w or 0) + x1, x2 + (other.w or 0)) - math.min(x1, x2), h = math.max((self.h or 0) + y1, y2 + (other.h or 0)) - math.min(y1, y2) }
end
register("ui/geometry", Geom)

local Event = {}
Event.__index = Event
function Event:new(handler, ...)
    return setmetatable({ handler = handler, args = { ... }, nargs = select("#", ...) }, self)
end
register("ui/event", Event)

local Font = {}
function Font:getFace(name, size) return { name = name, size = size } end
function Font:getFontSizeToFitHeight(...) return 12 end
function Font:getFace(...) return {} end
register("ui/font", Font)

local Size = {}
function Size:new(o) return o or {} end
register("ui/size", Size)

-- Widget classes.
local WidgetContainer = Widget:extend{}
local FrameContainer = WidgetContainer:extend{}
local CenterContainer = WidgetContainer:extend{}
local HorizontalGroup = WidgetContainer:extend{}
local VerticalGroup = WidgetContainer:extend{}
local LinearLayout = WidgetContainer:extend{}
local OverlapGroup = WidgetContainer:extend{}
local MovableContainer = WidgetContainer:extend{}
local InputContainer = WidgetContainer:extend{}
InputContainer.handleEvent = function() return false end

local InfoMessage = Widget:extend{ _os_kind = "infomessage" }
local ConfirmBox = Widget:extend{ _os_kind = "confirmbox" }
local ButtonDialog = Widget:extend{ _os_kind = "buttondialog" }
local InputDialog = Widget:extend{ _os_kind = "inputdialog" }
function InputDialog:getInput() return self.input or "" end
local TextView = Widget:extend{ _os_kind = "textview" }
local TextBoxWidget = Widget:extend{ _os_kind = "textview" }
local ScrollTextWidget = Widget:extend{ _os_kind = "textview" }
local Menu = Widget:extend{ _os_kind = "menu" }
local KeyValuePage = Widget:extend{ _os_kind = "textview" }
function KeyValuePage:getText() return "" end

register("ui/widget/container/widgetcontainer", WidgetContainer)
register("ui/widget/container/framecontainer", FrameContainer)
register("ui/widget/container/centercontainer", CenterContainer)
register("ui/widget/container/movablecontainer", MovableContainer)
register("ui/widget/container/inputcontainer", InputContainer)
register("ui/widget/container/eventlistener", Widget)
register("ui/widget/eventlistener", Widget)
register("ui/widget/centercontainer", CenterContainer)
register("ui/widget/horizontalgroup", HorizontalGroup)
register("ui/widget/verticalgroup", VerticalGroup)
register("ui/widget/linearlayout", LinearLayout)
register("ui/widget/overlapgroup", OverlapGroup)
register("ui/widget/infomessage", InfoMessage)
register("ui/widget/confirmbox", ConfirmBox)
register("ui/widget/buttondialog", ButtonDialog)
register("ui/widget/inputdialog", InputDialog)
register("ui/widget/textview", TextView)
register("ui/widget/textboxwidget", TextBoxWidget)
register("ui/widget/scrolltextwidget", ScrollTextWidget)
register("ui/widget/menu", Menu)
register("ui/widget/keyvaluepage", KeyValuePage)
for _, name in ipairs({ "ui/widget/button", "ui/widget/iconbutton", "ui/widget/togglebutton", "ui/widget/container/buttoncontainer", "ui/widget/container/rightcontainer", "ui/widget/container/topcontainer", "ui/widget/container/bottomcontainer", "ui/widget/container/leftcontainer", "ui/widget/container/underlinecontainer", "ui/widget/horizontalseparator", "ui/widget/line", "ui/widget/icon", "ui/widget/imagewidget" }) do
    register(name, Widget:extend{})
end

-- dispatcher
local Dispatcher = { _actions = {} }
function Dispatcher:registerAction(id, def) self._actions[id] = def end
function Dispatcher:getAction(id) return self._actions[id] end
function Dispatcher:addSubmenuItemTable() end
register("dispatcher", Dispatcher)

-- UIManager
local UIManager = { widget_stack = {} }

local function ordered_items(t)
    local out = {}
    if type(t) ~= "table" then return out end
    if #t > 0 then
        for _, v in ipairs(t) do out[#out + 1] = v end
        return out
    end
    for _, v in pairs(t) do out[#out + 1] = v end
    return out
end

local function item_text(item)
    local text = item.text
    if type(text) ~= "string" and type(item.text_func) == "function" then
        local ok, res = pcall(item.text_func)
        if ok and type(res) == "string" then text = res end
    end
    if type(text) ~= "string" then text = tostring(text or "") end
    return text
end

function UIManager:show(widget)
    if type(widget) ~= "table" then return end
    local kind = widget._os_kind
    if kind == "infomessage" or kind == "textview" then
        local title = type(widget.title) == "string" and widget.title or ""
        local text = widget.text
        if type(text) ~= "string" then text = tostring(text or "") end
        os_bridge_message(title, text)
        if type(widget.dismiss_callback) == "function" then pcall(widget.dismiss_callback) end
    elseif kind == "confirmbox" then
        local title = type(widget.title) == "string" and widget.title or ""
        local text = widget.text
        if type(text) ~= "string" then text = tostring(text or "") end
        local ok = os_bridge_confirm(title, text, widget.ok_text or "OK", widget.cancel_text or "Cancel")
        if ok then
            if type(widget.ok_callback) == "function" then pcall(widget.ok_callback) end
        else
            if type(widget.cancel_callback) == "function" then pcall(widget.cancel_callback) end
        end
    elseif kind == "buttondialog" then
        local labels, callbacks = {}, {}
        for _, row in ipairs(widget.buttons or {}) do
            for _, btn in ipairs(row) do
                labels[#labels + 1] = tostring(btn.text or "?")
                callbacks[#callbacks + 1] = btn.callback
            end
        end
        if #labels > 0 then
            local choice = os_bridge_buttons(tostring(widget.title or ""), tostring(widget.text or ""), labels)
            if choice and choice > 0 and type(callbacks[choice]) == "function" then
                pcall(callbacks[choice])
            end
        end
    elseif kind == "inputdialog" then
        local title = tostring(widget.title or "")
        local text = tostring(widget.description or widget.hint or "")
        local initial = tostring(widget.input or "")
        local hint = tostring(widget.hint or "")
        local result = os_bridge_input(title, text, initial, hint)
        local buttons = {}
        for _, row in ipairs(widget.buttons or {}) do
            for _, btn in ipairs(row) do buttons[#buttons + 1] = btn end
        end
        if result ~= nil then
            widget.input = result
            local pressed = false
            for _, btn in ipairs(buttons) do
                if not pressed and type(btn.callback) == "function" and (btn.is_enter or #buttons == 1) then
                    pressed = true
                    pcall(btn.callback)
                end
            end
        else
            for _, btn in ipairs(buttons) do
                if btn.is_enter ~= true and type(btn.callback) == "function" then
                    pcall(btn.callback)
                    break
                end
            end
        end
    elseif kind == "menu" then
        local labels, callbacks = {}, {}
        for _, item in ipairs(ordered_items(widget.item_table)) do
            if type(item) == "table" and type(item.callback) == "function" and not item.separator then
                labels[#labels + 1] = item_text(item)
                callbacks[#callbacks + 1] = item.callback
            end
        end
        if #labels > 0 then
            local choice = os_bridge_buttons(tostring(widget.title or ""), "", labels)
            if choice and choice > 0 and type(callbacks[choice]) == "function" then
                pcall(callbacks[choice])
            end
        end
    end
    return true
end

function UIManager:close() end
function UIManager:showMessage(text) os_bridge_message("", tostring(text)) end
function UIManager:nextTick(fn) if type(fn) == "function" then pcall(fn) end end
function UIManager:scheduleIn(delay, fn) if type(fn) == "function" then pcall(fn) end end
function UIManager:scheduleInSec(delay, fn) if type(fn) == "function" then pcall(fn) end end
function UIManager:unschedule() end
function UIManager:handleEvent() return false end
function UIManager:broadcastEvent() return false end
function UIManager:sendEvent() return false end
function UIManager:setRefreshMode() end
function UIManager:setDithered() end
function UIManager:getTouchEnabled() return true end
function UIManager:isWidgetTypeShown() return false end
function UIManager:getTopmostVisibleWidget() return nil end
register("ui/uimanager", UIManager)

--------------------------------------------------------------------------
-- Plugin loading and menu conversion.
--------------------------------------------------------------------------

local OS_REFS = {}
local OS_TABLES = {}
local OS_TABLE_IDS = setmetatable({}, { __mode = "k" })

local function store_ref(fn)
    local n = #OS_REFS + 1
    OS_REFS[n] = fn
    return n
end

local function store_table(t)
    local id = OS_TABLE_IDS[t]
    if not id then
        id = #OS_TABLES + 1
        OS_TABLES[id] = t
        OS_TABLE_IDS[t] = id
    end
    return id
end

local convert_item

local function convert_list(items)
    local out = {}
    if type(items) ~= "table" then return out end
    local count = #items
    if count > 0 then
        for i = 1, count do
            local converted = convert_item(items[i])
            if converted then out[#out + 1] = converted end
        end
        return out
    end
    local named = {}
    for _, item in pairs(items) do
        local converted = convert_item(item)
        if converted then named[#named + 1] = converted end
    end
    table.sort(named, function(a, b)
        return tostring(a.title or ""):lower() < tostring(b.title or ""):lower()
    end)
    return named
end

convert_item = function(item)
    if type(item) ~= "table" then return nil end
    if item.separator then return { separator = true } end
    local title = item.text
    if type(title) ~= "string" and type(item.text_func) == "function" then
        local ok, res = pcall(item.text_func)
        if ok and type(res) == "string" then title = res end
    end
    if type(title) ~= "string" then
        if item.sub_item_table or item.sub_item_table_func or item.callback then
            title = "?"
        else
            return nil
        end
    end
    local out = { title = title, enabled = true, checked = false }
    if type(item.enabled_func) == "function" then
        local ok, res = pcall(item.enabled_func)
        out.enabled = ok and res and true or false
    elseif item.enabled == false then
        out.enabled = false
    end
    if type(item.checked_func) == "function" then
        local ok, res = pcall(item.checked_func)
        out.checked = ok and res and true or false
    elseif item.checked ~= nil then
        out.checked = item.checked and true or false
    end
    if type(item.callback) == "function" then
        out.callback = store_ref(item.callback)
    end
    if type(item.sub_item_table) == "table" then
        out.submenu = store_table(item.sub_item_table)
    elseif type(item.sub_item_table_func) == "function" then
        out.submenu_func = store_ref(item.sub_item_table_func)
    end
    return out
end

function OS_MenuByID(id)
    local items = OS_TABLES[id]
    if type(items) ~= "table" then return {} end
    return convert_list(items)
end

function OS_EvalMenuRef(ref)
    local fn = OS_REFS[ref]
    if type(fn) ~= "function" then return nil, "The menu function was not found." end
    local ok, res = pcall(fn)
    if not ok then return nil, tostring(res) end
    if type(res) ~= "table" then return nil, "The menu function returned no menu." end
    return store_table(res)
end

function OS_CallRef(ref)
    local fn = OS_REFS[ref]
    if type(fn) ~= "function" then return false, "The menu action was not found." end
    local ok, err = pcall(fn)
    if not ok then return false, tostring(err) end
    return true
end

function OS_Prepare(plugin_dir, plugin_name)
    OS_PLUGIN_DIR = plugin_dir
    package.path = plugin_dir .. "/?.lua;" .. plugin_dir .. "/?/init.lua;" .. package.path

    local meta_ok, meta = pcall(function() return dofile(plugin_dir .. "/_meta.lua") end)
    if meta_ok and type(meta) == "table" then OS_META = meta else OS_META = {} end
    if type(OS_META.fullname) == "string" and OS_META.fullname ~= "" then
        OS_META_FULLNAME = OS_META.fullname
    else
        OS_META_FULLNAME = plugin_name
    end
    if type(OS_META.description) == "string" then
        OS_META_DESCRIPTION = OS_META.description
    else
        OS_META_DESCRIPTION = ""
    end

    local chunk, load_err = loadfile(plugin_dir .. "/main.lua")
    if not chunk then
        return false, "The plugin could not be read: " .. tostring(load_err)
    end
    local ok, plugin_class = xpcall(chunk, debug.traceback)
    if not ok then return false, tostring(plugin_class) end
    if type(plugin_class) ~= "table" then
        return false, "main.lua did not return a plugin class."
    end
    if plugin_class.disabled then
        return false, "This plugin is disabled in its main.lua file."
    end

    local ui = {
        menu = {
            registerToMainMenu = function(_, plugin) end,
        },
        document = {},
        view = {},
        dialog = { modal = false },
    }
    ui.showMessage = function(_, text) os_bridge_message("", tostring(text)) end
    ui.handleEvent = function() return false end
    ui.broadcastEvent = function() return false end
    ui.sendEvent = function() return false end
    ui.getCurrentFile = function() return nil end

    local ok2, plugin = xpcall(function() return plugin_class:new{ ui = ui } end, debug.traceback)
    if not ok2 then return false, tostring(plugin) end
    if type(plugin) ~= "table" then return false, "The plugin could not start." end
    OS_PLUGIN = plugin
    OS_UI = ui

    local menu_items = {}
    local menu_error = nil
    if type(plugin.addToMainMenu) == "function" then
        local ok3, err3 = pcall(function() plugin:addToMainMenu(menu_items) end)
        if not ok3 then menu_error = tostring(err3) end
    end
    OS_MENU_ERROR = menu_error
    OS_TopMenuID = store_table(menu_items)
    return true
end
