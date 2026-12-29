local dap = require("dap")
local intellij_client = require("intellij-lsp.client")
local intellij_run = require("intellij-lsp.run")

local gradle_build_files = { "build.gradle", "build.gradle.kts" }
local gradle_markers = { "settings.gradle", "settings.gradle.kts", unpack(gradle_build_files) }
local gradle_debug_port = 5005
local gradle_run_name = "Gradle: Run and Debug"
local gradle_job

local function start_gradle(wrapper, project_dir)
  return coroutine.create(function(dap_run)
    if gradle_job then
      vim.notify("Gradle debug is already running", vim.log.levels.WARN)
      coroutine.resume(dap_run, dap.ABORT)
      return
    end

    local job = {}
    local function resume_dap(port)
      local waiting = dap_run
      dap_run = nil
      coroutine.resume(waiting, port)
    end
    local partial_lines = { stdout = "", stderr = "" }
    local listening = "Listening for transport dt_socket at address: " .. gradle_debug_port
    local function on_output(_, lines, stream)
      local text = table.concat(lines, "\n")
      dap.repl.append(text, "$", { newline = false })
      if dap_run then
        local output = partial_lines[stream] .. text
        if output:find(listening .. "\n", 1, true) then
          resume_dap(gradle_debug_port)
        else
          partial_lines[stream] = output:match("[^\n]*$")
        end
      end
    end

    local ok, id = pcall(vim.fn.jobstart, { wrapper, "--console=plain", "run", "--debug-jvm" }, {
      cwd = project_dir,
      on_stdout = on_output,
      on_stderr = on_output,
      on_exit = function(_, code)
        gradle_job = nil
        if dap_run then
          vim.notify("Gradle exited before starting JDWP (" .. code .. "). See the DAP REPL.", vim.log.levels.ERROR)
          resume_dap(dap.ABORT)
        elseif not job.attached and job.session and not job.session.closed then
          job.session:disconnect({ terminateDebuggee = false })
        end
      end,
    })
    if not ok or id <= 0 then
      vim.notify("Could not start " .. wrapper, vim.log.levels.ERROR)
      resume_dap(dap.ABORT)
      return
    end

    job.id = id
    gradle_job = job
    vim.notify("Starting Gradle run --debug-jvm")
    vim.defer_fn(function()
      if gradle_job == job and not job.attached then
        vim.notify("Timed out waiting for Gradle debug. See the DAP REPL.", vim.log.levels.ERROR)
        vim.fn.jobstop(job.id)
      end
    end, 300000)
  end)
end

dap.listeners.on_session.gradle_run = function(_, session)
  local job = gradle_job
  if job and session and session.config.name == gradle_run_name then
    job.session = session
    session.on_close.gradle_run = function()
      if gradle_job == job and not job.attached then
        vim.fn.jobstop(job.id)
      end
    end
  end
end

dap.listeners.before.attach.gradle_run = function(session, err)
  if not err and gradle_job and gradle_job.session == session then
    gradle_job.attached = true
  end
end

dap.providers.configs["gradle"] = function(bufnr)
  local filetype = vim.bo[bufnr].filetype
  if filetype ~= "java" and filetype ~= "kotlin" then
    return {}
  end

  local client = vim.lsp.get_clients({ bufnr = bufnr, name = intellij_client.NAME })[1]
  local root = client and client.config.root_dir
  if not root or vim.fs.root(root, { gradle_markers }) ~= root then
    return {}
  end

  local wrapper = root .. "/gradlew"
  if vim.fn.executable(wrapper) ~= 1 then
    return {}
  end

  local build_file = vim.fs.find(gradle_build_files, {
    path = vim.fs.dirname(vim.api.nvim_buf_get_name(bufnr)),
    stop = vim.fs.dirname(root),
    upward = true,
    type = "file",
  })[1]
  local project_dir = build_file and vim.fs.dirname(build_file) or root
  return {
    {
      name = gradle_run_name,
      type = intellij_run.ADAPTER_ID,
      request = "attach",
      cwd = root,
      hostName = "127.0.0.1",
      port = function()
        return start_gradle(wrapper, project_dir)
      end,
    },
  }
end
