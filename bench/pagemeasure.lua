-- pagemeasure.lua
-- Measures finished pages. It knows nothing about the method that chose the
-- page breaks. Load it BEFORE any package that changes paragraphs or pages:
-- paragraphs are marked first, pages are measured last.
-- Writes one CSV row per page to \jobname.csv.

local ID = {}
for name in ("glyph hlist vlist rule glue kern penalty disc math"):gmatch("%S+") do
  ID[name] = node.id(name)
end
local CONTENT = { [ID.glyph] = true, [ID.hlist] = true, [ID.vlist] = true,
                  [ID.rule] = true, [ID.disc] = true, [ID.math] = true }
local A_FIRST = luatexbase.new_attribute("pm_first")
local A_LAST  = luatexbase.new_attribute("pm_last")
local LINE = 1                                  -- hlist subtype "line"

local M, par, page = {}, 0, 0
local out

-- Mark the first and the last content node of every main-text paragraph.
function M.mark(head, group)
  if group ~= "" then return true end
  par = par + 1
  local first, last
  for n in node.traverse(head) do
    if CONTENT[n.id] then first = first or n; last = n end
  end
  if first then
    node.set_attribute(first, A_FIRST, par)
    node.set_attribute(last, A_LAST, par)
  end
  return true
end

local function has(line, attr)
  for n in node.traverse(line.head) do
    if node.has_attribute(n, attr) then return true end
  end
  return false
end

local function ends_in_hyphen(line)
  local n = node.tail(line.head)
  while n and n.id ~= ID.glyph do
    if n.id == ID.disc then return true end
    n = n.prev
  end
  return n ~= nil and (n.char == 0x2D or n.char == 0x2010)
end

-- Badness by the formula of TeX; only for lines with finite glue.
local function badness(line)
  if line.glue_order ~= 0 or line.glue_sign == 0 then return 0 end
  return math.min(10000, 100 * line.glue_set ^ 3)
end

function M.page(head)
  if io.type(out) ~= "file" then return true end   -- after the last page
  local pen = tex.outputpenalty
  if pen < -10000 then return true end          -- LaTeX calls for floats and \clearpage
  local lines, fil, stretch = {}, false, 0
  for n in node.traverse(head) do
    if n.id == ID.hlist and n.subtype == LINE then lines[#lines + 1] = n end
    if n.id == ID.glue then
      if n.stretch_order == 0 then stretch = stretch + n.stretch
      elseif n.stretch > 0 then fil = true end
    end
  end
  page = page + 1
  if #lines == 0 then
    out:write(string.format("%d,0,0,0,0,1,0,%.3f,0,0,0,0\n", page, tex.baselineskip.width / 65536))
    return true
  end
  local box = node.vpack(node.copy_list(head))
  local over = math.max(0, box.depth - tex.maxdepth)
  local short = tex.pagegoal - box.height - over
  node.flush_list(box)
  local a, z = lines[1], lines[#lines]
  local widow  = has(a, A_LAST) and not has(a, A_FIRST)
  local orphan = has(z, A_FIRST) and not has(z, A_LAST)
  local bad, worst, loose = 0, 0, 0
  for _, l in ipairs(lines) do
    local b = badness(l)
    bad = bad + b
    worst = math.max(worst, b)
    -- "very loose" in The TeXbook: stretched, with a badness of 100 or more
    if l.glue_sign == 1 and b >= 99.5 then loose = loose + 1 end
  end
  out:write(string.format("%d,%d,%d,%d,%d,%d,%.3f,%.3f,%.1f,%.1f,%d,%.3f\n", page, #lines,
    widow and 1 or 0, orphan and 1 or 0, ends_in_hyphen(z) and 1 or 0, fil and 1 or 0,
    short / 65536, tex.baselineskip.width / 65536, bad, worst, loose, stretch / 65536))
  return true
end

function M.start()
  out = assert(io.open(tex.jobname .. ".csv", "w"))
  out:write("page,lines,widow,orphan,hyphen,authorend,short,baseline,badsum,badmax,loose,stretch\n")
  luatexbase.add_to_callback("pre_linebreak_filter", M.mark, "pagemeasure.mark")
end

-- Registered last, so that every other package has finished with the page.
function M.start_pages()
  luatexbase.add_to_callback("pre_output_filter", M.page, "pagemeasure.page")
end

function M.stop() out:close() end

M.start()
return M
