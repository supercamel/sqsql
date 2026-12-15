local Gtk = import("Gtk", "4.0"), Pango = import("Pango")
local Gio = import("Gio"), GLib = import("GLib")
local store = import("store.nut"), dashboard = import("dashboard.nut")
local demo = false, share = false
foreach (arg in vargv) {
    if (arg == "--demo") demo = true
    else if (arg == "--dashboard") share = true
    else throw "Usage  Stockroom [--demo] [--dashboard]"
}

local dir = demo ? GLib.dir_make_tmp("stockroom-XXXXXX") :
    GLib.build_filenamev([GLib.get_user_data_dir(), "stockroom"])
if (GLib.mkdir_with_parents(dir, 448) != 0) throw "Cannot create " + dir
local path = GLib.build_filenamev([dir, "stock.db"])
local update = store.open(path)
local app = Gtk.Application.new("org.example.Stockroom", Gio.ApplicationFlags.non_unique)
local window = null, server = null, closing = false
local rows = [], totals = null, busy = false

local function label(text, style = null) {
    local item = Gtk.Label.new(text)
    item.set_xalign(0.0)
    if (style != null) item.add_css_class(style)
    return item
}
local function button(text, click) {
    local b = Gtk.Button.new_with_label(text)
    b.connect("clicked", click)
    return b
}
local function line() { return Gtk.Box.new(Gtk.Orientation.horizontal, 8) }

app.connect("activate", function() {
    if (window != null) { window.present(); return }
    window = Gtk.ApplicationWindow.new(app)
    window.set_title(demo ? "Stockroom · Temporary demo" : "Stockroom")
    window.set_default_size(590, 540)
    local page = Gtk.Box.new(Gtk.Orientation.vertical, 16)
    page.set_margin_start(24)
    page.set_margin_end(24)
    page.set_margin_top(24)
    page.set_margin_bottom(20)
    window.set_child(page)

    local heading = line()
    local title = label("Stockroom", "title-1")
    title.set_hexpand(true)
    local metrics = label("Opening inventory…", "dim-label")
    heading.append(title)
    heading.append(metrics)
    page.append(heading)

    local form = line(), name = Gtk.Entry.new()
    name.set_placeholder_text("New item name")
    name.set_hexpand(true)
    name.set_max_length(80)
    form.append(name)
    page.append(form)

    local tools = line(), filter = Gtk.SearchEntry.new()
    filter.set_hexpand(true)
    tools.append(filter)
    page.append(tools)
    local scroll = Gtk.ScrolledWindow.new()
    scroll.set_vexpand(true)
    page.append(scroll)
    local status = label("", "dim-label")
    status.set_wrap(true)
    page.append(status)
    local address = label("Dashboard off")
    address.set_selectable(true)
    local bottom = line()
    address.set_hexpand(true)
    bottom.append(address)
    page.append(bottom)

    local sharing = null
    local function toggle() {
        if (server != null) {
            server.stop()
            server = null
            address.set_label("Dashboard off")
            sharing.set_label("Share totals on this device")
        } else {
            if (totals == null) return
            try {
                server = dashboard(@() totals)
                sharing.set_label("Stop sharing")
                address.set_label("Totals on this device    " + server.url)
                print(server.url + "\n")
                stdout.flush()
            } catch (e) {
                status.set_label("Could not start the dashboard. " + e)
            }
        }
    }
    sharing = button("Share totals on this device", toggle)
    sharing.set_sensitive(false)
    bottom.append(sharing)

    local change = null
    local function item(row) {
        local bar = line(), text = label(row.name)
        text.set_hexpand(true)
        text.set_ellipsize(Pango.EllipsizeMode.end)
        text.set_tooltip_text(row.name)
        bar.append(text)
        local qty = label(row.qty == 0 ? "Out of stock" : row.qty.tostring(), "heading")
        bar.append(qty)
        if (row.qty == 0) {
            local remove = button("Remove", function() { change("remove", row.id) })
            remove.add_css_class("destructive-action")
            bar.append(remove)
        } else {
            bar.append(button("−", function() { change("less", row.id) }))
        }
        local more = button("+", function() { change("more", row.id) })
        more.set_sensitive(row.qty < 9999)
        bar.append(more)
        return bar
    }
    local function render() {
        local list = Gtk.Box.new(Gtk.Orientation.vertical, 9)
        local needle = filter.get_text().tolower(), shown = 0
        foreach (row in rows) {
            if (needle.len() && !row.name.tolower().contains(needle)) continue
            if (shown++) list.append(Gtk.Separator.new(Gtk.Orientation.horizontal))
            list.append(item(row))
        }
        if (!shown) list.append(label(rows.len() ? "No matching items." :
            "Add your first item above. Each new item starts with one unit.", "dim-label"))
        scroll.set_child(list)
    }
    local function add() { change("add", name.get_text()) }
    local create = button("Add item", add)
    local function loading(active) {
        busy = active
        name.set_editable(!active)
        create.set_sensitive(!active)
        scroll.set_sensitive(!active)
    }
    change = function(action = "read", value = null) {
        if (busy) return
        loading(true)
        status.set_label("Updating inventory…")
        update(action, value).then(function(snapshot) {
            rows = snapshot
            totals = store.summarize(rows)
            metrics.set_label(totals.items + " items   ·   " + totals.units +
                " units   ·   " + totals.empty + " out of stock")
            if (action == "add") { name.set_text(""); filter.set_text("") }
            render()
            status.set_label(demo ? "Temporary demo. Changes disappear on close." :
                "Saved locally. Reduce an item to zero to remove it.")
            loading(false)
            if (closing) { window.close(); return }
            sharing.set_sensitive(true)
            if (share) {
                share = false
                toggle()
            }
        }).catch(function(e) {
            loading(false)
            if (closing) { window.close(); return }
            status.set_label(e.tostring())
            print("Stockroom: " + e + "\n")
        })
    }
    create.add_css_class("suggested-action")
    form.append(create)
    name.connect("activate", add)
    tools.append(button("Reload", function() { change() }))
    filter.connect("search-changed", render)
    window.connect("close-request", function() {
        closing = true
        if (busy) status.set_label("Finishing the current change…")
        return busy
    })
    change(demo ? "demo" : "read")
    window.present()
})
app.connect("shutdown", function() {
    if (server != null) server.stop()
    if (demo) {
        local file = Gio.File.new_for_path(path)
        if (file.query_exists(null)) file.delete(null)
        Gio.File.new_for_path(dir).delete(null)
    }
})
app.run(0, null)
