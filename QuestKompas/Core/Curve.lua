-- Lines on a plane, as lists of points { x, y }: simplified, rounded, cut into dashes and clipped.
-- Pure geometry for the route on the world map and the minimap; nothing here knows about frames.

local _, ns = ...
local Curve = ns.NewModule("Curve")

local sqrt, min, max = math.sqrt, math.min, math.max

local function distance(a, b)
    local dx, dy = b[1] - a[1], b[2] - a[2]
    return sqrt(dx * dx + dy * dy)
end

--- How far p is from the stretch between a and b.
local function off(p, a, b)
    local dx, dy = b[1] - a[1], b[2] - a[2]
    local length = dx * dx + dy * dy
    local t = length > 0 and max(0, min(1, ((p[1] - a[1]) * dx + (p[2] - a[2]) * dy) / length)) or 0
    return distance(p, { a[1] + dx * t, a[2] + dy * t })
end

--- Keeps only the points that matter: no point left out lies further than `stray` from the line that is
--- left (Douglas-Peucker). Small jerks go, real bends stay where they are.
---@param points table[] { x, y }
---@return table[]
function Curve.Simplify(points, stray)
    if #points < 3 then
        return points
    end
    local keep, open = { [1] = true, [#points] = true }, { { 1, #points } }
    while #open > 0 do
        local first, last = unpack(table.remove(open))
        local far, at = stray, nil
        for i = first + 1, last - 1 do
            local distanceOff = off(points[i], points[first], points[last])
            if distanceOff > far then
                far, at = distanceOff, i
            end
        end
        if at then
            keep[at] = true
            open[#open + 1], open[#open + 2] = { first, at }, { at, last }
        end
    end
    local out = {}
    for i, point in ipairs(points) do
        if keep[i] then
            out[#out + 1] = point
        end
    end
    return out
end

--- Calls visit(x1, y1, x2, y2) for each straight stroke of a line that is drawn `width` wide. In a bend
--- two strokes with square ends leave a gap on the outside, so both reach just far enough past it.
function Curve.Strokes(points, width, visit)
    local ux, uy, lengths = {}, {}, {}
    for i = 1, #points - 1 do
        local a, b = points[i], points[i + 1]
        local length = distance(a, b)
        lengths[i] = length
        ux[i], uy[i] = length > 0 and (b[1] - a[1]) / length or 0, length > 0 and (b[2] - a[2]) / length or 0
    end
    --- How far past the bend between stroke i and the next one.
    local function past(i)
        if not lengths[i] or not lengths[i + 1] or lengths[i] == 0 or lengths[i + 1] == 0 then
            return 0
        end
        local cos = ux[i] * ux[i + 1] + uy[i] * uy[i + 1]
        return width / 2 * min(1, sqrt(max(0, 1 - cos) / max(1e-6, 1 + cos)))
    end
    for i = 1, #points - 1 do
        if lengths[i] > 0 then
            local a, b, before, after = points[i], points[i + 1], past(i - 1), past(i)
            visit(a[1] - ux[i] * before, a[2] - uy[i] * before, b[1] + ux[i] * after, b[2] + uy[i] * after)
        end
    end
end

--- Rounds every bend, starting at most `reach` before it, so a walk flows instead of jerking.
--- It never strays further from the real way than half of `reach`.
---@return table[]
function Curve.Round(points, reach)
    if #points < 3 then
        return points
    end
    local out = { points[1] }
    for i = 2, #points - 1 do
        local a, b, c = points[i - 1], points[i], points[i + 1]
        local ab, bc = distance(a, b), distance(b, c)
        local cut = min(ab / 2, bc / 2, reach)
        if ab > 0 and bc > 0 then
            local ux, uy, vx, vy = (a[1] - b[1]) / ab, (a[2] - b[2]) / ab, (c[1] - b[1]) / bc, (c[2] - b[2]) / bc
            local straight = -(ux * vx + uy * vy) -- 1 straight on, -1 back the same way
            if straight > 0.995 then
                out[#out + 1] = b
            else
                local sx, sy, ex, ey = b[1] + ux * cut, b[2] + uy * cut, b[1] + vx * cut, b[2] + vy * cut
                local steps = straight > 0.8 and 2 or straight > 0.3 and 3 or 5
                for step = 0, steps do
                    local t = step / steps
                    local s = 1 - t
                    out[#out + 1] = { s * s * sx + 2 * s * t * b[1] + t * t * ex,
                        s * s * sy + 2 * s * t * b[2] + t * t * ey }
                end
            end
        end
    end
    out[#out + 1] = points[#points]
    return out
end

--- A gentle bow from a to b, for flights and boats.
---@param bulge number how far it swings out, as a share of the distance
---@return table[]
function Curve.Bow(a, b, bulge)
    local cx = (a[1] + b[1]) / 2 + (b[2] - a[2]) * bulge
    local cy = (a[2] + b[2]) / 2 - (b[1] - a[1]) * bulge
    local out = {}
    for step = 0, 20 do
        local t = step / 20
        local s = 1 - t
        out[#out + 1] = { s * s * a[1] + 2 * s * t * cx + t * t * b[1], s * s * a[2] + 2 * s * t * cy + t * t * b[2] }
    end
    return out
end

function Curve.Length(points)
    local length = 0
    for i = 2, #points do
        length = length + distance(points[i - 1], points[i])
    end
    return length
end

--- Calls visit(x, y, ux, uy) every `spacing` along the line, the first time after `offset`.
--- ux, uy is the way the line runs there.
function Curve.Walk(points, spacing, offset, visit)
    local due = offset
    for i = 2, #points do
        local a, b = points[i - 1], points[i]
        local length = distance(a, b)
        while due <= length and length > 0 do
            local t = due / length
            visit(a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, (b[1] - a[1]) / length, (b[2] - a[2]) / length)
            due = due + spacing
        end
        due = due - length
    end
end

--- Calls visit(x1, y1, x2, y2) for each dash along the line.
function Curve.Dashes(points, dash, gap, visit)
    local drawing, left = true, dash
    for i = 2, #points do
        local a, b = points[i - 1], points[i]
        local length, at = distance(a, b), 0
        while at < length do
            local step = min(left, length - at)
            if drawing then
                local s, e = at / length, (at + step) / length
                visit(a[1] + (b[1] - a[1]) * s, a[2] + (b[2] - a[2]) * s,
                    a[1] + (b[1] - a[1]) * e, a[2] + (b[2] - a[2]) * e)
            end
            at, left = at + step, left - step
            if left <= 1e-6 then
                drawing = not drawing
                left = drawing and dash or gap
            end
        end
    end
end

--- The part of a segment inside the box 0,0 to width,height (Liang-Barsky).
---@return number? x1, number? y1, number? x2, number? y2 nil when it lies outside
function Curve.Clip(x1, y1, x2, y2, width, height)
    local dx, dy = x2 - x1, y2 - y1
    local from, to = 0, 1
    local function edge(p, q)
        if p == 0 then
            return q >= 0
        end
        local t = q / p
        if p < 0 then
            from = max(from, t)
        else
            to = min(to, t)
        end
        return from <= to
    end
    if edge(-dx, x1) and edge(dx, width - x1) and edge(-dy, y1) and edge(dy, height - y1) then
        return x1 + dx * from, y1 + dy * from, x1 + dx * to, y1 + dy * to
    end
end
