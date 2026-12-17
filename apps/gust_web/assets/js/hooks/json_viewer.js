const JSON_VIEWER_OPEN_DEPTH = 2

const jsonElement = (tag, className, text) => {
  const el = document.createElement(tag)
  if (className) el.className = className
  if (text !== undefined) el.textContent = text
  return el
}

const jsonPrimitiveClass = value => {
  if (value === null) return "json-viewer__null"
  return `json-viewer__${typeof value}`
}

const jsonKey = (key, isArrayItem) => {
  const fragment = document.createDocumentFragment()
  if (key === undefined) return fragment
  fragment.append(
    jsonElement("span", isArrayItem ? "json-viewer__index" : "json-viewer__key", isArrayItem ? key : JSON.stringify(key)),
    jsonElement("span", "json-viewer__punct", ": ")
  )
  return fragment
}

const jsonNode = (value, { key, isArrayItem = false, depth = 0, last = true }) => {
  const comma = last ? null : jsonElement("span", "json-viewer__punct", ",")
  const isContainer = value !== null && typeof value === "object"
  const entries = isContainer ? (Array.isArray(value) ? value.map((v, i) => [i, v]) : Object.entries(value)) : []

  if (!isContainer || entries.length === 0) {
    const line = jsonElement("div", "json-viewer__line")
    const text = isContainer ? (Array.isArray(value) ? "[]" : "{}") : JSON.stringify(value)
    line.append(jsonKey(key, isArrayItem), jsonElement("span", isContainer ? "json-viewer__punct" : jsonPrimitiveClass(value), text))
    if (comma) line.append(comma)
    return line
  }

  const isArray = Array.isArray(value)
  const [open, close] = isArray ? ["[", "]"] : ["{", "}"]
  const count = `${entries.length} ${isArray ? (entries.length === 1 ? "item" : "items") : (entries.length === 1 ? "key" : "keys")}`

  const details = jsonElement("details", "json-viewer__node")
  details.open = depth < JSON_VIEWER_OPEN_DEPTH

  const summary = jsonElement("summary", "json-viewer__line json-viewer__summary")
  const preview = jsonElement("span", "json-viewer__preview")
  preview.append(jsonElement("span", "json-viewer__ellipsis", " … "), jsonElement("span", "json-viewer__punct", close))
  if (comma) preview.append(comma.cloneNode(true))
  preview.append(jsonElement("span", "json-viewer__count", count))
  summary.append(jsonKey(key, isArrayItem), jsonElement("span", "json-viewer__punct", open), preview)

  const children = jsonElement("div", "json-viewer__children")
  entries.forEach(([childKey, childValue], index) => {
    children.append(jsonNode(childValue, {
      key: childKey,
      isArrayItem: isArray,
      depth: depth + 1,
      last: index === entries.length - 1,
    }))
  })

  const closing = jsonElement("div", "json-viewer__line json-viewer__closing")
  closing.append(jsonElement("span", "json-viewer__punct", close))
  if (comma) closing.append(comma)

  details.append(summary, children, closing)
  return details
}

const copyText = text => {
  if (navigator.clipboard && window.isSecureContext) return navigator.clipboard.writeText(text)

  return new Promise((resolve, reject) => {
    const textarea = jsonElement("textarea")
    textarea.value = text
    textarea.setAttribute("readonly", "")
    textarea.style.position = "fixed"
    textarea.style.opacity = "0"
    document.body.append(textarea)
    textarea.select()
    const copied = document.execCommand("copy")
    textarea.remove()
    copied ? resolve() : reject(new Error("Copy failed"))
  })
}

const JsonViewer = {
  mounted() {
    this.el.addEventListener("click", event => {
      const button = event.target.closest("[data-json-action]")
      if (button && this.el.contains(button)) this.runAction(button.dataset.jsonAction, button)
    })
    this.render()
  },
  updated() {
    this.render()
  },
  destroyed() {
    clearTimeout(this.copyTimer)
  },

  source() {
    return this.el.querySelector(".json-viewer__source").textContent
  },

  tree() {
    return this.el.querySelector(".json-viewer__tree")
  },

  render() {
    const source = this.source()
    if (source === this.renderedSource) return
    this.renderedSource = source
    this.value = JSON.parse(source)
    this.tree().replaceChildren(jsonNode(this.value, {}))
    this.el.classList.add("json-viewer--ready")
  },

  formatted() {
    return JSON.stringify(this.value, null, 2)
  },

  runAction(action, button) {
    switch (action) {
      case "expand-all":
        this.tree().querySelectorAll("details").forEach(details => { details.open = true })
        break
      case "collapse-all":
        this.tree().querySelectorAll("details").forEach(details => { details.open = false })
        break
      case "copy":
        this.copy(button)
        break
    }
  },

  copy(button) {
    const label = button.querySelector("[data-json-copy-label]")
    copyText(this.formatted()).then(
      () => { label.textContent = "Copied!" },
      () => { label.textContent = "Copy failed" }
    )
    clearTimeout(this.copyTimer)
    this.copyTimer = setTimeout(() => { label.textContent = "Copy" }, 1500)
  },
}

export default JsonViewer
