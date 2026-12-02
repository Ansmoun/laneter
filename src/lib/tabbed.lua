-- tabbed.lua: contenedor de la aplicacion. Tabs_bar (solo con 2+
-- tabs) + stack de terminales.
--
-- Layout:
--   Group (vertical)
--   ├── tabs_bar  (auto-oculta con 1 tab; aparece al crear la 2a)
--   ├── divider   (solo cuando la tabs_bar es visible)
--   └── view_stack (Stack de Terminales)
--
-- Sin menubar ni hamburguesa: el click derecho sobre el
-- terminal abre un bloque a la derecha con todas las opciones
-- (estilo terminology); el click izquierdo queda para la
-- seleccion de texto.
--
-- Atajos globales (antes de delegar al terminal activo):
--   Ctrl+T          nueva pestaña
--   Ctrl+W          cerrar pestaña (o la ventana si es la ultima)
--   Ctrl+Tab        siguiente pestaña
--   Ctrl+Shift+Tab  anterior pestaña

local W           = require("lib.widgets")
local Stack       = require("lib.widgets.stack")
local log         = require("lib.log")
local TabsBar     = require("lib.widgets.tabstrip")
local Divider     = require("lib.divider")
local Terminal    = require("lib.terminal.widget")
local ContextMenu = require("lib.widgets.contextmenu")
local links       = require("lib.terminal.links")
local preferences = require("lib.preferences")
local config      = require("lib.config")
local kb          = require("lib.keybindings")

local M = {}

local Tabbed = {}
Tabbed.__index = Tabbed

function M.new(srv, theme, opts)
    opts = opts or {}
    local self = setmetatable({}, Tabbed)
    self.srv = srv
    self.theme = theme
    self.opts = opts

    self.tabs = {}
    self.by_id = {}
    self.active_id = nil
    self._next_id = 1

    self.tabs_bar = TabsBar.new(theme, {
        on_select = function(id) self:switch_to(id) end,
        on_close  = function(id) self:close_tab(id) end,
        on_new    = function() self:new_tab() end,
    }, { auto_hide = true })

    self.divider = Divider.new(theme)

    self.stack = Stack.new {}

    -- Primera tab.
    local first = self:_add_tab()
    self.active_id = first.id
    self.stack:add(first.id, first.container)
    self.stack.active = first.id

    self.widget = W.Group.new {
        orientation = "vertical",
        spacing = 0,
        padding = 0,
        children = {
            { widget = self.tabs_bar,       weight = 0 },
            { widget = self.divider,        weight = 0 },
            { widget = self.stack,          weight = 1 },
        },
    }

    -- Interceptar set_window del widget raiz. Window:set_root llama
    -- a widget:set_window sobre el Group, que propaga a los hijos.
    -- Este hook nos avisa para guardar self.window (los menus lo
    -- necesitan) sin duplicar la propagacion.
    local _orig_sw = self.widget.set_window
    self.widget.set_window = function(widget_self, win)
        if _orig_sw then
            _orig_sw(widget_self, win)
        else
            widget_self.window = win
            for _, c in ipairs(widget_self.children or {}) do
                if c.set_window then c:set_window(win)
                else c.window = win end
            end
        end
        self.window = win
    end

    self:_sync_tabs_bar()
    self:_update_chrome()
    return self
end

-- Chrome superior (tabs_bar + divider): visible solo con 2+ tabs.
-- La tabs_bar (auto_hide) se regula sola en set_tabs; el divider
-- la sigue.
function Tabbed:_update_chrome()
    if self.divider then
        self.divider:set_visible(#self.tabs > 1)
    end
end

-- ── Tabs ───────────────────────────────────────────────────

function Tabbed:_add_tab()
    local id = "tab-" .. self._next_id
    local num = self._next_id
    self._next_id = self._next_id + 1

    local term = Terminal.new {
        shell = self.opts.shell,
        font  = self.opts.font,
        theme = self.theme,
        -- Click derecho: bloque de opciones a la derecha (estilo
        -- terminology). El click izquierdo queda para seleccion.
        on_context_menu = function(mx, my)
            self:_on_term_context(mx, my)
        end,
        -- Titulo OSC 0/2 emitido por el shell: renombra la tab.
        on_title = function(title)
            self:_set_tab_title(id, title)
        end,
        -- El shell de esta tab termino: cerrar la tab. Si era la
        -- ultima, close_tab cierra la ventana (comportamiento
        -- estandar de terminal).
        on_shell_exit = function() self:close_tab(id) end,
    }

    -- ScrollBar al lado del terminal. Se auto-oculta cuando
    -- scrollback_count == 0. auto_hide lo maneja el widget.
    local sb = W.ScrollBar.new {
        orientation  = "vertical",
        width        = 12,
        thickness    = 3,
        handle_r     = 5,
        step         = 3,   -- 3 lineas por click de rueda
        color_handle = self.theme.accent,
        color_track  = self.theme.separator,
        auto_hide    = true,
    }
    term:set_scrollbar(sb)

    -- Container horizontal: terminal (weight 1) + SB (weight 0).
    local container = W.Group.new {
        orientation = "horizontal",
        spacing = 0,
        padding = 0,
        children = {
            { widget = term, weight = 1 },
            { widget = sb,   weight = 0 },
        },
    }

    local entry = {
        id = id, name = "Terminal " .. num,
        default_name = "Terminal " .. num,
        term = term, sb = sb, container = container,
    }
    self.tabs[#self.tabs + 1] = entry
    self.by_id[id] = entry
    return entry
end

function Tabbed:_sync_tabs_bar()
    local list = {}
    for _, t in ipairs(self.tabs) do
        list[#list + 1] = { id = t.id, name = t.name }
    end
    self.tabs_bar:set_tabs(list, self.active_id)
end

function Tabbed:active_term()
    local t = self.by_id[self.active_id]
    return t and t.term or nil
end

-- Titulo OSC 0/2 de la app que corre en la tab. Sin titulo (o
-- vacio) vuelve al nombre por defecto.
function Tabbed:_set_tab_title(id, title)
    local t = self.by_id[id]
    if not t then return end
    t.name = (title and title ~= "") and title or t.default_name
    self:_sync_tabs_bar()
end

function Tabbed:switch_to(id)
    if not self.by_id[id] then return end
    self.active_id = id
    self.stack:set_active(id)
    self:_sync_tabs_bar()
    if self.window then self.window:damage_all() end
end

function Tabbed:new_tab()
    local entry = self:_add_tab()
    -- Registrar el fd del PTY con el server. Los widgets creados
    -- despues de set_root no reciben set_window automaticamente.
    -- Llamar al container propaga a term (que registra el PTY) y
    -- a sb (que necesita window para dañar).
    if self.window then entry.container:set_window(self.window) end
    self.stack:add(entry.id, entry.container)
    self:switch_to(entry.id)
    self:_update_chrome()
    log.info("tabbed", "nueva pestaña: %s", entry.id)
end

function Tabbed:close_tab(id)
    if #self.tabs <= 1 then
        if self.window then self.window:close("ultima tab") end
        return
    end
    local idx
    for i, t in ipairs(self.tabs) do
        if t.id == id then idx = i; break end
    end
    if not idx then return end

    local entry = self.tabs[idx]
    entry.term:destroy()
    table.remove(self.tabs, idx)
    self.by_id[id] = nil
    self.stack:remove(id)

    if self.active_id == id then
        local next_id = self.tabs[1] and self.tabs[1].id
        if next_id then self:switch_to(next_id) end
    else
        self:_sync_tabs_bar()
        if self.window then self.window:damage_all() end
    end
    self:_update_chrome()
    log.info("tabbed", "cerrada: %s", id)
end

function Tabbed:next_tab()
    local n = #self.tabs
    if n <= 1 then return end
    local idx
    for i, t in ipairs(self.tabs) do
        if t.id == self.active_id then idx = i; break end
    end
    local nxt = (idx % n) + 1
    self:switch_to(self.tabs[nxt].id)
end

function Tabbed:prev_tab()
    local n = #self.tabs
    if n <= 1 then return end
    local idx
    for i, t in ipairs(self.tabs) do
        if t.id == self.active_id then idx = i; break end
    end
    local prv = idx - 1
    if prv < 1 then prv = n end
    self:switch_to(self.tabs[prv].id)
end

-- ── Menu contextual (click derecho, estilo terminology) ─────────────

function Tabbed:_build_context_items(link)
    local s = self
    -- Estructura de panel con secciones: encabezados muted +
    -- separador entre bloques, no una lista plana de acciones.
    return {
        { header = "Pestañas" },
        { label = "Nueva pestaña",
          on_click = function() s:new_tab() end },
        { label = "Cerrar pestaña",
          on_click = function() s:close_tab(s.active_id) end,
          enabled = #s.tabs > 1 },
        { label = "Pestaña siguiente",
          on_click = function() s:next_tab() end,
          enabled = #s.tabs > 1 },
        { label = "Pestaña anterior",
          on_click = function() s:prev_tab() end,
          enabled = #s.tabs > 1 },
        { sep = true },
        { header = "Portapapeles" },
        { label = "Copiar",
          on_click = function() s:do_copy() end },
        { label = "Pegar",
          on_click = function() s:do_paste() end },
        { sep = true },
        { header = "Enlaces" },
        { label = "Abrir enlace",
          on_click = function()
              if link then links.open(link.url) end
          end,
          enabled = link ~= nil },
        { sep = true },
        { header = "Terminal" },
        { label = "Buscar...",
          on_click = function()
              local a = s:active_term()
              if a then a:search_open() end
          end },
        { label = "Limpiar terminal",
          on_click = function()
              local a = s:active_term()
              if a then a:reset_terminal() end
          end },
        { sep = true },
        { header = "Fuente" },
        { label = "Más grande",
          on_click = function()
              local a = s:active_term()
              if a then a:adjust_font_size(1) end
          end },
        { label = "Más pequeña",
          on_click = function()
              local a = s:active_term()
              if a then a:adjust_font_size(-1) end
          end },
        { label = "Tamaño por defecto",
          on_click = function()
              local a = s:active_term()
              if a then a:reset_font_size() end
          end },
        { sep = true },
        { header = "Sistema" },
        { label = "Preferencias...",
          on_click = function() s:open_preferences() end },
        { label = "Cerrar ventana",
          on_click = function()
              if s.window then s.window:close("menu") end
          end },
    }
end

-- Click derecho sobre el terminal. El bloque se ancla al borde
-- derecho de la ventana: ContextMenu:show recorta x cuando se
-- pasa, asi que basta con pedir x = ancho de la ventana. La
-- altura del bloque se situa cerca del click (recortada a los
-- limites).
--
-- El terminal clickeado es siempre el activo (solo la tab activa
-- esta mapeada en el Stack), asi que la fuente de verdad es
-- active_term() y no un upvalue del closure del terminal.
function Tabbed:_on_term_context(mx, my)
    if not self.window then
        log.error("tabbed", "menu contextual: no hay window")
        return
    end
    local term = self:active_term()
    local wy = ((term and term.y0) or 0) + my
    -- pcall propio: el pcall del server traga el error y desde el
    -- .desktop (Terminal=false) el stderr nunca se ve. Con esto,
    -- corriendo laneter desde una terminal el fallo del menu es
    -- visible (log.error pasa el filtro default de LANETK_LOG).
    local ok, err = pcall(function()
        -- URL bajo el cursor: habilita "Abrir enlace".
        local link = nil
        if term and term._link_at then
            local cw, ch = term.renderer:cell_size()
            local vrow = math.floor(my / ch)
            local col = math.floor(mx / cw)
            link = term:_link_at(vrow, col)
        end

        -- Estilo estilo-terminology: panel oscuro derivado del
        -- fondo del terminal (levemente aclarado para flotar sobre
        -- el texto), texto del terminal y hover del accent de Lane.
        -- Antes heredaba bg_card del theme, que sobre un terminal
        -- oscuro parecia un post-it pegado en la pantalla.
        --
        -- default_bg/default_fg vienen en 0-255 (rgb255 del
        -- terminal); cairo/pango esperan 0-1. Sin normalizar, todo
        -- clampa a 1.0 y el menu sale blanco con letras blancas.
        local function norm255(c)
            return { c[1] / 255, c[2] / 255, c[3] / 255 }
        end
        local bg = norm255((term and term.default_bg)
            or { 20, 20, 24 })
        local fg = norm255((term and term.default_fg)
            or { 220, 220, 220 })
        local function mix(a, b, t)
            return {
                math.floor(a[1] + (b[1] - a[1]) * t),
                math.floor(a[2] + (b[2] - a[2]) * t),
                math.floor(a[3] + (b[3] - a[3]) * t),
            }
        end
        local family = "DejaVu Sans Mono"
        if term and term.default_font then
            family = term.default_font:match("^(.-)%s+%d+$")
                or term.default_font
        end

        local cm = ContextMenu.new(self.srv, self.window, self.theme)
        -- hover_out_ms = 0: el bloque vive al borde derecho, lejos
        -- de donde el usuario cliqueo, asi que el cierre por
        -- hover-out (150ms con el cursor fuera) lo mata antes de
        -- que se vea. Solo se cierra con click fuera, Esc o
        -- seleccion, como hace lane-procs con su menu.
        cm:show(self.window.width, wy, self:_build_context_items(link), {
            hover_out_ms = 0,
            font   = family .. " 10",
            item_h = 28,
            pad_x  = 16,
            pad_y  = 10,
            min_w  = 230,
            bg        = mix(bg, fg, 0.10),
            fg        = fg,
            muted     = mix(bg, fg, 0.45),
            accent    = self.theme.accent_rgb,
            separator = mix(bg, fg, 0.22),
        })
    end)
    if not ok then
        log.error("tabbed", "menu contextual fallo: %s", tostring(err))
    end
end

-- ── Preferencias ──────────────────────────────────────────

function Tabbed:open_preferences()
    preferences.show {
        parent_win = self.window,
        srv        = self.srv,
        theme      = self.theme,
        on_apply   = function(prefs)
            self:_apply_preferences(prefs)
        end,
    }
end

function Tabbed:_apply_preferences(prefs)
    -- Aplicar en vivo a todas las tabs.
    for _, t in ipairs(self.tabs) do
        if t.term and t.term.apply_preferences then
            t.term:apply_preferences(prefs)
        end
    end
    -- Guardar el shell nuevo para tabs futuras. No afecta a las
    -- tabs actuales (su PTY ya corre).
    if prefs.shell ~= nil then
        self.opts.shell = prefs.shell
    end
    log.info("tabbed", "preferencias aplicadas a %d tab(s)",
        #self.tabs)
end

-- ── Ciclo de vida ──────────────────────────────────────────

function Tabbed:on_key(key)
    if not key or not key.pressed then return false end
    local m = key.mods or {}
    local n = key.name

    -- Atajos configurables de la app (antes de delegar al
    -- terminal).
    local b = kb.effective()
    if kb.match(key, b.new_tab) then
        self:new_tab()
        return true
    end
    if kb.match(key, b.close_tab) then
        self:close_tab(self.active_id)
        return true
    end
    if kb.match(key, b.next_tab) then
        self:next_tab()
        return true
    end
    if kb.match(key, b.prev_tab) then
        self:prev_tab()
        return true
    end

    -- Delegar al terminal activo.
    local term = self:active_term()
    if term and term.on_key then
        if term:on_key(key) then return true end
    end
    return false
end

function Tabbed:destroy()
    for _, t in ipairs(self.tabs) do
        if t.term and t.term.destroy then t.term:destroy() end
    end
    self.tabs = {}
    self.by_id = {}
end

-- ── Acciones del menu ──────────────────────────────────────

function Tabbed:do_copy()
    local term = self:active_term()
    if not term then return end
    local clip = require("lib.terminal.clipboard")
    local text = term.sel:get_text(term.term, term.cols)
    if text and text ~= "" then
        clip.copy_to("clipboard", text)
        log.info("tabbed", "copy %d bytes", #text)
    end
end

function Tabbed:do_paste()
    local term = self:active_term()
    if not term then return end
    local clip = require("lib.terminal.clipboard")
    local pty  = require("lib.terminal.pty")
    local text = clip.paste_from("clipboard")
    if text then
        pty.write(term.pty.fd, text)
        log.info("tabbed", "paste %d bytes", #text)
    end
end

return M
