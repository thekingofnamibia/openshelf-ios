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
    return (path:gsub("/+", "/"))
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
    if not path and G_reader_settings then path = G_reader_settings:readSetting("download_dir") end
    path = path or BOOKS_DIR
    if type(self.onConfirm) == "function" then pcall(self.onConfirm, path) end
    return path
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
