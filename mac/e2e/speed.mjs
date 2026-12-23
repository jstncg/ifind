// How long does a search take when somebody has very many texts? Node, without the app: collect() of the page in this folder, or of another one, to compare.
// Usage: node mac/e2e/speed.mjs [WEB_DIR] [TEXTS]   The texts are made up: each word follows one that it follows in the texts of fixtures/out/sms.txt (make_fixture.py --plain), so common words are as common as in real ones.
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
const [web = "web", N = 200000] = process.argv.slice(2), { MessageIndex } = await import(resolve(web, "src/engine.js")), { collect } = await import(resolve(web, "mac/lists.js"));
let seed = 11;
const random = (n) => (seed = (seed * 48271) % 0x7fffffff) % n, one = (list) => list[random(list.length)];
const after = new Map(), starts = [];
for (const line of readFileSync(new URL("../../fixtures/out/sms.txt", import.meta.url), "utf8").split("\n")) {
  const words = line.split(" ").filter(Boolean);
  if (words.length) starts.push(words[0]);
  words.forEach((w, i) => { if (!after.has(w)) after.set(w, []); after.get(w).push(words[i + 1] ?? null); });
}
const text = () => { const out = [one(starts)]; while (out.length < 40) { const next = one(after.get(out.at(-1)) ?? [null]); if (!next) break; out.push(next); } return out.join(" "); };
const FIRST = "Maya Alex Sam Priya Dev Jordan Nina Theo Lucas Grace Omar Hana Felix Ruth Iris Noel Tara Hugo Vera Milo".split(" "), LAST = "Chen Rivera Patel Shah Kapoor Blake Rossi Park Martin Kim".split(" ");
const people = FIRST.flatMap((f) => LAST.map((l) => `${f} ${l}`)), now = Date.now(), texts = [];
for (let i = 0; i < +N; i++) {
  const who = Math.min(random(200), random(200), random(200)), group = random(4) === 0, me = random(20) < 9; // a few people wrote most of them
  texts.push({ guid: `m${i}`, rowid: i, text: text(), t: now - (+N - i) * 1.1e6, fromMe: me, sender: me ? "You" : people[who], chat: group ? `Group ${who % 30}` : people[who], chatId: group ? 1000 + (who % 30) : who, group });
}
const index = new MessageIndex();
index.add(texts);
index.people(); index.sortedVocab();
// What one types: each beginning of these searches, as they come while the letters are typed.
const typed = "dinner tomorrow|i will call you later|when is the dentist|maya time|maya dinner|today|yesterday|last week|the to you|i the and|you are the|call home|home call|good morning|love you|wifi password|going home now|resturant|maya and alex|dinner in march|photos from maya|link|what did maya say about the meeting|th|on my way|grace want back|do you know what time|see you at the station".split("|");
const asked = [...new Set(typed.flatMap((q) => [...q].map((_, i) => q.slice(0, i + 1).trim())))].filter((q) => q.length > 1);
for (const q of asked.slice(0, 40)) collect(index, q); // warm
const best = asked.map((q) => { let ms = Infinity; for (let k = 0; k < 3; k++) { const t = performance.now(); collect(index, q); ms = Math.min(ms, performance.now() - t); } return [ms, q]; }).sort((a, b) => b[0] - a[0]);
const at = (share) => best[Math.floor((best.length - 1) * (1 - share))][0].toFixed(1);
console.log(`${web}: ${index.size} texts, ${asked.length} searches, ms: middle ${at(0.5)}, 90% ${at(0.9)}, most ${at(1)}, all ${Math.round(best.reduce((n, [ms]) => n + ms, 0))}; slowest: ${best.slice(0, 6).map(([ms, q]) => `${q} ${Math.round(ms)}`).join(", ")}`);
if (process.env.EACH) for (const [ms, q] of best) console.log(ms.toFixed(1), q);
