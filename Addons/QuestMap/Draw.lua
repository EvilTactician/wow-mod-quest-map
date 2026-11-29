-- Path geometry and drawing, adapted from Questie-335 (WaypointGeometry / WaypointRenderer,
-- after Questie PR #8026 by Logonz). Polylines are flat arrays: { x1, y1, x2, y2, ... },
-- in the drawing frame's units with y downward.

local _, ns = ...

local abs, ceil, max, min, sqrt = math.abs, math.ceil, math.max, math.min, math.sqrt

local LINE = "Interface\\AddOns\\QuestMap\\textures\\line"
local CAP = "Interface\\AddOns\\QuestMap\\textures\\cap"
local MAX_CURVE_PIECES = 8

-- Smoothing ---------------------------------------------------------------------------------

-- Appends the quadratic curve replacing the corner p between a and b to out, or returns false to
-- keep it sharp. The curve passes at most `tolerance` from the corner.
local function curve(out, ax, ay, px, py, bx, by, tolerance, halfWidth)
    local inX, inY, outX, outY = px - ax, py - ay, bx - px, by - py
    local inLength = sqrt(inX * inX + inY * inY)
    local outLength = sqrt(outX * outX + outY * outY)
    inX, inY, outX, outY = inX / inLength, inY / inLength, outX / outLength, outY / outLength
    local bend = sqrt((outX - inX) ^ 2 + (outY - inY) ^ 2)
    if bend < 1e-9 then return false end
    local cut = min(4 * tolerance / bend, inLength / 2, outLength / 2)
    -- Too short to show inside the line's join, or too tight for a line this wide to follow.
    if cut < halfWidth / 2 or cut * (1 + inX * outX + inY * outY) / bend < halfWidth then return false end

    local sx, sy = px - inX * cut, py - inY * cut
    local ex, ey = px + outX * cut, py + outY * cut
    local pieces = 2 * max(1, min(MAX_CURVE_PIECES / 2, ceil(sqrt(cut * bend / 2 / halfWidth) - 1e-9)))
    for i = 0, pieces do
        local s = i / pieces
        local a, b, c = (1 - s) * (1 - s), 2 * s * (1 - s), s * s
        out[#out + 1] = a * sx + b * px + c * ex
        out[#out + 1] = a * sy + b * py + c * ey
    end
    return true
end

-- Rounds a polyline's corners. One that ends where it starts stays closed and is rounded there too.
local function smooth(points, tolerance, halfWidth)
    local count = #points
    if count < 6 then return points end
    local closed = count >= 8 and points[1] == points[count - 1] and points[2] == points[count]

    local raw = {}
    local seam = {}
    if closed then
        curve(seam, points[count - 3], points[count - 2], points[1], points[2], points[3], points[4],
            tolerance, halfWidth)
    end
    local n = #seam
    raw[1], raw[2] = n > 0 and seam[n - 1] or points[1], n > 0 and seam[n] or points[2]
    for i = 3, count - 3, 2 do
        if not curve(raw, points[i - 2], points[i - 1], points[i], points[i + 1], points[i + 2], points[i + 3],
            tolerance, halfWidth) then
            raw[#raw + 1], raw[#raw + 2] = points[i], points[i + 1]
        end
    end
    if n > 0 then
        for i = 1, n do raw[#raw + 1] = seam[i] end
    else
        raw[#raw + 1], raw[#raw + 2] = points[count - 1], points[count]
    end

    -- Curves meeting in a segment's middle leave slivers whose direction is only rounding noise.
    local out, sameSq = { raw[1], raw[2] }, (halfWidth * 1e-3) ^ 2
    for i = 3, #raw - 1, 2 do
        local m = #out
        if (raw[i] - out[m - 1]) ^ 2 + (raw[i + 1] - out[m]) ^ 2 > sameSq then
            out[m + 1], out[m + 2] = raw[i], raw[i + 1]
        end
    end
    return out
end

-- Ramer-Douglas-Peucker: drops points within `tolerance` of the line through those kept.
local function trim(points, tolerance)
    local count = #points / 2
    if count < 3 then return points end
    local toleranceSq = tolerance * tolerance
    local keep = { [1] = true, [count] = true }
    local pending, top = { 1, count }, 2
    while top > 0 do
        local first, last = pending[top - 1], pending[top]
        top = top - 2
        local ax, ay = points[first * 2 - 1], points[first * 2]
        local dx, dy = points[last * 2 - 1] - ax, points[last * 2] - ay
        local lengthSq = dx * dx + dy * dy
        local farthest, farthestSq = nil, toleranceSq
        for i = first + 1, last - 1 do
            local px, py = points[i * 2 - 1] - ax, points[i * 2] - ay
            local t = lengthSq > 0 and (px * dx + py * dy) / lengthSq or 0
            if t < 0 then t = 0 elseif t > 1 then t = 1 end
            px, py = px - t * dx, py - t * dy
            local distanceSq = px * px + py * py
            if distanceSq > farthestSq then farthest, farthestSq = i, distanceSq end
        end
        if farthest then
            keep[farthest] = true
            pending[top + 1], pending[top + 2], pending[top + 3], pending[top + 4] = first, farthest, farthest, last
            top = top + 4
        end
    end
    local out = {}
    for i = 1, count do
        if keep[i] then out[#out + 1], out[#out + 2] = points[i * 2 - 1], points[i * 2] end
    end
    return out
end

-- A polyline ready to draw with a line `width` units wide.
function ns.Prepare(points, width)
    return trim(smooth(points, 0.75 * width / 2, width * 2 / 3), width / 16)
end

-- Layers ------------------------------------------------------------------------------------
-- A layer is one drawing surface. Its textures, run buffers and item records are reused, so
-- redrawing the minimap while walking creates no garbage.

function ns.NewLayer(parent)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetAllPoints(parent)
    frame:EnableMouse(false)
    return {
        frame = frame,
        lines = {}, caps = {}, lineCount = 0, capCount = 0,
        runs = {}, runCount = 0,
        items = {}, itemCount = 0,
        -- The clip shape: a box, optionally a circle, convex edges and a hole, around cx, cy.
        shape = {},
    }
end

function ns.Begin(layer)
    layer.lineCount, layer.capCount, layer.runCount, layer.itemCount = 0, 0, 0, 0
end

function ns.Finish(layer)
    for i = layer.lineCount + 1, #layer.lines do
        local texture = layer.lines[i]
        if not texture:IsShown() then break end
        texture:Hide()
    end
    for i = layer.capCount + 1, #layer.caps do
        local texture = layer.caps[i]
        if not texture:IsShown() then break end
        texture:Hide()
    end
end

-- Clipping ----------------------------------------------------------------------------------

-- The range of t for which (x + t * dx, y + t * dy) lies within `radius` of the origin.
local function circle(x, y, dx, dy, radius)
    local a = dx * dx + dy * dy
    local b = 2 * (x * dx + y * dy)
    local d = b * b - 4 * a * (x * x + y * y - radius * radius)
    if a <= 0 or d <= 0 then return end
    d = sqrt(d)
    return (-b - d) / (2 * a), (-b + d) / (2 * a)
end

local current, currentEnd -- the run being built, and whether it ends on a segment's own end

local function emit(layer, ax, ay, dx, dy, from, to)
    if to - from <= 1e-6 then return end
    if not (current and currentEnd and from == 0) then
        layer.runCount = layer.runCount + 1
        current = layer.runs[layer.runCount]
        if not current then
            current = {}
            layer.runs[layer.runCount] = current
        end
        current[1], current[2], current.n = ax + dx * from, ay + dy * from, 2
    end
    local n = current.n
    current[n + 1], current[n + 2], current.n = ax + dx * to, ay + dy * to, n + 2
    currentEnd = to == 1
end

-- Splits a polyline into the runs inside the layer's shape.
local function clip(layer, points, count)
    local s = layer.shape
    local left, right, top, bottom = s.left, s.right, s.top, s.bottom
    local cx, cy, radius, hole, edges = s.cx, s.cy, s.radius, s.hole, s.edges
    current = nil
    for i = 3, count - 1, 2 do
        local ax, ay, bx, by = points[i - 2], points[i - 1], points[i], points[i + 1]
        if (ax < left and bx < left) or (ax > right and bx > right) or (ay < top and by < top)
            or (ay > bottom and by > bottom) then
            current = nil
        else
            local dx, dy = bx - ax, by - ay
            local t0, t1 = 0, 1
            if dx ~= 0 then
                local a, b = (left - ax) / dx, (right - ax) / dx
                if a > b then a, b = b, a end
                if a > t0 then t0 = a end
                if b < t1 then t1 = b end
            end
            if dy ~= 0 then
                local a, b = (top - ay) / dy, (bottom - ay) / dy
                if a > b then a, b = b, a end
                if a > t0 then t0 = a end
                if b < t1 then t1 = b end
            end
            if radius then
                local a, b = circle(ax - cx, ay - cy, dx, dy, radius)
                if not a then
                    t1 = -1
                else
                    if a > t0 then t0 = a end
                    if b < t1 then t1 = b end
                end
            end
            if edges then
                for e = 1, #edges, 3 do
                    local fa = edges[e] * ax + edges[e + 1] * ay + edges[e + 2]
                    local fb = edges[e] * bx + edges[e + 1] * by + edges[e + 2]
                    if fa < 0 and fb < 0 then
                        t1 = -1
                    elseif fa < 0 then
                        t0 = max(t0, fa / (fa - fb))
                    elseif fb < 0 then
                        t1 = min(t1, fa / (fa - fb))
                    end
                end
            end
            if t1 <= t0 then
                current = nil
            else
                local h0, h1
                if hole then h0, h1 = circle(ax - cx, ay - cy, dx, dy, hole) end
                if h0 and h0 < t1 and h1 > t0 then
                    if h0 > t0 then emit(layer, ax, ay, dx, dy, t0, h0) end
                    current = nil
                    if h1 < t1 then emit(layer, ax, ay, dx, dy, h1, t1) end
                else
                    if t0 > 0 then current = nil end
                    emit(layer, ax, ay, dx, dy, t0, t1)
                end
                if t1 < 1 then current = nil end
            end
        end
    end
end

-- Textures ----------------------------------------------------------------------------------

local function acquire(layer, list, index, asset)
    local texture = list[index]
    if not texture then
        texture = layer.frame:CreateTexture(nil, "ARTWORK")
        texture:SetTexture(asset)
        list[index] = texture
    end
    texture:Show()
    return texture
end

-- 3.3.5 can't rotate a line: the texture covers the segment's bounding box, and its texture
-- coordinates are the box corners seen from the segment. The texture's clear edge fills the rest.
local function segment(layer, ax, ay, bx, by, width, color)
    local dx, dy = bx - ax, by - ay
    local length = sqrt(dx * dx + dy * dy)
    if length < 0.001 then return end
    local ux, uy = dx / length, dy / length
    local nx, ny = -uy, ux
    local halfX, halfY = abs(nx) * width / 2, abs(ny) * width / 2
    local left, right = min(ax, bx) - halfX, max(ax, bx) + halfX
    local top, bottom = min(ay, by) - halfY, max(ay, by) + halfY

    local along, across = 1021 / 1024 / length, 1 / width
    local lx, rx, tyy, byy = left - ax, right - ax, top - ay, bottom - ay
    local start = 1.5 / 1024

    layer.lineCount = layer.lineCount + 1
    local texture = acquire(layer, layer.lines, layer.lineCount, LINE)
    texture:SetPoint("TOPLEFT", layer.frame, "TOPLEFT", left, -top)
    texture:SetWidth(max(0.001, right - left))
    texture:SetHeight(max(0.001, bottom - top))
    texture:SetTexCoord(
        start + (lx * ux + tyy * uy) * along, 0.5 + (lx * nx + tyy * ny) * across,
        start + (lx * ux + byy * uy) * along, 0.5 + (lx * nx + byy * ny) * across,
        start + (rx * ux + tyy * uy) * along, 0.5 + (rx * nx + tyy * ny) * across,
        start + (rx * ux + byy * uy) * along, 0.5 + (rx * nx + byy * ny) * across)
    texture:SetVertexColor(color[1], color[2], color[3], color[4])
end

local function cap(layer, x, y, size, color)
    layer.capCount = layer.capCount + 1
    local texture = acquire(layer, layer.caps, layer.capCount, CAP)
    texture:SetPoint("CENTER", layer.frame, "TOPLEFT", x, -y)
    texture:SetWidth(size)
    texture:SetHeight(size)
    texture:SetVertexColor(color[1], color[2], color[3], color[4])
end

-- Clips and draws one polyline of the route `key`, and records it for hovering.
function ns.Add(layer, name, key, points, count, width, color)
    local firstRun, firstLine, firstCap = layer.runCount + 1, layer.lineCount + 1, layer.capCount + 1
    clip(layer, points, count)
    if layer.runCount < firstRun then return end

    local outer = width * 4 / 3
    for r = firstRun, layer.runCount do
        local run = layer.runs[r]
        local n = run.n
        for i = 3, n - 1, 2 do
            segment(layer, run[i - 2], run[i - 1], run[i], run[i + 1], outer, color)
        end
        -- Only exposed ends get a round cap; a closed path has none.
        if (run[1] - run[n - 1]) ^ 2 + (run[2] - run[n]) ^ 2 > 1e-12 then
            cap(layer, run[1], run[2], outer, color)
            cap(layer, run[n - 1], run[n], outer, color)
        end
    end

    layer.itemCount = layer.itemCount + 1
    local item = layer.items[layer.itemCount]
    if not item then
        item = {}
        layer.items[layer.itemCount] = item
    end
    item.name, item.key = name, key
    item.firstRun, item.lastRun = firstRun, layer.runCount
    item.firstLine, item.lastLine = firstLine, layer.lineCount
    item.firstCap, item.lastCap = firstCap, layer.capCount
end

function ns.Recolor(layer, key, color)
    for n = 1, layer.itemCount do
        local item = layer.items[n]
        if item.key == key then
            for i = item.firstLine, item.lastLine do
                layer.lines[i]:SetVertexColor(color[1], color[2], color[3], color[4])
            end
            for i = item.firstCap, item.lastCap do
                layer.caps[i]:SetVertexColor(color[1], color[2], color[3], color[4])
            end
        end
    end
end

-- The drawn item within `range` of x, y that is nearest to it.
function ns.Nearest(layer, x, y, range)
    local best, bestSq = nil, range * range
    for n = 1, layer.itemCount do
        local item = layer.items[n]
        for r = item.firstRun, item.lastRun do
            local run = layer.runs[r]
            for i = 3, run.n - 1, 2 do
                local ax, ay = run[i - 2], run[i - 1]
                local dx, dy = run[i] - ax, run[i + 1] - ay
                local px, py = x - ax, y - ay
                local lengthSq = dx * dx + dy * dy
                local t = lengthSq > 0 and (px * dx + py * dy) / lengthSq or 0
                if t < 0 then t = 0 elseif t > 1 then t = 1 end
                px, py = px - t * dx, py - t * dy
                local distanceSq = px * px + py * py
                if distanceSq <= bestSq then best, bestSq = item, distanceSq end
            end
        end
    end
    return best
end
