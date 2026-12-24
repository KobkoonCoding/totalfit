-- totalfit-solver.lua
--
-- Copyright 2026 Kobkoon Janngam
--
-- This work may be distributed and/or modified under the conditions of the
-- LaTeX Project Public License, either version 1.3c of this license or (at your
-- option) any later version. The latest version of this license is in
-- https://www.latex-project.org/lppl.txt
-- This work has the LPPL maintenance status `maintained'.
-- The Current Maintainer of this work is Kobkoon Janngam.
-- This work consists of totalfit.sty, totalfit.lua and totalfit-solver.lua.
--
-- Total-fit page breaking by dynamic programming.
-- Pure Lua: no TeX nodes, no callbacks, so it can be tested on its own.
--
-- All lengths are integers in scaled points (sp).
--
-- INPUT  segs   : the main vertical list, in order. Each segment is one of
--   {t="box",  h=, d=}
--   {t="glue", w=, st=, sh=, inf=bool}
--   {t="glue", w=, bls=, nexth=, tight=, limit=}     interline glue: \baselineskip,
--                                                    height of the next line,
--                                                    \lineskip, \lineskiplimit
--   {t="kern", w=}
--   {t="pen",  p=}
--   {t="ins",  h=, note=nil|false}                   footnote material; note=false
--                                                    for \enlargethispage (h < 0)
--   (any item may have keep=true: no page break there)
--   {t="nop"}                                        marks, specials, ...
--   {t="par",  vars={ {delta=, cost=, items={...}}, ... }}
--        one paragraph with its alternative settings. items are segments
--        of the simple kinds above. vars[1] is the setting TeX would choose.
--
-- OUTPUT { breaks={ {seg=, item=}, ... }, choice={[seg]=variant}, cost=,
--          pages={ {short=, cost=, pen=, goal=}, ... } }

local M = {}

local FORBID, FORCE = 10000, -10000
local BIG = 1e18

M.defaults = {
  goal       = 0,        -- page height
  goalat     = nil,      -- optional function(seg, item): height of a page that
                         -- begins there
  firsttop   = nil,      -- optional \topskip of the first page
  topskip    = 0,
  maxdepth   = 0,
  footskip   = 0,        -- space above the first footnote of a page
  ragged     = 786432,   -- 12pt: shortfall that counts as badness 100
  flush      = true,     -- false for \raggedbottom: glue does not stretch
  linepen    = 10,       -- constant per page, as \linepenalty is per line
  maxshort   = 6,        -- try breaks at most this many "ragged" units short
}

local function with_defaults(opt)
  local o = {}
  for k, v in pairs(M.defaults) do o[k] = v end
  for k, v in pairs(opt or {}) do o[k] = v end
  return o
end

-- Cost of ending a page in partial state s at a break with penalty p.
-- Returns nil when the page would be overfull.
local function page_cost(s, p, o)
  local room = o.goal - s.ins - (s.note and o.footskip or 0) - s.t
  local b
  if room < 0 then
    if s.sh <= 0 or -room > s.sh then return nil end
    b = 100 * (-room / s.sh) ^ 3
  elseif s.inf or p <= FORCE then
    b = 0
  else
    b = 100 * (room / ((o.flush and s.st or 0) + o.ragged)) ^ 3
  end
  local c = (o.linepen + b) ^ 2
  if p > 0 then c = c + p * p
  -- A bonus such as \@secpenalty (-300) counts linearly. Squared, it would
  -- outweigh several pages that are a line short.
  elseif p > FORCE then c = c + p * o.linepen end
  return c, room
end

-- Interline glue after a line of the given depth, by the rule of TeX.
local function interline(it, depth)
  local w = it.bls - depth - it.nexth
  if it.tight and w < it.limit then return it.tight end
  return w
end

-- Add one simple item to partial state s. Returns a new state.
local function add_item(s, it, o)
  local n = {
    t = s.t, d = s.d, st = s.st, sh = s.sh, inf = s.inf, ins = s.ins, note = s.note,
    cost = s.cost, picks = s.picks, empty = s.empty, nobreak = s.nobreak,
    truedepth = s.truedepth,  -- TeX's \prevdepth: only boxes change it
  }
  local k = it.t
  if k == "box" then
    if n.empty then
      n.t = math.max(o.topskip, it.h)
      n.empty = false
    else
      n.t = n.t + n.d + it.h
    end
    n.d = it.d
    if n.d > o.maxdepth then
      n.t = n.t + n.d - o.maxdepth
      n.d = o.maxdepth
    end
    n.truedepth = it.d
    n.nobreak = false
  elseif k == "glue" then
    if n.empty then return n end
    local w = it.w
    if it.bls and s.truedepth then
      w = interline(it, s.truedepth)
    end
    n.t = n.t + n.d + w
    n.d = 0
    n.st, n.sh = n.st + (it.st or 0), n.sh + (it.sh or 0)
    n.inf = n.inf or it.inf
    n.nobreak = true          -- glue after glue is not a legal break
  elseif k == "kern" then
    if n.empty then return n end
    n.t = n.t + n.d + it.w
    n.d = 0
    n.nobreak = true
  elseif k == "pen" then
    n.nobreak = true
  elseif k == "ins" then
    n.ins = n.ins + it.h
    n.note = n.note or it.note ~= false
    n.nobreak = false
  else
    n.nobreak = false
  end
  return n
end

-- Penalty of a legal break just before/at item it, or nil.
local function break_penalty(s, it)
  if s.empty or it.keep then return nil end
  if it.t == "pen" then
    if it.p >= FORBID then return nil end
    return it.p
  elseif it.t == "glue" and not s.nobreak then
    return 0
  end
  return nil
end

local function overfull(s, o)
  return s.t - s.sh > o.goal - s.ins - (s.note and o.footskip or 0)
end

-- A paragraph of plain lines moves every state by the same amount, so its
-- total height and its possible breaks are computed once. Only the glue in
-- front of the first line depends on the state. Returns nil when the setting
-- holds anything but lines, fixed glue and ordinary penalties.
local function whole_step(items, o)
  local lead = items[1] and items[1].t == "glue" and items[1] or nil
  local first
  for _, it in ipairs(items) do
    if it.t == "box" then first = first or it
    elseif it.t == "glue" then
      if (it.st or 0) ~= 0 or (it.sh or 0) ~= 0 or it.inf then return nil end
      if not first and it ~= lead then return nil end
    elseif it.t == "pen" then
      if it.p <= FORCE or not first then return nil end
    elseif it.t ~= "nop" or not first then return nil end
  end
  if not first then return nil end
  local s = { t = 0, d = 0, st = 0, sh = 0, ins = 0, cost = 0, empty = true }
  local breaks = {}
  for i = lead and 2 or 1, #items do
    local it = items[i]
    local p = break_penalty(s, it)
    if p then breaks[#breaks + 1] = { item = i, t = s.t, p = p } end
    s = add_item(s, it, o)
    if it == first then s.t = s.t - math.max(o.topskip, it.h) + it.h end
  end
  return { lead = lead, first = first, t = s.t, d = s.d, truedepth = s.truedepth,
           nobreak = s.nobreak, breaks = breaks }
end

-- Height already used when the first line of the paragraph is reached.
local function base_height(s, step, o)
  local first, lead = step.first, step.lead
  if s.empty then return math.max(o.topskip, first.h) - first.h end
  local w = 0
  if lead then
    w = lead.w
    if lead.bls and s.truedepth then w = interline(lead, s.truedepth) end
  end
  return s.t + s.d + w
end

local function jump(s, base, step)
  return { t = base + step.t, d = step.d, truedepth = step.truedepth, nobreak = step.nobreak,
           st = s.st, sh = s.sh, inf = s.inf, ins = s.ins, note = s.note, cost = s.cost,
           picks = s.picks, empty = false }
end

-- Keep the cheapest partial state for each distinct geometry.
local function merge(list)
  local best, out = {}, {}
  for _, s in ipairs(list) do
    local key = string.format("%d/%d/%d/%d/%d/%s/%s/%s/%s", s.t, s.d, s.st, s.sh, s.ins,
      tostring(s.truedepth), tostring(s.nobreak), tostring(s.inf), tostring(s.note))
    local b = best[key]
    if not b then
      out[#out + 1] = s
      best[key] = #out
    elseif s.cost < out[b].cost then
      out[b] = s
    end
  end
  return out
end

function M.solve(segs, opt)
  local o = with_defaults(opt)
  o.fulltop = o.topskip
  local n = #segs
  -- label[key] = {cost=, prev=key, picks=, short=, seg=, item=, var=}
  local label, order, queued = {}, {}, {}

  local function keyof(seg, var, item) return seg * 65536 + var * 4096 + item end

  local function relax(seg, var, item, s, extra, from, forced)
    local c, room = page_cost(s, extra, o)
    if not c then return false end
    if not forced and not s.inf and extra > FORCE
       and room > o.maxshort * o.ragged + (o.flush and s.st or 0) then
      return false
    end
    local total = from.cost + s.cost + c
    local k = keyof(seg, var, item)
    local l = label[k]
    if not l or total < l.cost then
      local new = { cost = total, prev = from, picks = s.picks, short = room,
                    pagecost = c, seg = seg, item = item, var = var, pen = extra }
      if l then new.idx = l.idx; order[l.idx] = new
      else new.idx = #order + 1; order[new.idx] = new end
      label[k] = new
    end
    return true
  end

  local start = { cost = 0, seg = 0, item = 0, var = 0, idx = 1 }
  order[1] = start
  local final

  for _, sg in ipairs(segs) do
    if sg.t == "par" then
      for _, var in ipairs(sg.vars) do var.step = whole_step(var.items, o) end
    end
  end

  -- Explore every page that can start at label `from`. With `every` set, no
  -- break is skipped; needed only when the normal search finds no page end.
  local explore
  function explore(from, every)
    if o.goalat then o.goal = o.goalat(from.seg, from.item) end
    o.topskip = from.seg == 0 and o.firsttop or o.fulltop
    from.goal = o.goal
    local states = { {
      t = 0, d = 0, st = 0, sh = 0, inf = false, ins = 0, cost = 0,
      picks = nil, empty = true, nobreak = true } }
    local found, fallback = false, nil

    -- walk items of one variant; returns surviving states
    local function walk(items, first, list, seg, var)
      for i = first, #items do
        local it = items[i]
        local keep = {}
        for _, s in ipairs(list) do
          local p = break_penalty(s, it)
          if p then
            if relax(seg, var, i, s, p, from) then found = true
            else
              local c, room = page_cost(s, p, o)
              if c and (not fallback or room < fallback.room) then
                fallback = { seg = seg, var = var, item = i, s = s, p = p, room = room }
              end
            end
          end
          if not (p and p <= FORCE) then
            local ns = add_item(s, it, o)
            if not overfull(ns, o) then
              keep[#keep + 1] = ns
            elseif s.empty and it.t == "box" then
              -- a box taller than the page
              keep[#keep + 1] = ns
            end
          end
        end
        list = keep
        if #list == 0 then break end
      end
      return list
    end

    local seg = from.seg
    if seg > 0 and from.var > 0 then
      -- continue inside a paragraph whose variant is already fixed
      states = walk(segs[seg].vars[from.var].items, from.item, states, seg, from.var)
      seg = seg + 1
    elseif seg == 0 then
      seg = 1
    end

    while seg <= n and #states > 0 do
      local sg = segs[seg]
      if sg.t == "par" then
        local out = {}
        for v, var in ipairs(sg.vars) do
          local entry, step = {}, not every and var.step
          for _, s in ipairs(states) do
            local picks = { seg = seg, var = v, up = s.picks }
            local cost = s.cost + var.cost
            if step then
              -- plain paragraph: only numbers change from line to line
              local base = base_height(s, step, o)
              local limit = o.goal - s.ins - (s.note and o.footskip or 0)
              local probe = { st = s.st, sh = s.sh, inf = s.inf, ins = s.ins, note = s.note,
                              cost = cost, picks = picks }
              local far = s.inf and math.huge
                or o.maxshort * o.ragged + (o.flush and s.st or 0)
              if step.lead and not s.empty and not s.nobreak then
                probe.t = s.t                  -- break just before the paragraph
                local room = limit - s.t
                if room >= -s.sh and room <= far and relax(seg, v, 1, probe, 0, from) then
                  found = true
                end
              end
              for _, br in ipairs(step.breaks) do
                probe.t = base + br.t
                local room = limit - probe.t
                if room < -s.sh then break end
                if room <= far and relax(seg, v, br.item, probe, br.p, from) then
                  found = true
                end
              end
              if base + step.t - s.sh <= limit then
                local c = jump(s, base, step)
                c.cost, c.picks = cost, picks
                out[#out + 1] = c
              end
            else
              local c = {}
              for kk, vv in pairs(s) do c[kk] = vv end
              c.cost, c.picks = cost, picks
              entry[#entry + 1] = c
            end
          end
          if #entry > 0 then
            for _, s in ipairs(walk(var.items, 1, entry, seg, v)) do out[#out + 1] = s end
          end
        end
        states = merge(out)
      else
        states = walk({ sg }, 1, states, seg, 0)
      end
      seg = seg + 1
    end

    if seg > n then
      for _, s in ipairs(states) do
        local total = from.cost + s.cost
        if not final or total < final.cost then
          final = { cost = total, prev = from, picks = s.picks,
                    short = o.goal - s.t - s.ins, pagecost = 0, seg = n + 1, item = 0, var = 0 }
        end
        found = true
      end
    end
    if not found and not every then return explore(from, true) end
    if not found and fallback then
      relax(fallback.seg, fallback.var, fallback.item, fallback.s, fallback.p, from, true)
    end
  end

  -- Labels must be explored in document order so that each is final
  -- before it is used. A simple ordered agenda does this.
  local agenda = { start }
  local done = {}
  local function push_new()
    for i = #done + 1, #order do done[i] = true; agenda[#agenda + 1] = order[i] end
  end
  done[1] = true
  local function before(a, b)
    if a.seg ~= b.seg then return a.seg < b.seg end
    if a.item ~= b.item then return a.item < b.item end
    return a.var < b.var
  end
  while #agenda > 0 do
    local best = 1
    for i = 2, #agenda do
      if before(order[agenda[i].idx], order[agenda[best].idx]) then best = i end
    end
    local cur = order[agenda[best].idx]
    table.remove(agenda, best)
    explore(cur)
    push_new()
  end

  if not final then return nil, "no solution" end

  -- Trace back.
  local pages, breaks, choice = {}, {}, {}
  local l = final
  while l and l.prev do
    table.insert(pages, 1, { short = l.short, cost = l.pagecost, pen = l.pen,
      goal = l.prev.goal })
    if l.seg <= n then table.insert(breaks, 1, { seg = l.seg, item = l.item, var = l.var }) end
    if l.seg <= n and l.var > 0 then choice[l.seg] = l.var end
    local p = l.picks
    while p do choice[p.seg] = p.var; p = p.up end
    l = l.prev
  end
  return { cost = final.cost, pages = pages, breaks = breaks, choice = choice }
end

return M
