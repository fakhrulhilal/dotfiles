-- Rex for Mac default shortcuts (superlogical.com/rex/docs/reference/mac-actions), pinned so every machine
-- gets the same keys. Later bindings sit above earlier ones on the same key.
-- Copy mode and send-key defaults stay with the app: their mode and per-key arguments are not published.

-- Window
rex.bind("shift+cmd+n", "client.window.new")
rex.bind("shift+cmd+w", "client.window.close")
rex.bind("ctrl+cmd+f", "client.window.fullscreen.toggle")
rex.bind("cmd+w", "client.close")

-- App
rex.bind("shift+cmd+p", "client.palette.toggle")
rex.bind("cmd+,", "client.settings")
rex.bind("shift+cmd+,", "client.diagnostics")
rex.bind("shift+cmd+u", "client.update.accept")
rex.bind("alt+shift+cmd+u", "client.update.accept_when_idle")
rex.bind("shift+cmd+.", "client.notice.dismiss")

-- Session
rex.bind("cmd+n", "session.new")
rex.bind("alt+cmd+n", "session.new.on_host")
rex.bind("cmd+k", "session.switch")
rex.bind("shift+cmd+t", "session.undo_close")
rex.bind("cmd+r", "session.refresh")

-- Tab
rex.bind("cmd+t", "client.tab.new")
rex.bind("alt+cmd+w", "client.tab.close")
rex.bind("ctrl+tab", "client.tab.next")
rex.bind("shift+cmd+]", "client.tab.next")
rex.bind("ctrl+shift+tab", "client.tab.previous")
rex.bind("shift+cmd+[", "client.tab.previous")
rex.bind("cmd+[Digit1]", "client.tab.goto", { index = 1 })
rex.bind("cmd+[Digit2]", "client.tab.goto", { index = 2 })
rex.bind("cmd+[Digit3]", "client.tab.goto", { index = 3 })
rex.bind("cmd+[Digit4]", "client.tab.goto", { index = 4 })
rex.bind("cmd+[Digit5]", "client.tab.goto", { index = 5 })
rex.bind("cmd+[Digit6]", "client.tab.goto", { index = 6 })
rex.bind("cmd+[Digit7]", "client.tab.goto", { index = 7 })
rex.bind("cmd+[Digit8]", "client.tab.goto", { index = 8 })
rex.bind("cmd+[Digit9]", "client.tab.goto", { index = 9 })
rex.bind("ctrl+shift+up", "client.tab.move.backward")
rex.bind("ctrl+shift+down", "client.tab.move.forward")
rex.bind("alt+cmd+u", "client.tab.unread")

-- Pane
rex.bind("shift+cmd+left", "pane.split.left")
rex.bind("cmd+d", "pane.split.right")
rex.bind("shift+cmd+right", "pane.split.right")
rex.bind("shift+cmd+up", "pane.split.up")
rex.bind("shift+cmd+d", "pane.split.down")
rex.bind("shift+cmd+down", "pane.split.down")
rex.bind("cmd+enter", "pane.split.auto")
rex.bind("alt+cmd+left", "pane.focus.left")
rex.bind("alt+cmd+right", "pane.focus.right")
rex.bind("alt+cmd+up", "pane.focus.up")
rex.bind("alt+cmd+down", "pane.focus.down")
rex.bind("cmd+]", "pane.focus_next")
rex.bind("cmd+[", "pane.focus_previous")
rex.bind("alt+cmd+[", "client.navigate.back")
rex.bind("alt+cmd+]", "client.navigate.forward")
rex.bind("alt+shift+cmd+left", "pane.move.left")
rex.bind("alt+shift+cmd+right", "pane.move.right")
rex.bind("alt+shift+cmd+up", "pane.move.up")
rex.bind("alt+shift+cmd+down", "pane.move.down")
rex.bind("alt+cmd+enter", "pane.float")
rex.bind("alt+cmd+m", "pane.minimize_floating")
rex.bind("alt+shift+cmd+enter", "pane.minimize_all_floating")
rex.bind("shift+cmd+enter", "pane.zoom")
rex.bind("cmd+w", "pane.close")
rex.bind("shift+cmd+g", "pane.go_to_directory")
rex.bind("cmd+p", "pane.go_to")
rex.bind("ctrl+cmd+i", "pane.insert_path")
rex.bind("cmd+up", "client.prompt.previous")
rex.bind("cmd+down", "client.prompt.next")
rex.bind("cmd+pageup", "client.scroll.page_up")
rex.bind("cmd+pagedown", "client.scroll.page_down")
rex.bind("cmd+home", "client.scroll.top")
rex.bind("cmd+end", "client.scroll.bottom")
rex.bind("cmd+y", "client.quick_look")

-- Find
rex.bind("cmd+f", "client.find.open")
rex.bind("cmd+g", "client.find.next")
rex.bind("shift+cmd+g", "client.find.previous")

-- View
rex.bind("shift+cmd+=", "client.font.increase")
rex.bind("cmd+=", "client.font.increase")
rex.bind("cmd+-", "client.font.decrease")
rex.bind("cmd+[Digit0]", "client.font.reset")
rex.bind("cmd+/", "client.sidebar.toggle")
rex.bind("cmd+.", "client.sidebar.activity.toggle")
rex.bind("alt+cmd+f", "client.sidebar.filter.focus")
rex.bind("shift+cmd+s", "client.tab_style.toggle")
rex.bind("alt+cmd+t", "client.toolbar.reveal")
rex.bind("alt+shift+cmd+t", "client.pane_header.reveal")

-- Personal shortcuts
rex.bind("f2", "client.tab.rename")
rex.bind("shift+f2", "session.rename")
rex.bind("alt+f2", "pane.rename")

-- App defaults left in place:
--   pane.copy_mode.enter               shift+cmd+c
--   pane.copy_mode.exit                esc, q
--   pane.copy_mode.move                h, left, l, right, k, up, j, down, w, b, e, shift+w, shift+b, shift+e, 0,
--                                      home, shift+6, shift+4, end, shift+h, shift+m, shift+l, ctrl+u, ctrl+d,
--                                      ctrl+b, pageup, ctrl+f, pagedown, ctrl+y, ctrl+e, g, shift+g, shift+[,
--                                      shift+], shift+left, shift+right, shift+up, shift+down, alt+shift+left,
--                                      alt+shift+right, shift+cmd+left, shift+cmd+right, shift+home, shift+end,
--                                      shift+pageup, shift+pagedown, shift+cmd+up, shift+cmd+down
--   pane.copy_mode.select              v, shift+v, ctrl+v
--   pane.copy_mode.swap_ends           o
--   pane.copy_mode.yank                y, enter
--   pane.copy_mode.copy_to_line_end    shift+d
--   pane.copy_mode.search              /, shift+/
--   pane.copy_mode.search_again        n, shift+n
--   pane.copy_mode.find                f, shift+f, t, shift+t
--   pane.copy_mode.find_again          ;, ,
--   pane.copy_mode.count               0, 1, 2, 3, 4, 5, 6, 7, 8, 9
--   pane.send_key                      cmd+backspace, cmd+left, cmd+right, alt+left, alt+right

