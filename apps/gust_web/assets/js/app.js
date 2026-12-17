// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//
// If you have dependencies that try to import CSS, esbuild will generate a separate `app.css` file.
// To load it, simply add a second `<link>` to your `root.html.heex` file.

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import { Socket } from "phoenix"
import { LiveSocket } from "phoenix_live_view"
import { hooks as colocatedHooks } from "phoenix-colocated/gust_web"
import topbar from "../vendor/topbar"
import JsonViewer from "./hooks/json_viewer"
import mermaid from "mermaid"

import Prism from "prismjs"
import "prismjs/components/prism-elixir.js"
import "prismjs/components/prism-json.js"
import "prismjs/components/prism-python.js"
import "prismjs/components/prism-yaml.js"
import "prismjs/plugins/line-numbers/prism-line-numbers.js"
import "prismjs/plugins/line-highlight/prism-line-highlight.js"

const darkThemeQuery = window.matchMedia("(prefers-color-scheme: dark)")

const systemTheme = () => (darkThemeQuery.matches ? "dark" : "light")

const applyTheme = theme => {
  document.documentElement.dataset.theme = theme
  window.dispatchEvent(new CustomEvent("gust:theme-changed", { detail: { theme } }))
}

applyTheme(systemTheme())

darkThemeQuery.addEventListener("change", event => {
  applyTheme(event.matches ? "dark" : "light")
})

mermaid.initialize({ startOnLoad: false })

let mermaidRenderCount = 0

let Hooks = {}

Hooks.Mermaid = {
  mounted() {
    this.source = this.el.textContent
    this.handleThemeChange = () => this.renderDiagram()
    window.addEventListener("gust:theme-changed", this.handleThemeChange)
    this.renderDiagram()
  },
  updated() {
    if (!this.el.querySelector("svg")) this.source = this.el.textContent
    this.renderDiagram()
  },
  destroyed() {
    window.removeEventListener("gust:theme-changed", this.handleThemeChange)
  },

  renderDiagram() {
    const theme = document.documentElement.dataset.theme === "dark" ? "dark" : "base"
    const source = this.source.replace("theme: 'base'", `theme: '${theme}'`)
    const renderId = ++mermaidRenderCount
    this.latestRenderId = renderId

    mermaid.render(`${this.el.id}-svg-${renderId}`, source).then(({ svg, bindFunctions }) => {
      if (renderId !== this.latestRenderId || !this.el.isConnected) return
      this.el.innerHTML = svg
      bindFunctions?.(this.el)
    }).catch(error => {
      if (renderId === this.latestRenderId) console.error("Mermaid failed to render", error)
    })
  },
}

Hooks.CodeHighlight = {
  mounted() {
    Prism.highlightElement(this.el)
  },
  updated() {
    Prism.highlightElement(this.el)
  }
}

Hooks.JsonViewer = JsonViewer

const csrfToken =document.querySelector("meta[name='csrf-token']").getAttribute("content")
const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: { _csrf_token: csrfToken },
  hooks: { ...colocatedHooks, ...Hooks },
})

// Show progress bar on live navigation and form submits
topbar.config({ barColors: { 0: "#29d" }, shadowColor: "rgba(0, 0, 0, .3)" })
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

// The lines below enable quality of life phoenix_live_reload
// development features:
//
//     1. stream server logs to the browser console
//     2. click on elements to jump to their definitions in your code editor
//
if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({ detail: reloader }) => {
    // Enable server log streaming to client.
    // Disable with reloader.disableServerLogs()
    reloader.enableServerLogs()

    // Open configured PLUG_EDITOR at file:line of the clicked element's HEEx component
    //
    //   * click with "c" key pressed to open at caller location
    //   * click with "d" key pressed to open at function component definition location
    let keyDown
    window.addEventListener("keydown", e => keyDown = e.key)
    window.addEventListener("keyup", e => keyDown = null)
    window.addEventListener("click", e => {
      if (keyDown === "c") {
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtCaller(e.target)
      } else if (keyDown === "d") {
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtDef(e.target)
      }
    }, true)

    window.liveReloader = reloader
  })
}
