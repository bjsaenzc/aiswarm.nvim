-- Reports picker with explicit task/attempt identity (SDD-057).
local M = {}
local function A() return require("aiswarm") end
local store = require("aiswarm.store")
local T = require("aiswarm.ui.text")
local H = require("aiswarm.ui.highlights")

function M.items()
  local out = {}
  local I = require("aiswarm.ui.inspector")
  for _, t in pairs(store.tasks) do
    local atts = store.attempts_of(t.id)
    if #atts == 0 then
      local p = I.paths(t, nil)
      if p.report and vim.uv.fs_stat(p.report) then out[#out + 1] = { file = p.report, id = t.id, text = t.id .. " " .. (t.title or ""), task = t, label = "legacy report" } end
    else
      for _, a in ipairs(atts) do
        if a.paths and a.paths.report and vim.uv.fs_stat(a.paths.report) then
          out[#out + 1] = { file = a.paths.report, id = t.id, attempt = a, text = ("%s attempt %d %s"):format(t.id, a.ordinal or 0, t.title or ""), task = t,
            label = ("attempt %d · %s%s"):format(a.ordinal or 0, a.report and a.report.status or "?", a.imported and " · imported" or "") }
        end
      end
    end
  end
  table.sort(out, function(x, y) if x.id ~= y.id then return x.id < y.id end return (x.attempt and x.attempt.ordinal or 0) > (y.attempt and y.attempt.ordinal or 0) end)
  return out
end

--- Report candidates from store metadata only: no filesystem access on the command path (SDD-212).
function M.items_from_store()
  local out = {}
  local I = require("aiswarm.ui.inspector")
  for _, t in pairs(store.tasks) do
    local atts = store.attempts_of(t.id)
    if #atts == 0 then
      local p = I.paths(t, nil)
      if p.report then out[#out + 1] = { file = p.report, id = t.id, text = t.id .. " " .. (t.title or ""), task = t, label = "legacy report" } end
    else
      for _, a in ipairs(atts) do
        if a.paths and a.paths.report and not (a.report and a.report.status == "missing" and not a.imported) then
          out[#out + 1] = { file = a.paths.report, id = t.id, attempt = a, text = ("%s attempt %d %s"):format(t.id, a.ordinal or 0, t.title or ""), task = t,
            label = ("attempt %d · %s%s"):format(a.ordinal or 0, a.report and a.report.status or "?", a.imported and " · imported" or "") }
        end
      end
    end
  end
  table.sort(out, function(x, y) if x.id ~= y.id then return x.id < y.id end return (x.attempt and x.attempt.ordinal or 0) > (y.attempt and y.attempt.ordinal or 0) end)
  return out
end

--- Verify candidates with asynchronous fs_stat; cb(existing_items) on the main loop.
function M.resolve_async(candidates, cb)
  local pending, keep = #candidates, {}
  if pending == 0 then return vim.schedule(function() cb({}) end) end
  for i, it in ipairs(candidates) do
    vim.uv.fs_stat(it.file, function(err, st)
      if not err and st and st.type == "file" then keep[i] = it end
      pending = pending - 1
      if pending == 0 then
        vim.schedule(function()
          local out = {}
          for j = 1, #candidates do if keep[j] then out[#out + 1] = keep[j] end end
          cb(out)
        end)
      end
    end)
  end
end

function M.pick()
  H.ensure()
  if not pcall(require, "snacks") then return A().err("snacks.nvim is required") end
  -- open immediately from metadata; drop reports that do not exist once the async stats land
  M._items = M.items_from_store()
  local picker
  picker = Snacks.picker.pick({
    title = "aiswarm reports", finder = function() return M._items end, preview = "file",
    format = function(item)
      local icons = T.icons()
      return { { (icons[item.task.state] or "?") .. " ", H.for_task(item.task) }, { T.fit(item.id, 9), "AISwarmId" }, { T.fit(T.chrome(item.label), 30), "AISwarmMuted" }, { item.task.title or "", "Normal" } }
    end,
    confirm = function(p, item) if item then p:close(); vim.cmd.edit(vim.fn.fnameescape(item.file)) end end,
  })
  M.current = picker
  M.resolve_async(M._items, function(existing)
    M._items = existing
    M.stats.resolved = (M.stats.resolved or 0) + 1
    if picker and not picker.closed then picker:find({ refresh = true }) end
  end)
  return picker
end
M.stats = {}

return M
