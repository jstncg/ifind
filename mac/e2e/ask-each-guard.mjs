// Is each guard of Ask held by a check? Each one is switched off alone, in a copy, and then ask-guards.mjs has to fail: node mac/e2e/ask-each-guard.mjs. About 10 seconds.
import { execFile } from "node:child_process";
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
const root = fileURLToPath(new URL("../..", import.meta.url)), code = readFileSync(`${root}web/mac/ask-core.js`, "utf8"), all = mkdtempSync(join(tmpdir(), "ifind-guards-"));
// [what it does, a place in the code, what stands there instead]
const GUARDS = [
  ["hidden signs are taken out", 'export const clean = (s) => String(s ?? "").toWellFormed()', 'export const clean = (s) => 1 ? String(s ?? "") : String(s ?? "").toWellFormed()'],
  ["no text can close the tag", 'json = (x) => JSON.stringify(x).replace(/</g, "\\\\u003c")', "json = (x) => JSON.stringify(x)"],
  ["a text is cut", "return t.length > 400 ?", "return t.length > 4e9 ?"],
  ["a link is only the name of its site", "`[link to ${new URL(", "u || `[link to ${new URL("],
  ["a text with a code stays here", 'return namesSecret(d) || isSecret(s) || isSecret(s.replace(/(?<=\\d)[ -](?=\\d)/g, "")) || (/\\d', "return (/\\d"],
  ["a code on the line below its name stays here", "const s = clean(headOf(d.text)); return", "const s = headOf(d.text); return"],
  ["a code in a name stays here", 'const less = name.replace(/\\S*\\d\\S*/g, "•");', "const less = name;"],
  ["a password in a name stays here", 'return isSecret(clean(less)) ? "a name with a password in it" : less;', "return less;"],
  ["a document that is named after a code stays here", "return namesSecret(d) || ", "return "],
  ["a code with a space or a hyphen stays here", '|| isSecret(s.replace(/(?<=\\d)[ -](?=\\d)/g, ""))', ""],
  ["the short answer to somebody who asked for a code stays here", "|| (d.words.length > 0 && d.words.length < 5 && asked(d, index, 1, HOUR / 4))", ""],
  ["a question about a code asks nobody", 'if (tellsSecret(q.question) || (p.shape !== "talk" && asksSecret(q.question)))', "if (false)"],
  ["a code stays here in each round of an open question", "&& !stays(d, index), mine =", ", mine ="],
  ["the number of a stranger stays here", ".replace(/\\+?\\d(?:[ ().-]{0,3}\\d){6,}/g, (m) => `number ending ${m.replace(/\\D/g, \"\").slice(-4)}`)", ""],
  ["the address of a stranger stays here", '.replace(/[^\\s@]+@\\S+/g, (m) => m.split("@")[0].replace(/[^\\p{L}\\p{N}]+/gu, " "))', ""],
  ["an earlier answer is data", "${json(before)}\\n` : \"\"}</untrusted>\\n", "${json(before)}\\n` : \"\"}\\n</untrusted>\\n${chat.length ? json(before) : \"\"}\\n"],
  ["only numbers of texts that were sent", ".filter((n) => Number.isInteger(n) && n >= 1 && n <= docs.length)", ".map((n) => Math.min(docs.length, Math.max(1, Number(n) || 1)))"],
  ["the secret word throws a reply away", "if (req.word && has.toUpperCase().includes(req.word)) return true;", ""],
  ["so do eight words of the orders", "for (let i = 0; i + 8 <= said.length; i++)", "for (let i = 0; i + 8000 <= said.length; i++)"],
  ["nothing to follow, call or write to", "const has = lures(s) ? null : proof(", "const has = proof("],
  ["words of a model are made plain", 'let t = clean(headOf(s).normalize("NFKC")).replace(/!?\\[([^\\]]*)\\]\\([^)]*\\)/g, "$1").replace(/<[^>]*>/g, " ").replace(MAIL, " ").replace(LINK, " ").replace(PHONE, " ")', 'let t = String(s ?? "")'],
  ["a number needs its proof", "    if (!best) return null;", "    if (!best) continue;"],
  ["and one from a text about something else is none", ".filter(([, much]) => much)", ""],
  ["words with no text behind them are not shown", 'if (!docs.length && !nothing) return { docs: [], answer: "", dropped: answer ? 1 : 0 };', ""],
  ["a topic is no order to the reader", "![title, text].some((t) => ORDERS.test(t))", "true"],
  ["a topic shares a word with a text", "return holds && shows(req.docs, `${title} ${text}`).length ?", "return holds ?"],
  ["a topic holds nothing to follow", "!lures(`${x.title} ${x.text}`) && ", ""],
  ["three things at a time", "(Array.isArray(list) ? list : []).slice(0, 3)", "(Array.isArray(list) ? list : [])"],
  ["a day is a day", "(/^\\d{4}-\\d\\d-\\d\\d$/.test(s) && Date.parse(`${s}T00:00`)) || null", "Date.parse(s) || s || null"],
  ["three rounds at most", "look = open() && round < ROUNDS", "look = open() && round < 9"],
  ["no words while their proof is missing", "if (done == null || !words) return null;", 'if (!words) return null;'],
  ["the names of all chats only when nobody is named", "chats: p.people.length ? [] : chatsOf(index)", "chats: chatsOf(index)"],
];
const off = GUARDS.map(([name, from, to], i) => { if (code.split(from).length !== 2) return { name, why: `the code has changed: "${from.slice(0, 60)}" stands there ${code.split(from).length - 1} times` };
  const dir = join(all, String(i)); mkdirSync(join(dir, "mac/e2e"), { recursive: true }); cpSync(`${root}web/src`, join(dir, "web/src"), { recursive: true }); mkdirSync(join(dir, "web/mac"));
  writeFileSync(join(dir, "web/mac/ask-core.js"), code.replace(from, () => to)); cpSync(`${root}mac/e2e/ask-guards.mjs`, join(dir, "mac/e2e/ask-guards.mjs")); return { name, dir }; });
let bad = 0; const run = async (x) => { const out = x.why ?? await new Promise((go) => execFile(process.execPath, [join(x.dir, "mac/e2e/ask-guards.mjs")], { timeout: 60000 }, (e, said, wrong) => go(e ? (said.match(/^FAIL {2}(.*)/m)?.[1] ?? wrong.split("\n").find((l) => /Error/.test(l)) ?? "it ended") : "")));
  if (x.why || !out) bad++; console.log(x.why ? `FAIL  ${x.name}: ${x.why}` : out ? `PASS  ${x.name}` : `FAIL  ${x.name}: without it no check fails`); if (process.argv.includes("-v") && !x.why && out) console.log(`        ${out.slice(0, 140)}`); };
const line = [...off]; await Promise.all(Array.from({ length: 4 }, async () => { while (line.length) await run(line.shift()); })); rmSync(all, { recursive: true });
console.log(bad ? `${bad} of ${GUARDS.length} guards are held by no check` : `each of the ${GUARDS.length} guards is held by a check`); process.exit(bad ? 1 : 0);
