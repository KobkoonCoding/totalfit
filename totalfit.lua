-- totalfit.lua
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
-- Record the main vertical list, choose all page breaks at once, and apply
-- the choice on the next run. Prototype.

local solver = require("totalfit-solver")

local M = {
  opt = {
    maxshorter = 1, maxlonger = 1,   -- lines a paragraph may lose or gain
    changecost = 2000,               -- cost of touching a paragraph at all
    stretch    = 30 * 65536,         -- extra \emergencystretch for longer settings
    maxbadness = 800,                -- never use a paragraph with a looser line
    minlast    = 0.2,                -- never make a last line shorter than this part of
                                     -- the line width, unless it was so before
    pageweight = 25,                 -- weight of page costs against line costs
    patience   = 2,                  -- plans to try before the parts that do not
                                     -- settle are left to LaTeX
    maxruns    = 8,                  -- the same limit when page references keep
                                     -- changing as well
  },
}

local GLYPH = node.id("glyph")
local HLIST, VLIST, RULE = node.id("hlist"), node.id("vlist"), node.id("rule")
local GLUE, KERN, PENALTY = node.id("glue"), node.id("kern"), node.id("penalty")
local INS, DISC, MATH = node.id("ins"), node.id("disc"), node.id("math")

local LINESKIP, BASELINESKIP, TOPSKIP = 1, 2, 10     -- glue subtypes
local FORCE = -10000

local segs = {}                 -- recorded main vertical list
local paragraphs = {}           -- paragraph number -> data for this run
local npar = 0
local plan                      -- plan read from the previous run
local brk = {}                  -- brk[seg][item] = fingerprint at that break
local stats = { applied = 0, refused = 0, idle = 0, changed = 0 }
local prevdepth                 -- true depth of the last recorded box
local stale = false             -- true once the text no longer matches the plan
local inside, skipping = 0, false  -- in a part that is left to LaTeX (see begin_foreign)

local function log(fmt, ...)
  texio.write_nl("term and log", "Package totalfit: " .. string.format(fmt, ...))
end

---------------------------------------------------------------------------
-- Turning nodes into solver items

local function is_box(n)
  local id = n.id
  return id == HLIST or id == VLIST or id == RULE
end

local function next_box(n)
  n = n.next
  while n do
    if is_box(n) then return n end
    if n.id == GLUE or n.id == KERN then return nil end
    n = n.next
  end
end

-- LaTeX announces a float or a marginal note with
--   \penalty-10004 \vbox{} \penalty-10002 (or -10003)
-- and its output routine throws that empty box away.
local incall = false

local function item_of(n)
  local id = n.id
  if id == PENALTY and n.penalty == -10004 then
    incall = true
    return { t = "nop" }
  elseif incall then
    if id == PENALTY and n.penalty < FORCE then incall = false end
    return { t = "nop", ghost = true }
  end
  if is_box(n) then
    return { t = "box", h = n.height, d = n.depth }
  elseif id == GLUE then
    -- spaces between lines and around displays may follow the paragraph above
    local it = { t = "glue", w = n.width, st = 0, sh = 0,
                 fixed = n.subtype == 0 or n.subtype == 3 }
    if n.subtype == 4 or n.subtype == 6 then
      local b = n.next
      while b and not is_box(b) do b = b.next end
      it.display = n.subtype == 6 and "short" or "long"
      it.start = b and b.shift or 0          -- left edge of the formula
    end
    if n.stretch_order == 0 then it.st = n.stretch
    elseif n.stretch > 0 then it.inf = true end
    if n.shrink_order == 0 then it.sh = n.shrink end
    if (n.subtype == BASELINESKIP or n.subtype == LINESKIP) and prevdepth then
      -- Glue between two lines depends on the depth of the first one, which may
      -- change with the paragraph above.
      local b = next_box(n)
      if b and n.subtype == BASELINESKIP then
        it.bls = n.width + prevdepth + b.height
        it.tight = tex.lineskip.width
      elseif b and tex.baselineskip.width - prevdepth - b.height < tex.lineskiplimit then
        it.bls = tex.baselineskip.width
        it.tight = n.width
      end
      it.nexth, it.limit = b and b.height, tex.lineskiplimit
    end
    return it
  elseif id == KERN then
    return { t = "kern", w = n.kern }
  elseif id == PENALTY then
    local p = n.penalty
    -- LaTeX uses penalties below -10000 to call its output routine for
    -- floats, marginal notes and \clearpage. The page itself was already
    -- ended by the -10000 of \newpage, so these do not end another one.
    if p < FORCE then return { t = "nop" } end
    return { t = "pen", p = p }
  elseif id == INS then
    -- height already is the full height plus depth of the note; the depth
    -- field of an insert node holds \splitmaxdepth
    return { t = "ins", h = n.height, note = n.subtype == M.geometry.footins }
  end
  return { t = "nop" }
end

local function items_of(head)
  local out = {}
  for n in node.traverse(head) do
    out[#out + 1] = item_of(n)
    if is_box(n) and not out[#out].ghost then prevdepth = n.depth end
  end
  return out
end

---------------------------------------------------------------------------
-- Paragraphs

-- Digits are left out: page references may change when page breaks do, and
-- the plan has to survive that. They are collected in `numbers`, together with
-- the sizes of boxes and spaces. When only these change, the plan is still
-- used, but made again.
local numbers = 5381

local function note_number(x)
  numbers = (numbers * 33 + x) % 281474976710597
end

local function signature(head)
  local a, b, c = 7, 0, 0
  for n in node.traverse(head) do
    if n.id == GLYPH then
      if n.char < 48 or n.char > 57 then
        a = (a * 31 + n.char) % 16777213
        b = b + 1
      else
        note_number(n.char)
      end
    elseif n.id == GLUE or n.id == MATH then
      c = c + 1
    end
  end
  return string.format("%d-%d-%d", a, b, c), a + 16777213 * (b % 1000)
end

-- Visible quality of a set paragraph, from the finished lines: the sum of
-- (linepenalty + badness)^2, the number of lines and the largest badness.
-- Badness is taken from the real glue, so \emergencystretch cannot hide it.
-- Returns nil when a line is overfull.
local function line_costs(head)
  local sum, lines, maxb = 0, 0, 0
  for n in node.traverse_id(HLIST, head) do
    lines = lines + 1
    local b = 0
    if n.glue_order == 0 and n.glue_sign ~= 0 then
      -- TeX sets an overfull line with a glue_set of 1, so its width tells
      if n.glue_sign == 2 and node.dimensions(n.glue_set, n.glue_sign, n.glue_order, n.head)
         > n.width + tex.hfuzz then return nil end
      b = 100 * n.glue_set ^ 3
    end
    maxb = math.max(maxb, b)
    sum = sum + (tex.linepenalty + b) ^ 2
  end
  return sum, lines, maxb
end

-- The last line of a set paragraph: its visible width, and the value that
-- TeX compares with the position of a following display (\predisplaysize).
local INVISIBLE = { [GLUE] = true, [PENALTY] = true, [KERN] = true,
                    [node.id("whatsit")] = true }

local function last_line(list)
  local line = node.tail(list)
  while line and line.id ~= HLIST do line = line.prev end
  if not line or not line.head then return 0, 0 end
  local z = node.tail(line.head)
  while z and INVISIBLE[z.id] do z = z.prev end
  if not z then return 0, 0 end
  local w = node.dimensions(line.head, z.next)
  if line.glue_order == 0 and line.glue_sign == 1 then
    return w, math.huge                      -- a full line without \parfillskip
  end
  return w, w + line.shift + tex.sp("2em")
end

-- Keep the last words of a paragraph together, as ties would, so that a
-- changed paragraph does not end in a very short line. Works in place.
local function tie_end(head)
  local want, w = M.opt.minlast * tex.hsize, 0
  local n = node.tail(head)
  while n and n ~= head and w < want do
    if n.id == GLUE and n.stretch_order == 0 and n.width > 0 then
      w = w + n.width
      local p = node.new(PENALTY)
      p.penalty = 10000
      node.insert_before(head, n, p)
      n = p
    elseif n.id == DISC then
      n.penalty = 10000
      if n.replace then w = w + node.dimensions(n.replace) end
    elseif n.id ~= GLUE and n.id ~= PENALTY then
      w = w + node.dimensions(n, n.next)
    end
    n = n.prev
  end
end

local function trial(head, loose, stretch, tie)
  local copy = node.copy_list(head)
  if tie then tie_end(copy) end
  -- a trial must not write warnings about lines that nobody will see
  local hfuzz, hbadness = tex.hfuzz, tex.hbadness
  tex.hfuzz, tex.hbadness = 1073741823, 10000
  local list, info = tex.linebreak(copy, { looseness = loose, emergencystretch = stretch })
  tex.hfuzz, tex.hbadness = hfuzz, hbadness
  if not list then return nil end
  return list, info.prevgraf
end

-- Ways to reach another number of lines, the least intrusive first. The
-- letters go into the plan file.
local WAYS = { { mark = "" }, { mark = "t", tie = true },
               { mark = "ts", tie = true, stretch = true } }

local function infinite(glue)
  return glue.stretch ~= 0 and glue.stretch_order > 0
end

local function make_variants(head)
  local base, n0 = trial(head, 0, tex.emergencystretch)
  if not base then return nil end
  if n0 < 2 or infinite(tex.leftskip) or infinite(tex.rightskip) then
    -- Single lines, centred and ragged text: another number of lines would
    -- cost nothing by the badness of the lines, but would look wrong.
    return { { delta = 0, way = WAYS[1], cost = 0, list = base } }
  end
  local cost0, _, max0 = line_costs(base)
  local vars = { { delta = 0, way = WAYS[1], cost = 0, list = base } }
  local width0
  width0, vars[1].reach = last_line(base)
  local minwidth = math.min(width0, M.opt.minlast * tex.hsize)
  if not cost0 then return vars end           -- already overfull: leave it alone
  for loose = -M.opt.maxshorter, M.opt.maxlonger do
    for _, way in ipairs(loose == 0 and {} or WAYS) do
      local stretch = way.stretch and loose > 0 and M.opt.stretch or tex.emergencystretch
      local list, lines = trial(head, loose, stretch, way.tie)
      if list then
        local cost, _, maxb = line_costs(list)
        local width, reach = last_line(list)
        if lines == n0 + loose and cost and maxb <= math.max(max0, M.opt.maxbadness)
           and width >= minwidth then
          vars[#vars + 1] = { delta = loose, way = way, list = list, reach = reach,
            cost = M.opt.changecost + math.max(0, cost - cost0) }
          break
        end
        node.flush_list(list)
      end
    end
  end
  return vars
end

-- The group code is also empty for paragraphs in some boxes, such as a \parbox
-- or a running head, so the nesting level has to be asked as well.
local function in_main_text(group)
  return group == "" and tex.nest.ptr == 1
end

function M.pre_linebreak(head, group)
  if not in_main_text(group) then return true end
  -- not counted: the numbers of later paragraphs must not depend on this part
  if skipping then return true end
  npar = npar + 1
  local par = { id = npar }
  par.sig, par.hash = signature(head)
  paragraphs[npar] = par
  M.current = par
  par.vars = make_variants(head)
  local want = plan and not stale and plan.loose[npar]
  if want then
    if plan.sig[npar] == par.sig then
      tex.looseness = want.delta
      par.used = want.delta
      if want.mark:find("t") then tie_end(head) end
      if want.mark:find("s") and want.delta > 0 then
        par.oldstretch = tex.emergencystretch
        tex.emergencystretch = M.opt.stretch
      end
      stats.changed = stats.changed + 1
    else
      stats.refused = stats.refused + 1
    end
  end
  return true
end

function M.post_linebreak(head, group)
  local par = M.current
  if not par then return true end        -- not one that pre_linebreak took
  M.current = nil
  if par.oldstretch then tex.emergencystretch = par.oldstretch end
  local i, last = 0, nil
  for n in node.traverse(head) do
    i = i + 1
    node.setproperty(n, { tf_par = par.id, tf_item = i })
    last = n
  end
  if last then node.getproperty(last).tf_last = true end
  par.nitems = i
  return true
end

---------------------------------------------------------------------------
-- Main vertical list

-- A plan is only valid while the document is still the one it was made for.
-- `chain` is a running fingerprint of everything recorded so far. It uses
-- the kind of each item and the text of each paragraph, not glue widths,
-- because those may differ slightly once paragraphs change length.
local chain = 5381
local KIND = { box = 1, glue = 2, kern = 3, pen = 4, ins = 5, nop = 6, par = 7 }

local places = 0                -- number of segments that come from the text

-- Floats that LaTeX puts between the lines are part of the page but not of
-- the text: they may sit elsewhere on the next run. They are not counted in
-- the place numbers and fingerprints that the plan refers to.
local function add_segment(sg, float)
  segs[#segs + 1] = sg
  if float then
    sg.keep = true                  -- no page break inside
  else
    places = places + 1
    if sg.t ~= "nop" then
      chain = (chain * 33 + KIND[sg.t] + (sg.hash or 0)) % 281474976710597
    end
    if sg.t == "box" then note_number(sg.h + sg.d + 1000)
    elseif sg.t == "glue" and sg.fixed then note_number(sg.w + 1000) end
  end
  sg.place, sg.chain = places, chain
  return #segs
end

-- multicols and longtable have output routines of their own, and their pages
-- do not come out twice in the same way. The part of the document from the
-- page break of the author before them to the next one after them is left to
-- LaTeX. Its items stay in `segs`, but without height and breaks.

local function drop_part()
  for i = #segs, 1, -1 do
    local sg = segs[i]
    if sg.t == "pen" and sg.p <= FORCE or sg.dropped then break end
    sg.dropped = true
  end
end

function M.begin_foreign()
  inside = inside + 1
  if not skipping then
    skipping = true
    stats.left = (stats.left or 0) + 1
    drop_part()
    add_segment({ t = "nop", dropped = true })
  end
end

function M.end_foreign() inside = inside - 1 end

local function skip_node(n)
  local prop = node.getproperty(n)
  if not prop then prop = {}; node.setproperty(n, prop) end
  prop.tf_seen = true
  if inside == 0 and n.id == PENALTY and n.penalty == FORCE then
    skipping, prevdepth = false, nil
  end
end

local function finish_paragraph(par)
  local vars = {}
  local before = prevdepth
  for _, v in ipairs(par.vars or {}) do
    prevdepth = before
    vars[#vars + 1] = { delta = v.delta, way = v.way, reach = v.reach,
      cost = v.cost / M.opt.pageweight, items = items_of(v.list) }
    node.flush_list(v.list)
  end
  par.solver_vars, par.vars = vars, nil
end

local function record(n, float)
  local prop = node.getproperty(n)
  if prop and prop.tf_seen then return prop.tf_seg, prop.tf_it end
  if not prop then prop = {}; node.setproperty(n, prop) end
  prop.tf_seen = true
  local ghost
  if prop.tf_par then
    local par = paragraphs[prop.tf_par]
    if not par.seg then
      finish_paragraph(par)
      par.seg = add_segment({ t = "par", vars = par.solver_vars, id = par.id,
                              hash = par.hash, used = par.used })
    end
    prop.tf_seg, prop.tf_it = par.seg, prop.tf_item
  else
    local it = item_of(n)
    ghost = it.ghost
    if n.id == PENALTY and n.penalty == -10001 then
      -- \clearpage ends with \vbox{}\penalty-10001; the output routine
      -- throws this box away, so it is no part of the next page
      local k = #segs
      while segs[k] and segs[k].t == "nop" do k = k - 1 end
      if segs[k] and segs[k].t == "box" and segs[k].h == 0 and segs[k].d == 0 then
        segs[k].t = "nop"
      end
    end
    prop.tf_seg, prop.tf_it = add_segment(it, float), 1
  end
  if is_box(n) and not ghost then prevdepth = n.depth end
  return prop.tf_seg, prop.tf_it
end

function M.buildpage(extrainfo)
  local head = tex.lists.contrib_head
  if not head then return end
  if extrainfo == "after_output" then
    -- Material handed back by the output routine is already recorded. New
    -- boxes and glue are floats that LaTeX placed here; footnotes and the
    -- glue at the top of the page come back as new nodes and must not be
    -- counted twice.
    for n in node.traverse(head) do
      local prop = node.getproperty(n)
      if not (prop and prop.tf_seen) then
        if n.id == INS or n.id == PENALTY or n.id == GLUE and n.subtype == TOPSKIP then
          if not prop then prop = {}; node.setproperty(n, prop) end
          prop.tf_seen = true
        elseif skipping then
          skip_node(n)
        else
          record(n, true)
        end
      end
    end
    return
  end
  local n = head
  while n do
    local nxt = n.next
    local prop = node.getproperty(n)
    if skipping and not (prop and prop.tf_seen) then
      skip_node(n)
    elseif not (prop and prop.tf_seen) then
      local seg, it = record(n)
      local place = segs[seg].place
      local want = not stale and brk[place] and brk[place][it]
      if want and want ~= segs[seg].chain then
        stale = true
        log("the document changed at item %d; the rest of the old plan is ignored", place)
      elseif want then
        if n.id == PENALTY then
          if n.penalty > FORCE then n.penalty = FORCE end
        else
          local p = node.new(PENALTY)
          p.penalty = FORCE
          node.setproperty(p, { tf_seen = true })
          head = node.insert_before(head, n, p)
        end
        brk[place][it] = nil
        stats.applied = stats.applied + 1
      end
    end
    n = nxt
  end
  tex.lists.contrib_head = head
end

-- What each page of this run really was: where it began and how much height
-- the floats left for its text. Some classes also change \topskip on the
-- title page.
local pages = {}

function M.pre_output(head)
  if tex.outputpenalty < FORCE then return true end      -- a float, not a page
  local page = { height = tex.vsize, topskip = tex.topskip.width }
  for n in node.traverse(head) do
    local prop = node.getproperty(n)
    if is_box(n) and prop and prop.tf_seg and not segs[prop.tf_seg].keep then
      if not segs[prop.tf_seg].dropped then page.seg, page.item = prop.tf_seg, prop.tf_it end
      break
    end
  end
  pages[#pages + 1] = page
  return true
end

---------------------------------------------------------------------------
-- Plan file

local function planfile() return tex.jobname .. ".tfp" end

-- The first line, R, has the number of plans tried since the text changed,
-- first while the page references stood still and then in all, and the
-- fingerprints of the text and of the numbers in it. V is the version of the
-- format. The other lines:
--   P paragraph change signature          set this paragraph differently
--   B place item fingerprint short height place item
--                                         end a page here; its expected free
--                                         space, its height, and its beginning
function M.load_plan()
  local f = io.open(planfile(), "r")
  if not f then return end
  local p = { loose = {}, sig = {}, pages = {}, text = f:read("a") }
  f:close()
  local runs, all, last, digits, rest = p.text:match("^R (%d+) (%d+) (%d+) (%d+)\n(.*)$")
  if not runs then return end
  p.runs, p.all, p.chain = tonumber(runs), tonumber(all), tonumber(last)
  p.numbers, p.text = tonumber(digits), rest
  for line in rest:gmatch("[^\n]+") do
    local f = {}
    for word in line:gmatch("%S+") do f[#f + 1] = word end
    if f[1] == "P" then
      local id = tonumber(f[2])
      p.loose[id] = { delta = tonumber(f[3]:match("^%-?%d+")), mark = f[3]:match("%a*$") }
      p.sig[id] = f[4]
    elseif f[1] == "B" then
      local place, item = tonumber(f[2]), tonumber(f[3])
      brk[place] = brk[place] or {}
      brk[place][item] = tonumber(f[4])
      p.pages[#p.pages + 1] = { place = place, item = item, height = tonumber(f[6]),
        from = f[7] .. " " .. f[8] }
    end
  end
  plan = p
end

-- Page geometry in sp, set from the LaTeX side at \begin{document}.
M.geometry = {}

local function geometry()
  local o = {}
  for k, v in pairs(M.geometry) do o[k] = v end
  return o
end

-- TeX puts less space above a display when the line before it ends left of
-- the formula. A setting of the paragraph is offered only when that choice
-- stays the same as for the normal setting.
local function protect_displays()
  for i, sg in ipairs(segs) do
    if sg.t == "par" and #sg.vars > 1 then
      local j = i + 1
      while segs[j] and (segs[j].t == "pen" or segs[j].t == "nop") do j = j + 1 end
      local display = segs[j] and segs[j].display and segs[j]
      if display then
        local function long(v) return display.start <= v.reach end
        local used = sg.vars[1]
        for _, v in ipairs(sg.vars) do if v.delta == (sg.used or 0) then used = v end end
        -- aligned displays always get the long space, whatever precedes them
        local aligned = display.display == "long" and not long(used)
        local keep = {}
        for _, v in ipairs(sg.vars) do
          if aligned or long(v) == long(sg.vars[1]) then keep[#keep + 1] = v end
        end
        sg.vars = keep
      end
    end
  end
end

-- Height of the text above a position, for comparing positions. Good enough
-- to tell which page of the last run a new page corresponds to.
local function measure_positions()
  local y, at, seg_of = 0, {}, {}
  for i, sg in ipairs(segs) do
    at[i] = y
    if not sg.keep then seg_of[sg.place] = i end
    if sg.t == "par" then
      sg.size = 0
      for _, it in ipairs(sg.vars[1].items) do sg.size = sg.size + (it.h or it.w or 0) + (it.d or 0) end
      y = y + sg.size
    elseif sg.t == "box" then y = y + sg.h + sg.d
    elseif sg.t == "glue" then y = y + sg.w end
  end
  local function position(seg, item)
    local sg = segs[seg]
    if not sg then return 0 end
    if sg.t ~= "par" then return at[seg] end
    return at[seg] + sg.size * math.min(1, (item - 1) / #sg.vars[1].items)
  end
  return position, seg_of
end

-- The page heights to plan with. LaTeX decides where floats go; the text
-- height that they left on the pages of this run is used for the pages that
-- will begin nearest to the same places.
local function page_heights(goal)
  local position = measure_positions()
  local marks, special = {}, false
  for _, page in ipairs(pages) do
    if page.seg then
      marks[#marks + 1] = { y = position(page.seg, page.item), height = page.height }
      special = special or page.height ~= goal
    end
  end
  if not special then return nil end
  return function(seg, item)
    local y, lo, hi = position(seg, item), 1, #marks
    while lo < hi do
      local mid = (lo + hi) // 2
      if marks[mid].y < y then lo = mid + 1 else hi = mid end
    end
    if lo > 1 and y - marks[lo - 1].y <= marks[lo].y - y then lo = lo - 1 end
    return marks[lo].height
  end
end

-- The first box at or after a break: what a page that begins there starts with.
-- The second result is true when a part left to LaTeX lies in between.
local function first_box(seg_of, place, item)
  local i, passed = seg_of[place] or 1, false
  while segs[i] do
    local sg = segs[i]
    if sg.dropped then passed = true end
    if sg.t == "par" then
      local var = sg.vars[1]
      for _, v in ipairs(sg.vars) do if v.delta == (sg.used or 0) then var = v end end
      for k = item, #var.items do
        if var.items[k].t == "box" then return i .. " " .. k, passed end
      end
    elseif sg.t == "box" and not sg.keep then
      return i .. " 1", passed
    end
    i, item = i + 1, 1
  end
end

-- Pages of the plan that did not come out as planned.
local function failed_pages()
  local _, seg_of = measure_positions()
  local real, failed = {}, {}
  for k, page in ipairs(pages) do
    page.number = k
    if page.seg then real[page.seg .. " " .. page.item] = page end
  end
  local function real_page(place, item)
    local box, passed = first_box(seg_of, tonumber(place), math.max(1, tonumber(item)))
    return real[box or ""], passed
  end
  for k, planned in ipairs(plan.pages) do
    local page = real_page(planned.from:match("^(%d+) (%d+)$"))
    local after, passed = real_page(planned.place, planned.item)
    if passed then after = nil end
    -- a page is right when it has the planned height, begins at the planned
    -- place, and the next page begins where this one was to end
    if page and after and after.number ~= page.number + 1 then page = nil end
    if not page and k < #plan.pages or page and page.height ~= planned.height then
      failed[#failed + 1] = planned
    end
  end
  return failed
end

-- Floats and page breaks can chase each other: a float moves to another page,
-- the breaks change, and the float moves back. After a few plans, everything
-- from the first page that went wrong up to the next page break of the author
-- is left to LaTeX. The pages before it have come out as planned and are not
-- affected, so the next run is the last one.
local function drop_unsettled(failed)
  local forced = {}                     -- places where the author ends a page
  for _, sg in ipairs(segs) do
    if sg.t == "pen" and sg.p <= FORCE then forced[#forced + 1] = sg.place end
  end
  local zones, last = {}, -1
  for _, page in ipairs(failed) do
    local from = tonumber(page.from:match("^%d+"))
    if page.place > last then
      last = math.huge
      for _, place in ipairs(forced) do if place >= page.place then last = place break end end
      zones[#zones + 1] = { from = from, item = tonumber(page.from:match("%d+$")), to = last }
    end
  end
  local function dropped(place, item)
    for _, z in ipairs(zones) do
      if (place > z.from or place == z.from and item > z.item) and place <= z.to then return true end
    end
  end
  local out, count = {}, 0
  for line in plan.text:gmatch("[^\n]+") do
    local kind, a, b = line:match("^(%u) (%d+) (%S+)")
    local place, item = tonumber(a), tonumber(b)
    if kind == "P" then
      local par = paragraphs[place]
      place, item = segs[par.seg].place, 1
      -- a paragraph on the last good page and the first bad one stays changed
    end
    if kind and dropped(place, item or 1) then count = count + (kind == "B" and 1 or 0)
    else out[#out + 1] = line end
  end
  return table.concat(out, "\n") .. "\n", count
end

local function write_plan(runs, all, text)
  local f = assert(io.open(planfile(), "w"))
  f:write(string.format("R %d %d %d %d\n", runs, all, chain, numbers), text)
  f:close()
end

local function plan_text(r)
  local out, from = { "V 2" }, "0 0"
  for i, sg in ipairs(segs) do
    if sg.t == "par" then
      local v = sg.vars[r.choice[i] or 1]
      if v.delta ~= 0 then
        out[#out + 1] = string.format("P %d %d%s %s", sg.id, v.delta,
          v.way.mark, paragraphs[sg.id].sig)
      end
    end
  end
  for i, b in ipairs(r.breaks) do
    local at = string.format("%d %d", segs[b.seg].place, math.max(1, b.item))
    out[#out + 1] = string.format("B %s %d %.4f %d %s", at, segs[b.seg].chain,
      (r.pages[i].short or 0) / 65536, r.pages[i].goal, from)
    from = at
  end
  return table.concat(out, "\n") .. "\n"
end

function M.finish()
  for _, t in pairs(brk) do for _ in pairs(t) do stats.idle = stats.idle + 1 end end
  log("used: breaks=%d missed=%d changed=%d refused=%d",
    stats.applied, stale and 0 or stats.idle, stats.changed, stats.refused)
  if M.opt.frozen then
    log(plan and "plan is frozen" or "there is no plan to freeze yet")
    return
  end
  for _, sg in ipairs(segs) do if sg.dropped then sg.t = "nop" end end
  if stats.left then
    log("%d part(s) with multicols or longtable are left to LaTeX", stats.left)
  end
  local same_text = plan and plan.chain == chain and not stale
  local quiet = same_text and plan.numbers == numbers
  local failed = same_text and failed_pages()
  if quiet and #failed == 0 then
    write_plan(0, 0, plan.text)
    log("plan is stable")
    return
  end
  -- After a settled run (runs = 0) something else has changed, such as the size
  -- of a figure: start again.
  if quiet and plan.runs >= M.opt.patience or same_text and plan.all >= M.opt.maxruns then
    local text, count = drop_unsettled(failed)
    write_plan(plan.runs, plan.all, text)
    log("%d pages do not settle and are left to LaTeX; run LuaLaTeX again", count)
    return
  end
  protect_displays()
  local o = geometry()
  o.goalat = page_heights(o.goal)
  o.firsttop = pages[1] and pages[1].topskip
  for k, v in pairs(M.opt.solver or {}) do o[k] = v end
  local t0 = os.gettimeofday()
  local r, err = solver.solve(segs, o)
  if not r then log("no plan (%s); pages are left as LaTeX sets them", err); return end
  log("segs=%d pars=%d pages=%d cost=%.0f solve=%.2fs", #segs, npar, #r.pages, r.cost,
    os.gettimeofday() - t0)
  local text = plan_text(r)
  local function decisions(t) return (t:gsub("(B %d+ %d+ %d+) %S+", "%1")) end
  if same_text and #failed == 0 and decisions(text) == decisions(plan.text) then
    -- only numbers in the text have changed, and the plan stays the same
    write_plan(0, 0, text)
    log("plan is stable")
    return
  end
  if quiet then write_plan(plan.runs + 1, plan.all + 1, text)
  else write_plan(1, same_text and plan.all + 1 or 1, text) end
  log("plan changed; run LuaLaTeX again")
end

return M
