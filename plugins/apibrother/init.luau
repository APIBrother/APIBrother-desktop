--!strict
local plugin = require("@opencode/plugin")

local function seeds(primary: string)
    return {
        neutral = "#77839B", primary = primary, interactive = primary,
        success = "#56DCAF", warning = "#EAB364", error = "#F17893",
        info = "#79C8FF", diffAdd = "#50BB95", diffDelete = "#EE7596",
    }
end

return plugin.defineWindow(function(ctx)
    ctx:AddTheme({
        id = "midnight",
        name = "API Brother Midnight",
        light = { seeds = seeds("#315ED0") },
        dark = {
            seeds = seeds("#85ACFF"),
            overrides = {
                ["background-bg-deep"] = "#07090E",
                ["background-bg-base"] = "#0C1019",
                ["background-bg-layer-01"] = "#121928",
                ["background-bg-layer-02"] = "#1B2841",
                ["background-bg-layer-03"] = "#25395E",
                ["background-bg-accent"] = "#416BEE",
                ["border-border-base"] = "#29364F",
                ["border-border-muted"] = "#212D44",
                ["border-border-focus"] = "#80ABFF",
                ["text-text-base"] = "#F0F5FF",
                ["text-text-muted"] = "#A1B3D0",
                ["text-text-faint"] = "#8597B8",
                ["text-text-accent"] = "#89BCFF",
                ["icon-icon-base"] = "#C7D9FA",
                ["icon-icon-muted"] = "#87A4D8",
                ["state-fg-info"] = "#69CEFF",
            },
        },
    })
end)
