local state = require("test_results.state")
local M = {}

local root
local request = 0
local running = false
local script = vim.fs.joinpath(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h"), "read_trx.ps1")

local function is_solution(name)
    return name:lower():match("%.slnx?$") ~= nil
end

local function is_project(name)
    name = name:lower()
    return name:match("%.[cf]sproj$") ~= nil or name:match("%.vbproj$") ~= nil
end

local function find_target(directory)
    local function find(matches)
        local found = vim.fs.find(function(name)
            return matches(name)
        end, { path = directory, upward = true, type = "file" })
        if not found[1] then
            return nil
        end
        local dir = vim.fs.dirname(found[1])
        local matches_in_dir = {}
        for name, kind in vim.fs.dir(dir) do
            if kind == "file" and matches(name) then
                table.insert(matches_in_dir, vim.fs.joinpath(dir, name))
            end
        end
        table.sort(matches_in_dir)
        return matches_in_dir
    end

    return find(is_solution) or find(is_project)
end

local function read_results()
    request = request + 1
    local current_request = request
    local buf = state.get_buf()
    state.loading(root)
    if not root then
        state.update({ error = "No .sln, .slnx, .csproj, .fsproj or .vbproj found in parent folders." })
        return
    end

    local shell = vim.fn.executable("pwsh") == 1 and "pwsh" or "powershell"
    local ok, err = pcall(vim.system,
        { shell, "-NoProfile", "-NonInteractive", "-File", script, root },
        { text = true }, function(result)
            vim.schedule(function()
                if current_request ~= request or buf ~= state.get_buf() or not vim.api.nvim_buf_is_valid(buf) then
                    return
                end
                if result.code ~= 0 then
                    state.update({ error = (result.stderr or "") ~= "" and result.stderr or "Could not read TRX files." })
                    return
                end
                local decoded, data = pcall(vim.json.decode, result.stdout)
                if not decoded or type(data) ~= "table" then
                    state.update({ error = "Invalid response from the TRX reader: " .. tostring(data) })
                    return
                end
                state.update(data)
            end)
        end)
    if not ok then
        state.update({ error = "Could not start PowerShell: " .. tostring(err) })
    end
end

function M.load(directory)
    if running then
        state.render()
        return
    end
    local targets = find_target(directory)
    local new_root = targets and vim.fs.dirname(targets[1]) or nil
    if root ~= new_root then
        state.clear_test_run()
    end
    root = new_root
    read_results()
end

function M.refresh()
    if running then
        state.render()
        return
    end
    read_results()
end

function M.get_root()
    return root
end

local function start_run(target)
    root = vim.fs.dirname(target)
    if not (is_solution(target) or is_project(target)) or vim.fn.filereadable(target) ~= 1 then
        request = request + 1
        state.clear_test_run()
        state.loading(root)
        state.update({ error = "Not a readable .NET solution or project: " .. target })
        return
    end

    request = request + 1
    local current_request = request
    running = true
    state.start_test_run(root)
    local started = vim.uv.hrtime()
    local timer = vim.uv.new_timer()
    if timer then
        timer:start(1000, 1000, vim.schedule_wrap(function()
            if running and request == current_request then
                state.update_elapsed(math.floor((vim.uv.hrtime() - started) / 1000000000))
            end
        end))
    end
    local function stop_timer()
        if timer then
            timer:stop()
            timer:close()
            timer = nil
        end
    end
    local function elapsed()
        return math.floor((vim.uv.hrtime() - started) / 1000000000)
    end
    local ok = pcall(vim.system,
        { "dotnet", "test", target, "--logger", "trx" },
        { cwd = root, stdout = function() end, stderr = function() end }, function(result)
            vim.schedule(function()
                stop_timer()
                running = false
                state.finish_test_run(result.code, elapsed())
                read_results()
            end)
        end)
    if not ok then
        stop_timer()
        running = false
        state.finish_test_run("could not start", elapsed())
        read_results()
    end
end

function M.run(directory)
    if running then
        state.render()
        vim.notify("A test run is already in progress.", vim.log.levels.WARN)
        return
    end

    local targets = find_target(directory)
    if not targets or #targets == 0 then
        root = nil
        state.clear_test_run()
        read_results()
    elseif #targets == 1 then
        start_run(targets[1])
    else
        request = request + 1
        local current_request = request
        local buf = state.get_buf()
        root = vim.fs.dirname(targets[1])
        state.clear_test_run()
        state.loading(root)
        state.update({ error = "Select a solution or project to run tests." })
        vim.ui.select(targets, { prompt = "Select a solution or project:" }, function(target)
            if request ~= current_request or running or state.get_buf() ~= buf or not vim.api.nvim_buf_is_valid(buf) then
                return
            end
            if target then
                start_run(target)
            else
                state.update({ error = "No solution or project selected." })
            end
        end)
    end
end

return M
