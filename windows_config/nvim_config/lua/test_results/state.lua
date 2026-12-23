local renderer = require("test_results.renderer")
local M = {}

local state = {
    buf = nil,
    root = nil,
    loading = false,
    details = false,
    runs = {},
    warnings = {},
    error = nil,
    test_run = nil,
}

function M.get_buf()
    return state.buf
end

function M.init(buf)
    state.buf = buf
    state.details = false
end

function M.render()
    renderer.render(state)
end

function M.clear_test_run()
    state.test_run = nil
end

function M.start_test_run(root)
    state.root = root
    state.loading = false
    state.runs = {}
    state.warnings = {}
    state.error = nil
    state.test_run = { running = true, elapsed = 0 }
    renderer.render(state)
end

function M.update_elapsed(elapsed)
    if state.test_run and state.test_run.running then
        state.test_run.elapsed = elapsed
        renderer.render(state)
    end
end

function M.finish_test_run(code, elapsed)
    state.test_run.running = false
    state.test_run.code = code
    state.test_run.elapsed = elapsed
end

function M.loading(root)
    state.root = root
    state.loading = true
    state.runs = {}
    state.warnings = {}
    state.error = nil
    renderer.render(state)
end

function M.update(result)
    state.loading = false
    state.runs = result.runs or {}
    state.warnings = result.warnings or {}
    state.error = result.error
    renderer.render(state)
end

function M.toggle_details()
    state.details = not state.details
    renderer.render(state)
end

return M
