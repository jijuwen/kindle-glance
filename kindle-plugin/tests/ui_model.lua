-- Minimal model of KOReader v2026.07.1 UIManager/Screensaver refresh rules.
-- Panel refreshes are recorded in `panel`; 1x1 regions are dropped, as in the
-- Kindle framebuffer driver. Used by sleep_display.lua only.
local Model = {}
Model.__index = Model
local rank = {ui = 1, partial = 2, full = 3}

function Model.new()
    return setmetatable({stack = {}, dirty = {}, queue = {}, panel = {}, next_ticks = {}, partials = 0, events = {}}, Model)
end
function Model:_refresh(mode, region)
    if not mode then return end
    if mode == "partial" then
        self.partials = (self.partials + 1) % 6
        if self.partials == 5 then mode = "full" end
    end
    self.queue[#self.queue + 1] = {mode = mode, tiny = region ~= nil and (region.w <= 1 or region.h <= 1)}
end
function Model:setDirty(widget, mode, region)
    for _, w in ipairs(self.stack) do if w == widget or widget == "all" then self.dirty[w] = true end end
    if type(mode) == "function" then mode = mode() end
    self:_refresh(mode, region)
end
function Model:show(widget, mode)
    self.stack[#self.stack + 1] = widget
    self:setDirty(widget, mode)
end
function Model:close(widget, mode)
    if widget.onCloseWidget then widget:onCloseWidget() end
    for i = #self.stack, 1, -1 do
        if self.stack[i] == widget then
            table.remove(self.stack, i)
            self.dirty[widget] = nil
            for _, w in ipairs(self.stack) do self:setDirty(w) end
            self:_refresh(mode)
        end
    end
end
function Model:broadcastEvent(event) self.events[#self.events + 1] = event end
function Model:nextTick(fn) self.next_ticks[#self.next_ticks + 1] = fn end
-- One UI tick: paint, then at most one merged panel refresh with the strongest mode.
function Model:repaint()
    if next(self.dirty) and #self.queue == 0 then self:_refresh("partial") end
    local mode
    for _, r in ipairs(self.queue) do
        if not r.tiny and (not mode or rank[r.mode] > rank[mode]) then mode = r.mode end
    end
    if mode then self.panel[#self.panel + 1] = mode end
    self.dirty, self.queue = {}, {}
end
function Model:tick()
    self:repaint()
    local fns = self.next_ticks
    self.next_ticks = {}
    for _, fn in ipairs(fns) do fn() end
    self:repaint()
end
function Model:take()
    self:tick()
    local seen = table.concat(self.panel, ",")
    self.panel = {}
    return seen
end
return Model
