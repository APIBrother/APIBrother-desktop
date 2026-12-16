--!strict
local ui = require("@opencode/ui")
local analytics = {}

local function total(u: SessionUsage): number
    return u.input + u.output + u.reasoning + u.cacheRead + u.cacheWrite
end

local function label(text: string, strong: boolean?, size: number?): ui.Node
    return ui.text(text, {
        size = size or 12, lineHeight = (size or 12) + 6, tabular = true,
        weight = if strong then "medium" else "regular",
        color = if strong then "text-strong" else "text-weak",
    })
end

local function percent(part: number, whole: number): string
    if whole <= 0 then return "—" end
    if part > 0 and part / whole < 0.001 then return "<0.1%" end
    return string.format("%.1f%%", part / whole * 100)
end

local function compact(n: number): string
    if n >= 1000000 then return string.format("%.2fM", n / 1000000) end
    if n >= 1000 then return string.format("%.1fk", n / 1000) end
    return tostring(n)
end

local function switch(view: View, key: string, title: string, active: boolean, action: () -> ()): ui.Node
    return ui.row({
        key = key, role = "button", label = title, onPress = view:Handler(action),
        px = 7, h = 26, radius = 5, align = "center", hover = "surface-hover",
        fill = if active then "surface-press" else nil,
    }, { label(title, active) })
end

type Bucket = { name: string, count: number, color: string }

local function distribution(buckets: {Bucket}, sum: number, width: number, i18n: I18nService): ui.Node
    local tiles: {ui.Node} = {}
    local rows: {ui.Node} = {}
    local count = 0
    for _, b in buckets do
        if b.count > 0 then count += 1 end
    end
    for _, b in buckets do
        local share = b.count / sum
        if share > 0 then
            local w = math.max(1, (width - count * 4) * share)
            local lines: {ui.Node} = {}
            if w > 49 then
                if w > #b.name * 7 + 16 then table.insert(lines, label(b.name, true)) end
                table.insert(lines, label(percent(b.count, sum), true, if w > 90 then 18 else 12))
            end
            table.insert(tiles, ui.col({
                w = 0, grow = share * 100, minW = 1, h = 94, radius = 5,
                fill = ui.hex(b.color .. "29"), border = ui.hex(b.color .. "66"), justify = "between",
            }, {
                ui.box({ h = 3, w = "full", radius = 2, fill = ui.hex(b.color) }),
                ui.col({ pl = if w > 49 then 6 else 0, pb = 8, gap = 5 }, lines),
            }))
        end
        local parts: {ui.Node} = {
            ui.box({ w = 7, h = 7, radius = 2, fill = ui.hex(b.color) }),
            label(b.name, true), ui.box({ grow = 1 }),
        }
        if width >= 310 then
            local bar: {ui.Node} = {}
            if share > 0 then table.insert(bar, ui.box({ w = math.max(1, 74 * share), h = 4, radius = 2, fill = ui.hex(b.color) })) end
            table.insert(parts, ui.row({ w = 74, h = 4, fill = "border-weak", radius = 2 }, bar))
        end
        table.insert(parts, ui.row({ w = 68, justify = "end" }, { label(i18n:Number(b.count), true) }))
        table.insert(parts, ui.row({ w = 50, justify = "end" }, { label(percent(b.count, sum)) }))
        table.insert(rows, ui.row({ w = "full", h = 30, gap = 7, align = "center" }, parts))
    end
    return ui.col({ w = "full", gap = 10 }, {
        ui.row({ w = "full", gap = 3 }, tiles),
        ui.col({ w = "full" }, rows),
    })
end

local function graph(view: View, history: {SessionUsage}, width: number, mode: string, change: (string) -> ()): ui.Node
    local controls: {ui.Node} = {}
    for _, name in { "Added", "Total", "Cache" } do
        table.insert(controls, switch(view, "plot-" .. name, name, mode == name, function() change(name) end))
    end
    local bars: {ui.Node} = {}
    local values: {number} = {}
    local peak = 0
    local start = math.max(1, #history - math.max(1, math.floor((width - 20) / 8)) + 1)
    if mode == "Added" then start = math.max(2, start) end
    for i = start, #history do
        local u = history[i]
        local value = if mode == "Cache" then u.cacheRead elseif mode == "Total" then total(u)
            else math.max(0, total(u) - total(history[i-1]))
        table.insert(values, value)
        peak = math.max(value, peak)
    end
    for i, value in values do
        local tint = if mode == "Cache" then "#62D9CA" elseif mode == "Added" then "#AC9BFF" else "#81AFFF"
        local height = math.max(2, 64 * value / math.max(1, peak))
        local slot = math.floor((width - 20) / #values) - 4
        local marks: {ui.Node} = {}
        if slot > 58 then table.insert(marks, label(compact(value), i == #values)) end
        table.insert(marks, ui.box({
            w = "full", h = height, radius = 2, fill = ui.hex(tint),
            opacity = if value == 0 then 0.15 elseif i == #values then 1 else 0.67,
        }))
        table.insert(bars, ui.col({ w = 0, grow = 1, gap = 3, align = "center" }, marks))
    end
    if #values == 0 then
        return ui.col({ gap = 8 }, { ui.row({ gap = 2 }, controls), label("Growth needs two reported steps.") })
    end
    local caption = if mode == "Cache" then "Cache reads" elseif mode == "Added" then "Growth" else "Context size"
    return ui.col({ w = "full", gap = 8 }, {
        ui.row({ gap = 2 }, controls),
        ui.col({ w = "full", pad = 10, gap = 8, border = "border-base", radius = 8, fill = "bg-base" }, {
            ui.row({ w = "full", h = 88, gap = 3, align = "end" }, bars),
            ui.row({ w = "full", justify = "between" }, {
                label(caption), label("Peak " .. compact(peak), true), label(tostring(#values) .. (if #values == 1 then " step" else " steps")),
            }),
        }),
    })
end

function analytics.render(view: View, session: Session, history: {SessionUsage}, width: number, limit: number?,
    mode: string, change: (string) -> (), i18n: I18nService): ui.Node
    local u = session.usage
    if not u or total(u) == 0 then
        return label("Token usage appears after the first reported step.")
    end
    local sum = total(u)
    local buckets = {
        { name = "Input", count = u.input, color = "#83ACFF" },
        { name = "Cache read", count = u.cacheRead, color = "#62D9CA" },
        { name = "Cache write", count = u.cacheWrite, color = "#EDC27C" },
        { name = "Output", count = u.output, color = "#AE9BFF" },
        { name = "Reasoning", count = u.reasoning, color = "#EFA1BE" },
    }
    table.sort(buckets, function(a, b) return a.count > b.count end)
    local headline = { label(i18n:Number(sum), true, 24), label("tokens") }
    local details = { label("Cache hit  " .. percent(u.cacheRead, u.input + u.cacheRead + u.cacheWrite), true) }
    if limit and limit > 0 then
        table.insert(details, label(percent(sum, limit) .. " of " .. compact(limit)))
    end
    if #history == 0 then history = { u } end
    return ui.col({ w = "full", gap = 16 }, {
        ui.col({ gap = 6, w = "full" }, {
            ui.row({ gap = 6, align = "center" }, headline),
            ui.row({ w = "full", justify = "between" }, details),
        }),
        distribution(buckets, sum, width, i18n),
        graph(view, history, width, mode, change),
    })
end

return analytics
