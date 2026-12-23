local M = {}
local ns = vim.api.nvim_create_namespace("test_results")

local function append_text(lines, prefix, text)
    for _, line in ipairs(vim.split(tostring(text or ""), "\n", { plain = true })) do
        table.insert(lines, prefix .. line:gsub("\r$", ""))
    end
end

local function format_duration(seconds)
    seconds = math.floor(seconds)
    return string.format("%02d:%02d", math.floor(seconds / 60), seconds % 60)
end

local function attachment_uri(path, trx)
    if path:match("^%a[%w+.-]+:") then
        return (path:gsub("%s", function(char)
            return string.format("%%%02X", char:byte())
        end))
    end
    if not path:match("^%a:[/\\]") and not path:match("^[/\\]") then
        path = vim.fs.joinpath(vim.fs.dirname(trx), path)
    end
    return vim.uri_from_fname(path)
end

local function add_summary(lines, state, highlights)
    local passed, failed = 0, 0
    local project_counts = {}
    local projects = {}
    local total_duration = 0
    local has_durations = true
    for _, run in ipairs(state.runs) do
        local counts = project_counts[run.project]
        if not counts then
            counts = { passed = 0, failed = 0 }
            project_counts[run.project] = counts
            table.insert(projects, run.project)
        end
        if type(run.duration_seconds) == "number" then
            total_duration = total_duration + run.duration_seconds
        else
            has_durations = false
        end
        for _, test in ipairs(run.tests) do
            local outcome = test.outcome:lower()
            if outcome == "passed" then
                passed = passed + 1
                counts.passed = counts.passed + 1
            elseif outcome == "failed" then
                failed = failed + 1
                counts.failed = counts.failed + 1
            end
        end
    end

    local duration = "unknown"
    local label = "Duration"
    if state.test_run and not state.test_run.running then
        duration = format_duration(state.test_run.elapsed)
    elseif has_durations then
        duration = format_duration(total_duration)
        if #state.runs > 1 then
            label = "TRX durations (sum)"
        end
    end
    table.insert(lines, string.format("%s: %s", label, duration))
    local names = {}
    local name_width = #"Project"
    for _, project in ipairs(projects) do
        local name = vim.fn.fnamemodify(project, ":t")
        names[project] = name
        name_width = math.max(name_width, vim.fn.strdisplaywidth(name))
    end
    local passed_width = math.max(#"Passed", #tostring(passed))
    local failed_width = math.max(#"Failed", #tostring(failed))
    local function add_row(name, passed_value, failed_value, is_header, is_total)
        local prefix = name .. string.rep(" ", name_width - vim.fn.strdisplaywidth(name) + 2)
        local passed_text = string.format("%" .. passed_width .. "s", tostring(passed_value))
        local failed_text = string.format("%" .. failed_width .. "s", tostring(failed_value))
        local line = prefix .. passed_text .. "  " .. failed_text
        table.insert(lines, line)
        if not is_header then
            local row = #lines - 1
            if is_total then
                table.insert(highlights, {
                    line = row, end_col = #line, group = "Bold",
                })
            end
            table.insert(highlights, {
                line = row, start_col = #prefix, end_col = #prefix + #passed_text,
                group = is_total and { "Bold", "DiagnosticOk" } or "DiagnosticOk",
            })
            local failed_start = #prefix + #passed_text + 2
            table.insert(highlights, {
                line = row, start_col = failed_start, end_col = failed_start + #failed_text,
                group = is_total and { "Bold", "DiagnosticError" } or "DiagnosticError",
            })
        end
    end
    add_row("       ", "Passed", "Failed", true)
    for _, project in ipairs(projects) do
        local counts = project_counts[project]
        add_row(names[project], counts.passed, counts.failed)
    end
    table.insert(lines, "")
    add_row("Total", passed, failed, false, true)
    table.insert(lines, "")
end

function M.render(state)
    local buf = state.buf
    if not buf or not vim.api.nvim_buf_is_valid(buf) then
        return
    end

    local lines = {
        "TEST RESULTS",
        state.root or "",
        "t - run tests    r - refresh    d - toggle details",
        "",
    }
    local highlights = {}

    if state.test_run then
        if state.test_run.running then
            local elapsed = state.test_run.elapsed
            table.insert(lines, "Running tests... " .. format_duration(elapsed))
            table.insert(lines, "")
        elseif state.test_run.code ~= 0 then
            if state.test_run.code == "could not start" then
                table.insert(lines, "Could not start dotnet test.")
            else
                table.insert(lines, "Test run failed (exit code " .. tostring(state.test_run.code) .. ").")
            end
            table.insert(lines, "Results below may include previous runs.")
            table.insert(lines, "")
        end
    end

    if state.test_run and state.test_run.running then
        -- Results are loaded when the test process exits.
    elseif state.loading then
        table.insert(lines, "Loading existing TRX results...")
    elseif state.error then
        append_text(lines, "Error: ", state.error)
    else
        if #state.runs > 0 then
            add_summary(lines, state, highlights)
        end
        for _, warning in ipairs(state.warnings) do
            append_text(lines, "Warning: ", warning)
        end
        if #state.runs == 0 then
            table.insert(lines, "No TRX results found. Run dotnet test with --logger trx to generate them.")
        end
        for _, run in ipairs(state.runs) do
            table.insert(lines, string.format("%s  [%s]", run.project, run.outcome))
            table.insert(lines, "  " .. run.path)
            for _, test in ipairs(run.tests) do
                table.insert(lines, string.format("  [%s] %s", test.outcome, test.name))
                local outcome = test.outcome:lower()
                if outcome == "passed" or outcome == "failed" then
                    table.insert(highlights, {
                        line = #lines - 1,
                        group = outcome == "passed" and "DiagnosticOk" or "DiagnosticError",
                    })
                end
                if #(test.attachments or {}) > 0 then
                    local line = "    "
                    local row = #lines
                    for index, attachment in ipairs(test.attachments) do
                        if index > 1 then
                            line = line .. "  "
                        end
                        local start_col = #line
                        line = line .. attachment_uri(attachment, run.path)
                        local end_col = #line
                        table.insert(highlights, {
                            line = row, start_col = start_col, end_col = end_col, group = "Underlined",
                        })
                    end
                    table.insert(lines, line)
                end
                if state.details then
                    if test.duration ~= "" then
                        table.insert(lines, "    Duration: " .. test.duration)
                    end
                    if test.message ~= "" then
                        append_text(lines, "    ", test.message)
                    end
                    if test.stack ~= "" then
                        append_text(lines, "    ", test.stack)
                    end
                end
            end
            if #run.tests == 0 then
                table.insert(lines, "  No individual test results in this file.")
            end
            table.insert(lines, "")
        end
    end

    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    for _, highlight in ipairs(highlights) do
        vim.api.nvim_buf_set_extmark(buf, ns, highlight.line, highlight.start_col or 0, {
            end_col = highlight.end_col or #lines[highlight.line + 1],
            hl_group = highlight.group,
        })
    end
    vim.bo[buf].modifiable = false
    vim.bo[buf].modified = false
end

return M
