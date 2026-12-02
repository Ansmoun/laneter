-- controls.lua: panel de controles estilo Terminology. No es un
-- menu contextual de texto: es una caja de herramientas acoplada
-- al borde derecho de la ventana, con una grilla de 2 columnas de
-- botones (icono vectorial + etiqueta), acciones de ancho completo
-- abajo y "Cerrar terminal" al pie, igual que el panel de
-- Terminology (ver src/bin/controls.c upstream).
--
-- Se cierra por: click fuera, Escape, o al ejecutar una accion.
--
-- Todos los colores se derivan del theme + la paleta del terminal
-- (default_bg/default_fg en 0-255, normalizados a 0-1).

local Window = require("lib.window")
local cairo  = require("lib.cairo")
local pango  = require("lib.pango")
local xcb    = require("lib.xcb")
local log    = require("lib.log")

local M = {}

local Panel = {}
Panel.__index = Panel

-- Layout (calca las proporciones del frame "Controls" de
-- Terminology: grilla 2xN + footer de ancho completo).
local PAD_X    = 12
local PAD_Y    = 10
local GAP      = 8
local TITLE_H  = 24
local BTN_W    = 106
local BTN_H    = 56
local ROW_SEP  = 9
local WIDE_H   = 34
local MIN_W    = PAD_X * 2 + BTN_W * 2 + GAP
local FONT     = "DejaVu Sans 9"
local FONT_BIG = "DejaVu Sans 10"

local function mix(a, b, t)
    return {
        a[1] + (b[1] - a[1]) * t,
        a[2] + (b[2] - a[2]) * t,
        a[3] + (b[3] - a[3]) * t,
    }
end

local function norm255(c)
    return { c[1] / 255, c[2] / 255, c[3] / 255 }
end

-- Iconos vectoriales. Cada uno dibuja centrado en (cx, cy) dentro
-- de una celda de lado s, con el color ya seteado en el contexto.
-- Trazos de 1.6px, mismo lenguaje que el "+" del tabstrip.
local ICONS = {}

ICONS.plus = function(cr, cx, cy, s)
    local d = s * 0.28
    cairo.set_line_width(cr, 1.6)
    cairo.move_to(cr, cx - d, cy)
    cairo.line_to(cr, cx + d, cy)
    cairo.move_to(cr, cx, cy - d)
    cairo.line_to(cr, cx, cy + d)
    cairo.stroke(cr)
end

ICONS.chev_left = function(cr, cx, cy, s)
    local d = s * 0.26
    cairo.set_line_width(cr, 1.6)
    cairo.move_to(cr, cx + d * 0.6, cy - d)
    cairo.line_to(cr, cx - d * 0.6, cy)
    cairo.line_to(cr, cx + d * 0.6, cy + d)
    cairo.stroke(cr)
end

ICONS.chev_right = function(cr, cx, cy, s)
    local d = s * 0.26
    cairo.set_line_width(cr, 1.6)
    cairo.move_to(cr, cx - d * 0.6, cy - d)
    cairo.line_to(cr, cx + d * 0.6, cy)
    cairo.line_to(cr, cx - d * 0.6, cy + d)
    cairo.stroke(cr)
end

ICONS.copy = function(cr, cx, cy, s)
    local w = s * 0.44
    local h = s * 0.54
    local off = s * 0.14
    cairo.set_line_width(cr, 1.4)
    cairo.rectangle(cr, cx - w / 2 + off, cy - h / 2 - off,
        w, h)
    cairo.stroke(cr)
    cairo.rectangle(cr, cx - w / 2 - off, cy - h / 2 + off,
        w, h)
    cairo.stroke(cr)
end

ICONS.paste = function(cr, cx, cy, s)
    local w = s * 0.5
    local h = s * 0.6
    cairo.set_line_width(cr, 1.4)
    cairo.rectangle(cr, cx - w / 2, cy - h / 2 + s * 0.08,
        w, h)
    cairo.stroke(cr)
    cairo.rectangle(cr, cx - s * 0.14, cy - h / 2,
        s * 0.28, s * 0.16)
    cairo.fill(cr)
end

ICONS.link = function(cr, cx, cy, s)
    local w = s * 0.3
    local h = s * 0.2
    cairo.set_line_width(cr, 1.4)
    cairo.rectangle(cr, cx - w - 1, cy - h / 2 - s * 0.06,
        w, h)
    cairo.stroke(cr)
    cairo.rectangle(cr, cx + 1, cy - h / 2 + s * 0.06,
        w, h)
    cairo.stroke(cr)
    cairo.move_to(cr, cx - w / 2, cy)
    cairo.line_to(cr, cx + w / 2, cy)
    cairo.stroke(cr)
end

ICONS.search = function(cr, cx, cy, s)
    local r = s * 0.2
    cairo.set_line_width(cr, 1.5)
    -- new_path antes de cada arc: arc conecta con una linea recta
    -- desde el punto actual del path, y el path queda sucio de los
    -- trazos anteriores (borde del panel, icono previo).
    cairo.new_path(cr)
    cairo.arc(cr, cx - s * 0.06, cy - s * 0.06, r, 0, 6.2832)
    cairo.stroke(cr)
    cairo.new_path(cr)
    cairo.move_to(cr, cx + r * 0.65, cy + r * 0.65)
    cairo.line_to(cr, cx + s * 0.3, cy + s * 0.3)
    cairo.stroke(cr)
end

ICONS.trash = function(cr, cx, cy, s)
    local w = s * 0.46
    local h = s * 0.5
    cairo.set_line_width(cr, 1.4)
    cairo.move_to(cr, cx - w / 2, cy - h / 2 + s * 0.1)
    cairo.line_to(cr, cx + w / 2, cy - h / 2 + s * 0.1)
    cairo.stroke(cr)
    cairo.move_to(cr, cx, cy - h / 2 - s * 0.04)
    cairo.line_to(cr, cx, cy - h / 2 + s * 0.14)
    cairo.stroke(cr)
    cairo.rectangle(cr, cx - w / 2, cy - h / 2 + s * 0.1,
        w, h - s * 0.1)
    cairo.stroke(cr)
end

ICONS.gear = function(cr, cx, cy, s)
    local r = s * 0.18
    cairo.set_line_width(cr, 1.5)
    cairo.new_path(cr)
    cairo.arc(cr, cx, cy, r, 0, 6.2832)
    cairo.stroke(cr)
    cairo.new_path(cr)
    cairo.arc(cr, cx, cy, r * 0.4, 0, 6.2832)
    cairo.stroke(cr)
    cairo.new_path(cr)
    for i = 0, 7 do
        local a = i * 3.1416 / 4
        cairo.move_to(cr, cx + math.cos(a) * (r + 1.5),
            cy + math.sin(a) * (r + 1.5))
        cairo.line_to(cr, cx + math.cos(a) * (r + s * 0.12),
            cy + math.sin(a) * (r + s * 0.12))
    end
    cairo.stroke(cr)
end

ICONS.x = function(cr, cx, cy, s)
    local d = s * 0.26
    cairo.set_line_width(cr, 1.6)
    cairo.move_to(cr, cx - d, cy - d)
    cairo.line_to(cr, cx + d, cy + d)
    cairo.move_to(cr, cx + d, cy - d)
    cairo.line_to(cr, cx - d, cy + d)
    cairo.stroke(cr)
end

-- Glifo de texto: "A" con superindice +/- para tamano de fuente.
-- pango necesita el color explicito (cairo ya lo tiene seteado,
-- pero pango no lo lee del contexto).
ICONS.font = function(cr, cx, cy, s, color, plus)
    pango.draw_text(cr, cx - s * 0.24, cy - s * 0.36,
        plus and "A+" or "A\226\136\146",
        "DejaVu Sans Bold 10",
        { r = color[1], g = color[2], b = color[3] })
end

function M.new(srv, parent_win, theme)
    local self = setmetatable({}, Panel)
    self.srv        = srv
    self.parent_win = parent_win
    self.theme      = theme
    self.win        = nil
    self.buttons    = {}
    self.hover_idx  = nil
    self._pending   = nil
    self._pending_toggle  = nil
    self._pending_outside = nil
    self._saved_interceptor = nil
    return self
end

function M.is_available()
    return Window ~= nil
end

-- buttons: lista plana de botones:
--   { icon =, label =, on_click =, enabled =, wide = }
-- wide = true -> boton de ancho completo (fila propia).

function Panel:show(opts)
    opts = opts or {}
    if self.win and not self.win.destroyed then
        self:close()
    end

    self.buttons = opts.buttons or {}
    self.on_close_cb = opts.on_close

    local term = opts.term
    self.bg = norm255((term and term.default_bg) or { 20, 20, 24 })
    self.fg = norm255((term and term.default_fg) or { 220, 220, 220 })
    self.muted     = mix(self.bg, self.fg, 0.45)
    self.panel     = mix(self.bg, self.fg, 0.08)
    self.edge      = mix(self.bg, self.fg, 0.25)
    self.hover_bg  = mix(self.bg, self.fg, 0.18)
    self.accent    = self.theme.accent_rgb or self.fg

    -- Altura: titulo + grilla de pares + botones wide + seps.
    local w = MIN_W
    local grid_rows = 0
    local wide_count = 0
    for _, b in ipairs(self.buttons) do
        if b.wide then wide_count = wide_count + 1 end
    end
    grid_rows = math.ceil((#self.buttons - wide_count) / 2)
    local h = PAD_Y + TITLE_H + PAD_Y
        + grid_rows * (BTN_H + GAP)
        + wide_count * (WIDE_H + GAP)
        + PAD_Y

    -- Acoplado al borde derecho, centrado verticalmente (el
    -- panel de Terminology no sale bajo el cursor: vive en el
    -- borde derecho).
    local px = self.parent_win.width - w - 4
    local py = math.floor((self.parent_win.height - h) / 2)
    if py < 4 then py = 4 end

    -- Antes de Window.new: el constructor lanza el primer draw
    -- (window.lua: "Primer draw"), y _draw/_rects leen win_w/win_h.
    self.win_w = w
    self.win_h = h

    self.win = Window.new(self.srv, {
        parent_window = self.parent_win,
        kind          = "child",
        width         = w,
        height        = h,
        x             = px,
        y             = py,
        disable_q_close = true,
        on_draw = function(cr, cw, ch)
            self:_draw(cr, cw, ch)
        end,
        on_mouse = function(mx, my, button)
            self:_on_press(mx, my, button)
        end,
        on_mouse_release = function(mx, my, button)
            self:_on_release(mx, my, button)
        end,
        on_mouse_move = function(mx, my)
            self:_on_move(mx, my)
        end,
        on_key = function(key)
            self:_on_key(key)
        end,
    })

    xcb.grab_pointer(self.win.conn, self.win.id)
    -- Sin set_input_focus: el panel no es un dialogo modal, es una
    -- caja de herramientas (Terminology no roba el foco del
    -- terminal; seguis escribiendo mientras esta abierta).
    if self.srv then
        self.srv:block_input(100)
    end
    -- Click fuera cierra, igual que el overlay invisible de
    -- Terminology ("terminology.dismiss"). Interceptor en el
    -- padre con delay: el release del click derecho que abrio el
    -- panel no debe cerrarlo antes de verlo.
    if self.parent_win and self.srv then
        local p = self
        self._interceptor_timer = self.srv:add_timeout(80, function()
            p._interceptor_timer = nil
            if not p.win then return end
            if not p.parent_win then return end
            p._saved_interceptor = p.parent_win._click_interceptor
            p.parent_win._click_interceptor = function(x, y, button, state)
                if p.win then
                    p:close("click_fuera")
                end
                local saved = p._saved_interceptor
                if saved then
                    return saved(x, y, button, state)
                end
                return true
            end
        end)
    end
end

function Panel:close(reason)
    if not self.win then return end
    log.info("controls", "close reason=%s", tostring(reason or "?"))
    if self._interceptor_timer then
        self._interceptor_timer:cancel()
        self._interceptor_timer = nil
    end
    local w = self.win
    local conn = w.conn
    self.win = nil
    xcb.ungrab_pointer(conn)
    if self.srv then
        self.srv:block_input(150)
    end
    if self.parent_win then
        self.parent_win._click_interceptor = self._saved_interceptor
        self._saved_interceptor = nil
    end
    if not w.destroyed then
        w:close("controls cerrado")
    end
    if self.on_close_cb then self.on_close_cb() end
end

function Panel:is_open()
    return self.win ~= nil and not self.win.destroyed
end

-- Geometria. Devuelve { x, y, w, h, wide } por boton, en el orden
-- de self.buttons: los normales llenan la grilla 2 col, los wide
-- van despues a ancho completo.
function Panel:_rects()
    local rects = {}
    local x0 = PAD_X
    local y = PAD_Y + TITLE_H + PAD_Y
    local col = 0
    for _, b in ipairs(self.buttons) do
        if b.wide then
            rects[#rects + 1] = {
                x = x0, y = y,
                w = self.win_w - PAD_X * 2, h = WIDE_H,
                wide = true,
            }
            y = y + WIDE_H + GAP
            col = 0
        else
            local x = x0 + col * (BTN_W + GAP)
            rects[#rects + 1] = {
                x = x, y = y, w = BTN_W, h = BTN_H,
                wide = false,
            }
            col = col + 1
            if col == 2 then
                col = 0
                y = y + BTN_H + GAP
            end
        end
    end
    return rects
end

function Panel:_hit(mx, my)
    local rects = self:_rects()
    for i, r in ipairs(rects) do
        if mx >= r.x and mx < r.x + r.w
           and my >= r.y and my < r.y + r.h then
            return i
        end
    end
    return nil
end

function Panel:_draw(cr, w, h)
    cairo.set_rgb(cr, self.panel[1], self.panel[2], self.panel[3])
    cairo.paint(cr)
    cairo.set_rgb(cr, self.edge[1], self.edge[2], self.edge[3])
    cairo.set_line_width(cr, 1)
    cairo.rectangle(cr, 0.5, 0.5, w - 1, h - 1)
    cairo.stroke(cr)

    -- Titulo, igual que el frame "Controls" de Terminology.
    pango.draw_text(cr, PAD_X, PAD_Y, "CONTROLES", FONT,
        { r = self.muted[1], g = self.muted[2], b = self.muted[3] })

    local rects = self:_rects()
    for i, b in ipairs(self.buttons) do
        local r = rects[i]
        local enabled = b.enabled ~= false
        local is_hover = (self.hover_idx == i) and enabled

        if is_hover then
            cairo.set_rgba(cr, self.accent[1], self.accent[2],
                self.accent[3], 0.22)
            cairo.rounded_rect(cr, r.x, r.y, r.w, r.h, 5)
            cairo.fill(cr)
        end

        local color = enabled and self.fg or self.muted
        if b.wide then
            -- Fila wide: icono a la izquierda + etiqueta centrada
            -- verticalmente, como "Cerrar Terminal" en Terminology.
            local icon_s = 16
            local icon_cx = r.x + 18
            local icon_cy = r.y + r.h / 2
            cairo.set_rgb(cr, color[1], color[2], color[3])
            if ICONS[b.icon] then
                ICONS[b.icon](cr, icon_cx, icon_cy, icon_s, color,
                    b.icon_arg)
            end
            local _, th = pango.measure(b.label, FONT_BIG)
            pango.draw_text(cr, r.x + 36,
                r.y + (r.h - th) / 2, b.label, FONT_BIG,
                { r = color[1], g = color[2], b = color[3] })
        else
            -- Celda de grilla: icono arriba centrado + etiqueta
            -- abajo centrada.
            local icon_cy = r.y + 18
            cairo.set_rgb(cr, color[1], color[2], color[3])
            if ICONS[b.icon] then
                ICONS[b.icon](cr, r.x + r.w / 2, icon_cy, 18, color,
                    b.icon_arg)
            end
            local _, th = pango.measure(b.label, FONT)
            pango.draw_text(cr, r.x + (r.w - pango.measure(b.label, FONT)) / 2,
                r.y + 34, b.label, FONT,
                { r = color[1], g = color[2], b = color[3] })
        end
    end
end

-- El grab de puntero entrega TODOS los clicks a este window,
-- incluidos los que caen fuera del rect (coordenadas fuera de
-- 0..win_w) y los de click derecho. Asi se implementan el toggle
-- con click derecho y el cierre por click fuera sin depender del
-- interceptor del padre (que queda como backstop).
local function inside_panel(self, mx, my)
    return mx >= 0 and mx < self.win_w
       and my >= 0 and my < self.win_h
end

function Panel:_on_press(mx, my, button)
    if not self.win then return end
    if button == 3 then
        if inside_panel(self, mx, my) then
            self._pending_toggle = true
        else
            self._pending_outside = true
        end
        return
    end
    if not inside_panel(self, mx, my) then
        self._pending_outside = true
        return
    end
    if button ~= 1 then return end
    self._pending = self:_hit(mx, my)
end

function Panel:_on_release(mx, my, button)
    if not self.win then return end
    if self._pending_outside then
        self._pending_outside = false
        self:close("click_fuera")
        return
    end
    if button == 3 then
        if self._pending_toggle then
            self._pending_toggle = false
            self:close("toggle")
        end
        return
    end
    if button ~= 1 then return end
    local pending = self._pending
    self._pending = nil
    if not pending then return end
    local idx = self:_hit(mx, my)
    if idx ~= pending then return end
    local b = self.buttons[idx]
    if not b or b.enabled == false then return end
    if b.on_click then
        self:close("accion")
        b.on_click()
    end
end

function Panel:_on_move(mx, my)
    if not self.win then return end
    local idx = self:_hit(mx, my)
    local b = idx and self.buttons[idx]
    if b and b.enabled == false then idx = nil end
    if idx ~= self.hover_idx then
        self.hover_idx = idx
        self.win:damage_all()
        self.win:draw()
    end
end

function Panel:_on_key(key)
    if not key.pressed then return end
    if key.name == "Escape" then
        self:close()
    end
end

return M
