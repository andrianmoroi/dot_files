local state = require("test_results.state")
local flow = require("test_results.flow")

local function starting_directory()
    local name = vim.api.nvim_buf_get_name(0)
    if vim.bo.buftype == "" and name ~= "" then
        return vim.fs.dirname(name)
    end
    if vim.api.nvim_get_current_buf() == state.get_buf() then
        return flow.get_root() or vim.fn.getcwd()
    end
    return vim.fn.getcwd()
end

local function open_dashboard()
    local buf = state.get_buf()

    if not buf or not vim.api.nvim_buf_is_valid(buf) then
        vim.cmd("enew")
        buf = vim.api.nvim_get_current_buf()
        vim.api.nvim_buf_set_name(buf, "[Test Results]")
        vim.bo[buf].buftype = "nofile"
        vim.bo[buf].bufhidden = "wipe"
        vim.bo[buf].swapfile = false
        vim.bo[buf].buflisted = false
        vim.bo[buf].modifiable = false
        state.init(buf)

        vim.keymap.set("n", "r", flow.refresh, { buffer = buf, desc = "Refresh test results" })
        vim.keymap.set("n", "t", function()
            flow.run(flow.get_root() or vim.fn.getcwd())
        end, { buffer = buf, desc = "Run tests" })
        vim.keymap.set("n", "d", state.toggle_details, { buffer = buf, desc = "Toggle test details" })
    else
        vim.api.nvim_set_current_buf(buf)
    end
end

vim.api.nvim_create_user_command("TestResults", function()
    local directory = starting_directory()
    open_dashboard()
    flow.load(directory)
end, { desc = "Show existing .NET test results" })

vim.api.nvim_create_user_command("RunTests", function()
    local directory = starting_directory()
    open_dashboard()
    flow.run(directory)
end, { desc = "Run .NET tests and show results" })

return {}
