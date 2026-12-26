const test = require("node:test")
const assert = require("node:assert")
const fs = require("node:fs")
const path = require("node:path")
// Model.js is a QML library; its pragma line is not JavaScript.
const src = fs.readFileSync(path.join(__dirname, "../Model.js"), "utf8").replace(/^\.pragma.*$/m, "")
const M = new Function(src + "; return { parse, quiet, plain, toRow, collect, memory, serialise, kept, hide, unhide, markRead, unread, layout, step, afterClear, age, findWindow, findApp, dayOf, iconFor, KINDS }")()

const now = new Date(2026, 0, 15, 14, 20).getTime() / 1000
const raw = (key, app, min, more = {}) => ({ key, app, source: app, summary: "T " + key, body: "B " + key, urgency: 1, ts: now - min * 60, closed_ts: now - min * 60, ...more })
const memo = (seen = 0) => ({ seen, hidden: {}, known: true })
const list = [raw("a", "Chat", 2), raw("b", "Calendar", 4), raw("c", "Chat", 14), raw("d", "notify-send", 6, { urgency: 2 }), raw("e", "Mail", 60 * 20)]
const lay = (rows, q = "", open = {}, m = memo()) => M.layout(rows, m, q, open, now)

test("files: missing is empty, broken is an error, odd rows are dropped", () => {
  assert.deepStrictEqual(M.parse(""), { ok: true, rows: [] })
  assert.strictEqual(M.parse("{").ok, false)
  assert.strictEqual(M.parse("{}").ok, false)
  assert.strictEqual(M.parse('[null, 3, {"key":"x"}, {"key":"","ts":1}, {"key":"y","ts":1}]').rows.length, 1)
  assert.deepStrictEqual([M.quiet('{"dnd":true}'), M.quiet(""), M.quiet('{"dnd":false}')], [true, false, false])
})

test("live and history merge: newest version wins, old ones go, live ones stay", () => {
  const rows = M.collect([raw("a", "Chat", 1, { summary: "new" }), raw("old", "notify-send", 60 * 50, { urgency: 2, closed_ts: undefined })],
    [raw("a", "Chat", 5, { summary: "stale" }), raw("gone", "Chat", 60 * 25)], now)
  assert.deepStrictEqual(rows.map((r) => r.id), ["a", "old"])
  assert.strictEqual(rows[0].title, "new")
  assert.strictEqual(M.collect([], Array.from({ length: 150 }, (_, i) => raw("k" + i, "Chat", i)), now).length, 100)
})

test("sender text becomes plain text", () => {
  assert.strictEqual(M.plain('<b>Hi</b> &amp; <a href="https://example.com">you</a><br>a &lt;b&gt; 1 <3 2'), "Hi & you\na <b> 1 <3 2")
  assert.strictEqual(M.plain("&amp;lt;"), "&lt;")
  assert.strictEqual(M.plain("a \n\n  b"), "a\nb")
  assert.strictEqual(M.toRow(raw("x", "omarchy-action", 1, { summary: "\u{f009a}  Silenced" })).title, "Silenced")
})

test("only a system alert is a fault, and stored commands never come along", () => {
  assert.ok(M.toRow(raw("x", "notify-send", 1, { urgency: 2 })).fault)
  assert.ok(!M.toRow(raw("x", "Google Chrome", 1, { urgency: 2 })).fault)
  assert.ok(!M.toRow(raw("x", "notify-send", 1)).fault)
  assert.ok(!JSON.stringify(M.toRow(raw("x", "omarchy-action", 1, { execArgv: '["evil"]', execActions: "evil" }))).includes("evil"))
  assert.ok(M.toRow(raw("x", "", 1, { body: "[redacted]" })).redacted)
})

test("every sender gets a mark", () => {
  const mark = (app, more) => M.iconFor(M.toRow(raw("x", app, 1, more)))
  assert.strictEqual(mark("Slack"), "chat")
  assert.strictEqual(mark("Google Chrome", { source: "calendar.example.com" }), "calendar")
  assert.strictEqual(mark("Google Chrome"), "globe")
  assert.strictEqual(mark("Google Chrome", { source: "app.example.com" }), "E")
  assert.strictEqual(mark("harbour"), "H")
  assert.strictEqual(mark("  \u2026 "), "\u2026")
  assert.strictEqual(mark("notify-send"), "info")
  assert.strictEqual(mark("notify-send", { urgency: 2 }), "alert")
  assert.strictEqual(mark("", { body: "[redacted]" }), "key")
  const glyphs = fs.readFileSync(path.join(__dirname, "../Glyphs.js"), "utf8")
  for (const [name] of M.KINDS) assert.ok(glyphs.includes(`"${name}": "M`), name)
})

test("sections, stacks and search", () => {
  const rows = M.collect([], list, now)
  const shape = (items) => items.map((i) => i.type === "section" ? "#" + i.name : i.type === "group" ? `${i.label}(${i.count})` : i.id)
  assert.deepStrictEqual(shape(lay(rows)), ["d", "#today", "Chat(2)", "b", "#yesterday", "e"])
  const ends = lay(rows).filter((i) => i.type !== "section").map((i) => [i.first, i.last])
  assert.deepStrictEqual(ends, [[true, true], [true, false], [false, true], [true, true]])
  assert.deepStrictEqual(shape(lay(rows, "", { "g:today:chat": true })), ["d", "#today", "Chat(2)", "a", "c", "b", "#yesterday", "e"])
  assert.deepStrictEqual(shape(lay(rows, " CHAT ")), ["a", "c"])
  assert.deepStrictEqual(lay(rows, "nothing like it"), [])
  const system = M.collect([], [raw("p", "notify-send", 1), raw("q", "notify-send", 2)], now)
  assert.deepStrictEqual(shape(lay(system)), ["#today", "p", "q"])
})

test("websites are senders of their own", () => {
  const rows = M.collect([], [raw("a", "Google Chrome", 1, { source: "chat.example.com" }), raw("b", "Google Chrome", 2)], now)
  assert.deepStrictEqual(rows.map((r) => r.label), ["chat.example.com", "Google Chrome"])
})

test("clear, undo and read", () => {
  const rows = M.collect([], list, now)
  const m = M.hide(memo(), rows.slice(0, 2))
  assert.strictEqual(M.kept(rows, m).length, 3)
  assert.strictEqual(M.kept(rows, M.unhide(m, ["a"])).length, 4)
  // The same notification updated later shows again.
  assert.strictEqual(M.kept(M.collect([raw("a", "Chat", 0)], list, now), m).length, 4)
  assert.strictEqual(M.unread(rows, memo()), 5)
  const read = M.markRead(M.hide(m, [{ id: "gone", ts: 1 }]), rows)
  assert.strictEqual(M.unread(rows, read), 0)
  assert.deepStrictEqual(Object.keys(read.hidden).sort(), ["a", "b"])
  assert.deepStrictEqual(M.memory(M.serialise(read), 5), read)
})

test("a first run starts with everything read", () => {
  const rows = M.collect([], list, now)
  for (const bad of ["", "{", '{"seen":null}']) {
    const m = M.memory(bad, now)
    assert.deepStrictEqual([m.known, M.unread(rows, m)], [false, 0])
  }
})

test("the selection moves by id", () => {
  const items = lay(M.collect([], list, now), "", { "g:today:chat": true })
  assert.strictEqual(M.step(items, "", 1), "d")
  assert.strictEqual(M.step(items, "d", 1), "g:today:chat")
  assert.strictEqual(M.step(items, "d", -1), "d")
  assert.strictEqual(M.step(items, "e", 1), "e")
  assert.strictEqual(M.afterClear(items, "g:today:chat"), "b")
  assert.strictEqual(M.afterClear(items, "a"), "c")
  assert.strictEqual(M.afterClear(items, "e"), "b")
})

test("ages", () => {
  const key = (min) => { const a = M.age(now - min * 60, now); return a.at ? "at" : a.key + a.n }
  assert.deepStrictEqual([0, 5, 130, 60 * 20].map(key), ["age.now0", "age.minutes5", "age.hours2", "at"])
  assert.strictEqual(M.age(now + 50, now).key, "age.now")
})

test("the sender's window", () => {
  const w = (address, cls, title = "", focusHistoryID = 1) => ({ address, class: cls, title, focusHistoryID })
  const find = (wins, app, source = app) => M.findWindow(JSON.stringify(wins), M.toRow(raw("x", app, 1, { source })))
  assert.strictEqual(find([w("0x1", "Slack")], "Slack"), "0x1")
  assert.strictEqual(find([w("0x1", "slackline")], "Slack"), "")
  assert.strictEqual(find([w("0x1", "org.telegram.desktop")], "Telegram Desktop"), "0x1")
  assert.strictEqual(find([w("0x1", "google-chrome")], "Google Chrome"), "0x1")
  assert.strictEqual(find([w("0x1", "chrome-app.slack.com__-Default")], "Slack"), "0x1")
  assert.strictEqual(find([w("0x1", "google-chrome"), w("0x2", "chrome-chat.example.com__-Default")], "Google Chrome", "chat.example.com"), "0x2")
  assert.strictEqual(find([w("0x1", "google-chrome", "News - Google Chrome", 0), w("0x2", "google-chrome", "Example chat - Google Chrome")], "Google Chrome", "chat.example.com"), "0x2")
  assert.strictEqual(find([w("0x2", "slack", "", 3), w("0x1", "slack", "", 0)], "Slack"), "0x1")
  assert.strictEqual(find([w("$(x)", "slack")], "Slack"), "")
  assert.strictEqual(find([w("0x1", "foot")], "東"), "")
  assert.strictEqual(M.findWindow("nope", M.toRow(raw("x", "Slack", 1))), "")
})

test("the sender's app: whole names only, the exact id first, hidden entries never", () => {
  const e = (id, name, startupClass = "", noDisplay = false) => ({ id, name, startupClass, noDisplay })
  const find = (list, app, source = app) => M.findApp(list, M.toRow(raw("x", app, 1, { source })))
  assert.strictEqual(find([e("Chat", "Chat", "chrome-chat.example.com__-Default"), e("chat", "Chat")], "chat"), "chat")
  assert.strictEqual(find([e("com.example.Browser", "Google Chrome", "", true), e("google-chrome", "Google Chrome")], "Google Chrome"), "google-chrome")
  assert.strictEqual(find([e("org.telegram.desktop", "Telegram", "Telegram Desktop")], "Telegram Desktop"), "org.telegram.desktop")
  assert.strictEqual(find([e("slackline", "Slackline")], "Slack"), "")
  assert.strictEqual(find([e("chat", "Chat")], "notify-send"), "")
  assert.strictEqual(M.findApp(undefined, { app: "Chat" }), "")
})
