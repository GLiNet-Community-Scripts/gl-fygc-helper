-- SPDX-License-Identifier: GPL-3.0-or-later
local method = ngx.req.get_method()
if method ~= "GET" and method ~= "HEAD" then return ngx.exit(405) end
-- The active menu disappears on removal. Only the factory menu selects a layout.
local function layout()
    local menu = io.open("/rom/usr/share/oui/menu.d/cloud.json", "rb")
    if not menu then return "" end
    local raw = menu:read(4097)
    menu:close()
    if not raw or #raw > 4096 then return "" end
    local ok, json = pcall(require, "cjson.safe")
    if not ok then return "" end
    local item = json.decode(raw)
    if type(item) == "table" and item.view == "cloud" and item.level == 2
        and item.parent == "applications" then
        return ' data-layout="applications"'
    end
    return ""
end
-- ZeroTier Fix normally adds its tag in the inherited rewrite handler.
-- Read only its version, never run the other plugin or interpolate arbitrary markup.
local function small(path)
    local file = io.open(path, "rb")
    if not file then return "" end
    local text = file:read(8193)
    file:close()
    if not text or #text > 8192 then return "" end
    return text
end
local function zerotier(page)
    if page:find("/zt-fix/zt-fix.js", 1, true) then return page end
    local conf = small("/etc/nginx/gl-conf.d/zt-fix.conf")
    if not ("\n" .. conf):find("\n[ \t]*rewrite_by_lua_file%s+/usr/share/zt%-fix/zt%-fix%-inject%.lua%s*;") then
        return page
    end
    local hook = small("/usr/share/zt-fix/zt-fix-inject.lua")
    local version = hook:match('src="/zt%-fix/zt%-fix%.js%?v=(%d+%.%d+%.%d+)">')
    if not version or #version > 32 then return page end
    local asset = io.open("/usr/share/zt-fix/www/zt-fix.js.gz", "rb")
    if not asset then return page end
    asset:close()
    local tag = '<script defer src="/zt-fix/zt-fix.js?v=' .. version .. '"></script>'
    return (page:gsub("</head>", tag .. "</head>", 1))
end
local f = io.open("/www/gl_home.html", "rb")
if not f then return ngx.exit(404) end
local page = f:read("*a")
f:close()
if not page then return ngx.exit(500) end
ngx.header.content_type = "text/html"
page = zerotier(page)
if not page:find("/fygc.js", 1, true) then
    local attr = layout()
    -- The home bundle captures the RPC function when it loads. Install before
    -- the standard app bootstrap, only inside the body and after the app root.
    local start = attr == "" and page:find('<div id="app"></div>%s*<script src="/js/app%.[%x]+%.js"></script>')
    local body = page:find("<body>", 1, true)
    if start and body and body < start then
        page = page:gsub('(<div id="app"></div>%s*)(<script src="/js/app%.[%x]+%.js"></script>)',
            '%1<script data-header="cloud" src="/fygc.js"></script>%2', 1)
    else
        page = page:gsub("</body>", '<script defer' .. attr .. ' src="/fygc.js"></script></body>', 1)
    end
end
ngx.print(page)
