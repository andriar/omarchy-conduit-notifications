.pragma library

// Pure functions: Omarchy's notification files in, the rows of the list out. No QML in here, so
// tests/model.test.js runs it in node. Stored commands (execArgv, execActions) are never read.

var HOURS = 24
var LIMIT = 100
var CRITICAL = 2
var BROWSERS = /^(google chrome|chromium|brave|brave browser|brave origin|microsoft edge|vivaldi|opera|helium|firefox|zen|librewolf)$/i
var BROWSER_CLASS = /^(google-chrome|chromium|firefox|zen|brave-browser|microsoft-edge|vivaldi|helium|librewolf|opera)/
// Omarchy blanks a notification that held a verification code before it saves it.
var REDACTED = "[redacted]"

// One of Omarchy's files. A missing or empty file is an empty list, not an error.
function parse(text) {
  if (!String(text || "").trim()) return { ok: true, rows: [] }
  try {
    var list = JSON.parse(text)
    if (!Array.isArray(list)) return { ok: false, rows: [] }
    return { ok: true, rows: list.filter(function(r) { return r && typeof r === "object" && typeof r.key === "string" && r.key !== "" && isFinite(r.ts) && r.ts !== null }) }
  } catch (e) {
    return { ok: false, rows: [] }
  }
}

function quiet(text) {
  try { return JSON.parse(text).dnd === true } catch (e) { return false }
}

function decode(text) {
  var names = { lt: "<", gt: ">", quot: "\"", apos: "'", nbsp: " ", amp: "&" }
  return text.replace(/&(#x[0-9a-f]{1,6}|#[0-9]{1,7}|[a-z]+);/gi, function(whole, name) {
    if (name.charAt(0) !== "#") return names[name.toLowerCase()] || whole
    var code = /^#x/i.test(name) ? parseInt(name.slice(2), 16) : parseInt(name.slice(1), 10)
    return code > 31 && code <= 0x10ffff ? String.fromCodePoint(code) : " "
  })
}

// Sender text without its markup. Only the tags a notification may use are taken out, so "a <b" stays.
function plain(text) {
  var out = String(text || "").replace(/<br\s*\/?>/gi, "\n").replace(/<img\b[^>]*\balt="([^"]*)"[^>]*>/gi, "$1")
    .replace(/<\/?(a|b|i|u|em|strong|img|span|p)(\s[^>]*)?\/?>/gi, "")
  return decode(out).replace(/[ \t\r\f\v]+/g, " ").replace(/ ?\n[ \n]*/g, "\n").trim()
}

// Omarchy's own toasts and bare notify-send calls name no app.
function isSystem(app) { return app === "notify-send" || app === "omarchy-action" }

function toRow(raw) {
  var app = String(raw.app || "").trim()
  var source = String(raw.source || "").trim()
  var system = isSystem(app)
  var site = BROWSERS.test(app) && source !== app && /^[a-z0-9.-]+\.[a-z0-9-]+$/i.test(source) ? source.toLowerCase() : ""
  return {
    type: "row", id: raw.key, ts: Number(raw.ts), system: system,
    app: system ? "" : app, site: site,
    // What the list calls the sender: the website for a browser, otherwise the app.
    label: system ? "" : (site || app),
    redacted: raw.body === REDACTED && app === "",
    // Chat apps send "critical" just to be seen, so only a system alert counts. Omarchy draws the same line.
    fault: system && Number(raw.urgency) === CRITICAL,
    // A summary may open with an icon-font glyph and two spaces; the list has no use for it.
    title: plain(raw.summary).replace(/^(?:[\ue000-\uf8ff]|[\udb80-\udbff][\udc00-\udfff])\s*/, "").replace(/\n/g, " "),
    body: plain(raw.body)
  }
}

// Everything to list, newest first. A card still on screen is in `live` until it closes; the newest
// version of a key wins. Omarchy trims its file only when it writes, so the age limit is applied here too.
function collect(live, history, now) {
  var byKey = {}, cutoff = now - HOURS * 3600
  function take(raw) { if (!byKey[raw.key] || Number(raw.ts) > Number(byKey[raw.key].ts)) byKey[raw.key] = raw }
  history.forEach(function(raw) { if ((Number(raw.closed_ts) || Number(raw.ts)) > cutoff) take(raw) })
  live.forEach(take)
  return Object.keys(byKey).map(function(k) { return toRow(byKey[k]) })
    .sort(function(a, b) { return b.ts - a.ts }).slice(0, LIMIT)
}

// ---- our own memory: what was cleared and what was read. No notification text, only keys and times.

function memory(text, now) {
  var out = { seen: now, hidden: {}, known: false }
  try {
    var saved = JSON.parse(text)
    if (isFinite(saved.seen) && saved.seen !== null) { out.seen = Number(saved.seen); out.known = true }
    for (var k in saved.hidden || {}) if (isFinite(saved.hidden[k])) out.hidden[k] = Number(saved.hidden[k])
  } catch (e) {}
  return out
}

function serialise(memo) { return JSON.stringify({ seen: memo.seen, hidden: memo.hidden }) + "\n" }

// Cleared for good only in the version that was cleared: a later update of the same key shows again.
function kept(rows, memo) {
  return rows.filter(function(r) { return !(memo.hidden[r.id] >= r.ts) })
}
function hide(memo, rows) {
  var hidden = Object.assign({}, memo.hidden)
  rows.forEach(function(r) { hidden[r.id] = r.ts })
  return { seen: memo.seen, hidden: hidden, known: true }
}
function unhide(memo, ids) {
  var hidden = Object.assign({}, memo.hidden)
  ids.forEach(function(id) { delete hidden[id] })
  return { seen: memo.seen, hidden: hidden, known: true }
}
// Read everything listed, and forget the marks of notifications that are gone.
function markRead(memo, rows) {
  var here = {}, hidden = {}, seen = memo.seen
  rows.forEach(function(r) { here[r.id] = true; seen = Math.max(seen, r.ts) })
  for (var k in memo.hidden) if (here[k]) hidden[k] = memo.hidden[k]
  return { seen: seen, hidden: hidden, known: true }
}
function fresh(row, memo) { return row.ts > memo.seen }
function unread(rows, memo) { return rows.filter(function(r) { return fresh(r, memo) }).length }

// ---- the list

function matches(row, query) {
  var q = query.trim().toLowerCase()
  return !q || [row.app, row.label, row.title, row.body].join("\n").toLowerCase().indexOf(q) >= 0
}

function dayOf(ts, now) {
  var d = new Date(now * 1000)
  var today = new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime() / 1000
  var yesterday = new Date(d.getFullYear(), d.getMonth(), d.getDate() - 1).getTime() / 1000
  return ts >= today ? "today" : ts >= yesterday ? "yesterday" : "earlier"
}

// Which drawing stands for a sender: a name from Glyphs.LINE_ICONS, or its first letter. Most apps send
// no icon at all, so this goes by the name of the app or website.
var KINDS = [
  ["calendar", /calendar|agenda/], ["mail", /mail|outlook|thunderbird|geary|proton|\bhey\b/],
  ["chat", /chat|slack|discord|telegram|signal|whatsapp|teams|element|matrix|messenger|zulip/],
  ["code", /github|gitlab|bitbucket|codeberg|\bcode\b|\bcursor\b|\bzed\b/], ["music", /spotify|music|tidal|\bmpv\b|\bvlc\b/],
  ["camera", /screenshot|satty|screen ?record|\bobs\b/], ["terminal", /terminal|ghostty|alacritty|kitty|\bfoot\b/],
  ["folder", /files|nautilus|download|localsend|dropbox|\bdrive\b/]
]
function iconFor(row) {
  if (row.fault) return "alert"
  if (row.redacted) return "key"
  if (row.system || !row.label) return "info"
  var name = row.label.toLowerCase()
  for (var i = 0; i < KINDS.length; i++) if (KINDS[i][1].test(name)) return KINDS[i][0]
  if (BROWSERS.test(row.label)) return "globe"
  // "app.example.com" is an E, not an A.
  var parts = row.site ? row.site.split(".") : [row.label]
  var letter = /[A-Za-z0-9\u00c0-\uffff]/.exec(parts[Math.max(0, parts.length - 2)])
  return letter ? letter[0].toUpperCase() : "info"
}

// Sections, stacks and rows in drawing order. Two or more from one sender on one day share a stack;
// a search and what needs attention show everything apart. What needs attention leads without a label, and
// a search has none at all. `first` and `last` mark the ends of each surface. `open` maps a stack's id to true.
function layout(rows, memo, query, open, now) {
  var found = rows.filter(function(r) { return matches(r, query) }), out = []
  function section(name, list) {
    if (!list.length) return
    if (name !== "attention" && !query.trim()) out.push({ type: "section", id: "s:" + name, name: name })
    var from = out.length
    var by = {}
    list.forEach(function(r) { var l = r.label.toLowerCase(); if (l) (by[l] = by[l] || []).push(r) })
    var done = {}
    list.forEach(function(r) {
      var l = r.label.toLowerCase(), all = by[l]
      if (!l || all.length < 2 || query.trim() || name === "attention") {
        out.push(Object.assign({ depth: 0, fresh: fresh(r, memo) }, r))
        return
      }
      if (done[l]) return
      done[l] = true
      var id = "g:" + name + ":" + l
      out.push({ type: "group", id: id, label: r.label, ts: r.ts, latest: r, rows: all, count: all.length,
        unread: unread(all, memo), fresh: unread(all, memo) > 0, expanded: open[id] === true })
      if (open[id]) all.forEach(function(x) { out.push(Object.assign({ depth: 1, fresh: fresh(x, memo) }, x)) })
    })
    for (var i = from; i < out.length; i++) { out[i].first = i === from; out[i].last = i === out.length - 1 }
  }
  if (query.trim()) { section("found", found); return out }
  section("attention", found.filter(function(r) { return r.fault }))
  ;["today", "yesterday", "earlier"].forEach(function(day) {
    section(day, found.filter(function(r) { return !r.fault && dayOf(r.ts, now) === day }))
  })
  return out
}

function indexOf(items, id) {
  for (var i = 0; i < items.length; i++) if (items[i].id === id) return i
  return -1
}

// The id of the next row or stack from `id`; the first when nothing is selected, `id` itself at the end.
function step(items, id, by) {
  var i = indexOf(items, id)
  if (i < 0) i = -1, by = 1
  for (i += by; i >= 0 && i < items.length; i += by) if (items[i].type !== "section") return items[i].id
  return id
}

// Where the selection goes when `id` is cleared: the next one, or the one before at the end.
function afterClear(items, id) {
  var i = indexOf(items, id), gone = {}
  if (i < 0) return ""
  gone[id] = true
  ;(items[i].rows || []).forEach(function(r) { gone[r.id] = true })
  for (var n = i + 1; n < items.length; n++) if (items[n].type !== "section" && !gone[items[n].id]) return items[n].id
  for (n = i - 1; n >= 0; n--) if (items[n].type !== "section") return items[n].id
  return ""
}

// How long ago: { key, n } for a translated string, or { at } for a clock time.
function age(ts, now) {
  var s = Math.max(0, now - ts)
  if (s < 60) return { key: "age.now", n: 0 }
  if (s < 3600) return { key: "age.minutes", n: Math.floor(s / 60) }
  if (dayOf(ts, now) === "today") return { key: "age.hours", n: Math.floor(s / 3600) }
  return { at: ts }
}

// ---- the sender's window

function words(text) { return text.toLowerCase().split(/[\s!-\/:-@\[-`{-~\u2000-\u206f]+/).filter(function(w) { return w }) }

// The address of the window to go to, from `hyprctl clients -j`, or "". The site's own web app comes
// first, then a browser window whose title names the site, then the app itself. Never a loose guess:
// whole words only.
function findWindow(json, row) {
  var list
  try { list = JSON.parse(json) } catch (e) { return "" }
  if (!Array.isArray(list)) return ""
  list = list.filter(function(w) { return w && /^0x[0-9a-f]+$/i.test(w.address) && w.class })
    .sort(function(a, b) { return a.focusHistoryID - b.focusHistoryID })
  function first(test) {
    for (var i = 0; i < list.length; i++) if (test(String(list[i].class).toLowerCase(), String(list[i].title || ""))) return list[i].address
    return ""
  }
  if (row.site) {
    var hit = first(function(c) { return c.replace(/^[a-z]+-/, "").split("__")[0] === row.site })
    if (hit) return hit
    var labels = row.site.split(".")
    var brand = labels.length > 1 ? labels[labels.length - 2] : ""
    hit = brand.length < 4 ? "" : first(function(c, title) {
      return BROWSER_CLASS.test(c) && words(title.replace(/\s[-–—]\s[^-–—]*$/, "")).indexOf(brand) >= 0
    })
    if (hit) return hit
  }
  var name = words(row.app)
  if (name.join("").length < 2) return ""
  return first(function(c) {
    var have = words(c.replace(/__.*$/, "")), want = name.join(" ")
    // "Slack" is slack and com.slack.Slack; "Telegram Desktop" is org.telegram.desktop.
    return have.join(" ") === want || have.join("") === name.join("") || (" " + have.join(" ")).slice(-want.length - 1) === " " + want
      || (/^(chrome|brave|msedge|vivaldi)-/.test(c) && name.length === 1 && have.indexOf(name[0]) > 0)
  })
}

// The id of the installed app that sent the row, from Quickshell's desktop entries, or "". The whole
// name has to match: first the id, then the window class, then the display name.
function findApp(entries, row) {
  var app = String(row.app || ""), want = app.toLowerCase()
  if (want === "") return ""
  var list = Array.prototype.filter.call(entries || [], function(e) { return e && e.id && !e.noDisplay })
  function first(test) {
    for (var i = 0; i < list.length; i++) if (test(list[i], String(list[i].id))) return String(list[i].id)
    return ""
  }
  return first(function(e, id) { return id === app })
    || first(function(e, id) { return id.toLowerCase() === want })
    || first(function(e) { return String(e.startupClass || "").toLowerCase() === want })
    || first(function(e) { return String(e.name || "").toLowerCase() === want })
}
