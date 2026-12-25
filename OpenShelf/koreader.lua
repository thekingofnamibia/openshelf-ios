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

-- gettext: Open Shelf does not translate plugin text, but plugins can call
-- the same fields and functions as KOReader's gettext module.
local gettext = {
    context = {}, translation = {}, current_lang = "C",
    dirname = "l10n", textdomain = "koreader",
}
local function default_plural(n)
    if n == 1 then return 0 end
    return 1
end
gettext.getPlural = default_plural
function gettext.wrapUntranslated(text) return text end
gettext.wrapUntranslated_nowrap = gettext.wrapUntranslated
function gettext.changeLang(new_lang)
    gettext.context = {}
    gettext.translation = {}
    gettext.current_lang = "C"
    if new_lang == nil or new_lang == "" or new_lang == "C" or tostring(new_lang):match("^en") then
        gettext.getPlural = default_plural
        return true
    end
    gettext.current_lang = tostring(new_lang)
    gettext.getPlural = default_plural
    return true
end
function gettext.ngettext(msgid, msgid_plural, n)
    if gettext.getPlural(n) == 0 then return msgid end
    return msgid_plural
end
function gettext.pgettext(msgctxt, msgid) return msgid end
function gettext.npgettext(msgctxt, msgid, msgid_plural, n)
    if gettext.getPlural(n) == 0 then return msgid end
    return msgid_plural
end
setmetatable(gettext, { __call = function(_, s) return s end })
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
local HOME_DIR = OS_PATHS.home_dir or BOOKS_DIR
local SCREEN_WIDTH, SCREEN_HEIGHT, SCREEN_DPI = 600, 800, 167
if type(os_bridge_screen_size) == "function" then
    local ok, w, h, dpi = pcall(os_bridge_screen_size)
    if ok then
        w, h, dpi = tonumber(w), tonumber(h), tonumber(dpi)
        if w and h and w > 0 and h > 0 then
            SCREEN_WIDTH, SCREEN_HEIGHT = w, h
            if dpi and dpi > 0 then SCREEN_DPI = dpi end
        end
    end
end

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

local function deep_equal(a, b, seen)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    seen = seen or {}
    if seen[a] == b then return true end
    seen[a] = b
    for k, v in pairs(a) do
        if not deep_equal(v, b[k], seen) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end

-- util
local util = {}
util.trim = trim_str
util.split = split_str
util.tableDeepCopy = deep_copy
util.tableDeepCompare = deep_equal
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

function ffiUtil.realpath(path)
    if type(path) ~= "string" then return nil end
    if path == "" then return path end
    local absolute = path:sub(1, 1) == "/"
    local parts = {}
    for part in path:gmatch("[^/]+") do
        if part == ".." then
            if #parts > 0 and parts[#parts] ~= ".." then
                table.remove(parts)
            elseif not absolute then
                parts[#parts + 1] = ".."
            end
        elseif part ~= "." then
            parts[#parts + 1] = part
        end
    end
    local out = table.concat(parts, "/")
    if absolute then return "/" .. out end
    if out == "" then return "." end
    return out
end

function ffiUtil.getNonOSBuild() return false end
register("ffi/util", ffiUtil)

-- Many KOReader plugins call these helpers on util, not on ffi/util.
util.splitFilePathName = ffiUtil.splitFilePathName
util.splitFileName = ffiUtil.splitFileName
util.getFileNameSuffix = ffiUtil.getFileNameSuffix
util.getLastDirName = ffiUtil.getLastDirName
util.splitToChars = ffiUtil.splitToChars
util.joinPath = ffiUtil.joinPath
util.fileExists = file_exists
util.getFileSize = ffiUtil.getFileSize
util.readFromFile = read_file
util.writeToFile = write_file
util.realpath = ffiUtil.realpath
util.cleanFileName = function(name)
    return (tostring(name):gsub('[\\/:*?"<>|%c]', "_"))
end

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
    isAlwaysPortrait = false, model = "OpenShelf",
    screen_saver_mode = false, hasBattery = true, hasKeyboard = false,
    home_dir = HOME_DIR, display_dpi = SCREEN_DPI,
}
function Device:isTouchDevice() return true end
function Device:hasMultitouch() return true end
function Device:hasGSensor() return false end
function Device:hasEinkScreen() return false end
function Device:hasFrontlight() return false end
function Device:hasNaturalLight() return false end
function Device:hasKeys() return false end
function Device:hasWifiToggle() return false end
function Device:hasColorScreen() return true end
function Device:canRestart() return false end
function Device:isCharging() return false end
function Device:getBatteryLevel() return 100 end
function Device:getDeviceScreenDpi() return self.display_dpi or SCREEN_DPI end
function Device:getDeviceScreenDPI() return self.display_dpi or SCREEN_DPI end
function Device:setScreenDPI(dpi)
    if Device.screen then Device.screen:setDPI(dpi) end
    self.display_dpi = (Device.screen and Device.screen:getDPI()) or SCREEN_DPI
end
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
function NetworkMgr:willRerunWhenOnline(callback) return self:runWhenOnline(callback) end
function NetworkMgr:willRerunWhenConnected(callback) return self:runWhenOnline(callback) end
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

-- require("luasettings"):open(path) returns a settings object for that file.
function LuaSettings:open(file)
    return LuaSettings:new{ file = file }
end

register("luasettings", LuaSettings)
G_reader_settings = LuaSettings:new{ file = DATA_DIR .. "/koreader_settings.lua" }

-- ui/downloadmgr: in KOReader this picks a download folder. Open Shelf uses
-- the download setting, or the books folder when none is set.
local DownloadMgr = {}
DownloadMgr.__index = DownloadMgr
function DownloadMgr:new(from_o)
    local o = from_o or {}
    setmetatable(o, self)
    return o
end
function DownloadMgr:chooseDir(dir)
    local path = dir
    if not path and G_reader_settings then
        local download_dir = G_reader_settings:readSetting("download_dir")
        if download_dir then
            path = ffiUtil.realpath(download_dir .. "/..") or download_dir
        else
            path = G_reader_settings:readSetting("lastdir")
        end
    end
    path = path or BOOKS_DIR
    local PathChooserClass = require("ui/widget/pathchooser")
    local chooser = PathChooserClass:new{
        title = self.title,
        select_file = false,
        show_files = false,
        path = path,
        onConfirm = function(dir_path)
            if type(self.onConfirm) == "function" then self.onConfirm(dir_path) end
        end,
    }
    require("ui/uimanager"):show(chooser)
    return chooser
end
register("ui/downloadmgr", DownloadMgr)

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

-- socket.url: URL parsing, building and escaping, as in LuaSocket.
local url = {}
function url.escape(s)
    return (tostring(s or ""):gsub("([^A-Za-z0-9_])", function(c)
        return string.format("%%%02x", string.byte(c))
    end))
end
function url.unescape(s)
    return (tostring(s or ""):gsub("%%(%x%x)", function(hex)
        return string.char(tonumber(hex, 16))
    end))
end
function url.parse(u, default)
    local parsed = {}
    for k, v in pairs(default or {}) do parsed[k] = v end
    if type(u) ~= "string" or u == "" then return nil, "invalid url" end
    u = u:gsub("^([%w][%w%+%-%.]*):", function(s) parsed.scheme = s; return "" end)
    u = u:gsub("^//([^/%?#]*)", function(a) parsed.authority = a; return "" end)
    u = u:gsub("#(.*)$", function(f) parsed.fragment = f; return "" end)
    u = u:gsub("%?(.*)", function(q) parsed.query = q; return "" end)
    u = u:gsub(";(.*)", function(p) parsed.params = p; return "" end)
    if u ~= "" then parsed.path = u end
    local authority = parsed.authority
    if not authority then return parsed end
    authority = authority:gsub("^([^@]*)@", function(ui) parsed.userinfo = ui; return "" end)
    authority = authority:gsub(":([^:%]]*)$", function(p) parsed.port = p; return "" end)
    if authority ~= "" then parsed.host = authority end
    local userinfo = parsed.userinfo
    if not userinfo then return parsed end
    userinfo = userinfo:gsub(":([^:]*)$", function(p) parsed.password = p; return "" end)
    parsed.user = userinfo
    return parsed
end
function url.build(parsed)
    local u = parsed.path or ""
    if parsed.params then u = u .. ";" .. parsed.params end
    if parsed.query then u = u .. "?" .. parsed.query end
    local authority = parsed.authority
    local host = parsed.host
    if host then
        authority = host
        if parsed.port then authority = authority .. ":" .. tostring(parsed.port) end
        local userinfo = parsed.userinfo
        if parsed.user then
            userinfo = parsed.user
            if parsed.password then userinfo = userinfo .. ":" .. parsed.password end
        end
        if userinfo then authority = userinfo .. "@" .. authority end
    end
    if authority then u = "//" .. authority .. u end
    if parsed.scheme then u = parsed.scheme .. ":" .. u end
    if parsed.fragment then u = u .. "#" .. parsed.fragment end
    return u
end
function url.parse_path(path)
    path = path or ""
    local parsed = {}
    for seg in path:gmatch("[^/]+") do parsed[#parsed + 1] = url.unescape(seg) end
    if path:sub(1, 1) == "/" then parsed.is_absolute = 1 end
    if path:sub(-1) == "/" then parsed.is_directory = 1 end
    return parsed
end
function url.build_path(parsed)
    local path = table.concat(parsed, "/")
    if parsed.is_absolute then path = "/" .. path end
    if parsed.is_directory and path:sub(-1) ~= "/" then path = path .. "/" end
    return path
end
function url.absolute(base_url, relative_url)
    if type(relative_url) ~= "string" then return nil end
    if relative_url:match("^%a[%w%+%-%.]*:") then return relative_url end
    local base = base_url
    if type(base) == "string" then base = url.parse(base) end
    if type(base) ~= "table" then return relative_url end
    if relative_url:sub(1, 2) == "//" then
        local rel = url.parse(relative_url) or {}
        rel.scheme = base.scheme
        return url.build(rel)
    end
    local rel = url.parse(relative_url) or {}
    rel.scheme = base.scheme
    rel.authority = base.authority
    rel.host = base.host
    rel.port = base.port
    rel.userinfo = base.userinfo
    rel.user = base.user
    rel.password = base.password
    if relative_url:sub(1, 1) == "/" then return url.build(rel) end
    if rel.path == nil then
        rel.path = base.path
        if rel.query == nil and rel.params == nil then
            rel.query = base.query
            rel.params = base.params
        end
        return url.build(rel)
    end
    local base_path = base.path or "/"
    local dir = base_path:match("^(.*)/") or ""
    local merged = dir .. "/" .. rel.path
    local out = {}
    for seg in merged:gmatch("[^/]+") do
        if seg == ".." then
            if #out > 0 then table.remove(out) end
        elseif seg ~= "." then
            out[#out + 1] = seg
        end
    end
    local prefix = merged:sub(1, 1) == "/" and "/" or ""
    rel.path = prefix .. table.concat(out, "/")
    if relative_url:sub(-1) == "/" and rel.path:sub(-1) ~= "/" then rel.path = rel.path .. "/" end
    return url.build(rel)
end
register("socket.url", url)

local socket = {}
socket.http = http
socket.url = url
socket.TIMEOUT = 60
function socket.sleep(seconds) os_bridge_sleep(tonumber(seconds) or 0) end
function socket.gettime() return os.time() end
function socket.tcp() return nil, "not supported" end
register("socket", socket)

local socketutil = { _timeout = 60 }
function socketutil:set_timeout(seconds) self._timeout = tonumber(seconds) or 60 end
function socketutil:reset_timeout() self._timeout = 60 end
function socketutil:get_timeout() return self._timeout end
register("socketutil", socketutil)

-- json: json.decode(text) and json.encode(value), as plugins use them.
local json = {}
json.null = setmetatable({}, { __tostring = function() return "null" end })

local function json_error(pos, message)
    error({ json_error = true, message = "JSON error at position " .. tostring(pos) .. ": " .. message }, 0)
end

local function json_utf8(cp)
    if cp < 0x80 then return string.char(cp) end
    if cp < 0x800 then
        return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
    end
    if cp < 0x10000 then
        return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
    end
    return string.char(0xF0 + math.floor(cp / 0x40000), 0x80 + math.floor(cp / 0x1000) % 0x40, 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
end

local function json_skip_ws(s, i)
    local _, e = s:find("^[ \t\r\n]*", i)
    return (e or i - 1) + 1
end

local function json_parse_string(s, i)
    i = i + 1
    local out = {}
    while true do
        local c = s:sub(i, i)
        if c == "" then json_error(i, "unfinished string") end
        if c == '"' then return table.concat(out), i + 1 end
        if c == "\\" then
            local n = s:sub(i + 1, i + 1)
            if n == '"' or n == "\\" or n == "/" then out[#out + 1] = n; i = i + 2
            elseif n == "b" then out[#out + 1] = "\b"; i = i + 2
            elseif n == "f" then out[#out + 1] = "\f"; i = i + 2
            elseif n == "n" then out[#out + 1] = "\n"; i = i + 2
            elseif n == "r" then out[#out + 1] = "\r"; i = i + 2
            elseif n == "t" then out[#out + 1] = "\t"; i = i + 2
            elseif n == "u" then
                local hex = s:sub(i + 2, i + 5)
                if not hex:match("^%x%x%x%x$") then json_error(i, "bad unicode escape") end
                local cp = tonumber(hex, 16)
                i = i + 6
                if cp >= 0xD800 and cp <= 0xDBFF and s:sub(i, i + 1) == "\\u" then
                    local hex2 = s:sub(i + 2, i + 5)
                    if hex2:match("^%x%x%x%x$") then
                        local low = tonumber(hex2, 16)
                        if low >= 0xDC00 and low <= 0xDFFF then
                            cp = 0x10000 + (cp - 0xD800) * 0x400 + (low - 0xDC00)
                            i = i + 6
                        end
                    end
                end
                if cp >= 0xD800 and cp <= 0xDFFF then cp = 0xFFFD end
                out[#out + 1] = json_utf8(cp)
            else
                json_error(i, "bad escape character")
            end
        elseif c:byte() < 32 then
            json_error(i, "control character in string")
        else
            local j = s:find('[%z\1-\31\\"]', i)
            if not j then json_error(i, "unfinished string") end
            out[#out + 1] = s:sub(i, j - 1)
            i = j
        end
    end
end

local function json_parse_number(s, i)
    local rest = s:sub(i)
    local text = rest:match("^-?%d+%.%d+[eE][+-]?%d+") or rest:match("^-?%d+%.%d+")
        or rest:match("^-?%d+[eE][+-]?%d+") or rest:match("^-?%d+")
    if not text then json_error(i, "bad value") end
    local value = tonumber(text)
    if not value then json_error(i, "bad number") end
    return value, i + #text
end

local json_parse_value
json_parse_value = function(s, i)
    i = json_skip_ws(s, i)
    local c = s:sub(i, i)
    if c == "" then json_error(i, "unexpected end of data") end
    if c == "{" then
        local obj = {}
        i = json_skip_ws(s, i + 1)
        if s:sub(i, i) == "}" then return obj, i + 1 end
        while true do
            i = json_skip_ws(s, i)
            if s:sub(i, i) ~= '"' then json_error(i, "expected a string key") end
            local key, next_i = json_parse_string(s, i)
            i = json_skip_ws(s, next_i)
            if s:sub(i, i) ~= ":" then json_error(i, "expected ':'") end
            local val
            val, i = json_parse_value(s, i + 1)
            obj[key] = val
            i = json_skip_ws(s, i)
            local sep = s:sub(i, i)
            if sep == "," then i = i + 1
            elseif sep == "}" then return obj, i + 1
            else json_error(i, "expected ',' or '}'") end
        end
    elseif c == "[" then
        local arr = {}
        local n = 0
        i = json_skip_ws(s, i + 1)
        if s:sub(i, i) == "]" then return arr, i + 1 end
        while true do
            local val
            val, i = json_parse_value(s, i)
            n = n + 1
            -- Keep the place of a null so later items keep their index.
            if val == nil then val = json.null end
            arr[n] = val
            i = json_skip_ws(s, i)
            local sep = s:sub(i, i)
            if sep == "," then i = i + 1
            elseif sep == "]" then return arr, i + 1
            else json_error(i, "expected ',' or ']'") end
        end
    elseif c == '"' then return json_parse_string(s, i)
    elseif c == "t" and s:sub(i, i + 3) == "true" then return true, i + 4
    elseif c == "f" and s:sub(i, i + 4) == "false" then return false, i + 5
    elseif c == "n" and s:sub(i, i + 3) == "null" then return nil, i + 4
    else return json_parse_number(s, i) end
end

function json.decode(text)
    if type(text) ~= "string" then return nil, "Expected a string." end
    local ok, value, next_i = pcall(json_parse_value, text, 1)
    if not ok then
        if type(value) == "table" and value.json_error then return nil, value.message end
        return nil, tostring(value)
    end
    local i = json_skip_ws(text, next_i or 1)
    if i <= #text then
        return nil, "JSON error at position " .. tostring(i) .. ": extra data after the value"
    end
    return value
end

local function json_escape_string(s)
    return (s:gsub('[%z\1-\31\\"]', function(c)
        if c == '"' then return '\\"' end
        if c == "\\" then return "\\\\" end
        if c == "\n" then return "\\n" end
        if c == "\r" then return "\\r" end
        if c == "\t" then return "\\t" end
        if c == "\b" then return "\\b" end
        if c == "\f" then return "\\f" end
        return string.format("\\u%04x", string.byte(c))
    end))
end

local function json_encode_value(v, seen, depth)
    if v == json.null then return "null" end
    local t = type(v)
    if t == "nil" then return "null" end
    if t == "boolean" then return v and "true" or "false" end
    if t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then return nil, "Cannot encode NaN or infinity." end
        if v == math.floor(v) and math.abs(v) < 1e18 then return string.format("%.0f", v) end
        for _, fmt in ipairs({ "%.15g", "%.16g", "%.17g" }) do
            local num = string.format(fmt, v)
            if tonumber(num) == v then return num end
        end
        return string.format("%.17g", v)
    end
    if t == "string" then return '"' .. json_escape_string(v) .. '"' end
    if t ~= "table" then return nil, "Cannot encode a " .. t .. " value." end
    if depth > 40 then return nil, "The table is too deep" end
    if seen[v] then return nil, "The table has a loop" end
    seen[v] = true
    local count, max_index, is_array = 0, 0, true
    for k in pairs(v) do
        count = count + 1
        if type(k) == "number" and k >= 1 and math.floor(k) == k then
            if k > max_index then max_index = k end
        else
            is_array = false
        end
    end
    if count == 0 then
        seen[v] = nil
        return "{}"
    end
    local parts = {}
    if is_array and max_index == count then
        for i = 1, count do
            local enc, err = json_encode_value(v[i], seen, depth + 1)
            if not enc then seen[v] = nil; return nil, err end
            parts[i] = enc
        end
        seen[v] = nil
        return "[" .. table.concat(parts, ",") .. "]"
    end
    local n = 0
    for k, item in pairs(v) do
        if type(k) ~= "string" and type(k) ~= "number" then
            seen[v] = nil
            return nil, "A table key must be a string or a number."
        end
        local enc, err = json_encode_value(item, seen, depth + 1)
        if not enc then seen[v] = nil; return nil, err end
        n = n + 1
        parts[n] = '"' .. json_escape_string(tostring(k)) .. '":' .. enc
    end
    seen[v] = nil
    return "{" .. table.concat(parts, ",") .. "}"
end

function json.encode(value)
    local out, err = json_encode_value(value, {}, 0)
    if not out then return nil, err end
    return out
end
register("json", json)

-- ffi/sha2: hashes and HMAC, as in KOReader's ffi/sha2 module.
-- In the app, os_bridge_hash makes the hash with the system library.
-- The pure Lua code below gives the same results when it is missing.
do
    local sha2 = {}

    local function sha_band(a, b)
        local res, bit = 0, 1
        while a > 0 and b > 0 do
            local ra = a % 2
            local rb = b % 2
            if ra == 1 and rb == 1 then res = res + bit end
            a = (a - ra) / 2
            b = (b - rb) / 2
            bit = bit * 2
        end
        return res
    end

    local function sha_bor(a, b)
        local res, bit = 0, 1
        while a > 0 or b > 0 do
            local ra = a % 2
            local rb = b % 2
            if ra == 1 or rb == 1 then res = res + bit end
            a = (a - ra) / 2
            b = (b - rb) / 2
            bit = bit * 2
        end
        return res
    end

    local function sha_bxor(a, b)
        local res, bit = 0, 1
        while a > 0 or b > 0 do
            local ra = a % 2
            local rb = b % 2
            if ra ~= rb then res = res + bit end
            a = (a - ra) / 2
            b = (b - rb) / 2
            bit = bit * 2
        end
        return res
    end

    local function sha_add(...)
        local sum = 0
        for i = 1, select("#", ...) do sum = sum + select(i, ...) end
        return sum % 4294967296
    end

    local function sha_rotl(x, n)
        return ((x * 2 ^ n) % 4294967296) + math.floor(x / 2 ^ (32 - n))
    end

    local function sha_rotr(x, n)
        return math.floor(x / 2 ^ n) + (x % 2 ^ n) * 2 ^ (32 - n)
    end

    local function sha_pack_be32(n)
        n = n % 4294967296
        local b4 = n % 256; n = (n - b4) / 256
        local b3 = n % 256; n = (n - b3) / 256
        local b2 = n % 256; n = (n - b2) / 256
        local b1 = n % 256
        return string.char(b1, b2, b3, b4)
    end

    local function sha_pack_le32(n)
        n = n % 4294967296
        local b1 = n % 256; n = (n - b1) / 256
        local b2 = n % 256; n = (n - b2) / 256
        local b3 = n % 256; n = (n - b3) / 256
        local b4 = n % 256
        return string.char(b1, b2, b3, b4)
    end

    local function sha_read_be32(s, i)
        local b1, b2, b3, b4 = string.byte(s, i, i + 3)
        return b1 * 16777216 + b2 * 65536 + b3 * 256 + b4
    end

    local function sha_read_le32(s, i)
        local b1, b2, b3, b4 = string.byte(s, i, i + 3)
        return b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
    end

    local SHA256_K = {
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5,
        0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
        0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
        0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
        0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
        0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
        0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
        0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
        0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    }
    local SHA512_K_HI = {
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5,
        0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
        0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
        0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
        0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
        0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
        0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
        0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
        0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
        0xca273ece, 0xd186b8c7, 0xeada7dd6, 0xf57d4f7f,
        0x06f067aa, 0x0a637dc5, 0x113f9804, 0x1b710b35,
        0x28db77f5, 0x32caab7b, 0x3c9ebe0a, 0x431d67c4,
        0x4cc5d4be, 0x597f299c, 0x5fcb6fab, 0x6c44198c,
    }
    local SHA512_K_LO = {
        0xd728ae22, 0x23ef65cd, 0xec4d3b2f, 0x8189dbbc,
        0xf348b538, 0xb605d019, 0xaf194f9b, 0xda6d8118,
        0xa3030242, 0x45706fbe, 0x4ee4b28c, 0xd5ffb4e2,
        0xf27b896f, 0x3b1696b1, 0x25c71235, 0xcf692694,
        0x9ef14ad2, 0x384f25e3, 0x8b8cd5b5, 0x77ac9c65,
        0x592b0275, 0x6ea6e483, 0xbd41fbd4, 0x831153b5,
        0xee66dfab, 0x2db43210, 0x98fb213f, 0xbeef0ee4,
        0x3da88fc2, 0x930aa725, 0xe003826f, 0x0a0e6e70,
        0x46d22ffc, 0x5c26c926, 0x5ac42aed, 0x9d95b3df,
        0x8baf63de, 0x3c77b2a8, 0x47edaee6, 0x1482353b,
        0x4cf10364, 0xbc423001, 0xd0f89791, 0x0654be30,
        0xd6ef5218, 0x5565a910, 0x5771202a, 0x32bbd1b8,
        0xb8d2d0c8, 0x5141ab53, 0xdf8eeb99, 0xe19b48a8,
        0xc5c95a63, 0xe3418acb, 0x7763e373, 0xd6b2b8a3,
        0x5defb2fc, 0x43172f60, 0xa1f0ab72, 0x1a6439ec,
        0x23631e28, 0xde82bde9, 0xb2c67915, 0xe372532b,
        0xea26619c, 0x21c0c207, 0xcde0eb1e, 0xee6ed178,
        0x72176fba, 0xa2c898a6, 0xbef90dae, 0x131c471b,
        0x23047d84, 0x40c72493, 0x15c9bebc, 0x9c100d4c,
        0xcb3e42b6, 0xfc657e2a, 0x3ad6faec, 0x4a475817,
    }
    local SHA256_IV = {
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    }
    local SHA224_IV = {
        0xc1059ed8, 0x367cd507, 0x3070dd17, 0xf70e5939,
        0xffc00b31, 0x68581511, 0x64f98fa7, 0xbefa4fa4,
    }
    local SHA512_IV_HI = {
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    }
    local SHA512_IV_LO = {
        0xf3bcc908, 0x84caa73b, 0xfe94f82b, 0x5f1d36f1,
        0xade682d1, 0x2b3e6c1f, 0xfb41bd6b, 0x137e2179,
    }
    local SHA384_IV_HI = {
        0xcbbb9d5d, 0x629a292a, 0x9159015a, 0x152fecd8,
        0x67332667, 0x8eb44a87, 0xdb0c2e0d, 0x47b5481d,
    }
    local SHA384_IV_LO = {
        0xc1059ed8, 0x367cd507, 0x3070dd17, 0xf70e5939,
        0xffc00b31, 0x68581511, 0x64f98fa7, 0xbefa4fa4,
    }
    local SHA512_224_IV_HI = {
        0x8c3d37c8, 0x73e19966, 0x1dfab7ae, 0x679dd514,
        0x0f6d2b69, 0x77e36f73, 0x3f9d85a8, 0x1112e6ad,
    }
    local SHA512_224_IV_LO = {
        0x19544da2, 0x89dcd4d6, 0x32ff9c82, 0x582f9fcf,
        0x7bd44da8, 0x04c48942, 0x6a1d36c8, 0x91d692a1,
    }
    local SHA512_256_IV_HI = {
        0x22312194, 0x9f555fa3, 0x2393b86b, 0x96387719,
        0x96283ee2, 0xbe5e1e25, 0x2b0199fc, 0x0eb72ddc,
    }
    local SHA512_256_IV_LO = {
        0xfc2bf72c, 0xc84c64c2, 0x6f53b151, 0x5940eabd,
        0xa88effe3, 0x53863992, 0x2c85b8aa, 0x81c52ca2,
    }

    local MD5_S = {
        7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
        5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
        4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
        6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
    }
    local MD5_K = {}
    for i = 1, 64 do MD5_K[i] = math.floor(math.abs(math.sin(i)) * 4294967296) end

    local function md5_raw(message)
        local msg = message .. string.char(128)
        local bitlen = #message * 8
        local pad = (56 - (#msg % 64)) % 64
        msg = msg .. string.rep(string.char(0), pad)
            .. sha_pack_le32(bitlen % 4294967296) .. sha_pack_le32(math.floor(bitlen / 4294967296))
        local a0, b0, c0, d0 = 0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476
        for offset = 1, #msg, 64 do
            local M = {}
            for i = 0, 15 do M[i] = sha_read_le32(msg, offset + i * 4) end
            local A, B, C, D = a0, b0, c0, d0
            for i = 0, 63 do
                local F, g
                if i < 16 then
                    F = sha_bxor(D, sha_band(B, sha_bxor(C, D)))
                    g = i
                elseif i < 32 then
                    F = sha_bxor(C, sha_band(D, sha_bxor(B, C)))
                    g = (5 * i + 1) % 16
                elseif i < 48 then
                    F = sha_bxor(sha_bxor(B, C), D)
                    g = (3 * i + 5) % 16
                else
                    F = sha_bxor(C, sha_bor(B, 4294967295 - D))
                    g = (7 * i) % 16
                end
                local rotated = sha_rotl(sha_add(A, F, MD5_K[i + 1], M[g]), MD5_S[i + 1])
                A, B, C, D = D, sha_add(B, rotated), B, C
            end
            a0 = sha_add(a0, A); b0 = sha_add(b0, B)
            c0 = sha_add(c0, C); d0 = sha_add(d0, D)
        end
        return sha_pack_le32(a0) .. sha_pack_le32(b0) .. sha_pack_le32(c0) .. sha_pack_le32(d0)
    end

    local function sha1_raw(message)
        local h0, h1, h2, h3, h4 = 0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, 0xc3d2e1f0
        local msg = message .. string.char(128)
        local bitlen = #message * 8
        local pad = (56 - (#msg % 64)) % 64
        msg = msg .. string.rep(string.char(0), pad)
            .. sha_pack_be32(math.floor(bitlen / 4294967296)) .. sha_pack_be32(bitlen % 4294967296)
        for offset = 1, #msg, 64 do
            local W = {}
            for i = 1, 16 do W[i] = sha_read_be32(msg, offset + (i - 1) * 4) end
            for i = 17, 80 do
                W[i] = sha_rotl(sha_bxor(sha_bxor(W[i - 3], W[i - 8]), sha_bxor(W[i - 14], W[i - 16])), 1)
            end
            local a, b, c, d, e = h0, h1, h2, h3, h4
            for i = 1, 80 do
                local f, k
                if i <= 20 then
                    f = sha_bxor(sha_band(b, c), sha_band(4294967295 - b, d)); k = 0x5a827999
                elseif i <= 40 then
                    f = sha_bxor(sha_bxor(b, c), d); k = 0x6ed9eba1
                elseif i <= 60 then
                    f = sha_bor(sha_band(b, c), sha_bor(sha_band(b, d), sha_band(c, d))); k = 0x8f1bbcdc
                else
                    f = sha_bxor(sha_bxor(b, c), d); k = 0xca62c1d6
                end
                local temp = sha_add(sha_rotl(a, 5), f, e, k, W[i])
                e = d; d = c; c = sha_rotl(b, 30); b = a; a = temp
            end
            h0 = sha_add(h0, a); h1 = sha_add(h1, b); h2 = sha_add(h2, c)
            h3 = sha_add(h3, d); h4 = sha_add(h4, e)
        end
        return sha_pack_be32(h0) .. sha_pack_be32(h1) .. sha_pack_be32(h2)
            .. sha_pack_be32(h3) .. sha_pack_be32(h4)
    end

    local function sha256_raw(message, is224)
        local H = {}
        local IV = is224 and SHA224_IV or SHA256_IV
        for i = 1, 8 do H[i] = IV[i] end
        local msg = message .. string.char(128)
        local bitlen = #message * 8
        local pad = (56 - (#msg % 64)) % 64
        msg = msg .. string.rep(string.char(0), pad)
            .. sha_pack_be32(math.floor(bitlen / 4294967296)) .. sha_pack_be32(bitlen % 4294967296)
        for offset = 1, #msg, 64 do
            local W = {}
            for i = 1, 16 do W[i] = sha_read_be32(msg, offset + (i - 1) * 4) end
            for i = 17, 64 do
                local x = W[i - 15]
                local s0 = sha_bxor(sha_bxor(sha_rotr(x, 7), sha_rotr(x, 18)), math.floor(x / 8))
                x = W[i - 2]
                local s1 = sha_bxor(sha_bxor(sha_rotr(x, 17), sha_rotr(x, 19)), math.floor(x / 1024))
                W[i] = sha_add(W[i - 16], s0, W[i - 7], s1)
            end
            local a, b, c, d, e, f, g, h = H[1], H[2], H[3], H[4], H[5], H[6], H[7], H[8]
            for i = 1, 64 do
                local S1 = sha_bxor(sha_bxor(sha_rotr(e, 6), sha_rotr(e, 11)), sha_rotr(e, 25))
                local ch = sha_bxor(sha_band(e, f), sha_band(4294967295 - e, g))
                local t1 = sha_add(h, S1, ch, SHA256_K[i], W[i])
                local S0 = sha_bxor(sha_bxor(sha_rotr(a, 2), sha_rotr(a, 13)), sha_rotr(a, 22))
                local maj = sha_bxor(sha_bxor(sha_band(a, b), sha_band(a, c)), sha_band(b, c))
                local t2 = sha_add(S0, maj)
                h = g; g = f; f = e
                e = sha_add(d, t1)
                d = c; c = b; b = a
                a = sha_add(t1, t2)
            end
            H[1] = sha_add(H[1], a); H[2] = sha_add(H[2], b)
            H[3] = sha_add(H[3], c); H[4] = sha_add(H[4], d)
            H[5] = sha_add(H[5], e); H[6] = sha_add(H[6], f)
            H[7] = sha_add(H[7], g); H[8] = sha_add(H[8], h)
        end
        local out = {}
        local count = is224 and 7 or 8
        for i = 1, count do out[i] = sha_pack_be32(H[i]) end
        return table.concat(out)
    end

    local function sha_add64(ah, al, bh, bl)
        local lo = al + bl
        local carry = 0
        if lo >= 4294967296 then lo = lo - 4294967296; carry = 1 end
        return (ah + bh + carry) % 4294967296, lo
    end

    local function sha_rrot64(hi, lo, n)
        if n >= 32 then
            hi, lo = lo, hi
            n = n - 32
        end
        if n == 0 then return hi, lo end
        local p = 2 ^ n
        local q = 2 ^ (32 - n)
        return math.floor(hi / p) + (lo % p) * q, math.floor(lo / p) + (hi % p) * q
    end

    local function sha_shr64(hi, lo, n)
        if n >= 32 then return 0, math.floor(hi / 2 ^ (n - 32)) end
        local p = 2 ^ n
        return math.floor(hi / p), math.floor(lo / p) + (hi % p) * 2 ^ (32 - n)
    end

    local SHA512_CFG = {
        sha512 = { SHA512_IV_HI, SHA512_IV_LO, 64 },
        sha384 = { SHA384_IV_HI, SHA384_IV_LO, 48 },
        sha512_224 = { SHA512_224_IV_HI, SHA512_224_IV_LO, 28 },
        sha512_256 = { SHA512_256_IV_HI, SHA512_256_IV_LO, 32 },
    }

    local function sha512_raw(algo, message)
        local cfg = SHA512_CFG[algo]
        local H_hi, H_lo = {}, {}
        for i = 1, 8 do H_hi[i] = cfg[1][i]; H_lo[i] = cfg[2][i] end
        local msg = message .. string.char(128)
        local bitlen = #message * 8
        local pad = (112 - (#msg % 128)) % 128
        msg = msg .. string.rep(string.char(0), pad) .. string.rep(string.char(0), 8)
            .. sha_pack_be32(math.floor(bitlen / 4294967296)) .. sha_pack_be32(bitlen % 4294967296)
        for offset = 1, #msg, 128 do
            local W_hi, W_lo = {}, {}
            for i = 1, 16 do
                W_hi[i] = sha_read_be32(msg, offset + (i - 1) * 8)
                W_lo[i] = sha_read_be32(msg, offset + (i - 1) * 8 + 4)
            end
            for i = 17, 80 do
                local xh, xl = W_hi[i - 15], W_lo[i - 15]
                local r1h, r1l = sha_rrot64(xh, xl, 1)
                local r2h, r2l = sha_rrot64(xh, xl, 8)
                local r3h, r3l = sha_shr64(xh, xl, 7)
                local s0h = sha_bxor(sha_bxor(r1h, r2h), r3h)
                local s0l = sha_bxor(sha_bxor(r1l, r2l), r3l)
                xh, xl = W_hi[i - 2], W_lo[i - 2]
                r1h, r1l = sha_rrot64(xh, xl, 19)
                r2h, r2l = sha_rrot64(xh, xl, 61)
                r3h, r3l = sha_shr64(xh, xl, 6)
                local s1h = sha_bxor(sha_bxor(r1h, r2h), r3h)
                local s1l = sha_bxor(sha_bxor(r1l, r2l), r3l)
                local ah, al = sha_add64(W_hi[i - 16], W_lo[i - 16], s0h, s0l)
                ah, al = sha_add64(ah, al, W_hi[i - 7], W_lo[i - 7])
                ah, al = sha_add64(ah, al, s1h, s1l)
                W_hi[i], W_lo[i] = ah, al
            end
            local a_hi, a_lo, b_hi, b_lo = H_hi[1], H_lo[1], H_hi[2], H_lo[2]
            local c_hi, c_lo, d_hi, d_lo = H_hi[3], H_lo[3], H_hi[4], H_lo[4]
            local e_hi, e_lo, f_hi, f_lo = H_hi[5], H_lo[5], H_hi[6], H_lo[6]
            local g_hi, g_lo, h_hi, h_lo = H_hi[7], H_lo[7], H_hi[8], H_lo[8]
            for i = 1, 80 do
                local r1h, r1l = sha_rrot64(e_hi, e_lo, 14)
                local r2h, r2l = sha_rrot64(e_hi, e_lo, 18)
                local r3h, r3l = sha_rrot64(e_hi, e_lo, 41)
                local S1h = sha_bxor(sha_bxor(r1h, r2h), r3h)
                local S1l = sha_bxor(sha_bxor(r1l, r2l), r3l)
                local chh, chl = sha_band(e_hi, f_hi), sha_band(e_lo, f_lo)
                local tgh, tgl = sha_band(4294967295 - e_hi, g_hi), sha_band(4294967295 - e_lo, g_lo)
                chh, chl = sha_bxor(chh, tgh), sha_bxor(chl, tgl)
                local t1h, t1l = sha_add64(h_hi, h_lo, S1h, S1l)
                t1h, t1l = sha_add64(t1h, t1l, chh, chl)
                t1h, t1l = sha_add64(t1h, t1l, SHA512_K_HI[i], SHA512_K_LO[i])
                t1h, t1l = sha_add64(t1h, t1l, W_hi[i], W_lo[i])
                local q1h, q1l = sha_rrot64(a_hi, a_lo, 28)
                local q2h, q2l = sha_rrot64(a_hi, a_lo, 34)
                local q3h, q3l = sha_rrot64(a_hi, a_lo, 39)
                local S0h = sha_bxor(sha_bxor(q1h, q2h), q3h)
                local S0l = sha_bxor(sha_bxor(q1l, q2l), q3l)
                local m1h, m1l = sha_band(a_hi, b_hi), sha_band(a_lo, b_lo)
                local m2h, m2l = sha_band(a_hi, c_hi), sha_band(a_lo, c_lo)
                local m3h, m3l = sha_band(b_hi, c_hi), sha_band(b_lo, c_lo)
                local majh = sha_bxor(sha_bxor(m1h, m2h), m3h)
                local majl = sha_bxor(sha_bxor(m1l, m2l), m3l)
                local t2h, t2l = sha_add64(S0h, S0l, majh, majl)
                h_hi, h_lo = g_hi, g_lo
                g_hi, g_lo = f_hi, f_lo
                f_hi, f_lo = e_hi, e_lo
                e_hi, e_lo = sha_add64(d_hi, d_lo, t1h, t1l)
                d_hi, d_lo = c_hi, c_lo
                c_hi, c_lo = b_hi, b_lo
                b_hi, b_lo = a_hi, a_lo
                a_hi, a_lo = sha_add64(t1h, t1l, t2h, t2l)
            end
            H_hi[1], H_lo[1] = sha_add64(H_hi[1], H_lo[1], a_hi, a_lo)
            H_hi[2], H_lo[2] = sha_add64(H_hi[2], H_lo[2], b_hi, b_lo)
            H_hi[3], H_lo[3] = sha_add64(H_hi[3], H_lo[3], c_hi, c_lo)
            H_hi[4], H_lo[4] = sha_add64(H_hi[4], H_lo[4], d_hi, d_lo)
            H_hi[5], H_lo[5] = sha_add64(H_hi[5], H_lo[5], e_hi, e_lo)
            H_hi[6], H_lo[6] = sha_add64(H_hi[6], H_lo[6], f_hi, f_lo)
            H_hi[7], H_lo[7] = sha_add64(H_hi[7], H_lo[7], g_hi, g_lo)
            H_hi[8], H_lo[8] = sha_add64(H_hi[8], H_lo[8], h_hi, h_lo)
        end
        local out = {}
        for i = 1, 8 do
            out[i] = sha_pack_be32(H_hi[i]) .. sha_pack_be32(H_lo[i])
        end
        return table.concat(out):sub(1, cfg[3])
    end

    local function sha_native(algo, data)
        if type(os_bridge_hash) ~= "function" then return nil end
        local ok, out = pcall(os_bridge_hash, algo, data)
        if ok and type(out) == "string" then return out end
        return nil
    end

    local PURE_HASH = {
        md5 = md5_raw,
        sha1 = sha1_raw,
        sha224 = function(d) return sha256_raw(d, true) end,
        sha256 = function(d) return sha256_raw(d, false) end,
        sha384 = function(d) return sha512_raw("sha384", d) end,
        sha512 = function(d) return sha512_raw("sha512", d) end,
        sha512_224 = function(d) return sha512_raw("sha512_224", d) end,
        sha512_256 = function(d) return sha512_raw("sha512_256", d) end,
    }

    local function sha_digest(algo, data)
        local native = sha_native(algo, data)
        if native then return native end
        return PURE_HASH[algo](data)
    end

    local HEX_DIGITS = "0123456789abcdef"
    local function sha_bin_to_hex(s)
        return (s:gsub(".", function(c)
            local b = string.byte(c)
            local hi = math.floor(b / 16) + 1
            return HEX_DIGITS:sub(hi, hi) .. HEX_DIGITS:sub(b % 16 + 1, b % 16 + 1)
        end))
    end

    local function sha_hex_to_bin(s)
        return (tostring(s or ""):gsub("%x%x", function(h)
            return string.char(tonumber(h, 16))
        end))
    end

    local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local function sha_bin_to_base64(s)
        local out = {}
        local n = #s
        for i = 1, n, 3 do
            local b1, b2, b3 = string.byte(s, i, i + 2)
            b2 = b2 or 0
            b3 = b3 or 0
            local v = b1 * 65536 + b2 * 256 + b3
            local c1 = math.floor(v / 262144) % 64
            local c2 = math.floor(v / 4096) % 64
            local c3 = math.floor(v / 64) % 64
            local c4 = v % 64
            local chunk = B64:sub(c1 + 1, c1 + 1) .. B64:sub(c2 + 1, c2 + 1)
            if i + 1 <= n then chunk = chunk .. B64:sub(c3 + 1, c3 + 1) else chunk = chunk .. "=" end
            if i + 2 <= n then chunk = chunk .. B64:sub(c4 + 1, c4 + 1) else chunk = chunk .. "=" end
            out[#out + 1] = chunk
        end
        return table.concat(out)
    end

    local function sha_base64_to_bin(s)
        s = tostring(s or ""):gsub("[^A-Za-z0-9+/=]", "")
        local map = {}
        for i = 1, 64 do map[B64:sub(i, i)] = i - 1 end
        local out = {}
        for i = 1, #s, 4 do
            local c1, c2 = s:sub(i, i), s:sub(i + 1, i + 1)
            local c3, c4 = s:sub(i + 2, i + 2), s:sub(i + 3, i + 3)
            local v1, v2 = map[c1], map[c2]
            if v1 and v2 then
                local v3 = map[c3] or 0
                local v4 = map[c4] or 0
                local v = v1 * 262144 + v2 * 4096 + v3 * 64 + v4
                out[#out + 1] = string.char(math.floor(v / 65536) % 256)
                if c3 ~= "=" and c3 ~= "" then out[#out + 1] = string.char(math.floor(v / 256) % 256) end
                if c4 ~= "=" and c4 ~= "" then out[#out + 1] = string.char(v % 256) end
            end
        end
        return table.concat(out)
    end

    local function sha_public(algo)
        return function(message)
            if message == nil then
                local parts = {}
                local done = false
                local function partial(chunk)
                    if chunk == nil then
                        done = true
                        return sha_bin_to_hex(sha_digest(algo, table.concat(parts)))
                    end
                    if done then error("Adding more chunks is not allowed after receiving the result", 2) end
                    parts[#parts + 1] = tostring(chunk)
                    return partial
                end
                return partial
            end
            return sha_bin_to_hex(sha_digest(algo, tostring(message)))
        end
    end

    local SHA_BLOCK = {}
    local SHA_ALGO = {}
    local SHA_LIST = {
        { "md5", 64 }, { "sha1", 64 }, { "sha224", 64 }, { "sha256", 64 },
        { "sha384", 128 }, { "sha512", 128 }, { "sha512_224", 128 }, { "sha512_256", 128 },
    }
    for _, info in ipairs(SHA_LIST) do
        local name, block = info[1], info[2]
        local fn = sha_public(name)
        sha2[name] = fn
        SHA_ALGO[fn] = name
        SHA_BLOCK[name] = block
    end

    function sha2.hmac(hash_func, key, message)
        local algo = SHA_ALGO[hash_func]
        if not algo then error("Unknown hash function", 2) end
        local block = SHA_BLOCK[algo]
        local raw_key = tostring(key or "")
        if #raw_key > block then raw_key = sha_digest(algo, raw_key) end
        local diff = block - #raw_key
        if diff > 0 then raw_key = raw_key .. string.rep(string.char(0), diff) end
        local ipad, opad = {}, {}
        for i = 1, block do
            local b = string.byte(raw_key, i)
            ipad[i] = string.char(sha_bxor(b, 0x36))
            opad[i] = string.char(sha_bxor(b, 0x5c))
        end
        local ipad_s, opad_s = table.concat(ipad), table.concat(opad)
        local parts, done = {}, false
        local function finish()
            if done then return nil end
            done = true
            local inner = sha_digest(algo, ipad_s .. table.concat(parts))
            local outer = sha_digest(algo, opad_s .. inner)
            return sha_bin_to_hex(outer)
        end
        if message ~= nil then
            parts[1] = tostring(message)
            return finish()
        end
        local function partial(chunk)
            if chunk == nil then return finish() end
            if done then error("Adding more chunks is not allowed after receiving the result", 2) end
            parts[#parts + 1] = tostring(chunk)
            return partial
        end
        return partial
    end

    sha2.hex_to_bin = sha_hex_to_bin
    sha2.bin_to_hex = sha_bin_to_hex
    sha2.base64_to_bin = sha_base64_to_bin
    sha2.bin_to_base64 = sha_bin_to_base64
    sha2.hex2bin = sha_hex_to_bin
    sha2.bin2hex = sha_bin_to_hex
    sha2.base642bin = sha_base64_to_bin
    sha2.bin2base64 = sha_bin_to_base64
    register("ffi/sha2", sha2)
end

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

-- The screen object, reached as Device.screen or require("device").screen.
local Screen = {
    dpi = SCREEN_DPI,
    dpi_override = nil,
    cur_rotation_mode = 0,
}
function Screen:getWidth()
    if self.cur_rotation_mode == 1 or self.cur_rotation_mode == 3 then return SCREEN_HEIGHT end
    return SCREEN_WIDTH
end
function Screen:getHeight()
    if self.cur_rotation_mode == 1 or self.cur_rotation_mode == 3 then return SCREEN_WIDTH end
    return SCREEN_HEIGHT
end
function Screen:getRawSize()
    return { w = self:getWidth(), h = self:getHeight() }
end
function Screen:getSize()
    return Geom:new{ x = 0, y = 0, w = self:getWidth(), h = self:getHeight() }
end
function Screen:getDPI() return self.dpi or SCREEN_DPI end
function Screen:setDPI(dpi)
    if dpi == nil then
        self.dpi = SCREEN_DPI
        self.dpi_override = nil
    else
        self.dpi = tonumber(dpi) or SCREEN_DPI
        self.dpi_override = true
    end
end
function Screen:clearDPI() self:setDPI(nil) end
function Screen:scaleByDPI(dp) return math.ceil(dp * self:getDPI() / 160) end
function Screen:scaleBySize(px)
    local size_scale = math.min(self:getWidth(), self:getHeight()) / 600
    local dpi_scale = size_scale
    if self.dpi_override then dpi_scale = self:getDPI() / 160 end
    return math.ceil(px * (size_scale + dpi_scale) / 2)
end
function Screen:getRotationMode() return self.cur_rotation_mode or 0 end
function Screen:setRotationMode(mode) self.cur_rotation_mode = tonumber(mode) or 0 end
function Screen:getScreenMode()
    if self:getWidth() > self:getHeight() then return "landscape" end
    return "portrait"
end
function Screen:getHWNightmode() return false end
function Screen:setHWNightmode() end
function Screen:toggleNightMode() end
function Screen:isColorScreen() return true end
function Screen:isColorEnabled() return true end
function Screen:isBGRFrameBuffer() return false end
function Screen:refreshFull() end
function Screen:refresh() end
function Screen:setDithering() end
function Screen:setupDithering() end
function Screen:setWindowTitle() end
function Screen:getWindowTitle() return "" end
Device.screen = Screen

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
local TextViewer = Widget:extend{ _os_kind = "textview" }
local ScrollHtmlWidget = Widget:extend{ _os_kind = "textview" }
local KeyValuePage = Widget:extend{ _os_kind = "keyvalue" }
function KeyValuePage:getText()
    local lines = {}
    for _, pair in ipairs(self.kv_pairs or {}) do
        if type(pair) == "table" then
            local key = pair[1] == nil and "" or pair[1]
            local value = pair[2] == nil and "" or pair[2]
            lines[#lines + 1] = tostring(key) .. ": " .. tostring(value)
        end
    end
    return table.concat(lines, "\n")
end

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
register("ui/widget/textviewer", TextViewer)
register("ui/widget/scrollhtmlwidget", ScrollHtmlWidget)
register("ui/widget/menu", Menu)
register("ui/widget/keyvaluepage", KeyValuePage)
for _, name in ipairs({ "ui/widget/button", "ui/widget/iconbutton", "ui/widget/togglebutton", "ui/widget/container/buttoncontainer", "ui/widget/container/rightcontainer", "ui/widget/container/topcontainer", "ui/widget/container/bottomcontainer", "ui/widget/container/leftcontainer", "ui/widget/container/underlinecontainer", "ui/widget/horizontalseparator", "ui/widget/line", "ui/widget/icon", "ui/widget/imagewidget", "ui/widget/titlebar", "ui/widget/multiinputdialog", "ui/widget/toggleswitch", "ui/widget/spinwidget", "ui/widget/buttontable", "ui/widget/focusmanager", "ui/widget/horizontalspan", "ui/widget/verticalspan", "ui/widget/textwidget", "ui/widget/linewidget", "ui/widget/iconwidget", "ui/widget/checkbutton", "ui/widget/radiobutton" }) do
    register(name, Widget:extend{})
end

-- ui/widget/pathchooser: a dialog that lets the user pick a folder or file.
local PathChooser = Widget:extend{
    _os_kind = "pathchooser",
    title = true,
    no_title = false,
    select_directory = true,
    select_file = true,
    show_files = true,
    show_hidden = false,
    detailed_file_info = true,
}

local function path_parent(path)
    if type(path) ~= "string" or path == "" or path == "/" then return nil end
    local parent = path:match("^(.*)/[^/]+$")
    if parent == nil or parent == "" then return "/" end
    return parent
end

function PathChooser:init()
    if self.title == true or self.title == nil then
        if self.select_directory and not self.select_file then
            self.title = "Choose a folder"
        elseif not self.select_directory and self.select_file then
            self.title = "Choose a file"
        else
            self.title = "Choose a folder or file"
        end
    end
    if type(self.path) ~= "string" or self.path == "" then
        local home = G_reader_settings and G_reader_settings:readSetting("home_dir")
        if type(home) ~= "string" then home = Device.home_dir end
        self.path = home or DATA_DIR
    end
    self.path = ffiUtil.realpath(self.path) or self.path
end

function PathChooser:changeToPath(path)
    if type(path) ~= "string" or path == "" then return false end
    path = ffiUtil.realpath(path) or path
    local attr = os_bridge_stat(path)
    if attr and attr.mode == "directory" then
        self.path = path
        return true
    end
    return false
end

function PathChooser:goHome()
    local home = G_reader_settings and G_reader_settings:readSetting("home_dir")
    if type(home) ~= "string" then home = Device.home_dir end
    return self:changeToPath(home or DATA_DIR)
end

function PathChooser:genItemTableFromPath(path)
    path = ffiUtil.realpath(path) or path
    local items = {}
    local parent = path_parent(path)
    if parent then
        items[#items + 1] = { text = "..", path = parent, is_go_up = true, attr = os_bridge_stat(parent) }
    end
    local names = os_bridge_dir(path)
    if not names then return items, false end
    local dirs, files = {}, {}
    for _, name in ipairs(names) do
        if self.show_hidden or name:sub(1, 1) ~= "." then
            local full = (path == "/" and "" or path) .. "/" .. name
            local attr = os_bridge_stat(full)
            if attr and attr.mode == "directory" then
                dirs[#dirs + 1] = { text = name, path = full, attr = attr }
            elseif attr and attr.mode == "file" then
                files[#files + 1] = { text = name, path = full, attr = attr }
            end
        end
    end
    local function by_name(a, b) return a.text:lower() < b.text:lower() end
    table.sort(dirs, by_name)
    table.sort(files, by_name)
    for _, item in ipairs(dirs) do items[#items + 1] = item end
    if self.show_files ~= false or self.select_file then
        for _, item in ipairs(files) do items[#items + 1] = item end
    end
    return items, true
end

function PathChooser:onClose()
    if not self._os_closed then
        self._os_closed = true
        if type(self.close_callback) == "function" then pcall(self.close_callback) end
    end
    return true
end

function PathChooser:close()
    return self:onClose()
end

function PathChooser:refreshPath()
    return true
end

function PathChooser:onHome()
    self:onClose()
    return true
end

function PathChooser:confirmPath(path)
    path = ffiUtil.realpath(path) or path
    self:onClose()
    if type(self.onConfirm) == "function" then self.onConfirm(path) end
    return true
end

function PathChooser:onMenuSelect(item)
    if type(item) ~= "table" or type(item.path) ~= "string" then return true end
    local attr = os_bridge_stat(item.path)
    if attr and attr.mode == "directory" then self:changeToPath(item.path) end
    return true
end

function PathChooser:onMenuHold(item)
    if type(item) ~= "table" or type(item.path) ~= "string" then return true end
    local attr = os_bridge_stat(item.path)
    if not attr then return true end
    if attr.mode == "file" and not self.select_file then return true end
    if attr.mode == "directory" and not self.select_directory then return true end
    return self:confirmPath(item.path)
end

local function run_path_chooser(widget)
    local title = type(widget.title) == "string" and widget.title or "Choose"
    local path = widget.path
    local attr = type(path) == "string" and os_bridge_stat(path) or nil
    if not (attr and attr.mode == "directory") then
        local home = G_reader_settings and G_reader_settings:readSetting("home_dir")
        if type(home) ~= "string" or not os_bridge_stat(home) then home = Device.home_dir end
        if type(home) ~= "string" or not os_bridge_stat(home) then home = DATA_DIR end
        widget.path = ffiUtil.realpath(home) or home
    end
    while true do
        local items, readable = widget:genItemTableFromPath(widget.path)
        local labels, actions = {}, {}
        for _, item in ipairs(items) do
            local mode = item.attr and item.attr.mode
            local show = true
            if item.is_go_up then
                show = true
            elseif mode == "directory" then
                show = true
            elseif mode == "file" then
                if not widget.select_file or widget.show_files == false then
                    show = false
                elseif type(widget.file_filter) == "function" then
                    local ok_filter, keep = pcall(widget.file_filter, item.text)
                    show = ok_filter and keep and true or false
                end
            else
                show = false
            end
            if show then
                local prefix
                if item.is_go_up then
                    prefix = "Up: "
                elseif mode == "directory" then
                    prefix = "Folder: "
                else
                    prefix = "File: "
                end
                labels[#labels + 1] = prefix .. item.text
                actions[#actions + 1] = { action = "item", item = item }
            end
        end
        if widget.select_directory then
            labels[#labels + 1] = "Choose this folder"
            actions[#actions + 1] = { action = "choose" }
        end
        labels[#labels + 1] = "Cancel"
        actions[#actions + 1] = { action = "cancel" }
        local message = "Folder: " .. tostring(widget.path)
        if not readable then message = message .. " (cannot be read)" end
        local choice = os_bridge_buttons(title, message, labels)
        local selected = choice and actions[choice] or nil
        if not selected or selected.action == "cancel" then
            widget:onClose()
            return
        elseif selected.action == "choose" then
            widget:confirmPath(widget.path)
            return
        elseif selected.action == "item" then
            local item = selected.item
            if item.is_go_up or (item.attr and item.attr.mode == "directory") then
                widget:changeToPath(item.path)
            else
                widget:confirmPath(item.path)
                return
            end
        end
    end
end

register("ui/widget/pathchooser", PathChooser)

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

-- A dialog can be wrapped in containers (CenterContainer, FrameContainer, ...).
local function showable_child(w, depth)
    depth = depth or 0
    if type(w) ~= "table" or depth > 4 then return nil end
    if w._os_kind then return w end
    for i = 1, #w do
        local child = w[i]
        if type(child) == "table" then
            local hit = showable_child(child, depth + 1)
            if hit then return hit end
        end
    end
    return nil
end

local function shown_text(widget)
    local text = widget.text
    if type(text) ~= "string" then text = widget.html end
    if type(text) ~= "string" then text = tostring(text or "") end
    return text
end

local function kv_pairs_text(widget)
    if type(widget.kv_pairs) ~= "table" then return shown_text(widget) end
    local lines = {}
    for _, pair in ipairs(widget.kv_pairs) do
        if type(pair) == "table" then
            local key = pair[1] == nil and "" or pair[1]
            local value = pair[2] == nil and "" or pair[2]
            lines[#lines + 1] = tostring(key) .. ": " .. tostring(value)
        end
    end
    return table.concat(lines, "\n")
end

function UIManager:show(widget)
    if type(widget) ~= "table" then return end
    if not widget._os_kind then
        local inner = showable_child(widget)
        if inner then widget = inner end
    end
    local kind = widget._os_kind
    if kind == "infomessage" or kind == "textview" then
        local title = type(widget.title) == "string" and widget.title or ""
        os_bridge_message(title, shown_text(widget))
        if type(widget.dismiss_callback) == "function" then pcall(widget.dismiss_callback) end
    elseif kind == "keyvalue" then
        local title = type(widget.title) == "string" and widget.title or ""
        os_bridge_message(title, kv_pairs_text(widget))
        if type(widget.dismiss_callback) == "function" then pcall(widget.dismiss_callback) end
    elseif kind == "confirmbox" then
        local title = type(widget.title) == "string" and widget.title or ""
        local text = shown_text(widget)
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
    elseif kind == "pathchooser" then
        run_path_chooser(widget)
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
function UIManager:askForRestart() end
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
    -- KOReader sets these fields on the plugin class before it makes the instance.
    plugin_class.path = plugin_dir
    plugin_class.name = plugin_name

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
