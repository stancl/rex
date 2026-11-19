-- Clanker slop, very possible this is unnecessarily complex

-- New sessions in a directory, a workspace, or the projects folder, picked in
-- the command palette.
--
--   new   New Session in Directory…   (rex do new path=…)
--   neww  New Session in Workspace…   (rex do neww ws=…)
--   newp  New Session in Projects…
--
-- Remote hosts: when the app is showing a session on another host, the action
-- still runs on this machine's server, with ctx.server naming the host. So
-- every call that touches the session (listing directories, creating the new
-- session, switching the app to it) goes to that host via rex.server().

-- Options, set from init.lua with require("session-ui").setup{ ... }.
local config = {
  -- false: a session opens as soon as a directory is picked.
  -- true: picking a directory steps into it, until "Open session here".
  browse = false,
  -- Where workspaces live. Relative paths start at the focused terminal's
  -- directory; ~ is the home directory on the session's host.
  workspaces = ".workspaces",
  -- Where "New Session in Projects…" starts.
  projects = "~/Projects",
  -- The command new sessions run, or false for the default shell.
  shell = { "nu" },
}

local M = {}

function M.setup(opts)
  for k, v in pairs(opts or {}) do
    if config[k] == nil then error("session-ui: unknown option " .. tostring(k), 2) end
    config[k] = v
  end
  return M
end

local OPEN, UP, DIR = "open", "up", "dir:"

-- Paths ----------------------------------------------------------------------

local function join(dir, name)
  return (dir:gsub("/$", "")) .. "/" .. name
end

local function parent(dir)
  return dir:match("^(.+)/[^/]*$") or "/"
end

local function tilde(path, home)
  if home == "" then return path end
  if path == home then return "~" end
  if path:sub(1, #home + 1) == home .. "/" then return "~" .. path:sub(#home + 1) end
  return path
end

-- The host -------------------------------------------------------------------

-- Where the action applies: the server owning the session it was run from,
-- plus the IDs needed to call it. rex.server raises for an unknown host,
-- rather than quietly falling back to this machine.
local function host(ctx)
  local remote = ctx.server ~= nil and ctx.server ~= ""
  return {
    srv = remote and rex.server(ctx.server) or rex,
    remote = remote,
    session_id = ctx.session_id,
    block_id = ctx.block_id,
    client_id = ctx.client_id,
  }
end

-- List a directory with the focused terminal's list_dir, which runs on the
-- terminal's own host. `path` is absolute, ~-based, or relative to the
-- terminal's directory; the result's path is absolute and cleaned.
local function ls(h, path, limit)
  local r, err = h.srv.block.call("com.superlogical.terminal", "list_dir", {
    session_id = h.session_id, -- rex.server() calls don't fill these in
    block_id = h.block_id,
    path = path,
    limit = limit,
  })
  if not r then error(err, 0) end
  return r
end

local PROBLEM = {
  missing = "doesn't exist",
  not_dir = "isn't a directory",
  denied = "can't be read",
}

local function problem(r)
  return tilde(r.path, r.home) .. " " .. (PROBLEM[r.status] or r.status)
end

-- The absolute path of an existing directory, or an error saying why not.
local function resolve(h, path)
  local r = ls(h, path, 1)
  if r.status ~= "ok" then error(problem(r), 0) end
  return r.path
end

local function subdirectories(r)
  local names = {}
  for _, e in ipairs(r.entries or {}) do -- JSON null when empty
    if not e.file then table.insert(names, e.name) end
  end
  table.sort(names)
  return names
end

-- The app's client ID on the session's host. The app sends the ID it has on
-- this machine's server, which a remote host doesn't know, so fall back to the
-- one live app attached to the session there.
local function client_on(h)
  local all, err = h.srv.call("client.list", {})
  if not all then error(err, 0) end
  local apps = {}
  for _, c in ipairs(all.clients or {}) do
    if c.client_id == h.client_id then return c.client_id end
    if c.info and c.info.kind == "app" and c.connection_state ~= "lost" then
      for _, s in ipairs(c.session_ids or {}) do
        if s == h.session_id then table.insert(apps, c.client_id) break end
      end
    end
  end
  if #apps == 1 then return apps[1] end
  if #apps == 0 then error("No Rex app is attached to this session", 0) end
  error("Several Rex apps are attached to this session; can't tell which one asked", 0)
end

local function open_session(h, path)
  local session, err = h.srv.call("session.create", {
    initial_windows = {
      {
        layout = rex.layout.block{
          flavor = "com.superlogical.terminal.shell",
          options = { cwd = path, command = config.shell or nil },
        },
      },
    },
  })
  if not session then error(err, 0) end

  local select = { session_id = session.session_id }
  if not h.remote then
    rex.client.queue("session.select", select)
  elseif h.client_id then
    -- rex.client.queue would go through this server, which doesn't know the
    -- new session, so ask the app's client on the host directly.
    local _, perr = h.srv.call("client.perform", {
      client_id = client_on(h),
      action = "session.select",
      args = select,
    })
    if perr then error("Created the session but couldn't switch to it: " .. perr, 0) end
  end
  return { session_id = session.session_id, path = path }
end

-- Prompts --------------------------------------------------------------------

-- rex.ui.pick, returning nil only when the person cancelled.
local function ask(opts)
  local answer, why, detail = rex.ui.pick(opts)
  if answer ~= nil or why == "cancelled" then return answer end
  if why == "unsupported" then
    error("No connected Rex app can show prompts. Update or restart the Rex app.", 0)
  end
  error("Prompt " .. why .. (detail and ": " .. detail or ""), 0)
end

-- Pick a directory, starting in `start`, or nil if cancelled. A typed path is
-- taken from the directory shown. With config.browse, picking a directory
-- steps into it and asks again; otherwise the first pick is the answer.
local function choose_dir(h, start)
  local dir, notice = start, nil
  while true do
    local r = ls(h, dir)
    if r.status ~= "ok" then error(problem(r), 0) end

    local items = {
      { id = OPEN, title = "Open session here", subtitle = tilde(r.path, r.home), icon = "plus" },
    }
    if config.browse and r.path ~= "/" then
      table.insert(items, { id = UP, title = "../", subtitle = tilde(parent(r.path), r.home), icon = "folder" })
    end
    for _, name in ipairs(subdirectories(r)) do
      table.insert(items, { id = DIR .. name, title = name, icon = "folder" })
    end

    local title = tilde(r.path, r.home)
    if r.truncated then title = title .. " (some directories not shown)" end
    if notice then title = title .. " — " .. notice end

    local choice = ask{
      title = title,
      placeholder = "Filter, or type a path",
      items = items,
      allow_other = true,
    }
    if choice == nil then return nil end
    if choice == OPEN then return r.path end

    local target
    if choice == UP then
      target = parent(r.path)
    elseif type(choice) == "table" then
      local typed = choice.text:match("^%s*(.-)%s*$")
      target = typed:match("^[/~]") and typed or join(r.path, typed)
    else
      target = join(r.path, choice:sub(#DIR + 1))
    end

    if not config.browse then return resolve(h, target) end
    local t = ls(h, target, 1)
    if t.status == "ok" then
      dir, notice = t.path, nil
    else
      notice = problem(t)
    end
  end
end

local function open_chosen(h, start)
  local dir = choose_dir(h, start)
  if dir then return open_session(h, dir) end
end

-- Actions --------------------------------------------------------------------

rex.action{
  name = "new",
  title = "New Session in Directory…",
  category = "Session",
  keywords = "project folder cwd",
  args = { path = "string?" },
  run = function(ctx, args)
    local h = host(ctx)
    if args.path then return open_session(h, resolve(h, args.path)) end
    return open_chosen(h, resolve(h, ""))
  end,
}

rex.action{
  name = "newp",
  title = "New Session in Projects…",
  category = "Session",
  keywords = "project folder",
  run = function(ctx)
    local h = host(ctx)
    return open_chosen(h, resolve(h, config.projects))
  end,
}

rex.action{
  name = "neww",
  title = "New Session in Workspace…",
  category = "Session",
  keywords = "jj workspace",
  args = { ws = "string?" },
  run = function(ctx, args)
    local h = host(ctx)
    if args.ws then return open_session(h, resolve(h, join(config.workspaces, args.ws))) end

    local r = ls(h, config.workspaces)
    if r.status ~= "ok" then error(problem(r), 0) end
    local items = {}
    for _, name in ipairs(subdirectories(r)) do
      table.insert(items, { id = name, icon = "branch", subtitle = tilde(join(r.path, name), r.home) })
    end
    if #items == 0 then error("No workspaces in " .. tilde(r.path, r.home), 0) end

    local ws = ask{
      title = "New session in workspace",
      placeholder = "Filter workspaces",
      items = items,
    }
    if ws then return open_session(h, join(r.path, ws)) end
  end,
}

-- Registered rather than returned, so `rex do session-ui.lua --action …` has
-- no module table to print; require("session-ui") still returns M.
package.loaded["session-ui"] = M
