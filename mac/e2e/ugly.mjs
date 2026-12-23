// A database as real Macs have it, and not as tests make it:
// long runs of rows that belong to no chat, old texts with the highest row numbers (iCloud brings them last), a chat that comes long after its row, deleted texts, a database that stops on the way. Does every text come in, and does the newest one stand on top?
// Usage: node mac/e2e/ugly.mjs [OTHER_CHECKOUT]   In Node, three seconds: the reading of web/mac/mac.js with the count of mac/ChatDB.swift. What Swift does with a broken body or an error, the part `first` tests in the app.
import { readFileSync } from "node:fs"; import { fileURLToPath, pathToFileURL } from "node:url";
const { DatabaseSync } = await import("node:sqlite"), root = process.argv[2] ? `${process.argv[2]}/` : fileURLToPath(new URL("../../", import.meta.url)), read = (f) => readFileSync(root + f, "utf8"), page = read("web/mac/mac.js"), swift = read("mac/ChatDB.swift");
const { MessageIndex } = await import(pathToFileURL(`${root}web/src/engine.js`)), L = await import(pathToFileURL(`${root}web/mac/lists.js`)), MONTH = 2592000000000000, DAY = 86400000, TEXTS = 48000, EPOCH = Date.UTC(2001, 0, 1), now = Date.now(); let red = 0;
const check = (ok, name, detail = "") => { console.log(`${ok ? "PASS" : "FAIL"}  ${name}${detail === "" ? "" : `  ${detail}`}`); red += !ok; }, count = /each\(db, "(SELECT m\.date[^"]*GROUP BY 1)"\)/.exec(swift)?.[1].replace("\\(month)", String(MONTH));
check(count, "the count of ChatDB.swift is found"); if (!count) process.exit(1);

// Rows 1 to 24,000 are the newer half of three years, and from 34,000 on the older half. Between them, and in the middle of each half, stand rows that belong to no chat.
const db = new DatabaseSync(":memory:"); db.exec("CREATE TABLE message (ROWID INTEGER PRIMARY KEY, guid TEXT, date INTEGER, text TEXT); CREATE TABLE chat (ROWID INTEGER PRIMARY KEY); INSERT INTO chat VALUES (1); CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER, PRIMARY KEY (chat_id, message_id)); CREATE INDEX only_message ON chat_message_join (message_id); BEGIN");
const put = db.prepare("INSERT INTO message VALUES (?, ?, ?, ?)"), join = db.prepare("INSERT INTO chat_message_join VALUES (1, ?)"), at = (i) => now - (TEXTS - i) * ((3 * 365 * DAY) / TEXTS); let row = 0, texts = 0;
const add = (i, chat = true) => { put.run(++row, `${chat ? "T" : "GONE"}-${row}`, BigInt(Math.round(at(i) - EPOCH)) * 1000000n, `see you at the station ${i}`); if (chat) { join.run(row); texts++; } }, gone = (n) => { for (let k = 0; k < n; k++) add(1, false); };
for (const half of [TEXTS / 2, 0]) { for (let i = 0; i < TEXTS / 2; i++) { if (i === 9000) gone(6200); add(half + i + 1); } gone(5000); } db.exec("COMMIT");

let stops = 0, files = true; // the row where the database stops, each time; and whether it brings all photos and files
const batch = async (after, limit) => {
  const some = "SELECT ROWID FROM message WHERE ROWID > ? ORDER BY ROWID LIMIT ?", all = db.prepare(`SELECT m.ROWID id, m.guid, m.text, CAST(m.date AS REAL) d FROM message m JOIN chat_message_join j ON j.message_id = m.ROWID WHERE m.ROWID IN (${some}) ORDER BY m.ROWID`).all(after, limit), rows = stops > after ? all.filter((r) => r.id < stops) : all;
  const { n, last } = db.prepare(`SELECT count(*) n, max(ROWID) last FROM (${some})`).get(after, limit), seen = {}; for (const r of rows) seen[Math.trunc(r.d / MONTH)] = (seen[Math.trunc(r.d / MONTH)] ?? 0) + 1; // a full portion ends at its last row (ChatDB.read)
  return { rows: rows.map((r) => ({ guid: r.guid, rowid: r.id, text: r.text, t: r.d / 1e6 + EPOCH, chat: "Ana", chatId: "a", sender: "Ana" })), seen, dark: 0, broken: rows.length < all.length || !files, max: Math.max(after, rows.at(-1)?.id ?? 0, n === limit ? last : 0), total: row };
};
const cut = (from, to) => { const i = page.indexOf(from), k = page.indexOf(to, i); if (i < 0 || k < 0) throw new Error(`mac.js has no "${from}" any more`); return page.slice(i, k); };
const app = await new Function("batch", "MessageIndex", "fetch", `return (async () => { const PART = 5000, input = { placeholder: "" }, reads = () => "", line = { hidden: true }, $ = () => line, breathe = async () => {}, sleep = async () => {}, leftAt = new Map(); let typedAt = -1e9, percent = 0, maxRowID = 0, index = new MessageIndex();
${cut("async function readOlder", "/** Lets what one does go first")}
return { start: async () => { await readOlder() ?? (await misses() || holes ? await readOlder(1e9) : null); await tell(); }, misses, again: async () => { await readOlder(1e9); await tell(); }, index: () => index, line: () => !line.hidden }; })()`)(batch, MessageIndex, async (url) => ({ json: async () => ({ rows: Object.fromEntries(db.prepare(count.replace("\\(last)", new URL(url).searchParams.get("to"))).all().map((r) => Object.values(r).map(Number))) }) }));
const day = (t) => new Date(t).toISOString().slice(0, 10), top = (...search) => L.collect(app.index(), ...search).messages.slice(0, 5).map((r) => r.doc.t), newest = (t, end = now) => t.length === 5 && t.every((x, i) => Math.abs(end - x) < 2 * DAY && (!i || t[i - 1] >= x));

await app.start(); check(app.index().size === texts && app.index().whole && !app.line(), "every text is in, behind each run of rows without a chat", `${app.index().size} of ${texts}`);
check(newest(top("the")) && newest(top("station")), "the newest texts with a very common word stand on top, although the old ones have the highest row numbers", top("the").map(day).join(", "));
// A click on her chat, and one on the time: a year of which one part has the low row numbers and the other the high ones. Typed alone, a year is a word first, and "station 20260" says it.
const hers = top("", (d) => d.chat === "Ana"), year = new Date(at(TEXTS / 2)).getFullYear(), then = top(`ana ${year}`, null, true);
check(newest(hers) && newest(then, Date.UTC(year + 1, 0, 1)), "and the newest of a person with very many texts, in her chat and in one year", `${hers.map(day)[0]}, ${then.map(day)[0]}`);
join.run(12000); check(await app.misses() === 1, "a text whose chat comes later is missed"); await app.again(); check(app.index().size === texts + 1 && await app.misses() === 0, "and it is in after reading again", `${app.index().size} of ${texts + 1}`);
db.exec("DELETE FROM chat_message_join WHERE message_id BETWEEN 100 AND 199"); for (let k = 12001; k < 12041; k++) join.run(k); check(await app.misses() === 40, "forty that are missing do not hide behind a hundred that were deleted"); await app.again(); check(await app.misses() === 0 && !app.line(), "and they are in after reading again");
stops = 17000; await app.start(); check(app.line() && !app.index().whole && app.index().size > 0.85 * texts, "a database that stops for good costs a part of one portion, and the line below the list says so", `${app.index().size} of ${texts}`);
stops = 0; await app.start(); check(!app.line() && app.index().whole, "and when it is well again, the line goes");
files = false; await app.start(); check(app.line() && await app.misses() === 0, "it stops while it reads photos and files: every text is in, no count finds a loss, and the line says so"); files = true; await app.start(); check(!app.line(), "and that line goes too");
console.log(red ? `${red} failed` : "all passed"); process.exitCode = red ? 1 : 0;
