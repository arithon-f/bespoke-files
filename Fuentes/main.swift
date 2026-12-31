// SPDX-License-Identifier: MIT
import AppKit

let app = NSApplication.shared
let delegado = Aplicacion()
app.setActivationPolicy(.regular)
app.delegate = delegado
app.run()
