-- Compare the dynamic program with exhaustive enumeration on random input.
-- Usage: texlua test-solver.lua <dir of totalfit-solver.lua> [cases]
package.path = arg[1] .. "/?.lua;" .. package.path
local S = require("totalfit-solver")
local cases = tonumber(arg[2] or "300")
local LINE = 100

-- Independent evaluator: given a flat list of simple items (all paragraph
-- choices fixed) try every set of legal breaks and return the least cost.
local function flat_best(items, o)
  local n = #items
  local memo = {}
  local function from(i)                 -- best cost of pages starting at item i
    if memo[i] then return memo[i] end
    local best = math.huge
    local t, d, st, sh, inf, ins, empty, prevd = 0, 0, 0, 0, false, 0, true, nil
    local goal = o.goalat and o.goalat(i == 1 and 0 or items[i].seg) or o.goal
    local prev_disc = true
    local complete = true
    for j = i, n do
      local it = items[j]
      local pen
      if not empty and not it.keep then
        if it.t == "pen" and it.p < 10000 then pen = it.p
        elseif it.t == "glue" and not prev_disc then pen = 0 end
      end
      if pen then
        local room = goal - t - ins - (ins > 0 and o.footskip or 0)
        local b
        if room < 0 then
          if sh > 0 and -room <= sh then b = 100 * (-room / sh) ^ 3 end
        elseif inf or pen <= -10000 then b = 0
        else b = 100 * (room / ((o.flush and st or 0) + o.ragged)) ^ 3 end
        if b then
          local c = (o.linepen + b) ^ 2
          if pen > 0 then c = c + pen * pen elseif pen > -10000 then c = c + pen * o.linepen end
          best = math.min(best, c + from(j))
        end
        if pen <= -10000 then complete = false; break end
      end
      if it.t == "box" then
        if empty then t = math.max(o.topskip, it.h); empty = false else t = t + d + it.h end
        d = it.d; prevd = it.d
        if d > o.maxdepth then t = t + d - o.maxdepth; d = o.maxdepth end
        prev_disc = false
      elseif it.t == "glue" then
        if not empty then
          local w = it.w
          if it.bls and prevd then w = it.bls - prevd - it.nexth end
          t = t + d + w; d = 0; st = st + (it.st or 0); sh = sh + (it.sh or 0)
          inf = inf or it.inf; prev_disc = true
        end
      elseif it.t == "pen" then prev_disc = true
      elseif it.t == "ins" then ins = ins + it.h; prev_disc = false
      end
      if t - sh > goal - ins - (ins > 0 and o.footskip or 0) then complete = false; break end
    end
    if complete then best = math.min(best, 0) end
    memo[i] = best
    return best
  end
  return from(1)
end

local function rnd(a, b) return math.random(a, b) end

local function lines(n, extra_ins)
  local L = {}
  for i = 1, n do
    if i > 1 then
      local p = 0
      if i == 2 then p = p + 150 end
      if i == n then p = p + 150 end
      if p > 0 then L[#L + 1] = { t = "pen", p = p } end
      L[#L + 1] = { t = "glue", w = 0, bls = LINE, nexth = 70 }
    end
    L[#L + 1] = { t = "box", h = 70, d = (rnd(1, 3) == 1) and 0 or 20 }
    if extra_ins == i then L[#L + 1] = { t = "ins", h = 60 } end
  end
  return L
end

local function random_doc()
  local segs = {}
  for _ = 1, rnd(3, 7) do
    segs[#segs + 1] = { t = "glue", w = 0, bls = LINE, nexth = 70, st = 0 }
    if rnd(1, 5) == 1 then
      segs[#segs + 1] = { t = "pen", p = -300 }
      segs[#segs + 1] = { t = "glue", w = 60, st = rnd(0, 30), sh = rnd(0, 20) }
      segs[#segs + 1] = { t = "box", h = 90, d = 20 }
      segs[#segs + 1] = { t = "pen", p = 10000 }
      segs[#segs + 1] = { t = "glue", w = 40, st = rnd(0, 10) }
    elseif rnd(1, 9) == 1 then
      segs[#segs + 1] = { t = "glue", w = 0, st = 0, inf = true }
      segs[#segs + 1] = { t = "pen", p = -10000 }
    end
    local n = rnd(1, 6)
    local ins = rnd(1, 4) == 1 and rnd(1, n) or nil
    local vars = { { delta = 0, cost = 0, items = lines(n, ins) } }
    if rnd(1, 2) == 1 then vars[#vars + 1] = { delta = 1, cost = rnd(0, 9000), items = lines(n + 1, ins) } end
    if n > 2 and rnd(1, 2) == 1 then vars[#vars + 1] = { delta = -1, cost = rnd(0, 9000), items = lines(n - 1, ins and math.min(ins, n - 1)) } end
    segs[#segs + 1] = { t = "par", vars = vars }
  end
  return segs
end

math.randomseed(20261224)
local bad, infeasible = 0, 0
for case = 1, cases do
  local segs = random_doc()
  for _, sg in ipairs(segs) do sg.keep = sg.t ~= "par" and rnd(1, 15) == 1 or nil end
  local heights = { [0] = rnd(4, 9) * LINE }
  for i = 1, #segs do heights[i] = rnd(4, 9) * LINE end
  local o = { goalat = case % 2 == 0 and function(seg) return heights[seg] end or nil,
              goal = rnd(4, 9) * LINE, topskip = 80, maxdepth = 40, footskip = 30,
              ragged = LINE, linepen = 10, maxshort = 1e9, flush = rnd(1, 2) == 1 }
  local best = math.huge
  local pick = {}
  local function rec(i, flat, cost)
    if i > #segs then
      local c = flat_best(flat, o) + cost
      if c < best then best = c end
      return
    end
    local sg = segs[i]
    if sg.t ~= "par" then
      local f = table.move(flat, 1, #flat, 1, {})
      f[#f + 1] = setmetatable({ seg = i }, { __index = sg })
      return rec(i + 1, f, cost)
    end
    for _, v in ipairs(sg.vars) do
      local f = table.move(flat, 1, #flat, 1, {})
      for _, it in ipairs(v.items) do f[#f + 1] = setmetatable({ seg = i }, { __index = it }) end
      rec(i + 1, f, cost + v.cost)
    end
  end
  rec(1, {}, 0)
  local r = S.solve(segs, o)
  if best == math.huge then infeasible = infeasible + 1
  elseif not r or math.abs(r.cost - best) > 1e-6 * math.max(1, math.abs(best)) then
    bad = bad + 1
    if bad <= 5 then print("MISMATCH case", case, "dp", r and r.cost, "brute", best) end
  end
end
print(string.format("cases=%d mismatches=%d skipped_infeasible=%d", cases, bad, infeasible))
os.exit(bad == 0 and 0 or 1)
