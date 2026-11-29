# Laneter

Emulador de terminal para el entorno [Lane](https://github.com/Ansmoun/Lane),
construido sobre [LaneTK](https://github.com/Ansmoun/LaneTK).

- PTY: `forkpty` (libutil/libc).
- Parser VT: libvterm 0.3.x.
- Rendering: cairo + pango.
- Integración: Server/Window de LaneTK (poll loop).

El binding FFI de libvterm (`bindings/cdef/`) y el módulo del widget
(`src/lib/terminal/`) viven en este repo; del toolkit solo consume la
infraestructura común (server, window, widgets, theme, config).

## Uso

Desde el working tree:

    ./run app.lua

Instalado:

    /opt/laneter/run app.lua

## Instalación

    git clone https://github.com/Ansmoun/laneter.git
    cd laneter
    sudo tools/install.sh -y

Instala en `/opt/laneter` y publica el `.desktop` en
`~/.local/share/applications/`.

## Dependencias

- LuaJIT.
- LaneTK en `/opt/lanetk` o clonado en `~/proyectos/lanetk`.
- Servidor X.
- `libvterm.so.0` (Void: `libvterm`; Debian/Ubuntu: `libvterm0`).
- `libutil.so.1` (glibc, provee `forkpty`).

## Características

- PTY completo vía `forkpty` con resize dinámico.
- Parser VT sobre libvterm: alt screen, 256 colores y RGBs custom.
- Scrollback, selección con auto-scroll, copy/paste y soporte de
  mouse.
- Keybindings configurables (`src/lib/keybindings.lua`) y
  preferencias con paletas (`src/lib/preferences.lua`).
