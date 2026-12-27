-- SPDX-License-Identifier: GPL-3.0-or-later
-- Exercise the actual shell handler with synthetic firmware metadata and no nginx dependency.
local page = "<body>dashboard</body>"
local real_open = io.open
local function render(raw, decoded, expected, html, zt, want)
    local result
    ngx = {header = {}, req = {get_method = function() return "GET" end},
           print = function(value) result = value end}
    package.loaded["cjson.safe"] = {decode = function(data)
        assert(data == raw and #data <= 4096)
        return decoded
    end}
    io.open = function(path, mode)
        assert(mode == "rb")
        if path:find("zt-fix", 1, true) then
            local data = (zt or {})[path]
            if not data then return nil end
            return {read = function(_, n) return data:sub(1, n) end, close = function() end}
        end
        local body = html or page
        if path ~= "/www/gl_home.html" then
            assert(path == "/rom/usr/share/oui/menu.d/cloud.json")
            if not raw then return nil end
            body = raw
        end
        return {read = function(_, count)
            if path == "/www/gl_home.html" then return body end
            assert(count == 4097)
            return body:sub(1, count)
        end, close = function() end}
    end
    dofile("src/nginx/fygc-shell.lua")
    io.open = real_open
    local attr = expected and ' data-layout="applications"' or ''
    assert(result == (want or html or '<body>dashboard<script defer' .. attr .. ' src="/fygc.js"></script></body>'))
end
local legacy = {view="cloud", level=2, parent="applications"}
render("legacy", legacy, true)
render("modern", {view="cloud", level=2, parent="cloud"})
render("wrong", {view="other", level=2, parent="applications"})
render("wrong", {view="cloud", level=1, parent="applications"})
render("untrusted", {view="cloud", level=2, parent='applications" onclick="bad'})
render("invalid", nil)
render("scalar", 1)
render(nil)
render(string.rep("x", 4097), legacy)
render("legacy", legacy, false, '<body><script src="/fygc.js"></script></body>')
local conf = "/etc/nginx/gl-conf.d/zt-fix.conf"
local hook = "/usr/share/zt-fix/zt-fix-inject.lua"
local asset = "/usr/share/zt-fix/www/zt-fix.js.gz"
local tag = '<script defer src="/zt-fix/zt-fix.js?v=1.0.3"></script>'
local both = { [conf]="rewrite_by_lua_file " .. hook .. ";\n", [hook]=tag, [asset]="gz" }
local base = '<head></head><body></body>'
local single = '<head></head><body><script defer src="/fygc.js"></script></body>'
local full = '<head>' .. tag .. '</head><body><script defer src="/fygc.js"></script></body>'
render(nil, nil, false, base, both, full)
render(nil, nil, false, full, both, full)
for _, path in ipairs({conf, hook, asset}) do
    local old = both[path]
    both[path] = nil
    render(nil, nil, false, base, both, single)
    both[path] = old
end
both[hook] = tag:gsub('1%.0%.3', '1.0.3" onclick="evil')
render(nil, nil, false, base, both, single)
both[hook] = tag
both[conf] = "# " .. both[conf]
render(nil, nil, false, base, both, single)
print("17 dashboard layout and coexistence checks passed")

local bootstrap = '<script src="/js/app.5d830700.js"></script>'
local opening = '<body><div id="app"></div>'
local modern = opening .. bootstrap .. '</body>'
local guarded = opening .. '<script data-header="cloud" src="/fygc.js"></script>' .. bootstrap .. '</body>'
render(nil, nil, false, modern, nil, guarded)
render(nil, nil, false, guarded, nil, guarded)
render("legacy", legacy, true, modern, nil, opening .. bootstrap ..
    '<script defer data-layout="applications" src="/fygc.js"></script></body>')
render(nil, nil, false, '<head>' .. bootstrap .. '</head><body></body>', nil,
    '<head>' .. bootstrap .. '</head><body><script defer src="/fygc.js"></script></body>')
print("4 header bootstrap checks passed")
