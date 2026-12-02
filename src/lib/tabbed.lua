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
local Controls    = require("lib.controls")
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

-- ── Controles (click derecho, estilo Terminology) ─────────────

function Tabbed:_controls_buttons(link)
    local s = self
    local term = self:active_term()
    local has_sel = (term and term.sel and not term.sel:is_empty())
        and true or false
    -- Grilla 2 col de Terminology + acciones de ancho completo.
    -- "Copiar" deshabilitado sin seleccion, como el panel original
    -- (selection,on / selection,off).
    return {
        { icon = "plus", label = "Nueva pestaña",
          on_click = function() s:new_tab() end },
        { icon = "copy", label = "Copiar",
          enabled = has_sel,
          on_click = function() s:do_copy() end },
        { icon = "paste", label = "Pegar",
          on_click = function() s:do_paste() end },
        { icon = "search", label = "Buscar...",
          on_click = function()
              local a = s:active_term()
              if a then a:search_open() end
          end },
        { icon = "link", label = "Abrir enlace",
          enabled = link ~= nil,
          on_click = function()
              if link then links.open(link.url) end
          end },
        { icon = "trash", label = "Limpiar",
          on_click = function()
              local a = s:active_term()
              if a then a:reset_terminal() end
          end },
        { icon = "chev_right", label = "Pestaña sig.",
          enabled = #s.tabs > 1,
          on_click = function() s:next_tab() end },
        { icon = "chev_left", label = "Pestaña ant.",
          enabled = #s.tabs > 1,
          on_click = function() s:prev_tab() end },
        { icon = "font", label = "Fuente +",
          icon_arg = true,
          on_click = function()
              local a = s:active_term()
              if a then a:adjust_font_size(1) end
          end },
        { icon = "font", label = "Fuente −",
          on_click = function()
              local a = s:active_term()
              if a then a:adjust_font_size(-1) end
          end },
        { icon = "gear", label = "Preferencias", wide = true,
          on_click = function() s:open_preferences() end },
        { icon = "x", label = "Cerrar terminal", wide = true,
          on_click = function()
              if s.window then s.window:close("controls") end
          end },
    }
end

-- Click derecho sobre el terminal: panel de controles acoplado al
-- borde derecho de la ventana (como Terminology), no un menu bajo
-- el cursor.
--
-- El terminal clickeado es siempre el activo (solo la tab activa
-- esta mapeada en el Stack), asi que la fuente de verdad es
-- active_term() y no un upvalue del closure del terminal.
function Tabbed:_on_term_context(mx, my)
    if not self.window then
        log.error("tabbed", "controles: no hay window")
        return
    end
    local term = self:active_term()
    -- pcall propio: el pcall del server traga el error y desde el
    -- .desktop (Terminal=false) el stderr nunca se ve. Con esto,
    -- corriendo laneter desde una terminal el fallo del panel es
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

        local panel = Controls.new(self.srv, self.window, self.theme)
        panel:show {
            term    = term,
            buttons = self:_controls_buttons(link),
        }
    end)
    if not ok then
        log.error("tabbed", "controles fallo: %s", tostring(err))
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
