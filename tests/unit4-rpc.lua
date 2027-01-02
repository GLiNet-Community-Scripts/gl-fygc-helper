-- SPDX-License-Identifier: GPL-3.0-or-later
-- Run from the repository root with Lua 5.1+ or luatex --luaonly.
local asynchronous
local queue, session, checks = {}, {}, 0
local function check(value, what)
    assert(value, what)
    checks = checks + 1
end

package.loaded["oui.rpc"] = {
    session = function()
        if asynchronous then coroutine.yield("session") end
        if session == false then error("private error") end
        return session
    end
}
ngx = {ctx = {sid = "test"}, pipe = {}}
local commands = {}
function ngx.pipe.spawn(argv, opts)
    commands[#commands + 1] = {argv, opts}
    local item = table.remove(queue, 1)
    if not item or item.unavailable then return nil, "private error" end
    return {stdout_read_all = function()
        if asynchronous then coroutine.yield("pipe") end
        if item.throw then error("private error") end
        return item.output
    end}
end

local api = dofile("src/rpc/fygc")
local function step(action, data, rc)
    return {action = action, output = (data or "") .. "\nFYGC_RC=" .. (rc or 0) .. "\n"}
end
local function expect(method, args, desired, ...)
    commands, queue = {}, {...}
    local result = api[method](args)
    local repository = desired:match("^repository=(%a+)$")
    local success = desired == "deleted" or desired == "stock" or desired == "removed" or desired == "partial" or desired == "none"
    local key = success and "state" or "code"
    if repository then success, key, desired = true, "repository", repository end
    check(result.ok == success and result[key] == desired,
          method .. " expected " .. desired .. ", got " .. tostring(result[key]))
    local fields = {mode=true, installed=true, available=true, warning=true, notice_id=true, last_check=true}
    for k in pairs(result) do
        if repository then check(k == "ok" or k == key, "unexpected repository field") end
        check(k == "ok" or k == key or (k=="retained" and method=="status" and desired=="stock") or (k=="modified" and method=="remove" and desired=="refused") or
            (k == "control" and method=="restore" and desired=="refused" and result[k]=="restore_links") or
            (k == "blocked_interface" and result.interrupted=="removing" and result.firmware_defaults and
                (result[k]=="wg1" or result[k]=="mptun0")) or
            (k == "control" and method == "remove" and desired == "refused" and
                (result[k]=="goodpas" or result[k]=="s2s" or result[k]=="hwswitch" or result[k]=="inventory" or result[k]=="record"
                 or result[k]=="wg1" or result[k]=="mptun0")) or
            (k == "checkpoint_files" and result.checkpoint_pending and (result[k]=="present" or result[k]=="removed")) or
            (k == "checkpoint_pending" and success and result[k] == true) or
            (k == "custom_init" and result.recovery_review and result[k] == true) or
            ((k == "firmware_defaults" or k == "mesh") and success and result[k] == true) or
            (k == "device" and success and type(result.device) == "table") or
            (k == "recorded_engine" and result.interrupted and result[k] == "1.0.6") or
            ((k == "firmware_links" or k == "pending_links") and result.interrupted == "restoring" and result[k] == true) or
            (k == "startup_defaults" and desired=="removed" and result[k]==true) or
            (k == "permissions" and desired == "partial" and result[k] == true) or
            (k == "interrupted" and desired == "partial" and (result[k]=="removing" or result[k]=="restoring")) or
            (k == "actions" and success and type(result.actions) == "table") or
            (k == "recovered" and method == "recover" and success) or
            (k == "scan" and desired == "scan_review") or (k == "scan_backup" and success) or
            ((k == "running" or k == "boot" or k == "shutdown") and result[k] == true and result.unrecognized and not result.review_only) or
            (k == "archive_required" and desired == "removed" and result[k] == true) or
            (k == "cloud_missing" and method == "status" and result[k] == true and
             (desired == "removed" or result.review_only)) or ((k == "unrecognized" or (k == "review_only" and result[k] == true)) and
            (desired == "stock" or desired == "partial" or desired == "incomplete_removal")) or (success and (k == "components" or (k == "packaged" and result[k] == true) or
            (k == "updatable" and result[k] == true and result.packaged == true and (not result.recovery_review)
                and (desired == "stock" or desired == "removed")) or
            (k == "cache" or k == "registration") or
            (k == "registration_required" and result[k] == true and result.registration == "absent") or
            ((k == "warning" or k == "notice_id") and result[k] == "repair") or
            ((k == "installed" or k == "mode") and (result.recovery_review or result.registration == "broken" or result.registration_required) and result.packaged
                and not result.updatable and result.warning ~= "repair") or
            (fields[k] and result.updatable and type(result[k]) == "string" and result[k] ~= "-") or
            (method == "update" and (k == "update" or k == "version")) or
            (k == "recovery_review" and desired == "removed" and result[k] == true) or
            (k == "archived" and (desired == "stock" or desired == "removed") and result[k] == true) or
            (k == "preparation" and desired == "stock" and result[k] == true))), "unexpected field")
    end
    if success and not repository and desired ~= "deleted" then
        check(type(result.components) == "table", "missing components")
        local allowed = {account=true, cloud=true, terminal=true, s2s=true, goodpas=true}
        for name, value in pairs(result.components) do
            check(allowed[name] and value == true, "unexpected component or value")
        end
    end
    check(#commands == select("#", ...), method .. " unexpected command count")
    for i, command in ipairs(commands) do
        local argv, opts = command[1], command[2]
        local item = select(i, ...)
        check(#argv == 3 and argv[1] == "/bin/sh" and argv[2] == "-c", "invalid command")
        local purge = {preview="--dry-run", delete_stock="--confirm-stock", delete_removed="--confirm-removed"}
        local expected = purge[item.action] and "purge " .. purge[item.action] or item.action
        local update = {update_stock="update --confirm-stock", update_removed="update --confirm-removed"}
        if update[item.action] then expected = update[item.action] end
        check(argv[3]:find("/usr/bin/gl-fygc-helper " .. expected .. " ", 1, true), "wrong command")
        local checked = argv[3]
        if item.action == "repo-status" or item.action == "repo-add" then
            local cmd = item.action == "repo-add" and "repo-add --confirm-repository" or "repo-status"
            check(checked:find("gl-fygc-helper " .. cmd .. " </dev/null", 1, true), "repository command")
            checked = checked:gsub("%-%-confirm%-repository ", "", 1)
        end
        if item.action == "restore" then
            check((checked:find("FYGC_NO_ARCHIVE=1 ",1,true) ~= nil) == (args.confirm ~= "restore_archive"), "archive guard")
        end
        if purge[item.action] or update[item.action] then checked = checked:gsub("%-%-[a-z%-]+ ", "", 1) end
        if (item.action=="remove" and args.confirm=="remove_defaults_v1") or
           (item.action=="isolate-scan" and args.confirm:match("^isolate%-defaults:")) then
            check(checked:find(item.action.." --yes --firmware-defaults </dev/null",1,true),"defaults command")
            checked = checked:gsub("%-%-yes %-%-firmware%-defaults ", "", 1)
        end
        if item.action == "prepare" then
            check(checked:find("prepare --confirm-0755 >/dev/null </dev/null", 1, true), "prepare command")
            checked = checked:gsub("%-%-confirm%-0755 ", "", 1)
        end
        check(not checked:find("--", 1, true) and checked:find("FYGC_CORE_ONLY=1", 1, true), "unsafe options")
        local limits = {status=60000, verify=45000, prepare=90000, remove=120000, restore=90000}
        limits.preview, limits.delete_stock, limits.delete_removed = 60000, 90000, 90000
        limits.update_stock, limits.update_removed = 180000, 180000
        limits["repo-status"], limits["repo-add"] = 60000, 180000
        if method=="recover" and item.action:find("-",1,true) then limits[item.action]=120000 end
        if item.action:match("^preferences ") then limits[item.action] = 90000 end
        check(opts.stdout_read_timeout == limits[item.action], "invalid timeout")
    end
    return result.components, result.preparation, result.recovery_review, result
end

local remove, restore = {confirm = "remove"}, {confirm = "restore"}
local stock = step("status", "private\nfygc none\nstate stock\n")
local removed = step("status", "fygc removed\nstate removed\n")
local clean = step("verify", "verify clean\n")
local partial = step("status", "fygc removing\nstate partial\n")
for _, method in ipairs({"recover","header", "status", "prepare", "remove", "restore", "delete", "update",
        "preferences", "repository_status", "repository_add"}) do
    -- Valid identities reach argument validation. Denials must precede it,
    -- even for an empty or malformed request to a mutating endpoint.
    for _, admin in ipairs({{aclgroup="root"}, {username="root", aclgroup="root"},
                            {username="root", timeout=120}}) do
        session = admin
        expect(method, nil, "invalid_args")
        for _, sid in ipairs({"", " ", false, 42}) do
            ngx.ctx.sid = sid
            expect(method, {}, "forbidden")
        end
        ngx.ctx.sid = nil
        expect(method, {}, "forbidden")
        ngx.ctx.sid = "test"
    end
    for _, denied in ipairs({
        {}, {is_local=true}, {remote_addr="127.0.0.1"}, {username="guest"}, {aclgroup="guest"},
        {username="root", aclgroup="guest"}, {username="guest", aclgroup="root"},
        {username="root", aclgroup=""}, {username=false, aclgroup="root"},
        {username="root", aclgroup=false}, {username="ROOT"}, {username="root "},
        {username="root", is_local=true}, "root", 1
    }) do
        session = denied
        expect(method, {}, "forbidden")
    end
    session = nil
    expect(method, {}, "forbidden")
    session = false
    commands = {}
    check(not pcall(api[method], {}) and #commands == 0, "abort on session failure")
end
-- Reuse the cached module across requests, including an expired session.
for _, admin in ipairs({{username="root", aclgroup="root"}, {username="root", timeout=120}}) do
    session = admin
    expect("status", {}, "stock", stock)
    expect("remove", remove, "removed", stock, step("remove"), removed, clean)
    expect("restore", restore, "stock", removed, clean, step("restore"), stock)
    session = {is_local=false, remote_addr="192.0.2.1"}
    expect("status", {}, "forbidden")
    expect("remove", remove, "forbidden")
end
-- Run the full workflow against each session format in unit4-contract.sh.
local admins = {
    legacy = {aclgroup = "root"},
    beta2 = {username = "root", aclgroup = "root", timeout = 120},
    beta3 = {username = "root", timeout = 120}
}
local format = os.getenv("FYGC_TEST_SESSION") or "legacy"
local admin = assert(admins[format], "unknown test session")
session = admin
for _, value in ipairs({"on","off","unknown","on extra"}) do
    local _, _, _, info = expect("status", {}, "stock", step("status","mesh " .. value .. "\nfygc none\nstate stock\n"))
    check(info.mesh == (value == "on" and true or nil), "mesh is informational only")
end
do
    local path = "/usr/lib/oui-httpd/rpc/cloud"
    local files, lookups = {}, 0
    package.loaded["oui.fs"] = {access=function(p)
        lookups = lookups + 1
        return files[p] or false
    end}
    session = {aclgroup = "guest"}
    expect("header", {}, "forbidden")
    session = admin
    expect("header", nil, "invalid_args")
    expect("header", {path=path}, "invalid_args")
    check(lookups == 0, "unauthorized or malformed probe touched filesystem")
    local function probe(missing)
        commands, queue = {}, {}
        local result = api.header({})
        check(result.ok and result.missing == missing, "incorrect cloud probe")
        check(#commands == 0, "header probe spawned engine")
    end
    local function missing()
        local _, _, _, r = expect("status", {}, "removed", removed, clean)
        return r.cloud_missing
    end
    for _, factory in ipairs({path, path .. ".so"}) do
        files["/rom" .. factory] = true
        probe(true)
        check(missing(), "absent cloud handler")
        for _, name in ipairs({path, path .. ".so"}) do
            files[name] = true
            probe(false)
            check(not missing(), "native handler shadowed")
            files[name] = nil
        end
        files["/rom" .. factory] = nil
    end
    probe(false)
    check(not missing(), "missing firmware evidence")
    package.loaded["oui.fs"] = {access=function() error("unknown") end}
    probe(false)
    check(not missing(), "failed filesystem check")
    package.loaded["oui.fs"] = nil
end
session = admin
do
    local digest = string.rep("1a", 32)
    local binary = "unrecognized /usr/bin/mptun " .. digest .. "\n"
    local script = "unrecognized /etc/init.d/mptun unavailable\n"
    local initial = step("status", "fygc none\n" .. binary .. "state stock\n")
    local incomplete = step("status", "fygc removing\n" .. binary .. script .. "state partial\n")
    local _, _, _, info = expect("status", {}, "stock", initial)
    check(info.unrecognized.binary == digest and not info.unrecognized.script, "binary warning")
    _, _, _, info = expect("status", {}, "partial", incomplete)
    check(info.unrecognized.script == "unavailable", "unsafe path warning")
    check(not info.review_only, "interrupted removal misreported")
    local reviewed = step("status", "fygc removed\n" .. binary .. "review only\nstate partial\n")
    _, _, _, info = expect("status", {}, "partial", reviewed)
    check(info.review_only, "verified remainder")
    for _, bad in ipairs({"fygc removing\n" .. binary, "fygc removed\n", "fygc removed\n" .. binary .. "review only\n"}) do
        expect("status", {}, "failed", step("status", bad .. "review only\nstate partial\n"))
    end
    local blocked = step("remove", "", 19)
    local shutdown = "unrecognized shutdown\n"
    local stopping = step("status", "fygc removed\n" .. script .. shutdown .. "state partial\n")
    _, _, _, info = expect("remove", remove, "incomplete_removal", initial, blocked, stopping)
    check(info.shutdown and not info.boot and not info.running and not info.review_only, "shutdown only")
    for _, bad in ipairs({"",script .. shutdown,script .. "review only\n"}) do
        expect("status", {}, "failed", step("status", "fygc removed\n" .. bad .. shutdown .. "state partial\n"))
    end
    local flags = "unrecognized running\nunrecognized boot\n"
    _, _, _, info = expect("status", {}, "stock", step("status","fygc none\n" .. binary .. "unrecognized boot\nstate stock\n"))
    check(info.boot and not info.running and not info.unrecognized.script, "listed startup with unrecognized program")
    local active = step("status", "fygc removed\n" .. binary .. script .. flags .. "state partial\n")
    _, _, _, info = expect("status", {}, "partial", active)
    check(info.running and info.boot and not info.review_only, "active files")
    _, _, _, info = expect("remove", remove, "incomplete_removal", initial, blocked, active)
    check(info.running and info.boot and not info.review_only, "active removal")
    for _, bad in ipairs({"",script,binary .. script .. flags,binary .. script .. "review only\n"}) do
        expect("status", {}, "failed", step("status","fygc removed\n" .. bad .. flags .. "state partial\n"))
    end
    _, _, _, info = expect("remove", remove, "incomplete_removal", initial, blocked, reviewed)
    check(info.review_only, "verified removal with files for review")
    _, _, _, info = expect("remove", remove, "incomplete_removal", initial, blocked, incomplete)
    check(info.unrecognized.binary == digest and info.unrecognized.script == "unavailable", "incomplete report")
    expect("remove", remove, "verify_failed", initial, blocked, partial)
    expect("remove", remove, "verify_failed", initial, blocked, removed, clean)
    expect("remove", remove, "verify_failed", initial, step("remove"), incomplete)
    expect("remove", remove, "busy", initial, blocked, step("status", "", 9))
    expect("restore", restore, "failed", removed, clean, step("restore", "", 19))
    expect("status", {}, "failed", step("status", binary .. "fygc removed\nstate removed\n"))
    for _, malformed in ipairs({binary .. binary, binary:gsub("1a","G1"), binary:gsub("1a","f"),
            script:gsub("mptun","other"), script:gsub("unavailable","unavailable extra"), "unrecognized\n"}) do
        expect("status", {}, "failed", step("status", malformed .. "fygc none\nstate stock\n"))
    end
end
expect("delete", {}, "invalid_args")
expect("delete", {confirm="delete"}, "invalid_args")
expect("delete", {confirm="delete_stock",force=true}, "invalid_args")
expect("delete", {confirm="delete_stock"}, "unsupported", stock)
local packaged = step("status", "fygc none\npurge supported\nstate stock\n")
local protected = step("status", "fygc removed\npurge supported\nstate removed\n")
local preview = step("preview", "WOULD purge FYGC only, cloud state stock\n")
local plan = step("preview", "WOULD purge FYGC only, cloud state removed\n")
local installed, absent = {confirm="delete_stock"}, {confirm="delete_removed"}
expect("delete", absent, "wrong_state", packaged)
expect("delete", installed, "wrong_state", protected, clean)
expect("delete", installed, "wrong_state", packaged, plan)
expect("delete", absent, "refused", protected, clean, step("preview", "", 4))
expect("delete", installed, "verify_failed", packaged, preview, step("delete_stock", ""))
expect("delete", installed, "deleted", packaged, preview, step("delete_stock", "purge done\n"))
expect("delete", absent, "deleted", protected, clean, plan, step("delete_removed", "purge done\n"))
expect("delete", absent, "recovery_review",
       step("status", "fygc removed\npurge supported\nrecovery review\nstate removed\n"), clean)
expect("status", nil, "invalid_args")
expect("status", remove, "invalid_args")
for _, action in ipairs({"prepare", "remove", "restore", "update", "preferences"}) do
    for _, args in ipairs({{}, "yes", {confirm = true}, {action}, {confirm = action, yes = true},
                            {confirm = action, ddns = true}, {confirm = action .. " "}}) do
        expect(action, args, "invalid_args")
    end
end
local update = {confirm="update"}
local keyed = "purge supported\nupdate supported\n"
do
    local add = {confirm="add_repository_v1"}
    expect("repository_status", add, "invalid_args")
    for _, args in ipairs({{}, {confirm=true}, {confirm="repository_add"}, {confirm="add_repository_v1 "},
            {confirm="add_repository_v1", url="private"}, {confirm="add_repository_v1; id"}}) do
        expect("repository_add", args, "invalid_args")
    end
    local prefix = keyed .. "registration present\n"
    local ready = step("status", prefix .. "package-manager opkg\nfygc none\nstate stock\n")
    local function hidden(extra)
        return step("status", prefix .. "package-manager apk\nfygc removed\n" .. extra .. "state removed\n")
    end
    for method, args in pairs({repository_status={}, repository_add=add}) do
        local cmd = method == "repository_add" and "repo-add" or "repo-status"
        for _, token in ipairs({"absent", "present", "older", "disabled", "configured", "added",
                "refresh", "failed", "unavailable", "invalid"}) do
            local response = step(cmd, token .. "\n")
            expect(method, args, "repository=" .. token, ready, response)
            expect(method, args, "repository=" .. token, hidden(""), clean, response)
        end
        for _, bad in ipairs({"", "added", "added\n\n", "added\nprivate\n", "present \n", "unknown\n"}) do
            expect(method, args, "verify_failed", ready, step(cmd, bad))
        end
        expect(method, args, "busy", ready, step(cmd, "added\n", 9))
        expect(method, args, "unavailable", ready, {action=cmd, output="added\n"})
        expect(method, args, "unsupported", stock)
        expect(method, args, "unsupported", packaged)
        for _, reg in ipairs({"absent","broken"}) do
            expect(method, args, "unsupported", step("status", keyed .. "registration " .. reg .. "\nfygc none\nstate stock\n"))
        end
        expect(method, args, "wrong_state", step("status", prefix .. "fygc removing\nstate partial\n"))
        expect(method, args, "wrong_state", hidden("archive required\ncheckpoint pending\n"), clean)
        expect(method, args, "recovery_review", hidden("recovery review\n"), clean)
        expect(method, args, "update_repair", hidden("updates manual 1.2.0 - repair repair -\n"), clean)
        expect(method, args, "verify_failed", hidden(""), step("verify", "", 1))
    end
end
local ready = step("status", "fygc none\n" .. keyed .. "state stock\n")
local locked = step("status", "fygc removed\n" .. keyed .. "state removed\n")
local conflict = step("status", "fygc removed\nrecovery review\n" .. keyed .. "state removed\n")
local applied = step("update_stock", "installed 1.20.0\n")
local current = step("update_removed", "current 0.2.999999\n")
expect("update", {confirm="update_stock"}, "invalid_args")
expect("update", {confirm="update",url="private"}, "invalid_args")
expect("update", update, "unsupported", packaged)
expect("update", update, "unsupported", step("status", "fygc none\nupdate supported\nstate stock\n"))
expect("update", update, "unsupported", step("status", "fygc removing\n" .. keyed .. "state partial\n"))
expect("update", update, "recovery_review", conflict, clean)
expect("update", update, "busy", step("status", "", 9))
expect("update", update, "recovery_review", step("status", "", 13))
expect("update", update, "update_preflight", step("status", "", 3))
expect("update", update, "update_preflight", locked, step("verify", "", 1))
for _, bad in ipairs({"update supported\n", "update unknown\n"}) do
    expect("update", update, "update_preflight", step("status", "fygc none\n" .. keyed .. bad .. "state stock\n"))
end
local _, _, _, info = expect("status", {}, "stock", ready)
check(info.updatable == true, "missing update capability")
local function schedule(line, hidden)
    return step("status", (hidden and "fygc removed\n" or "fygc none\n") .. keyed ..
        "updates " .. line .. "\nstate " .. (hidden and "removed" or "stock") .. "\n")
end
local defaults = schedule("manual 0.3.0 - - - -")
local notice = schedule("notify 0.3.0 0.4.0 firmware 1797282568 1797282569")
local repair = schedule("automatic 0.3.0 - repair repair -", true)
local notify = {confirm="notify"}
local save = step("preferences notify")
_, _, _, info = expect("status", {}, "stock", defaults)
check(info.mode == "manual" and info.installed == "0.3.0" and not (info.available or
    info.warning or info.notice_id or info.last_check), "manual default")
_, _, _, info = expect("preferences", notify, "stock", defaults, save, notice)
check(info.mode == "notify" and info.available == "0.4.0" and info.warning == "firmware"
    and info.notice_id == "1797282568" and info.last_check == "1797282569", "notification result")
expect("preferences", {confirm="manual"}, "stock", notice, step("preferences manual"), defaults)
_, _, _, info = expect("preferences", {confirm="automatic"}, "removed",
    schedule("manual 0.3.0 - - - -", true), clean, step("preferences automatic"), repair, clean)
check(info.warning == "repair" and info.notice_id == "repair", "repair warning")
for _, method in ipairs({"prepare", "remove", "restore", "update", "preferences", "delete"}) do
    local confirm = ({preferences="manual", delete="delete_removed"})[method] or method
    expect(method, {confirm=confirm}, "update_repair", repair, clean)
end
local both = step("status", "fygc removed\nrecovery review\n" .. keyed ..
    "updates manual 0.3.0 - repair repair 1800000000\ncache ready\nregistration absent\nstate removed\n")
_, _, _, info = expect("status", {}, "removed", both, clean)
check(info.recovery_review and info.warning == "repair" and info.notice_id == "repair"
    and not info.updatable and not info.mode and info.cache == "ready" and info.registration == "absent",
    "repair suppressed during recovery review")
for _, method in ipairs({"prepare", "remove", "restore", "update", "preferences", "delete"}) do
    local confirm = ({preferences="manual", delete="delete_removed"})[method] or method
    expect(method, {confirm=confirm}, "update_repair", both, clean)
end
local function reviewing(mode, capabilities, warning)
    return step("status", "fygc removed\nrecovery review\n" .. (capabilities or keyed) ..
        "updates " .. mode .. " 0.3.0 - " .. (warning or "- -") .. " -\nstate removed\n")
end
local manual = {confirm="manual"}
local opted_out = reviewing("manual")
for _, mode in ipairs({"notify", "automatic"}) do
    local active = reviewing(mode)
    local pending = "checkpoint pending\n" .. keyed
    local _,_,_,paused = expect("preferences", manual, "removed", reviewing(mode,pending), clean,
        step("preferences manual"), reviewing("manual",pending), clean)
    check(paused.checkpoint_pending and paused.mode=="manual" and not paused.updatable,"checkpoint opt-out")
    expect("preferences", notify, "recovery_review", reviewing(mode,pending), clean)
    _, _, _, info = expect("status", {}, "removed", active, clean)
    check(info.mode == mode and info.installed == "0.3.0" and not info.updatable, "opt-out missing")
    _, _, _, info = expect("preferences", manual, "removed", active, clean,
        step("preferences manual"), opted_out, clean)
    check(info.recovery_review and info.mode == "manual" and not info.updatable, "opt-out result")
    for _, choice in ipairs({"notify", "automatic"}) do
        expect("preferences", {confirm=choice}, "recovery_review", active, clean)
    end
    expect("restore", restore, "recovery_review", active, clean)
    expect("delete", {confirm="delete_removed"}, "recovery_review", active, clean)
    expect("update", update, "recovery_review", active, clean)
    expect("preferences", manual, "update_repair", reviewing(mode, keyed, "repair repair"), clean)
    expect("preferences", manual, "verify_failed", active, step("verify", "", 1))
    expect("preferences", manual, "verify_failed", active, clean, step("preferences manual"), active, clean)
end
for _, unavailable in ipairs({opted_out, conflict, reviewing("notify", "purge supported\n"),
        reviewing("notify", "update supported\n")}) do
    expect("preferences", manual, "recovery_review", unavailable, clean)
end
for _, value in ipairs({"ready","missing","stale","invalid"}) do
    _, _, _, info = expect("status", {}, "stock", step("status", "fygc none\n" .. keyed ..
        "cache " .. value .. "\nregistration present\nstate stock\n"))
    check(info.cache == value and info.registration == "present", "cache status")
end
_, _, _, info = expect("status", {}, "stock", step("status", "fygc none\n" .. keyed ..
    "registration broken\nstate stock\n"))
check(info.registration == "broken" and not info.updatable, "broken registration")
local function broken(mode)
    return step("status", "fygc none\n" .. keyed .. "registration broken\nupdates " .. mode ..
        " 0.3.0 - - - -\nstate stock\n")
end
for _, mode in ipairs({"manual", "notify", "automatic"}) do
    local damaged = broken(mode)
    _, _, _, info = expect("status", {}, "stock", damaged)
    check(info.mode == mode and not info.updatable and info.packaged, "broken capability")
    expect("update", update, "unsupported", damaged)
    expect("delete", installed, "unsupported", damaged)
    expect("preferences", notify, "unsupported", damaged)
    expect("preferences", {confirm="automatic"}, "unsupported", damaged)
    if mode ~= "manual" then
        expect("preferences", manual, "stock", damaged, step("preferences manual"), broken("manual"))
    else
        expect("preferences", manual, "unsupported", damaged)
    end
end
local function missing(manager, mode)
    return step("status", "fygc none\n" .. keyed .. "package-manager " .. manager ..
        "\nregistration absent\nupdates " .. mode .. " 0.3.0 - - - -\nstate stock\n")
end
local lost = missing("apk", "automatic")
_, _, _, info = expect("status", {}, "stock", lost)
check(info.registration_required and not info.updatable and info.mode == "automatic", "unregistered APK")
expect("update", update, "unsupported", lost)
expect("preferences", notify, "unsupported", lost)
expect("preferences", manual, "stock", lost, step("preferences manual"), missing("apk","manual"))
expect("delete", installed, "deleted", lost, preview, step("delete_stock", "purge done\n"))
_, _, _, info = expect("status", {}, "stock", missing("opkg","manual"))
check(not info.registration_required and info.updatable, "unregistered IPK")
for _, value in ipairs({"package-manager other","package-manager opkg\npackage-manager apk", "cache wrong", "cache ready\ncache stale", "registration unknown",
        "registration present\nregistration absent"}) do
    expect("status", {}, "failed", step("status", "fygc none\n" .. keyed .. value .. "\nstate stock\n"))
end
for _, bad in ipairs({"preferences", "manual ", "notify; id", "auto", "status"}) do
    expect("preferences", {confirm=bad}, "invalid_args")
end
expect("preferences", {confirm="notify",url="private"}, "invalid_args")
expect("preferences", notify, "unsupported", ready)
expect("preferences", notify, "unsupported", packaged)
expect("preferences", notify, "recovery_review", conflict, clean)
expect("preferences", notify, "busy", defaults, step("preferences notify", "", 9))
expect("preferences", notify, "verify_failed", defaults, step("preferences notify", "private"))
expect("preferences", notify, "verify_failed", defaults, save, defaults)
expect("preferences", notify, "verify_failed", defaults, save, ready)
expect("preferences", notify, "verify_failed", defaults, save, schedule("notify 0.3.0 - - - -", true), clean)
expect("preferences", notify, "verify_failed", defaults, save, schedule("notify 0.4.0 - - - -"))
expect("preferences", notify, "busy", defaults, save, step("status", "", 9))
for _, bad in ipairs({"auto 0.3.0 - - - -", "manual 0.3 - - - -", "manual 0.03.0 - - - -",
    "notify 0.3.0 1.1000000.0 - - -", "notify 0.3.0 - - repair -", "notify 0.3.0 - repair - -",
    "notify 0.3.0 - firmware 123 -", "notify 0.3.0 - other 1797282568 -", "notify 0.3.0 - - - 1797282569x",
    "manual 0.3.0 - - - - extra", "manual 0.3.0 - - - -\nupdates manual 0.3.0 - - - -"}) do
    expect("status", {}, "failed", schedule(bad))
end
local line = "updates manual 0.3.0 - - - -\n"
for _, data in ipairs({"fygc none\npurge supported\n", "fygc none\nupdate supported\n"}) do
    _, _, _, info = expect("status", {}, "stock", step("status", data .. line .. "state stock\n"))
    check(not info.mode, "unexpected scheduler capability")
end
_, _, _, info = expect("status", {}, "partial", step("status", "fygc removing\n" .. keyed .. line .. "state partial\n"))
check(not info.mode, "unexpected partial scheduler capability")
local refreshed = step("status", "pkg gl-sdk4-cloud present 1/1\npreparation required\nfygc none\n" .. keyed .. "state stock\n")
_, _, _, info = expect("update", update, "stock", ready, applied, refreshed)
check(info.update == "installed" and info.version == "1.20.0" and info.updatable
    and info.components.cloud and info.preparation, "installed result and refreshed status")
_, _, _, info = expect("update", update, "removed", locked, clean, current, locked, clean)
check(info.update == "current" and info.version == "0.2.999999" and info.updatable, "current result")
for _, bad in ipairs({"", "available 1.2.3\n", "current 1.2.3", "installed 1.2\n",
                      "installed 1.2.03\n", "current 1000000.2.3\n", "installed 1.2.3\nprivate\n"}) do
    expect("update", update, "update_uncertain", ready, step("update_stock", bad))
end
for rc, code in pairs({[3]="update_preflight", [4]="refused", [9]="busy", [13]="recovery_review",
                       [14]="update_preflight", [15]="update_repair", [16]="update_uncertain",
                       [11]="update_uncertain", [143]="update_uncertain"}) do
    expect("update", update, code, ready, step("update_stock", "", rc))
    expect("update", update, code, locked, clean, step("update_removed", "", rc))
end
expect("status", {}, "invalid_preferences", step("status", "", 17))
for _, rc in ipairs({3, 14, 15, 16, 18}) do
    expect("status", {}, "failed", step("status", "", rc))
end
expect("update", update, "busy", ready, step("update_stock", "check busy refuse writer-lock\n", 9))
expect("update", update, "update_uncertain", ready, step("update_stock", "installed 1.2.3\n", 9))
expect("update", update, "update_uncertain", ready, {action="update_stock", output="installed 1.2.3\n"})
expect("update", update, "update_uncertain", ready, {action="update_stock", unavailable=true})
expect("update", update, "update_uncertain", ready, applied, locked, clean)
expect("update", update, "update_uncertain", ready, applied, packaged)
expect("update", update, "update_uncertain", locked, clean, current, conflict, clean)
expect("update", update, "update_uncertain", locked, clean, current, locked, step("verify", "", 1))
expect("update", update, "update_uncertain", ready, applied, {action="status"})
for _, rc in ipairs({1, 3, 4, 9, 13, 14, 15}) do
    expect("update", update, "update_uncertain", ready, applied, step("status", "", rc))
    expect("update", update, "update_uncertain", locked, clean, step("update_removed", "installed 1.2.3\n"),
           locked, step("verify", "", rc))
end
local prepare = {confirm="prepare"}
local required = step("status", "preparation required\nfygc none\nstate stock\n")
local _, flag = expect("status", {}, "stock", required)
check(flag == true, "preparation missing")
expect("prepare", remove, "invalid_args")
expect("remove", prepare, "invalid_args")
expect("prepare", {confirm="prepare",mode="0755"}, "invalid_args")
expect("prepare", prepare, "wrong_state", stock)
expect("prepare", prepare, "wrong_state", removed, clean)
expect("prepare", prepare, "wrong_state", partial)
expect("prepare", prepare, "verify_failed", required, step("prepare"), required)
expect("prepare", prepare, "verify_failed", required, step("prepare"), partial)
expect("prepare", prepare, "unavailable", required, {action="prepare",output=""})
expect("prepare", prepare, "schedule_conflict", required, step("prepare", "", 18))
expect("remove", remove, "schedule_conflict", stock, step("remove", "", 18))
expect("restore", restore, "archive_changed", removed, clean, step("restore", "", 20))
expect("remove", remove, "failed", stock, step("remove", "", 20))
expect("restore", restore, "schedule_conflict", removed, clean, step("restore", "", 18))
expect("prepare", prepare, "busy", required, step("prepare"), step("status","",9))
expect("prepare", prepare, "preflight_unavailable", required, step("prepare","",11))
expect("prepare", prepare, "confirmation_required", required, step("prepare","",5))
expect("prepare", prepare, "refused", required, step("prepare","",4))
_, flag = expect("prepare", prepare, "stock", required, step("prepare"), stock)
check(flag == nil, "preparation flag persisted")
expect("remove", remove, "preparation_required", required)
expect("remove", remove, "preparation_required", stock, step("remove","",12))
for _, bad in ipairs({"preparation required\n", "preparation bad\n"}) do
    expect("status", {}, "failed", step("status", bad .. "preparation required\nfygc none\nstate stock\n"))
end
expect("status", {}, "failed", step("status", "preparation required\nfygc removed\nstate removed\n"))
expect("remove", restore, "invalid_args")
expect("restore", remove, "invalid_args")
expect("status", {}, "stock", stock)
expect("status", {}, "none", step("status", "fygc none\nstate none\n"))
expect("status", {}, "partial", partial)
expect("status", {}, "partial", step("status", "fygc restoring\nstate stock\n"))
expect("status", {}, "partial", step("status", "fygc none\nstate removed\n"))
expect("status", {}, "removed", removed, clean)
local review = step("status", "fygc removed\nrecovery review\nstate removed\n")
local _, _, needs_review = expect("status", {}, "removed", review, clean)
check(needs_review == true, "migration warning missing")
expect("restore", restore, "recovery_review", review, clean)
expect("restore", restore, "recovery_review", removed, clean, step("restore", "", 13))
expect("restore", restore, "checkpoint", removed, clean, step("restore", "check checkpoint pending\n", 13))
expect("restore", restore, "recovery_review", removed, clean, step("restore", "check checkpoint pending\nextra\n", 13))
local unsealed = step("status","fygc removed\nrecovery review\nstate stock\n")
expect("status", {}, "partial", unsealed)
expect("remove", remove, "wrong_state", unsealed)
expect("status", {}, "failed", step("status", "fygc none\nrecovery review\nstate stock\n"))
expect("status", {}, "failed", step("status", "fygc removed\nrecovery review\nrecovery review\nstate removed\n"))
expect("status", {}, "verify_failed", removed, step("verify", "verify clean\n", 1))
expect("status", {}, "verify_failed", removed, step("verify", "verify clean none-applicable\n"))
queue = {{throw = true}}
check(not pcall(api.status, {}), "abort on socket exception")
asynchronous = true
local co = coroutine.create(function() expect("status", {}, "removed", removed, clean) end)
for _, event in ipairs({"session", "pipe", "pipe", "done"}) do
    local ok, yielded = coroutine.resume(co)
    check(ok and (yielded or "done") == event, "async " .. event)
end
asynchronous = false
expect("status", {}, "unavailable", {action = "status", output = "fygc none\nstate stock\n"})
expect("status", {}, "unavailable", {action = "status", unavailable = true})
for _, data in ipairs({"state stock\n", "fygc none\nstate bogus\n", "fygc none\nstate stock\nstate stock\n",
                       "fygc removed\nfygc none\nstate stock\n"}) do
    expect("status", {}, "failed", step("status", data))
end
expect("remove", remove, "wrong_state", partial)
expect("restore", restore, "wrong_state", stock)
expect("remove", remove, "preflight_unavailable", stock, step("remove", "", 11))
expect("status", {}, "partial", step("status", "fygc removing\nstate removed\n"))
do
    local _, _, _, paused = expect("status", {}, "partial", step("status", "bound yes\nfygc removed\nstate stock\n"))
    check(not paused.interrupted and not paused.actions and not paused.updatable, "paused reapply capabilities")
    for marker, expected in pairs({
        ["check goodpas refuse enabled"]="goodpas", ["check s2s refuse enabled"]="s2s",
        ["check ownership refuse firmware"]="inventory", ["check recovery refuse existing"]="record",
        ["check interface refuse gl_s2s"]="wg1", ["check interface refuse mptun"]="mptun0",
        ["check interface refuse gl_s2s extra"]=false, ["check interface refuse other"]=false,
        ["check interface refuse mptun\ncheck interface refuse gl_s2s"]=false,
        ["check ownership refuse firmware trailing"]=false,
        ["check recovery refuse existing\ncheck ownership refuse firmware"]=false,
        ["check hwswitch refuse assigned"]="hwswitch", ["check dependent refuse extra"]=false,
        ["check hwswitch refuse assigned extra"]=false, ["xcheck s2s refuse enabled"]=false,
        ["check retained-mptun refuse enabled"]=false, ["check runtime refuse stopped"]=false,
        ["check dependent refuse extra\ncheck goodpas refuse enabled"]=false,
        ["check goodpas refuse enabled\ncheck changed refuse file"]=false,
        ["check s2s refuse enabled\ncheck hwswitch refuse assigned"]=false,
        ["check hwswitch refuse assigned\ncheck hwswitch refuse assigned"]=false
    }) do
        local _, _, _, stop = expect("remove", remove, "refused", stock, step("remove", "private\n"..marker.."\n", 4))
        check((stop.control or false)==expected, "wrong control marker")
    end
end
expect("remove", remove, "refused", stock, step("remove", "private", 4))
for _,suffix in ipairs({"","extra\n","check restore refuse links\n"}) do
    local _,_,_,result = expect("restore",restore,"refused",removed,clean,
        step("restore","check restore refuse links\n"..suffix,4))
    check(result.control==(suffix=="" and "restore_links" or nil), "restore link refusal marker")
end
expect("remove", remove, "confirmation_required", stock, step("remove", "private", 5))
expect("remove", remove, "failed", stock, step("remove", "private", 3))
expect("remove", remove, "update_repair", stock, step("remove", "", 15))
expect("restore", restore, "update_repair", removed, clean, step("restore", "", 15))
expect("prepare", prepare, "update_repair", required, step("prepare", "", 15))
expect("delete", installed, "update_repair", packaged, preview, step("delete_stock", "", 15))
expect("remove", remove, "verify_failed", stock, step("remove"), stock)
expect("remove", remove, "verify_failed", stock, step("remove"), removed, step("verify", "", 1))
expect("remove", remove, "removed", stock, step("remove"), removed, clean)
expect("restore", restore, "verify_failed", removed, clean, step("restore"), partial)
do
    local _, _, _, result = expect("restore", restore, "stock", removed, clean, step("restore"), stock)
    local hash = string.rep("a",64)
    local _, _, _, kept_code = expect("status", {}, "stock", step("status","fygc none\nevidence /etc/init.d/rtty "..hash.."\nstate stock\n"))
    check(kept_code.retained[hash]=="/etc/init.d/rtty","retained code missing")
    expect("status", {}, "failed", step("status","fygc none\nevidence /etc/init.d/rtty bad\nstate stock\n"))
    check(result.archived == nil, "unexpected archive")
    local needed = step("status","fygc removed\narchive required\nstate removed\n")
    local kept = step("status","fygc none\narchive present\nstate stock\n")
    local consent = {confirm="restore_archive"}
    local pending = step("status","fygc removed\narchive required\ncheckpoint pending\nstate removed\n")
    expect("restore", consent, "wrong_state", pending, clean)
    expect("restore", restore, "wrong_state", pending, clean)
    expect("restore", restore, "wrong_state", needed, clean)
    expect("restore", consent, "wrong_state", removed, clean)
    _, _, _, result = expect("restore", consent, "stock", needed, clean, step("restore"), kept)
    check(result.archived, "archive after restore")
    _, _, _, result = expect("status", {}, "stock", kept)
    check(result.archived, "archive after reload")
    _, _, _, result = expect("status", {}, "removed",
        step("status","fygc removed\narchive present\narchive required\nrecovery review\nstate removed\n"),clean)
    check(result.archived and result.archive_required and result.recovery_review,"archive blocked")
    for _,bad in ipairs({"archive required","archive present\narchive present","archive private"}) do
        expect("status", {}, "failed", step("status","fygc none\n" .. bad .. "\nstate stock\n"))
    end
    _, _, _, result = expect("restore", restore, "stock", removed, clean,
        step("restore", "archived recovery\nrestored\n"), stock)
    check(result.archived == true, "missing archive")
    _, _, _, result = expect("restore", restore, "stock", removed, clean,
        step("restore", "not archived recovery\n"), stock)
    check(result.archived == nil, "malformed archive marker")
end
for rc, code in pairs({[8]="runtime_unknown", [9]="busy"}) do
    expect("status", {}, code, step("status", "", rc))
    expect("restore", restore, code, removed, step("verify", "verify clean\n", rc))
    expect("remove", remove, code, stock, step("remove", "", rc))
    expect("remove", remove, code, stock, step("remove"), removed, step("verify", "", rc))
end
expect("restore", restore, "verify_failed", removed, step("verify", "FOUND runtime mptun\n", 1))
expect("restore", restore, "unavailable", removed, {action="verify"})
expect("restore", restore, "unavailable", removed, clean, {action="restore"})
expect("remove", remove, "unavailable", stock, {action="remove",output=""})
expect("remove", remove, "busy", stock, step("remove"), step("status", "", 9))
expect("remove", remove, "verify_failed", stock, step("remove"), partial)
local function inventory(actual, expected)
    for name in pairs(actual) do check(expected[name], "unexpected " .. name) end
    for name in pairs(expected) do check(actual[name], "missing " .. name) end
end
local legacy = {cloud=true, terminal=true, s2s=true}
local original = step("status", [[pkg gl-sdk4-ui-cloud present 1/1
pkg gl-sdk4-rtty present 2/2
pkg gl-sdk4-s2s present 1/1
pkg gl-sdk4-ui-account absent 0/0
pkg gl-sdk4-ui-goodpas absent 0/0
pkg gl-sdk4-ddns present 1/1
pkg gl-sdk4-ui-account-extra present 1/1
pkg mptun-core present 1/1 private
fygc none
state stock
]])
local hidden = step("status", [[pkg gl-sdk4-cloud removed 0/2
pkg rtty-openssl removed 0/1
pkg gl-sdk4-s2s removed 0/1
fygc removed
state removed
]])
inventory(expect("status", {}, "stock", original), legacy)
inventory(expect("status", {}, "removed", hidden, clean), legacy)
expect("status", {}, "verify_failed", hidden, step("verify", "", 1))
inventory(expect("remove", remove, "removed", stock, step("remove"), hidden, clean), legacy)
inventory(expect("restore", restore, "stock", removed, clean, step("restore"), original), legacy)
inventory(expect("status", {}, "stock", stock), {})
for _, pkg in ipairs({"gl-sdk4-ui-goodpas", "gl-sdk4-ui-astrowarp", "aw-s2s", "mptun-core"}) do
    local data = "pkg " .. pkg .. " present 1/1\npkg gl-sdk4-ui-account present 1/1\nfygc none\nstate stock\n"
    inventory(expect("status", {}, "stock", step("status", data)), {account=true, goodpas=true})
end
local fixture = os.getenv("FYGC_CONTRACT")
if fixture then
    local function actual(action, name, rc)
        local file = assert(io.open(fixture .. "/" .. name, "r"))
        local output = file:read("*a")
        file:close()
        return step(action, output, rc)
    end
    local before = actual("status", "stock")
    local after = actual("status", "removed")
    local verified = actual("verify", "verify")
    -- The fixture runs an unpackaged helper, even when the cloud payload verifies clean.
    expect("repository_status", {}, "unsupported", before)
    expect("repository_add", {confirm="add_repository_v1"}, "unsupported", after, verified)
    local expected = {cloud=true, terminal=true, s2s=true, goodpas=true}
    local defaults_request = {confirm="remove_defaults_v1"}
    inventory(expect("remove", defaults_request, "removed", before, step("remove"), after, verified), expected)
    local restored = actual("status", "restored")
    inventory(expect("restore", restore, "stock", after, verified, step("restore"), restored), expected)
    local unknown = actual("status", "unknown")
    local _, _, _, warning = expect("remove", defaults_request, "incomplete_removal", unknown,
        actual("remove", "partial-result", 19), actual("status", "partial"))
    check(warning.review_only and #warning.unrecognized.binary == 64, "missing helper digest")
end
do
    local token = string.rep("ab", 32)
    local function request(name) return {confirm=name .. ":" .. token} end
    local function interrupted(name, phase, extra)
        return step("status", "fygc " .. phase .. "\ncan " .. name .. " " .. token .. "\n" ..
            (extra or "") .. "state partial\n")
    end
    local name = "repair-permissions"
    local perm = step("status","permission recovery "..token.."\n")
    local unsafe = step("status","permission recovery unavailable\n")
    expect("status", {}, "partial", perm)
    local header="gl-fygc-helper 1.0.9\nmodel GL-BE14000\nfirmware 4.11.0\n"
    local _,_,_,diag=expect("status", {}, "partial",step("status",header.."permission recovery unavailable\n"))
    check(diag.device.model=="GL-BE14000" and diag.device.helper=="1.0.9" and diag.device.firmware=="4.11.0","permission diagnostics")
    expect("status", {}, "failed",step("status",header.."unexpected\npermission recovery "..token.."\n"))
    expect("recover",request(name),"wrong_state",perm,step(name,"",22))
    local _,_,_,notice=expect("status",{},"removed",step("status","fygc removed\nstartup defaults available\nstate removed\n"),clean)
    check(notice.startup_defaults,"missing startup notice")
    expect("status",{},"failed",step("status","fygc none\nstartup defaults available\nstate stock\n"))
    local function registration(pm, cache, reg, extra, warning)
        return step("status","fygc removed\n"..(extra or "")..keyed.."package-manager "..pm..
            "\nregistration "..reg.."\ncache "..cache.."\nupdates manual 0.3.0 - "..(warning or "- - -").."\nstate removed\n")
    end
    local custom = "recovery review\nreview custom startup\n"
    local lost = registration("apk","ready","absent",custom)
    local restored = registration("apk","ready","present",custom)
    local _,_,_,reviewed=expect("recover",request(name),"removed",perm,step(name),lost,clean,step("register-local"),restored,clean)
    check(reviewed.custom_init and reviewed.recovery_review and not reviewed.updatable,"registration cleared review")
    expect("status",{},"failed",registration("apk","ready","absent","review custom startup\n"))
    expect("recover",request(name),"refused",perm,step(name,"",4))
    local missing_apk=registration("apk","ready","absent")
    local present=registration("apk","ready","present")
    local _,_,_,repaired=expect("recover",request(name),"removed",perm,step(name),missing_apk,clean,step("register-local"),present,clean)
    check(repaired.registration=="present","registration not checked")
    local _,_,_,failed=expect("recover",request(name),"removed",perm,step(name),missing_apk,clean,step("register-local","",14),missing_apk,clean)
    check(failed.registration_required,"lost registration warning")
    expect("recover",request(name),"verify_failed",perm,step(name),missing_apk,clean,step("register-local"),stock)
    local busy = step("status","",9)
    expect("recover",request(name),"verify_failed",perm,step(name),busy)
    expect("recover",request(name),"verify_failed",perm,step(name),missing_apk,clean,step("register-local"),busy)
    expect("recover",request(name),"removed",perm,step(name),missing_apk,clean,step("register-local","",9),present,clean)
    for _,skip in ipairs({registration("apk","ready","absent",custom.."checkpoint pending\n"),
        registration("apk","ready","absent","recovery review\n"),
        registration("apk","ready","absent","","repair repair 1800000000"),present,registration("opkg","ready","absent"),registration("apk","stale","absent"),registration("apk","missing","absent")}) do
        expect("recover",request(name),"removed",perm,step(name),skip,clean)
    end
    expect("status", {}, "failed", step("status","permission recovery invalid\n"))
    expect("recover",request(name),"wrong_state",unsafe)
    expect("recover",request(name),"wrong_state",stock)
    expect("recover",request(name),"removed",perm,step(name),removed,clean)
    expect("recover",request(name),"verify_failed",perm,step(name),stock)
    expect("status", {}, "failed",step("status","fygc removing\ninterrupted engine 01.1.2\nstate partial\n"))
    local checkpoint = "checkpoint pending\n"
    for _,prefix in ipairs({"",header}) do
        local _,_,_,diag=expect("status",{},"partial",step("status",prefix..checkpoint.."permission recovery unavailable\n"))
        check(diag.checkpoint_pending and diag.permissions and not diag.actions,"checkpoint hidden by permissions")
        expect("status",{},"failed",step("status",prefix..checkpoint..checkpoint.."permission recovery unavailable\n"))
    end
    local _,_,_,stock_pending=expect("status",{},"partial",step("status","fygc removed\n"..checkpoint.."state stock\n"))
    local _,_,_,ready = expect("status",{},"partial",step("status",header..checkpoint.."permission recovery "..token.."\n"))
    check(ready.permissions and ready.checkpoint_pending and ready.actions[name]==token,"repair hidden by pending checkpoint")
    local absent = "fygc removed\ncheckpoint pending removed\nstate "
    local _,_,_,files = expect("status",{},"partial",step("status",absent.."partial\n"))
    check(files.checkpoint_files=="removed" and not files.actions,"checkpoint file status")
    expect("status",{},"failed",step("status",absent.."stock\n"))
    expect("status",{},"failed",step("status","unrecognized /etc/init.d/mptun unavailable\n"..absent.."partial\n"))
    check(stock_pending.checkpoint_files=="present" and stock_pending.checkpoint_pending and not stock_pending.actions,"stock hid pending checkpoint")
    local _,_,_,mixed=expect("status",{},"removed",registration("apk","ready","present","recovery review\n"..checkpoint),clean)
    check(mixed.checkpoint_pending and mixed.recovery_review,"lost mixed warning")
    expect("status",{},"partial",step("status","fygc removed\n"..checkpoint.."state partial\n"))
    expect("status",{},"failed",step("status","fygc none\n"..checkpoint.."state stock\n"))
    local defaults = "interrupted firmware links\n"
    local _,_,_,pending = expect("status", {}, "partial",step("status","fygc removed\n"..defaults.."state partial\n"))
    check(pending.pending_links and pending.interrupted=="restoring" and not pending.actions,"unsafe pending choice")
    expect("status", {}, "failed",step("status","fygc removed\n"..defaults.."state removed\n"))
    expect("status", {}, "partial",step("status","fygc restoring\n"..defaults.."state partial\n"))
    expect("status", {}, "failed",interrupted("retry-restore","restoring",defaults))
    local changed = "interrupted engine 1.0.6\n"
    for _, phase in ipairs({"removing","restoring"}) do
        local _,_,_,info = expect("status", {}, "partial", step("status",
            "fygc " .. phase .. "\n" .. changed .. "state partial\n"))
        check(info.recorded_engine=="1.0.6" and not info.actions, "cross-version recovery offered")
    end
    expect("status", {}, "failed", interrupted("resume-removal","removing",changed))
    expect("status", {}, "failed", step("status", "fygc removed\n" .. changed .. "state removed\n"))
    do
        local _,_,_,changed = expect("remove",{confirm="remove_defaults_v1"},"refused",
            stock,step("remove","modified /usr/sbin/rtty "..token.."\ncheck changed refuse /usr/sbin/rtty\n",4))
        check(changed.modified["/usr/sbin/rtty"] == token,"missing checksum")
        expect("status", {}, "failed", step("status","fygc removed\ncan discard-settings "..token.."\nstate removed\n"))
    end
    for name, phase in pairs({["resume-removal"]="removing", ["rollback-removal"]="removing",
                               ["retry-restore"]="restoring"}) do
        local before = interrupted(name,phase)
        local _,_,_,info = expect("status", {}, "partial", before)
        check(info.actions[name]==token and info.interrupted==phase,"missing recovery option")
        local resume = name=="resume-removal"
        if resume then _,_,_,info = expect("recover",request(name),"removed",before,step(name),removed,clean) else
            _,_,_,info = expect("recover",request(name),"stock",before,step(name),stock) end
        check(info.recovered==name,"missing recovery acknowledgement")
        expect("recover",request(name),"wrong_state",stock)
        expect("recover",{confirm=name .. ":" .. string.rep("0",64)},"wrong_state",before)
        expect("recover",request(name),"wrong_state",interrupted(name,phase,"cron aw_arp_scan unresolved\n"))
        expect("recover",request(name),"verify_failed",before,step(name),partial)
        expect("recover",request(name),"busy",before,step(name,"",9))
    end
    for _,name in ipairs({"stop-review","disable-review"}) do
        local active=interrupted(name,"removed","unrecognized /usr/bin/mptun "..token.."\nunrecognized running\nunrecognized boot\n")
        expect("recover",request(name),"verify_failed",active,step(name),active)
        expect("recover",request(name),"wrong_state",partial)
        expect("recover",request(name),"partial",active,step(name),
            step("status","fygc removed\nunrecognized /usr/bin/mptun "..token.."\nreview only\nstate partial\n"))
    end
    for _,bad in ipairs({"remove:"..token,"stop-review:"..token..";ls","retry-restore:bad",
                          "isolate-scan:"..token:upper(),"rollback-removal:"..token.."0"}) do
        expect("recover",{confirm=bad},"invalid_args")
    end
    expect("remove",{confirm="remove_defaults_v1"},"removed",stock,step("remove"),removed,clean)
    expect("recover",request("isolate-defaults"),"removed",stock,step("isolate-scan","scan isolated\n"),removed,clean)
    local _,_,_,defaults = expect("status",{},"removed",step("status","fygc removed\nfirmware defaults\nstate removed\n"),clean)
    check(defaults.firmware_defaults, "missing defaults flag")
    for _,device in ipairs({"mptun0","wg1"}) do
        local prefix = "fygc removing\nfirmware defaults\n"
        local line = "interrupted interface "..device.."\n"
        local _,_,_,report=expect("status",{},"partial",step("status",prefix..line.."state partial\n"))
        check(report.blocked_interface==device and not report.actions,"missing or actionable interface refusal")
        for _,pair in ipairs({{"restoring","partial"},{"removed","removed"},{"removing","removed"}}) do
            expect("status",{},"failed",step("status","fygc "..pair[1].."\nfirmware defaults\n"..line.."state "..pair[2].."\n"))
        end
        for _,bad in ipairs({line..line, line.."interrupted engine 1.0.6\n", "interrupted interface other\n"}) do
            expect("status",{},"failed",step("status",prefix..bad.."state partial\n"))
        end
        expect("status",{},"failed",interrupted("resume-removal","removing","firmware defaults\n"..line))
        expect("status",{},"failed",step("status","fygc removing\n"..line.."state partial\n"))
    end
    expect("status",{},"failed",step("status","fygc removed\nfirmware defaults\nfirmware defaults\nstate removed\n"))
    expect("status",{},"missing_record",step("status","check recovery refuse missing\n",3))
    expect("status",{},"failed",step("status","check recovery refuse missing\nextra\n",3))
    local newRemove = {confirm="remove_scan_v1"}
    expect("remove",remove,"schedule_conflict",stock,step("remove","scan "..token.."\n",21))
    expect("remove",newRemove,"removed",stock,step("remove"),removed,clean)
    expect("remove",{confirm="remove_scan_v2"},"invalid_args")
    expect("status",{},"failed",interrupted("isolate-scan","removing"))
    local _,_,_,scan = expect("remove", newRemove,"scan_review",stock,step("remove","scan "..token.."\n",21))
    check(scan.scan == token, "missing job digest")
    expect("remove", remove,"schedule_conflict",stock,step("remove","scan abc\n",21))
    expect("recover",request("isolate-scan"),"wrong_state",removed,clean)
    for _, kind in ipairs({"retained","retired"}) do
        local _,_,_,info = expect("status",{},"partial",
            step("status","fygc removing\nscan backup "..kind.."\nstate partial\n"))
        check(info.scan_backup==kind,"scan backup state")
    end
    expect("status",{},"failed",step("status","fygc none\nscan backup retired\nscan backup retained\nstate stock\n"))
    expect("status",{},"failed",step("status","fygc none\nscan backup invalid\nstate stock\n"))
    local marker = "scan isolated\n"
    for _,rc in ipairs({3,4}) do
        expect("recover", request("isolate-scan"), "scan_isolated", stock,
            step("isolate-scan",marker.."check service failed\n",rc))
        expect("recover", request("isolate-scan"), rc==4 and "refused" or "failed", stock,
            step("isolate-scan","not "..marker,rc))
    end
    expect("recover",request("isolate-scan"),"verify_failed",stock,step("isolate-scan"))
    expect("recover",request("isolate-scan"),"scan_isolated",stock,step("isolate-scan",marker),partial)
    expect("recover",request("isolate-scan"),"removed",stock,step("isolate-scan",marker),removed,clean)
    local startup="unrecognized /usr/bin/mptun "..token.."\nunrecognized boot\n"
    local stopped=interrupted("finish-disable","removed",startup)
    expect("recover",request("finish-disable"),"wrong_state",interrupted("finish-disable","removed",startup.."unrecognized running\n"))
    expect("recover",request("finish-disable"),"wrong_state",partial)
    expect("recover",request("finish-disable"),"verify_failed",stopped,step("finish-disable"),stopped)
    expect("recover",request("finish-disable"),"partial",stopped,step("finish-disable"),partial)
end
print("Unit 4 RPC checks passed", checks, format)
